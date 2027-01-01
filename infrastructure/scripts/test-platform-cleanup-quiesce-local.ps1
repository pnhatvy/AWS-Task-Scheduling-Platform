$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "test-platform-cleanup-inspection-runner-local.ps1") 6>$null
. (Join-Path $PSScriptRoot "platform.cleanup-execute.ps1")

$baselineInspection = Get-PlatformCleanupInspection `
    -Config $config -State $state

$knownLambdas = @(
    $baselineInspection.Resources |
        Where-Object { $_.Kind -ceq "Lambda" -and $_.Exists }
)

function Reset-CleanupPauseMock {
    $script:CleanupPauseMock = @{
        Inspection = Copy-CleanupFixture -Value $baselineInspection
        Inspections = 0
        Concurrency = @{}
        Saved = [System.Collections.Generic.List[object]]::new()
        PutCount = 0
        FailJournal = $false
        DenyPut = $false
        LosePutReply = $false
        ForbiddenCalls = 0
    }

    foreach ($resource in $knownLambdas) {
        $initial = if ($resource.Name -ceq "task-scheduling-worker") {
            10
        }
        else {
            $null
        }

        $script:CleanupPauseMock.Concurrency[$resource.Candidate.Arn] = $initial
    }
}

function Get-PlatformCleanupInspection {
    param(
        [object]$Config,
        [object]$State
    )

    $script:CleanupPauseMock.Inspections++

    return Copy-CleanupFixture -Value $script:CleanupPauseMock.Inspection
}

function Write-PlatformJson {
    param(
        [string]$RelativePath,
        [object]$Value
    )

    if ($RelativePath -cnotmatch '^cleanup/runs/[0-9a-f]{32}\.json$') {
        throw "Unexpected cleanup journal path."
    }

    if ($script:CleanupPauseMock.FailJournal) {
        throw "Simulated report storage failure."
    }

    $script:CleanupPauseMock.Saved.Add(
        (Copy-CleanupFixture -Value $Value)
    )

    return "memory-journal.json"
}

function Get-QuiesceArgument {
    param(
        [string[]]$CommandArgs,
        [string]$Flag
    )

    $position = [Array]::IndexOf($CommandArgs, $Flag)

    if ($position -lt 0 -or $position + 1 -ge $CommandArgs.Count) {
        throw "Missing quiesce argument: $Flag"
    }

    return $CommandArgs[$position + 1]
}

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"
    $mock = $script:CleanupPauseMock

    if ($operation -ceq "sts get-caller-identity") {
        return [PSCustomObject]@{
            Account = $Config.expectedAccountId
        }
    }

    $allowed = @(
        "lambda get-function-concurrency"
        "lambda get-function-configuration"
        "lambda list-tags"
        "lambda put-function-concurrency"
    )

    if ($allowed -cnotcontains $operation) {
        $mock.ForbiddenCalls++
        throw "Forbidden operation during quiesce test."
    }

    $target = if ($operation -ceq "lambda list-tags") {
        Get-QuiesceArgument -CommandArgs $CommandArgs -Flag "--resource"
    }
    else {
        Get-QuiesceArgument -CommandArgs $CommandArgs -Flag "--function-name"
    }

    $matches = @(
        $knownLambdas | Where-Object {
            $_.Name -ceq $target -or $_.Candidate.Arn -ceq $target
        }
    )

    if ($matches.Count -ne 1) {
        throw "Unexpected Lambda target during quiesce test."
    }

    $resource = $matches[0]
    $functionArn = $resource.Candidate.Arn

    switch ($operation) {
        "lambda get-function-configuration" {
            $query = Get-QuiesceArgument `
                -CommandArgs $CommandArgs -Flag "--query"

            if ($query.Contains("Environment")) {
                throw "Quiesce must not read Lambda environment."
            }

            return [PSCustomObject]@{
                Name = $resource.Name
                Arn = $functionArn
                TimeoutSeconds = $resource.TimeoutSeconds
            }
        }

        "lambda list-tags" {
            return [PSCustomObject]@{
                Tags = Get-PlatformTagMap -Config $Config
            }
        }

        "lambda get-function-concurrency" {
            $query = Get-QuiesceArgument `
                -CommandArgs $CommandArgs -Flag "--query"

            if (
                $query -cne
                "{ReservedConcurrentExecutions:ReservedConcurrentExecutions}"
            ) {
                throw "Unexpected concurrency projection."
            }

            $value = $mock.Concurrency[$functionArn]

            return [PSCustomObject]@{
                ReservedConcurrentExecutions = $value
            }
        }

        "lambda put-function-concurrency" {
            $requested = Get-QuiesceArgument `
                -CommandArgs $CommandArgs `
                -Flag "--reserved-concurrent-executions"

            if ($requested -cne "0" -or $mock.Saved.Count -eq 0) {
                throw "Pause requires a prior journal and concurrency zero."
            }

            $latest = $mock.Saved[$mock.Saved.Count - 1]
            $journalRows = @(
                $latest.Lambdas | Where-Object { $_.Arn -ceq $functionArn }
            )

            if (
                $journalRows.Count -ne 1 -or
                $journalRows[0].Phase -cne "PAUSE_REQUESTED"
            ) {
                throw "Pause request was not journaled before the AWS mutation."
            }

            if ($mock.DenyPut) {
                throw (New-PlatformAwsFailure `
                    -Service "lambda" -Operation "put-function-concurrency" `
                    -Details (
                        "An error occurred (AccessDeniedException) " +
                        "when calling the operation: denied"
                    ))
            }

            $mock.Concurrency[$functionArn] = 0
            $mock.PutCount++

            if ($mock.LosePutReply) {
                throw "Simulated lost pause response."
            }

            return [PSCustomObject]@{
                ReservedConcurrentExecutions = 0
            }
        }
    }
}

function Assert-QuiesceRejected {
    param(
        [string]$ExpectedMessage,
        [string]$Label
    )

    $failure = $null

    try {
        Invoke-PlatformCleanupQuiesce -Config $config -State $state 3>$null |
            Out-Null
    }
    catch {
        $failure = $_
    }

    Assert-CleanupLocal -Condition (
        $null -ne $failure -and
        $failure.Exception.Message -like $ExpectedMessage -and
        $script:CleanupPauseMock.ForbiddenCalls -eq 0
    ) -Label $Label
}

Reset-CleanupPauseMock
$run = Invoke-PlatformCleanupQuiesce -Config $config -State $state

$workerRow = @(
    $run.Lambdas |
        Where-Object { $_.Name -ceq "task-scheduling-worker" }
)[0]

$recoveryRow = @(
    $run.Lambdas |
        Where-Object { $_.Name -ceq "task-scheduling-activation-recovery" }
)[0]

Assert-CleanupLocal -Condition (
    $run.Status -ceq "QUIESCED" -and
    $script:CleanupPauseMock.Inspections -eq 1 -and
    $script:CleanupPauseMock.PutCount -eq $knownLambdas.Count -and
    $workerRow.PriorHasReserved -eq $true -and
    $workerRow.PriorReserved -eq 10 -and
    $recoveryRow.PriorHasReserved -eq $false -and
    $null -eq $recoveryRow.PriorReserved -and
    $run.DrainSeconds -eq 70
) -Label "Fresh inspection, original settings and write-ahead pause journal verified."

Reset-CleanupPauseMock

foreach ($functionArn in @($script:CleanupPauseMock.Concurrency.Keys)) {
    $script:CleanupPauseMock.Concurrency[$functionArn] = 0
}

$run = Invoke-PlatformCleanupQuiesce -Config $config -State $state

Assert-CleanupLocal -Condition (
    $run.Status -ceq "QUIESCED" -and
    $script:CleanupPauseMock.PutCount -eq 0 -and
    @(
        $run.Lambdas |
            Where-Object { $_.Phase -ceq "ALREADY_PAUSED" }
    ).Count -eq $knownLambdas.Count
) -Label "Already-paused functions are verified without another put."

Reset-CleanupPauseMock
$table = @(
    $script:CleanupPauseMock.Inspection.Resources |
        Where-Object { $_.Kind -ceq "Table" }
)[0]
$table.Protected = $true

Assert-QuiesceRejected `
    -ExpectedMessage "*Protected resources prevent cleanup execution*" `
    -Label "Protection blocks quiesce before changes"

Assert-CleanupLocal -Condition (
    $script:CleanupPauseMock.PutCount -eq 0 -and
    $script:CleanupPauseMock.Saved.Count -eq 0
) -Label "Protected preflight creates no journal or AWS mutation."

Reset-CleanupPauseMock
$script:CleanupPauseMock.FailJournal = $true

Assert-QuiesceRejected `
    -ExpectedMessage "*Simulated report storage failure*" `
    -Label "Journal storage failure stops quiesce"

Assert-CleanupLocal -Condition (
    $script:CleanupPauseMock.PutCount -eq 0
) -Label "No AWS mutation occurs before a durable journal."

Reset-CleanupPauseMock
$script:CleanupPauseMock.DenyPut = $true

Assert-QuiesceRejected `
    -ExpectedMessage "*AccessDeniedException*" `
    -Label "Pause permission failure stops the executor"

$last = $script:CleanupPauseMock.Saved[
    $script:CleanupPauseMock.Saved.Count - 1
]

Assert-CleanupLocal -Condition (
    $script:CleanupPauseMock.PutCount -eq 0 -and
    $last.Status -ceq "QUIESCE_FAILED" -and
    $last.LastErrorCode -ceq "AccessDeniedException"
) -Label "Denied pause is recorded without claiming success."

Reset-CleanupPauseMock
$script:CleanupPauseMock.LosePutReply = $true

Assert-QuiesceRejected `
    -ExpectedMessage "*Simulated lost pause response*" `
    -Label "Lost AWS response stops subsequent operations"

$last = $script:CleanupPauseMock.Saved[
    $script:CleanupPauseMock.Saved.Count - 1
]

Assert-CleanupLocal -Condition (
    $script:CleanupPauseMock.PutCount -eq 1 -and
    $last.Status -ceq "QUIESCE_FAILED" -and
    @(
        $last.Lambdas |
            Where-Object { $_.Phase -ceq "PAUSE_UNCONFIRMED" }
    ).Count -eq 1
) -Label "Uncertain pause preserves its original settings and failure state."

Write-Host "Cleanup quiesce tests passed. AWS and journal writes were mocked."