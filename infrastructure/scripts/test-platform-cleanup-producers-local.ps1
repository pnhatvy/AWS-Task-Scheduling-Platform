$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "test-platform-cleanup-quiesce-local.ps1") 6>$null

$script:CleanupProducerBaseAws = ${function:Invoke-PlatformAwsJson}

function Reset-CleanupProducerMock {
    Reset-CleanupPauseMock

    $script:CleanupProducerMock = @{
        Deletes = [System.Collections.Generic.List[string]]::new()
        Waits = 0
        DenyDelete = $false
        LoseDeleteReply = $false
        KeepVisible = $false
        ForeignApiTags = $false
        ForbiddenCalls = 0
    }

    $script:CleanupProducerRun = Invoke-PlatformCleanupQuiesce `
        -Config $config -State $state
}

function Get-PlatformCleanupScheduleInspection {
    param(
        [object]$Config,
        [object]$State
    )

    $inspection = $script:CleanupPauseMock.Inspection
    $groups = @(
        $inspection.Resources |
            Where-Object { $_.Kind -ceq "ScheduleGroup" }
    )

    return [PSCustomObject]@{
        GroupRecorded = $groups.Count -eq 1
        GroupExists = (
            $groups.Count -eq 1 -and
            $groups[0].Exists
        )
        Schedules = @(
            foreach ($scheduleEntry in $inspection.Schedules) {
                Copy-CleanupFixture -Value $scheduleEntry
            }
        )
    }
}

function Assert-ProducerDeleteJournal {
    param([string]$Key)

    $saved = $script:CleanupPauseMock.Saved

    if ($saved.Count -eq 0) {
        throw "Producer deletion requires a durable journal."
    }

    $latest = $saved[$saved.Count - 1]
    $rows = @(
        $latest.ProducerActions |
            Where-Object { $_.Key -ceq $Key }
    )

    if (
        $latest.Status -cne "PRODUCERS_STOPPING" -or
        $rows.Count -ne 1 -or
        $rows[0].Phase -cne "DELETE_REQUESTED"
    ) {
        throw "Producer deletion intent was not journaled."
    }
}

function Complete-ProducerMockDelete {
    param([string]$Key)

    $mock = $script:CleanupProducerMock
    $mock.Deletes.Add($Key)

    if ($mock.LoseDeleteReply) {
        throw "Simulated lost producer delete response."
    }
}

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    if ($CommandArgs[0] -cin @("sts", "lambda")) {
        return & $script:CleanupProducerBaseAws `
            -Config $Config -CommandArgs $CommandArgs
    }

    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"
    $mock = $script:CleanupProducerMock
    $inspection = $script:CleanupPauseMock.Inspection

    if ($operation -cin @(
        "apigatewayv2 get-api",
        "apigatewayv2 delete-api"
    )) {
        $apiId = Get-QuiesceArgument `
            -CommandArgs $CommandArgs -Flag "--api-id"

        $matches = @(
            $inspection.Resources | Where-Object {
                $_.Kind -ceq "HttpApi" -and
                $_.Candidate.Identifier -ceq $apiId
            }
        )

        if ($matches.Count -ne 1) {
            throw "Unexpected API target in producer test."
        }

        $resource = $matches[0]

        if ($operation -ceq "apigatewayv2 get-api") {
            if (-not $resource.Exists) {
                throw (New-PlatformAwsFailure `
                    -Service "apigatewayv2" -Operation "get-api" `
                    -Details (
                        "An error occurred (NotFoundException) " +
                        "when calling the GetApi operation: missing"
                    ))
            }

            $tags = Get-PlatformTagMap -Config $Config

            if ($mock.ForeignApiTags) {
                $tags.Owner = "another-owner"
            }

            return [PSCustomObject]@{
                Name = $resource.Name
                Id = $apiId
                Protocol = "HTTP"
                Tags = $tags
            }
        }

        $key = "HttpApi:$apiId"
        Assert-ProducerDeleteJournal -Key $key

        if ($mock.DenyDelete) {
            throw (New-PlatformAwsFailure `
                -Service "apigatewayv2" -Operation "delete-api" `
                -Details (
                    "An error occurred (AccessDeniedException) " +
                    "when calling the DeleteApi operation: denied"
                ))
        }

        if (-not $mock.KeepVisible) {
            $resource.Exists = $false
            $resource.Status = "MISSING"
        }

        Complete-ProducerMockDelete -Key $key
        return
    }

    if ($operation -ceq "scheduler delete-schedule") {
        $groupName = Get-QuiesceArgument `
            -CommandArgs $CommandArgs -Flag "--group-name"

        $scheduleName = Get-QuiesceArgument `
            -CommandArgs $CommandArgs -Flag "--name"

        if ($groupName -cne $Config.resources.scheduleGroup) {
            throw "Unexpected schedule group in producer test."
        }

        $matches = @(
            $inspection.Schedules |
                Where-Object {
                    $_.Name -ceq $scheduleName -and
                    $_.GroupName -ceq $groupName
                }
        )

        if ($matches.Count -ne 1) {
            throw "Unexpected schedule target in producer test."
        }

        $key = "Schedule:$groupName/$scheduleName"
        Assert-ProducerDeleteJournal -Key $key

        if ($mock.DenyDelete) {
            throw (New-PlatformAwsFailure `
                -Service "scheduler" -Operation "delete-schedule" `
                -Details (
                    "An error occurred (AccessDeniedException) " +
                    "when calling the DeleteSchedule operation: denied"
                ))
        }

        if (-not $mock.KeepVisible) {
            $inspection.Schedules = @(
                $inspection.Schedules |
                    Where-Object { $_.Name -cne $scheduleName }
            )

            foreach ($resource in $inspection.Resources) {
                if (
                    $resource.Kind -ceq "Schedule" -and
                    $resource.Name -ceq $scheduleName
                ) {
                    $resource.Exists = $false
                    $resource.Status = "MISSING"
                }
            }

            $inspection.DynamicScheduleCount = @(
                $inspection.Schedules |
                    Where-Object { $_.Kind -ceq "JobSchedule" }
            ).Count
        }

        Complete-ProducerMockDelete -Key $key
        return
    }

    $mock.ForbiddenCalls++
    throw "Forbidden operation in producer executor test."
}

$noSleep = {
    param($Seconds)
    $script:CleanupProducerMock.Waits++
}

function Assert-ProducersRejected {
    param(
        [string]$ExpectedMessage,
        [int]$ExpectedDeletes,
        [string]$Label
    )

    $failure = $null

    try {
        Invoke-PlatformCleanupRemoveProducers `
            -Config $config -State $state `
            -Run $script:CleanupProducerRun `
            -WaitStep $noSleep 3>$null |
            Out-Null
    }
    catch {
        $failure = $_
    }

    Assert-CleanupLocal -Condition (
        $null -ne $failure -and
        $failure.Exception.Message -like $ExpectedMessage -and
        $script:CleanupProducerMock.Deletes.Count -eq $ExpectedDeletes -and
        $script:CleanupProducerMock.ForbiddenCalls -eq 0 -and
        $script:CleanupPauseMock.ForbiddenCalls -eq 0
    ) -Label $Label
}

