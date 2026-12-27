$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "test-platform-cleanup-drain-local.ps1") 6>$null
. (Join-Path $PSScriptRoot "platform.cleanup-resources.ps1")

$script:CleanupComputeBaseAws = ${function:Invoke-PlatformAwsJson}

function Reset-CleanupComputeMock {
    $script:CleanupComputeMock = @{
        Phase = "SETUP"
        Deletes = [System.Collections.Generic.List[object]]::new()
        DenyKind = ""
        LoseReply = $false
        KeepVisible = $false
        EmptyLambdaReadback = $false
        WrongLambdaArn = $false
        Waits = 0
        ForbiddenCalls = 0
    }

    Reset-CleanupDrainMock

    $script:CleanupComputeRun = Invoke-PlatformCleanupDrain `
        -Config $config -State $state `
        -Run $script:CleanupProducerRun `
        -ElapsedSeconds $fakeElapsed -WaitStep $fakeWait 6>$null

    $script:CleanupComputeMock.Phase = "COMPUTE"
}

function Get-ComputeMockResource {
    param(
        [string]$Kind,
        [string]$Target
    )

    $matches = @(
        $script:CleanupPauseMock.Inspection.Resources |
            Where-Object {
                $_.Kind -ceq $Kind -and
                (
                    $_.Name -ceq $Target -or
                    $_.Candidate.Arn -ceq $Target
                )
            }
    )

    if ($matches.Count -ne 1) {
        throw "Unexpected compute cleanup target."
    }

    return $matches[0]
}

function Assert-ComputeDeleteJournal {
    param([object]$Resource)

    $saved = $script:CleanupPauseMock.Saved

    if ($saved.Count -eq 0) {
        throw "Compute deletion requires a journal."
    }

    $latest = $saved[$saved.Count - 1]
    $key = "Compute:$($Resource.Candidate.StateKey)"

    $rows = @(
        $latest.ComputeActions |
            Where-Object { $_.Key -ceq $key }
    )

    if (
        $latest.Status -cne "COMPUTE_REMOVING" -or
        $rows.Count -ne 1 -or
        $rows[0].Arn -cne $Resource.Candidate.Arn -or
        $rows[0].Phase -cne "DELETE_REQUESTED"
    ) {
        throw "Compute deletion intent was not journaled."
    }
}

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"
    $mock = $script:CleanupComputeMock

    if ($operation -ceq "lambda get-function-configuration") {
        $target = Get-QuiesceArgument `
            -CommandArgs $CommandArgs -Flag "--function-name"

        $resource = Get-ComputeMockResource -Kind Lambda -Target $target

        if (-not $resource.Exists) {
            throw (New-PlatformAwsFailure `
                -Service "lambda" -Operation "get-function-configuration" `
                -Details (
                    "An error occurred (ResourceNotFoundException) " +
                    "when calling the operation: missing"
                ))
        }

        if ($mock.EmptyLambdaReadback) {
            return $null
        }

        $query = Get-QuiesceArgument `
            -CommandArgs $CommandArgs -Flag "--query"

        if ($query.Contains("Environment")) {
            throw "Compute cleanup must not read Lambda environment."
        }

        $actualArn = [string]$resource.Candidate.Arn

        if ($mock.WrongLambdaArn) {
            $actualArn = $actualArn.Replace(
                $Config.expectedAccountId, "000000000000"
            )
        }

        return [PSCustomObject]@{
            Name = $resource.Name
            Arn = $actualArn
            TimeoutSeconds = $resource.TimeoutSeconds
        }
    }

    if ($operation -ceq "cloudwatch describe-alarms") {
        $target = Get-QuiesceArgument `
            -CommandArgs $CommandArgs -Flag "--alarm-names"

        $resource = Get-ComputeMockResource -Kind Alarm -Target $target
        $alarms = @()

        if ($resource.Exists) {
            $alarms = @(
                [PSCustomObject]@{
                    AlarmName = $resource.Name
                    AlarmArn = $resource.Candidate.Arn
                }
            )
        }

        return [PSCustomObject]@{
            MetricAlarms = $alarms
            CompositeAlarms = @()
        }
    }

    if ($operation -cin @(
        "lambda delete-function",
        "cloudwatch delete-alarms"
    )) {
        $kind = if ($CommandArgs[0] -ceq "lambda") {
            "Lambda"
        }
        else {
            "Alarm"
        }

        $flag = if ($kind -ceq "Lambda") {
            "--function-name"
        }
        else {
            "--alarm-names"
        }

        $target = Get-QuiesceArgument -CommandArgs $CommandArgs -Flag $flag
        $resource = Get-ComputeMockResource -Kind $kind -Target $target

        if (
            $kind -ceq "Lambda" -and
            $target -cne $resource.Candidate.Arn
        ) {
            throw "Lambda deletion must use the scoped full ARN."
        }

        Assert-ComputeDeleteJournal -Resource $resource

        if (-not $resource.Exists) {
            throw "Unexpected repeated deletion of a missing resource."
        }

        if ($mock.DenyKind -ceq $kind) {
            throw (New-PlatformAwsFailure `
                -Service $CommandArgs[0] -Operation $CommandArgs[1] `
                -Details (
                    "An error occurred (AccessDeniedException) " +
                    "when calling the operation: denied"
                ))
        }

        $mock.Deletes.Add([PSCustomObject]@{
            Kind = $kind
            Name = $resource.Name
        })

        if (-not $mock.KeepVisible) {
            $resource.Exists = $false
            $resource.Status = "MISSING"
        }

        if ($mock.LoseReply) {
            throw "Simulated lost compute delete response."
        }

        return
    }

    if (
        $mock.Phase -ceq "COMPUTE" -and
        $CommandArgs[1] -match '^(create|delete|put|update|set|tag|untag)-'
    ) {
        $mock.ForbiddenCalls++
        throw "Forbidden mutation during compute cleanup."
    }

    return & $script:CleanupComputeBaseAws `
        -Config $Config -CommandArgs $CommandArgs
}

$computeWait = {
    param($Seconds)
    $script:CleanupComputeMock.Waits++
}

function Assert-ComputeRejected {
    param(
        [string]$ExpectedMessage,
        [int]$ExpectedDeletes,
        [string]$Label
    )

    $failure = $null

    try {
        Invoke-PlatformCleanupRemoveCompute `
            -Config $config -State $state `
            -Run $script:CleanupComputeRun `
            -WaitStep $computeWait 3>$null 6>$null |
            Out-Null
    }
    catch {
        $failure = $_
    }

    Assert-CleanupLocal -Condition (
        $null -ne $failure -and
        $failure.Exception.Message -like $ExpectedMessage -and
        $script:CleanupComputeMock.Deletes.Count -eq $ExpectedDeletes -and
        $script:CleanupComputeMock.ForbiddenCalls -eq 0
    ) -Label $Label
}

