$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "test-platform-cleanup-auth-local.ps1") 6>$null
. (Join-Path $PSScriptRoot "platform.cleanup-finalize.ps1")
$script:CleanupFinalBaseAws = ${function:Invoke-PlatformAwsJson}

function Reset-CleanupFinalMock {
    $script:CleanupFinalMock = @{
        Phase = "SETUP"; Deletes = [System.Collections.Generic.List[string]]::new()
        DenyKind = ""; LoseReply = $false; KeepVisible = $false
        EmptyReply = $false; WrongArn = $false; Protected = $false
        ReadFailure = ""; Waits = 0; GroupDeletingReads = -1
    }
    Reset-CleanupAuthMock
    $script:CleanupFinalRun = Invoke-PlatformCleanupRemoveAuth -Config $config -State $state `
        -Run $script:CleanupAuthRun -WaitStep $authWait
    $script:CleanupFinalMock.Phase = "FINAL"
}

function Get-FinalMockResource {
    param([string]$Kind, [string]$Identifier)
    $resources = @($script:CleanupPauseMock.Inspection.Resources | Where-Object {
        $_.Kind -ceq $Kind -and (-not $Identifier -or $_.Candidate.Identifier -ceq $Identifier)
    })
    if ($resources.Count -ne 1) { throw "Unexpected final fixture scope: $Kind" }
    return $resources[0]
}

function Invoke-PlatformAwsJson {
    param([object]$Config, [string[]]$CommandArgs)
    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"
    $kind = switch ($operation) {
        "sqs get-queue-attributes" { "Queue" }
        "sqs delete-queue" { "Queue" }
        "dynamodb describe-table" { "Table" }
        "dynamodb delete-table" { "Table" }
        "scheduler get-schedule-group" { "ScheduleGroup" }
        "scheduler delete-schedule-group" { "ScheduleGroup" }
        "logs describe-log-groups" { "LogGroup" }
        "logs delete-log-group" { "LogGroup" }
    }
    if ($script:CleanupFinalMock.Phase -ceq "FINAL" -and $kind) {
        $mock = $script:CleanupFinalMock
        $flag = switch ($kind) {
            "Queue" { "--queue-url" }
            "Table" { "--table-name" }
            "ScheduleGroup" { "--name" }
            "LogGroup" { "--log-group-name-prefix" }
        }
        if ($CommandArgs[1] -ceq "delete-log-group") { $flag = "--log-group-name" }
        $target = Get-QuiesceArgument -CommandArgs $CommandArgs -Flag $flag
        $resource = Get-FinalMockResource -Kind $kind -Identifier $target
        if ((Get-QuiesceArgument -CommandArgs $CommandArgs -Flag $flag) -cne $resource.Candidate.Identifier) {
            throw "Unexpected final resource target."
        }
        if ($CommandArgs[1] -cmatch '^delete-') {
            $latest = $script:CleanupPauseMock.Saved[$script:CleanupPauseMock.Saved.Count - 1]
            $stage = if ($kind -ceq "LogGroup") { "Logs" } else { "Data" }
            $rows = @($latest."${stage}Actions" | Where-Object {
                $_.StateKey -ceq $resource.Candidate.StateKey -and $_.Phase -ceq "DELETE_REQUESTED"
            })
            if ($rows.Count -ne 1 -or $latest.Status -cne "$($stage.ToUpperInvariant())_REMOVING") {
                throw "Final deletion intent was not journaled."
            }
            if ($kind -ceq "ScheduleGroup" -and $script:CleanupPauseMock.Inspection.Schedules.Count -gt 0) {
                throw "Group deletion would cascade to children."
            }
            if ($mock.DenyKind -ceq $kind) {
                throw (New-PlatformAwsFailure -Service $CommandArgs[0] -Operation $CommandArgs[1] `
                    -Details "An error occurred (AccessDeniedException) when calling the operation: denied")
            }
            $mock.Deletes.Add($kind)
            if (-not $mock.KeepVisible) { $resource.Exists = $false; $resource.Status = "MISSING" }
            if ($mock.LoseReply) { throw "Simulated lost final delete response." }
            return
        }
        if ($mock.ReadFailure) {
            throw (New-PlatformAwsFailure -Service $CommandArgs[0] -Operation $CommandArgs[1] `
                -Details "An error occurred ($($mock.ReadFailure)) when calling the operation: failed")
        }
        if ($mock.EmptyReply) { return $null }
        if ($kind -ceq "ScheduleGroup" -and $mock.GroupDeletingReads -ge 0) {
            if ($mock.GroupDeletingReads -eq 0) { $resource.Exists = $false; $resource.Status = "MISSING" }
            else { $mock.GroupDeletingReads-- }
        }
        if (-not $resource.Exists) {
            if ($kind -ceq "LogGroup") { return [PSCustomObject]@{ logGroups = @() } }
            $missingCode = if ($kind -ceq "Queue") { "AWS.SimpleQueueService.NonExistentQueue" } else { "ResourceNotFoundException" }
            throw (New-PlatformAwsFailure -Service $CommandArgs[0] -Operation $CommandArgs[1] `
                -Details "An error occurred ($missingCode) when calling the operation: missing")
        }
        $arn = if ($mock.WrongArn) { "arn:foreign" } else { $resource.Candidate.Arn }
        switch ($kind) {
            "Queue" { return [PSCustomObject]@{ Attributes = [PSCustomObject]@{ QueueArn = $arn } } }
            "LogGroup" {
                return [PSCustomObject]@{ logGroups = @([PSCustomObject]@{
                    logGroupName = $resource.Name; arn = "${arn}:*"; deletionProtectionEnabled = $mock.Protected
                }) }
            }
            default { return [PSCustomObject]@{
                Name = $resource.Name; Arn = $arn; Status = $resource.Status; Protected = $mock.Protected
            } }
        }
    }
    return & $script:CleanupFinalBaseAws -Config $Config -CommandArgs $CommandArgs
}

