$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "test-platform-cleanup-producers-local.ps1") 6>$null

$script:CleanupDrainBaseInspection = ${function:Get-PlatformCleanupInspection}

function Add-CleanupLateSchedule {
    $inspection = $script:CleanupPauseMock.Inspection
    $lateName = "job-22222222-2222-4222-8222-222222222222"

    if (@(
        $inspection.Schedules |
            Where-Object { $_.Name -ceq $lateName }
    ).Count -gt 0) {
        return
    }

    $templates = @(
        $baselineInspection.Schedules |
            Where-Object { $_.Kind -ceq "JobSchedule" }
    )

    if ($templates.Count -ne 1) {
        throw "Expected one Job schedule template."
    }

    $late = Copy-CleanupFixture -Value $templates[0]
    $late.Name = $lateName
    $late.Arn = "arn:aws:scheduler:{0}:{1}:schedule/{2}/{3}" -f (
        $config.region,
        $config.expectedAccountId,
        $config.resources.scheduleGroup,
        $lateName
    )

    $late.Snapshot.Name = $late.Name
    $late.Snapshot.Arn = $late.Arn
    $late.Snapshot.Target.Input = ConvertTo-Json -InputObject @{
        jobId = "22222222-2222-4222-8222-222222222222"
        scheduledAt = "<aws.scheduler.scheduled-time>"
        schedulerExecutionId = "<aws.scheduler.execution-id>"
    } -Compress

    $inspection.Schedules = @($inspection.Schedules) + @($late)
    $inspection.DynamicScheduleCount = @(
        $inspection.Schedules |
            Where-Object { $_.Kind -ceq "JobSchedule" }
    ).Count
}

function Get-PlatformCleanupInspection {
    param(
        [object]$Config,
        [object]$State
    )

    if (
        $null -ne $script:CleanupDrainMock -and
        $script:CleanupDrainMock.RecreateLate -and
        $script:CleanupPauseMock.Inspection.Schedules.Count -eq 0
    ) {
        Add-CleanupLateSchedule
    }

    return & $script:CleanupDrainBaseInspection `
        -Config $Config -State $State
}

function Reset-CleanupDrainMock {
    $script:CleanupDrainMock = @{
        Elapsed = 0.0
        Waited = 0
        InjectLate = $false
        Injected = $false
        RecreateLate = $false
        ResumeLambda = $false
        FreezeTimer = $false
    }

    Reset-CleanupProducerMock

    $script:CleanupProducerRun = Invoke-PlatformCleanupRemoveProducers `
        -Config $config -State $state `
        -Run $script:CleanupProducerRun -WaitStep $noSleep

    $script:CleanupDrainInitialDeletes = $script:CleanupProducerMock.Deletes.Count
}

$fakeElapsed = {
    $script:CleanupDrainMock.Elapsed
}

$fakeWait = {
    param($Seconds)

    $mock = $script:CleanupDrainMock
    $mock.Waited += [int]$Seconds

    if (-not $mock.FreezeTimer) {
        $mock.Elapsed += [double]$Seconds
    }

    if ($mock.ResumeLambda) {
        $firstArn = $knownLambdas[0].Candidate.Arn
        $script:CleanupPauseMock.Concurrency[$firstArn] = 1
    }

    if ($mock.InjectLate -and -not $mock.Injected) {
        Add-CleanupLateSchedule
        $mock.Injected = $true
    }
}

function Assert-DrainRejected {
    param(
        [string]$ExpectedMessage,
        [string]$Label
    )

    $failure = $null

    try {
        Invoke-PlatformCleanupDrain -Config $config -State $state `
            -Run $script:CleanupProducerRun `
            -ElapsedSeconds $fakeElapsed -WaitStep $fakeWait 6>$null |
            Out-Null
    }
    catch {
        $failure = $_
    }

    Assert-CleanupLocal -Condition (
        $null -ne $failure -and
        $failure.Exception.Message -like $ExpectedMessage -and
        $script:CleanupProducerMock.ForbiddenCalls -eq 0 -and
        $script:CleanupPauseMock.ForbiddenCalls -eq 0
    ) -Label $Label
}

Reset-CleanupDrainMock

$run = Invoke-PlatformCleanupDrain -Config $config -State $state `
    -Run $script:CleanupProducerRun `
    -ElapsedSeconds $fakeElapsed -WaitStep $fakeWait 6>$null

Assert-CleanupLocal -Condition (
    $run.Status -ceq "DRAINED" -and
    $script:CleanupDrainMock.Waited -eq 70 -and
    $script:CleanupProducerMock.Deletes.Count -eq $script:CleanupDrainInitialDeletes
) -Label "Full observed timeout plus buffer is waited before the final rescan."

Reset-CleanupDrainMock
$script:CleanupDrainMock.InjectLate = $true

$run = Invoke-PlatformCleanupDrain -Config $config -State $state `
    -Run $script:CleanupProducerRun `
    -ElapsedSeconds $fakeElapsed -WaitStep $fakeWait 6>$null

Assert-CleanupLocal -Condition (
    $run.Status -ceq "DRAINED" -and
    $script:CleanupDrainMock.Injected -and
    $script:CleanupPauseMock.Inspection.Schedules.Count -eq 0 -and
    $script:CleanupProducerMock.Deletes.Count -eq
        ($script:CleanupDrainInitialDeletes + 1)
) -Label "A late Job schedule is inspected and removed after drain."

Reset-CleanupDrainMock
$script:CleanupDrainMock.ResumeLambda = $true

Assert-DrainRejected `
    -ExpectedMessage "*Lambda is no longer paused*" `
    -Label "Lost pause during drain prevents completion"

Assert-CleanupLocal -Condition (
    $script:CleanupProducerRun.Status -ceq "DRAIN_FAILED" -and
    $script:CleanupProducerMock.Deletes.Count -eq $script:CleanupDrainInitialDeletes
) -Label "Pause failure is journaled without further producer deletion."

Reset-CleanupDrainMock
$script:CleanupDrainMock.FreezeTimer = $true

Assert-DrainRejected `
    -ExpectedMessage "*Drain timer did not advance monotonically*" `
    -Label "Stalled timer stops instead of waiting indefinitely"

Reset-CleanupDrainMock
$script:CleanupProducerRun.DrainSeconds = 1

Assert-DrainRejected `
    -ExpectedMessage "*Cleanup drain budget differs*" `
    -Label "Shortened drain budget is rejected"

Reset-CleanupDrainMock
$script:CleanupProducerRun.Status = "QUIESCED"

Assert-DrainRejected `
    -ExpectedMessage "*Producer removal must finish before drain*" `
    -Label "Drain cannot skip producer removal"

Reset-CleanupDrainMock
$script:CleanupDrainMock.RecreateLate = $true

Assert-DrainRejected `
    -ExpectedMessage "*Producers remain after bounded drain rescans*" `
    -Label "Continuously reappearing schedules hit the rescan limit"

Assert-CleanupLocal -Condition (
    $script:CleanupProducerRun.Status -ceq "DRAIN_FAILED" -and
    $script:CleanupPauseMock.Inspection.Schedules.Count -gt 0
) -Label "Unresolved producers remain visible in the failed cleanup state."

Write-Host "Cleanup drain tests passed. AWS, journal writes and elapsed time were mocked."