Reset-CleanupProducerMock

$expectedDeletes = @(
    $script:CleanupPauseMock.Inspection.Resources |
        Where-Object { $_.Kind -ceq "HttpApi" -and $_.Exists }
).Count + $script:CleanupPauseMock.Inspection.Schedules.Count

$run = Invoke-PlatformCleanupRemoveProducers `
    -Config $config -State $state `
    -Run $script:CleanupProducerRun -WaitStep $noSleep

Assert-CleanupLocal -Condition (
    $run.Status -ceq "PRODUCERS_STOPPED" -and
    $script:CleanupProducerMock.Deletes.Count -eq $expectedDeletes -and
    $script:CleanupPauseMock.Inspection.Schedules.Count -eq 0 -and
    @(
        $script:CleanupPauseMock.Inspection.Resources |
            Where-Object { $_.Kind -ceq "HttpApi" -and $_.Exists }
    ).Count -eq 0 -and
    @(
        $run.ProducerActions |
            Where-Object { $_.Phase -cne "REMOVED" }
    ).Count -eq 0
) -Label "Producer deletions are journaled and confirmed by readback."

$beforeRerun = $script:CleanupProducerMock.Deletes.Count

$run = Invoke-PlatformCleanupRemoveProducers `
    -Config $config -State $state -Run $run -WaitStep $noSleep

Assert-CleanupLocal -Condition (
    $run.Status -ceq "PRODUCERS_STOPPED" -and
    $script:CleanupProducerMock.Deletes.Count -eq $beforeRerun
) -Label "Repeated producer cleanup does not repeat confirmed deletions."

Reset-CleanupProducerMock
$script:CleanupPauseMock.FailJournal = $true

Assert-ProducersRejected `
    -ExpectedMessage "*Simulated report storage failure*" `
    -ExpectedDeletes 0 `
    -Label "Journal failure prevents producer deletion"