Reset-CleanupComputeMock

$expectedDeletes = @(
    $script:CleanupPauseMock.Inspection.Resources |
        Where-Object { $_.Kind -cin @("Lambda", "Alarm") -and $_.Exists }
).Count

$run = Invoke-PlatformCleanupRemoveCompute `
    -Config $config -State $state `
    -Run $script:CleanupComputeRun -WaitStep $computeWait

$deleteKinds = @(
    $script:CleanupComputeMock.Deletes |
        ForEach-Object { $_.Kind }
)

$firstAlarm = [Array]::IndexOf($deleteKinds, "Alarm")

Assert-CleanupLocal -Condition (
    $run.Status -ceq "COMPUTE_REMOVED" -and
    $script:CleanupComputeMock.Deletes.Count -eq $expectedDeletes -and
    $firstAlarm -eq $knownLambdas.Count -and
    @(
        $run.ComputeActions |
            Where-Object { $_.Phase -cne "REMOVED" }
    ).Count -eq 0
) -Label "Journaled Lambda deletions precede alarms and all are confirmed."

Assert-CleanupLocal -Condition (
    @(
        $script:CleanupPauseMock.Inspection.Resources |
            Where-Object {
                $_.Kind -cin @(
                    "Table", "Queue", "UserPool", "CognitoDomain",
                    "ScheduleGroup", "LogGroup"
                ) -and -not $_.Exists
            }
    ).Count -eq 0
) -Label "Compute cleanup preserves data, Auth, group and logs."

$beforeRerun = $script:CleanupComputeMock.Deletes.Count

