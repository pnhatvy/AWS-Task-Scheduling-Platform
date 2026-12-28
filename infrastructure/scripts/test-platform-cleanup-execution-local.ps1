$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "test-platform-cleanup-final-resources-local.ps1") 6>$null
. (Join-Path $PSScriptRoot "platform.cleanup-runner.ps1")

function Reset-CleanupExecutionMock {
    Reset-CleanupFinalMock
    # Restore all resources, including API/schedules/Lambdas, for a complete run.
    Reset-CleanupPauseMock
    $script:CleanupAuthMock.Phase = "SETUP"
    $script:CleanupComputeMock.Phase = "SETUP"
    $script:CleanupProducerMock.Deletes.Clear()
    $script:CleanupComputeMock.Deletes.Clear()
    $script:CleanupAuthMock.Deletes.Clear()
    $script:CleanupDrainMock.Elapsed = 0.0
    $script:CleanupDrainMock.Waited = 0
    $script:CleanupExecutionRun = $null
}

function Invoke-ExecutionMock {
    Invoke-PlatformCleanupExecution -Config $config -State $state `
        -Run $script:CleanupExecutionRun -WaitStep $fakeWait -ElapsedSeconds $fakeElapsed
}

Reset-CleanupExecutionMock
$run = Invoke-ExecutionMock
Assert-CleanupLocal -Condition ($run.Status -ceq "COMPLETED" -and
    $run.DeploymentFingerprint -ceq (Get-PlatformCleanupStateFingerprint -Config $config -State $state) -and
    $run.FinalInspection.Schedules.Count -eq 0 -and
    @($run.FinalInspection.Resources | Where-Object { $_.Exists }).Count -eq 0 -and
    $script:CleanupDrainMock.Waited -ge 70) -Label "Full cleanup runner executes all real stages against mocks, including a complete drain."
$script:CleanupExecutionRun = Copy-CleanupFixture -Value $run
$deletesBefore = $script:CleanupFinalMock.Deletes.Count
$run = Invoke-ExecutionMock
Assert-CleanupLocal -Condition ($run.Status -ceq "COMPLETED" -and
    $script:CleanupFinalMock.Deletes.Count -eq $deletesBefore) -Label "Completed run can be reverified without repeating AWS mutations."

Reset-CleanupExecutionMock
$script:CleanupFinalMock.LoseReply = $true
$failure = $null
try { Invoke-ExecutionMock 6>$null | Out-Null } catch { $failure = $_ }
Assert-CleanupLocal -Condition ($null -ne $failure -and
    $failure.Exception.Message -like "*lost final*" -and
    $script:CleanupFinalMock.Deletes.Count -eq 1) -Label "Runner stops on an uncertain data deletion."
$script:CleanupExecutionRun = Copy-CleanupFixture -Value $script:CleanupPauseMock.Saved[$script:CleanupPauseMock.Saved.Count - 1]
$script:CleanupFinalMock.LoseReply = $false
$run = Invoke-ExecutionMock
Assert-CleanupLocal -Condition ($run.Status -ceq "COMPLETED" -and
    $script:CleanupFinalMock.Deletes.Count -eq 4) -Label "Persisted JSON journal resumes through remaining stages without deleting the queue twice."

Reset-CleanupExecutionMock
$script:CleanupPauseMock.LosePutReply = $true
$failure = $null
try { Invoke-ExecutionMock 6>$null | Out-Null } catch { $failure = $_ }
$script:CleanupExecutionRun = Copy-CleanupFixture -Value $script:CleanupPauseMock.Saved[$script:CleanupPauseMock.Saved.Count - 1]
$originalReserved = $script:CleanupExecutionRun.Lambdas[0].PriorReserved
Assert-CleanupLocal -Condition ($null -ne $failure -and $script:CleanupExecutionRun.Status -ceq "QUIESCE_FAILED") `
    -Label "Lost pause response retains the original journal and stops before deletion."
$script:CleanupPauseMock.LosePutReply = $false
$run = Invoke-ExecutionMock
Assert-CleanupLocal -Condition ($run.Status -ceq "COMPLETED" -and
    $run.Lambdas[0].PriorReserved -eq $originalReserved) -Label "Resumed quiesce preserves original concurrency and completes cleanup."

foreach ($tamperCase in @("Account", "Fingerprint", "UnknownStatus")) {
    Reset-CleanupExecutionMock
    $savedRun = Invoke-PlatformCleanupQuiesce -Config $config -State $state `
        -DeploymentFingerprint (Get-PlatformCleanupStateFingerprint -Config $config -State $state)
    $script:CleanupExecutionRun = Copy-CleanupFixture -Value $savedRun
    switch ($tamperCase) {
        "Account" { $script:CleanupExecutionRun.AccountId = "000000000000" }
        "Fingerprint" { $script:CleanupExecutionRun.DeploymentFingerprint = "changed" }
        "UnknownStatus" { $script:CleanupExecutionRun.Status = "UNKNOWN" }
    }
    $failure = $null
    try { Invoke-ExecutionMock 6>$null | Out-Null } catch { $failure = $_ }
    Assert-CleanupLocal -Condition ($null -ne $failure -and $script:CleanupFinalMock.Deletes.Count -eq 0 -and
        $script:CleanupProducerMock.Deletes.Count -eq 0) -Label "Invalid resumed $tamperCase is rejected before deletions."
}

Reset-CleanupExecutionMock
$savedRun = Invoke-PlatformCleanupQuiesce -Config $config -State $state `
    -DeploymentFingerprint (Get-PlatformCleanupStateFingerprint -Config $config -State $state)
$savedRun.Status = "QUIESCE_FAILED"
$savedRun.QuiescedAt = $null
$script:CleanupExecutionRun = Copy-CleanupFixture -Value $savedRun
$script:CleanupPauseMock.Concurrency[$savedRun.Lambdas[0].Arn] = 99
$failure = $null
try { Invoke-ExecutionMock 6>$null | Out-Null } catch { $failure = $_ }
Assert-CleanupLocal -Condition ($null -ne $failure -and
    $failure.Exception.Message -like "*concurrency changed outside*" -and
    $script:CleanupProducerMock.Deletes.Count -eq 0) -Label "Unexpected external concurrency change blocks resumed quiesce."
Write-Host "Cleanup execution runner tests passed. AWS, journals and waits were mocked."
