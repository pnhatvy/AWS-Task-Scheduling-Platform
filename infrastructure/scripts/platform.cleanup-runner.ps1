function Get-PlatformCleanupStateFingerprint {
    param([object]$Config, [object]$State)
    Get-PlatformCleanupManifest -Config $Config -State $State | Out-Null
    $json = ConvertTo-Json -InputObject $State -Depth 32 -Compress
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash(
            [Text.Encoding]::UTF8.GetBytes($json)
        ))).Replace("-", "").ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

function Resume-PlatformCleanupQuiesce {
    param([object]$Config, [object]$State, [object]$Run)

    # Header and state fingerprint are checked by the runner before this call.
    $manifest = @(Get-PlatformCleanupManifest -Config $Config -State $State)
    $inspection = Get-PlatformCleanupInspection -Config $Config -State $State
    if (@($inspection.Resources | Where-Object { $_.Protected }).Count -gt 0) {
        throw "Protected resources prevent resumed quiesce."
    }
    Assert-PlatformStringSet -Actual @($Run.Lambdas | ForEach-Object { $_.StateKey }) `
        -Expected @($inspection.Resources | Where-Object { $_.Kind -ceq "Lambda" -and $_.Exists } |
            ForEach-Object { $_.Candidate.StateKey }) -Label "Resumed Lambda scope"

    try {
        $Run.Status = "QUIESCING"
        Save-PlatformCleanupRun -Run $Run
        foreach ($row in $Run.Lambdas) {
            $expected = @($manifest | Where-Object { $_.StateKey -ceq $row.StateKey -and $_.Kind -ceq "Lambda" })
            $observed = @($inspection.Resources | Where-Object { $_.Candidate.StateKey -ceq $row.StateKey })
            if ($expected.Count -ne 1 -or $expected[0].Name -cne $row.Name -or $expected[0].Arn -cne $row.Arn -or
                $observed.Count -ne 1 -or $observed[0].TimeoutSeconds -ne $row.TimeoutSeconds -or
                $row.PriorHasReserved -isnot [bool]) {
                throw "Resumed Lambda journal identity differs."
            }
            if ($row.PriorHasReserved) {
                Assert-PlatformInteger -Value $row.PriorReserved -Name PriorReserved -Minimum 0 -Maximum ([int]::MaxValue)
            }
            $current = Get-PlatformCleanupLambdaConcurrency -Config $Config -FunctionArn $row.Arn
            if (-not ($current.HasReserved -and $current.Reserved -eq 0)) {
                if ($current.HasReserved -ne $row.PriorHasReserved -or $current.Reserved -ne $row.PriorReserved) {
                    throw "Lambda concurrency changed outside the cleanup journal."
                }
                # Recheck identity/tags immediately before the pause, preserving
                # the original settings recorded by the first attempt.
                $fresh = Get-PlatformCleanupInspection -Config $Config -State $State
                $live = @($fresh.Resources | Where-Object { $_.Candidate.StateKey -ceq $row.StateKey -and $_.Exists })
                if ($live.Count -ne 1 -or $live[0].TimeoutSeconds -ne $row.TimeoutSeconds -or $fresh.ProtectedCount -gt 0) {
                    throw "Lambda scope changed before resumed pause."
                }
                $row.Phase = "PAUSE_REQUESTED"
                Save-PlatformCleanupRun -Run $Run
                Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                    "lambda", "put-function-concurrency", "--function-name", $row.Arn,
                    "--reserved-concurrent-executions", "0"
                ) | Out-Null
            }
            $confirmed = Get-PlatformCleanupLambdaConcurrency -Config $Config -FunctionArn $row.Arn
            if (-not $confirmed.HasReserved -or $confirmed.Reserved -ne 0) { throw "Resumed Lambda pause not confirmed." }
            $row.Phase = "PAUSED"
            Save-PlatformCleanupRun -Run $Run
        }
        $Run.QuiescedAt = [DateTimeOffset]::UtcNow.ToString("o")
        Get-PlatformCleanupDrainSeconds -Run $Run | Out-Null
        $fresh = Get-PlatformCleanupInspection -Config $Config -State $State
        Assert-PlatformCleanupPausedLambdas -Config $Config -State $State -Run $Run -Inspection $fresh
        $Run.Status = "QUIESCED"
        $Run.LastErrorCode = $null
        Save-PlatformCleanupRun -Run $Run
        return $Run
    }
    catch {
        $failure = $_
        $Run.Status = "QUIESCE_FAILED"
        $Run.LastErrorCode = "RESUMED_QUIESCE_FAILED"
        try { Save-PlatformCleanupRun -Run $Run }
        catch { Write-Warning "Resumed quiesce failure could not be journaled." }
        throw $failure
    }
}

function Invoke-PlatformCleanupExecution {
    param(
        [object]$Config, [object]$State, [object]$Run = $null,
        [scriptblock]$WaitStep = { param($Seconds) Start-Sleep -Seconds $Seconds },
        [scriptblock]$ElapsedSeconds
    )
    $fingerprint = Get-PlatformCleanupStateFingerprint -Config $Config -State $State
    Assert-PlatformAccount -Config $Config | Out-Null
    if ($null -eq $Run) {
        $Run = Invoke-PlatformCleanupQuiesce -Config $Config -State $State -DeploymentFingerprint $fingerprint
    } else {
        if ($Run.SchemaVersion -ne 1 -or [string]$Run.RunId -cnotmatch '^[0-9a-f]{32}$' -or
            $Run.AccountId -cne $Config.expectedAccountId -or $Run.Region -cne $Config.region -or
            $Run.Project -cne $Config.project -or $Run.Owner -cne $Config.owner -or
            $Run.Scope -cne "RECORDED_RESOURCES_AND_OWNED_GROUP_SCHEDULES" -or
            $Run.DeploymentFingerprint -cne $fingerprint) {
            throw "Cleanup journal does not match the recorded deployment."
        }
    }
    Write-Host "Cleanup RunId: $($Run.RunId)"
    # Every stage performs fresh inspection, writes intent, then verifies.
    for ($step = 0; $step -lt 10; $step++) {
        switch -CaseSensitive ($Run.Status) {
            { $_ -cin @("PREPARED", "QUIESCING", "QUIESCE_FAILED") } {
                $Run = Resume-PlatformCleanupQuiesce -Config $Config -State $State -Run $Run
            }
            { $_ -cin @("QUIESCED", "PRODUCERS_STOPPING", "PRODUCERS_FAILED") } {
                $Run = Invoke-PlatformCleanupRemoveProducers -Config $Config -State $State -Run $Run -WaitStep $WaitStep
            }
            { $_ -cin @("PRODUCERS_STOPPED", "DRAINING", "DRAIN_FAILED") } {
                $argsForDrain = @{ Config = $Config; State = $State; Run = $Run; WaitStep = $WaitStep }
                if ($null -ne $ElapsedSeconds) { $argsForDrain.ElapsedSeconds = $ElapsedSeconds }
                $Run = Invoke-PlatformCleanupDrain @argsForDrain
            }
            { $_ -cin @("DRAINED", "COMPUTE_REMOVING", "COMPUTE_FAILED") } {
                $Run = Invoke-PlatformCleanupRemoveCompute -Config $Config -State $State -Run $Run -WaitStep $WaitStep
            }
            { $_ -cin @("COMPUTE_REMOVED", "AUTH_REMOVING", "AUTH_FAILED") } {
                $Run = Invoke-PlatformCleanupRemoveAuth -Config $Config -State $State -Run $Run -WaitStep $WaitStep
            }
            { $_ -cin @("AUTH_REMOVED", "DATA_REMOVING", "DATA_FAILED") } {
                $Run = Invoke-PlatformCleanupFinalResourceStage -Config $Config -State $State -Run $Run -Stage Data -WaitStep $WaitStep
            }
            { $_ -cin @("DATA_REMOVED", "LOGS_REMOVING", "LOGS_FAILED") } {
                $Run = Invoke-PlatformCleanupFinalResourceStage -Config $Config -State $State -Run $Run -Stage Logs -WaitStep $WaitStep
            }
            { $_ -cin @("LOGS_REMOVED", "VERIFY_FAILED", "COMPLETED") } {
                return Complete-PlatformCleanupRun -Config $Config -State $State -Run $Run
            }
            default { throw "Unsupported cleanup journal status: $($Run.Status)" }
        }
    }
    throw "Cleanup stage transition limit exceeded."
}