$run = Invoke-PlatformCleanupRemoveCompute `
    -Config $config -State $state -Run $run -WaitStep $computeWait

Assert-CleanupLocal -Condition (
    $run.Status -ceq "COMPUTE_REMOVED" -and
    $script:CleanupComputeMock.Deletes.Count -eq $beforeRerun
) -Label "Repeated compute cleanup does not repeat deletions."

Reset-CleanupComputeMock
$script:CleanupComputeRun.DrainedAt = $null

Assert-ComputeRejected `
    -ExpectedMessage "*Cleanup drain has not completed*" `
    -ExpectedDeletes 0 `
    -Label "Missing drain completion blocks compute deletion"

Reset-CleanupComputeMock
Add-CleanupLateSchedule

Assert-ComputeRejected `
    -ExpectedMessage "*Producers reappeared after drain*" `
    -ExpectedDeletes 0 `
    -Label "Reappearing producer blocks compute deletion"

Reset-CleanupComputeMock
$script:CleanupPauseMock.FailJournal = $true

Assert-ComputeRejected `
    -ExpectedMessage "*Simulated report storage failure*" `
    -ExpectedDeletes 0 `
    -Label "Journal failure prevents compute deletion"

Reset-CleanupComputeMock
$script:CleanupComputeMock.EmptyLambdaReadback = $true

Assert-ComputeRejected `
    -ExpectedMessage "*Missing Lambda cleanup readback response*" `
    -ExpectedDeletes 0 `
    -Label "Empty response is not treated as a missing Lambda"

Reset-CleanupComputeMock
$script:CleanupComputeMock.WrongLambdaArn = $true

Assert-ComputeRejected `
    -ExpectedMessage "*Lambda cleanup readback identity differs*" `
    -ExpectedDeletes 0 `
    -Label "Changed live Lambda identity blocks deletion"

Reset-CleanupComputeMock
$script:CleanupComputeMock.DenyKind = "Lambda"

Assert-ComputeRejected `
    -ExpectedMessage "*AccessDeniedException*" `
    -ExpectedDeletes 0 `
    -Label "Lambda deletion denial stops the batch"

Reset-CleanupComputeMock
$script:CleanupComputeMock.DenyKind = "Alarm"

Assert-ComputeRejected `
    -ExpectedMessage "*AccessDeniedException*" `
    -ExpectedDeletes $knownLambdas.Count `
    -Label "Alarm denial retains completed Lambda results without claiming success"

Reset-CleanupComputeMock
$script:CleanupComputeMock.LoseReply = $true

Assert-ComputeRejected `
    -ExpectedMessage "*Simulated lost compute delete response*" `
    -ExpectedDeletes 1 `
    -Label "Lost delete response stops subsequent compute actions"

$last = $script:CleanupPauseMock.Saved[
    $script:CleanupPauseMock.Saved.Count - 1
]

Assert-CleanupLocal -Condition (
    $last.Status -ceq "COMPUTE_FAILED" -and
    @(
        $last.ComputeActions |
            Where-Object { $_.Phase -ceq "DELETE_UNCONFIRMED" }
    ).Count -eq 1
) -Label "Uncertain compute deletion remains explicit in the journal."

$script:CleanupComputeMock.LoseReply = $false

$run = Invoke-PlatformCleanupRemoveCompute `
    -Config $config -State $state `
    -Run $script:CleanupComputeRun -WaitStep $computeWait

Assert-CleanupLocal -Condition (
    $run.Status -ceq "COMPUTE_REMOVED" -and
    $script:CleanupComputeMock.Deletes.Count -eq $expectedDeletes
) -Label "Retry resolves an already-applied compute deletion."

Reset-CleanupComputeMock
$script:CleanupComputeMock.KeepVisible = $true

Assert-ComputeRejected `
    -ExpectedMessage "*Compute removal could not be confirmed*" `
    -ExpectedDeletes 1 `
    -Label "Resource still visible after bounded polling prevents success"

Assert-CleanupLocal -Condition (
    $script:CleanupComputeMock.Waits -eq 11
) -Label "Compute polling uses bounded injected waits."

Write-Host "Compute cleanup tests passed. AWS, journal writes and waits were mocked."