Reset-CleanupProducerMock
$firstArn = $knownLambdas[0].Candidate.Arn
$script:CleanupPauseMock.Concurrency[$firstArn] = 1

Assert-ProducersRejected `
    -ExpectedMessage "*Lambda is no longer paused*" `
    -ExpectedDeletes 0 `
    -Label "Lost Lambda pause prevents producer deletion"

Reset-CleanupProducerMock
$script:CleanupProducerMock.ForeignApiTags = $true

Assert-ProducersRejected `
    -ExpectedMessage "*Project/Owner tags do not match*" `
    -ExpectedDeletes 0 `
    -Label "Live ownership change prevents API deletion"

Reset-CleanupProducerMock
$script:CleanupProducerMock.DenyDelete = $true

Assert-ProducersRejected `
    -ExpectedMessage "*AccessDeniedException*" `
    -ExpectedDeletes 0 `
    -Label "Delete permission failure stops without claiming removal"

$last = $script:CleanupPauseMock.Saved[
    $script:CleanupPauseMock.Saved.Count - 1
]

Assert-CleanupLocal -Condition (
    $last.Status -ceq "PRODUCERS_FAILED" -and
    $last.LastErrorCode -ceq "AccessDeniedException"
) -Label "Denied deletion is recorded in the cleanup journal."

Reset-CleanupProducerMock
$script:CleanupProducerMock.LoseDeleteReply = $true

Assert-ProducersRejected `
    -ExpectedMessage "*Simulated lost producer delete response*" `
    -ExpectedDeletes 1 `
    -Label "Lost delete response stops subsequent deletions"

$last = $script:CleanupPauseMock.Saved[
    $script:CleanupPauseMock.Saved.Count - 1
]

Assert-CleanupLocal -Condition (
    $last.Status -ceq "PRODUCERS_FAILED" -and
    @(
        $last.ProducerActions |
            Where-Object { $_.Phase -ceq "DELETE_UNCONFIRMED" }
    ).Count -eq 1
) -Label "Uncertain deletion is preserved instead of reported successful."

$script:CleanupProducerMock.LoseDeleteReply = $false

$run = Invoke-PlatformCleanupRemoveProducers `
    -Config $config -State $state `
    -Run $script:CleanupProducerRun -WaitStep $noSleep

Assert-CleanupLocal -Condition (
    $run.Status -ceq "PRODUCERS_STOPPED" -and
    $script:CleanupProducerMock.Deletes.Count -eq $expectedDeletes -and
    @(
        $run.ProducerActions |
            Where-Object { $_.Phase -cne "REMOVED" }
    ).Count -eq 0
) -Label "Retry resolves an already-applied delete through fresh inspection."

Reset-CleanupProducerMock
$script:CleanupProducerMock.KeepVisible = $true

Assert-ProducersRejected `
    -ExpectedMessage "*Producer removal could not be confirmed*" `
    -ExpectedDeletes 1 `
    -Label "Persistent resource visibility prevents a success result"

Assert-CleanupLocal -Condition (
    $script:CleanupProducerMock.Waits -eq 11
) -Label "Removal polling is bounded and uses the injected wait."

Reset-CleanupProducerMock
$script:CleanupProducerRun.AccountId = "000000000000"

Assert-ProducersRejected `
    -ExpectedMessage "*Cleanup run does not match this environment*" `
    -ExpectedDeletes 0 `
    -Label "Cross-account cleanup journal rejected"

Write-Host "Producer cleanup tests passed. AWS, journal writes and waits were mocked."