$finalWait = { param($Seconds) $script:CleanupFinalMock.Waits++ }
function Invoke-FinalData {
    Invoke-PlatformCleanupFinalResourceStage -Config $config -State $state `
        -Run $script:CleanupFinalRun -Stage Data -WaitStep $finalWait
}
function Assert-FinalRejected {
    param([scriptblock]$Action, [string]$Message, [int]$Deletes, [string]$Label)
    $failure = $null
    try { & $Action 3>$null 6>$null | Out-Null } catch { $failure = $_ }
    Assert-CleanupLocal -Condition ($null -ne $failure -and
        $failure.Exception.Message -like $Message -and $script:CleanupFinalMock.Deletes.Count -eq $Deletes) -Label $Label
}

Reset-CleanupFinalMock
$run = Invoke-FinalData
Assert-CleanupLocal -Condition ($run.Status -ceq "DATA_REMOVED" -and
    ($script:CleanupFinalMock.Deletes -join ',') -ceq "Queue,Table,ScheduleGroup" -and
    (Get-FinalMockResource -Kind LogGroup).Exists) -Label "Data removal is journaled in queue/table/group order and preserves logs."
$run = Invoke-FinalData
Assert-CleanupLocal -Condition ($script:CleanupFinalMock.Deletes.Count -eq 3) -Label "Repeated Data cleanup does not repeat confirmed deletions."
$run = Invoke-PlatformCleanupFinalResourceStage -Config $config -State $state -Run $run -Stage Logs -WaitStep $finalWait
$run = Complete-PlatformCleanupRun -Config $config -State $state -Run $run
Assert-CleanupLocal -Condition ($run.Status -ceq "COMPLETED" -and
    ($script:CleanupFinalMock.Deletes -join ',') -ceq "Queue,Table,ScheduleGroup,LogGroup" -and
    @($run.FinalInspection.Resources | Where-Object { $_.Exists }).Count -eq 0) -Label "Logs are removed last; final verification confirms recorded scope absent."
$run = Complete-PlatformCleanupRun -Config $config -State $state -Run $run
Assert-CleanupLocal -Condition ($script:CleanupFinalMock.Deletes.Count -eq 4) -Label "Repeated final verification is read-only on AWS."
(Get-FinalMockResource -Kind LogGroup).Exists = $true
Assert-FinalRejected -Action { Complete-PlatformCleanupRun -Config $config -State $state -Run $run } `
    -Message "*remain or reappeared*" -Deletes 4 -Label "Final verification detects reappearing logs."

Reset-CleanupFinalMock
$script:CleanupFinalRun.AuthRemovedAt = $null
Assert-FinalRejected -Action { Invoke-FinalData } -Message "*Auth cleanup has not completed*" -Deletes 0 -Label "Missing Auth completion blocks data deletion."
Reset-CleanupFinalMock
Assert-FinalRejected -Action {
    Invoke-PlatformCleanupFinalResourceStage -Config $config -State $state -Run $script:CleanupFinalRun -Stage Logs -WaitStep $finalWait
} -Message "*Invalid prerequisite*" -Deletes 0 -Label "Logs cannot be removed before Data cleanup."
Reset-CleanupFinalMock
$script:CleanupPauseMock.FailJournal = $true
Assert-FinalRejected -Action { Invoke-FinalData } -Message "*storage failure*" -Deletes 0 -Label "Journal failure prevents data deletion."
Reset-CleanupFinalMock
(Get-FinalMockResource -Kind Table).Protected = $true
Assert-FinalRejected -Action { Invoke-FinalData } -Message "*Protected resources*" -Deletes 0 -Label "Deletion protection blocks the data stage."
Reset-CleanupFinalMock
$script:CleanupFinalMock.WrongArn = $true
Assert-FinalRejected -Action { Invoke-FinalData } -Message "*identity differs*" -Deletes 0 -Label "Changed live identity blocks data deletion."
Reset-CleanupFinalMock
$script:CleanupFinalMock.EmptyReply = $true
Assert-FinalRejected -Action { Invoke-FinalData } -Message "*Missing queue*" -Deletes 0 -Label "Empty response is not treated as a missing queue."
Reset-CleanupFinalMock
$script:CleanupFinalMock.ReadFailure = "AccessDenied"
Assert-FinalRejected -Action { Invoke-FinalData } -Message "*AccessDenied*" -Deletes 0 -Label "Read AccessDenied stops cleanup."
Reset-CleanupFinalMock
$script:CleanupFinalMock.DenyKind = "Table"
Assert-FinalRejected -Action { Invoke-FinalData } -Message "*AccessDeniedException*" -Deletes 1 -Label "Table denial preserves the confirmed queue result and logs."
Reset-CleanupFinalMock
$script:CleanupFinalMock.LoseReply = $true
Assert-FinalRejected -Action { Invoke-FinalData } -Message "*lost final*" -Deletes 1 -Label "Lost delete response stops subsequent data deletions."
Assert-CleanupLocal -Condition ($script:CleanupFinalRun.Status -ceq "DATA_FAILED" -and
    $script:CleanupFinalRun.DataActions[0].Phase -ceq "DELETE_UNCONFIRMED") -Label "Uncertain deletion remains explicit in the journal."
$script:CleanupFinalMock.LoseReply = $false
$run = Invoke-FinalData
Assert-CleanupLocal -Condition ($run.Status -ceq "DATA_REMOVED" -and $script:CleanupFinalMock.Deletes.Count -eq 3) -Label "Retry resolves an already-applied queue deletion."
Reset-CleanupFinalMock
$script:CleanupFinalMock.KeepVisible = $true
Assert-FinalRejected -Action { Invoke-FinalData } -Message "*could not be confirmed*" -Deletes 1 -Label "Persistent visibility prevents a success result."
Assert-CleanupLocal -Condition ($script:CleanupFinalMock.Waits -eq 24) -Label "Deletion polling has 25 reads and 24 injected waits."

Reset-CleanupFinalMock
$script:CleanupFinalMock.DenyKind = "ScheduleGroup"
Assert-FinalRejected -Action { Invoke-FinalData } -Message "*AccessDeniedException*" -Deletes 2 -Label "Group deletion denial stops before logs."
$script:CleanupFinalMock.DenyKind = ""
$groupResource = Get-FinalMockResource -Kind ScheduleGroup
$groupResource.Status = "DELETING"
$script:CleanupFinalMock.GroupDeletingReads = 2
$run = Invoke-FinalData
Assert-CleanupLocal -Condition ($run.Status -ceq "DATA_REMOVED" -and $script:CleanupFinalMock.Deletes.Count -eq 2) -Label "Retry awaits an already-deleting group without another delete."

Reset-CleanupFinalMock
$run = Invoke-FinalData
$script:CleanupFinalMock.DenyKind = "LogGroup"
Assert-FinalRejected -Action {
    Invoke-PlatformCleanupFinalResourceStage -Config $config -State $state -Run $run -Stage Logs -WaitStep $finalWait
} -Message "*AccessDeniedException*" -Deletes 3 -Label "Log deletion denial prevents final completion."
$script:CleanupFinalMock.DenyKind = ""
$run = Invoke-PlatformCleanupFinalResourceStage -Config $config -State $state -Run $run -Stage Logs -WaitStep $finalWait
$run = Complete-PlatformCleanupRun -Config $config -State $state -Run $run
Assert-CleanupLocal -Condition ($run.Status -ceq "COMPLETED") -Label "Retry completes logs and final verification."

# Exercise both tables and all five configured log groups, beyond the partial fixture.
Reset-CleanupFinalMock
$savedState = Copy-CleanupFixture -Value $state
$state.resources | Add-Member -NotePropertyName ExecutionsTable -NotePropertyValue ([PSCustomObject]@{
    Name = $config.resources.executionsTable
    Arn = "arn:aws:dynamodb:${region}:${accountId}:table/$($config.resources.executionsTable)"
})
foreach ($definition in $config.functions) {
    $logName = "/aws/lambda/$($definition.name)"
    $key = "LogGroup-$($definition.name)"
    if ($null -eq $state.resources.PSObject.Properties[$key]) {
        $state.resources | Add-Member -NotePropertyName $key -NotePropertyValue ([PSCustomObject]@{
            Name = $logName
            Arn = "arn:aws:logs:${region}:${accountId}:log-group:$logName"
        })
    }
}
$expandedManifest = @(Get-PlatformCleanupManifest -Config $config -State $state)
foreach ($candidate in $expandedManifest) {
    if (@($script:CleanupPauseMock.Inspection.Resources | Where-Object {
        $_.Candidate.StateKey -ceq $candidate.StateKey
    }).Count -eq 0) {
        $script:CleanupPauseMock.Inspection.Resources += [PSCustomObject]@{
            Candidate = $candidate; Kind = $candidate.Kind; Name = $candidate.Name
            Exists = $true; Status = "ACTIVE"; Protected = $false; TimeoutSeconds = 0
        }
    }
}
$run = Invoke-FinalData
$run = Invoke-PlatformCleanupFinalResourceStage -Config $config -State $state -Run $run -Stage Logs -WaitStep $finalWait
Assert-CleanupLocal -Condition ($run.Status -ceq "LOGS_REMOVED" -and
    @($run.DataActions | Where-Object { $_.Kind -ceq "Table" }).Count -eq 2 -and
    $run.LogsActions.Count -eq 5 -and $script:CleanupFinalMock.Deletes.Count -eq 9) `
    -Label "Both project tables and all five log groups are independently deleted and confirmed."
$state = $savedState
Write-Host "Final resource cleanup tests passed. AWS, journal writes and waits were mocked."
