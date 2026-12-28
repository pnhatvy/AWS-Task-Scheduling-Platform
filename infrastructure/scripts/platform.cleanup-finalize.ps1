function Assert-PlatformCleanupAuthRemovedScope {
    param([object]$Config, [object]$State, [object]$Run, [object]$Inspection)

    Assert-PlatformCleanupComputeRemovedScope -Config $Config -State $State `
        -Run $Run -Inspection $Inspection
    if ([string]::IsNullOrWhiteSpace($Run.AuthRemovedAt)) {
        throw "Auth cleanup has not completed."
    }
    if (@($Inspection.Resources | Where-Object {
        $_.Exists -and $_.Kind -cin @("CognitoDomain", "UserPool")
    }).Count -gt 0) {
        throw "Auth resources remain or reappeared before data cleanup."
    }
}

function Assert-PlatformCleanupDataRemovedScope {
    param([object]$Config, [object]$State, [object]$Run, [object]$Inspection)

    Assert-PlatformCleanupAuthRemovedScope -Config $Config -State $State `
        -Run $Run -Inspection $Inspection
    if ([string]::IsNullOrWhiteSpace($Run.DataRemovedAt)) {
        throw "Data cleanup has not completed."
    }
    if (@($Inspection.Resources | Where-Object {
        $_.Exists -and $_.Kind -cin @("Queue", "Table", "ScheduleGroup")
    }).Count -gt 0) {
        throw "Data resources remain or reappeared before log cleanup."
    }
}

function Get-PlatformCleanupLeafMetadata {
    param([object]$Config, [object]$State, [object]$Action)

    if (@("Queue", "Table", "ScheduleGroup", "LogGroup") -cnotcontains $Action.Kind) {
        throw "Unsupported final cleanup kind."
    }
    $expected = @(Get-PlatformCleanupManifest -Config $Config -State $State |
        Where-Object { $_.StateKey -ceq $Action.StateKey })
    if ($expected.Count -ne 1) { throw "Invalid final cleanup action."
    }
    foreach ($field in @("Kind", "Name", "Identifier", "Arn")) {
        if ($expected[0].$field -cne $Action.$field) {
            throw "Final cleanup action identity differs."
        }
    }
    $stage = if ($Action.Kind -ceq "LogGroup") { "Logs" } else { "Data" }
    if ($Action.Key -cne "${stage}:$($Action.StateKey)") {
        throw "Invalid final cleanup action key."
    }

    try {
        switch ($Action.Kind) {
            "Queue" {
                $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                    "sqs", "get-queue-attributes", "--queue-url", $Action.Identifier,
                    "--attribute-names", "QueueArn"
                )
                if ($null -eq $response -or -not $response.Attributes.QueueArn) {
                    throw "Missing queue cleanup readback response."
                }
                $metadata = [PSCustomObject]@{
                    Name = ([string]$response.Attributes.QueueArn).Split(":")[-1]
                    Arn = $response.Attributes.QueueArn
                    Status = "AVAILABLE"
                    Protected = $false
                }
            }
            "Table" {
                $metadata = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                    "dynamodb", "describe-table", "--table-name", $Action.Identifier,
                    "--query", "Table.{Name:TableName,Arn:TableArn,Status:TableStatus,Protected:DeletionProtectionEnabled}"
                )
            }
            "ScheduleGroup" {
                $metadata = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                    "scheduler", "get-schedule-group", "--name", $Action.Identifier,
                    "--query", "{Name:Name,Arn:Arn,Status:State}"
                )
            }
            "LogGroup" {
                $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                    "logs", "describe-log-groups", "--log-group-name-prefix", $Action.Identifier,
                    "--no-include-linked-accounts"
                )
                if ($null -eq $response -or
                    $null -eq $response.PSObject.Properties["logGroups"] -or $response.nextToken) {
                    throw "Missing or incomplete log cleanup readback response."
                }
                $logs = @($response.logGroups | Where-Object { $_.logGroupName -ceq $Action.Name })
                if ($logs.Count -eq 0) { return $null }
                if ($logs.Count -ne 1) { throw "Ambiguous log cleanup readback." }
                $metadata = [PSCustomObject]@{
                    Name = $logs[0].logGroupName
                    Arn = ([string]$logs[0].arn) -creplace ':\*$', ''
                    Status = "FOUND"
                    Protected = $logs[0].deletionProtectionEnabled -eq $true
                }
            }
        }
    }
    catch {
        $code = [string]$_.Exception.Data["AwsErrorCode"]
        $missing = if ($Action.Kind -ceq "Queue") {
            @("AWS.SimpleQueueService.NonExistentQueue", "QueueDoesNotExist")
        } else { @("ResourceNotFoundException") }
        if ($missing -ccontains $code) { return $null }
        throw
    }

    if ($null -eq $metadata) { throw "Missing final cleanup readback response." }
    if ($metadata.Name -cne $Action.Name -or $metadata.Arn -cne $Action.Arn) {
        throw "Final cleanup readback identity differs."
    }
    if ($metadata.Protected -eq $true) { throw "Deletion protection blocks final cleanup." }
    if ($Action.Kind -ceq "Table" -and @("ACTIVE", "DELETING") -cnotcontains $metadata.Status) {
        throw "Table is not ready for cleanup."
    }
    if ($Action.Kind -ceq "ScheduleGroup" -and @("ACTIVE", "DELETING") -cnotcontains $metadata.Status) {
        throw "Scheduler group is not ready for cleanup."
    }
    return $metadata
}

function Wait-PlatformCleanupLeafMissing {
    param([object]$Config, [object]$State, [object]$Action, [scriptblock]$WaitStep)

    # SQS deletion can take 60 seconds. Bound the number of reads/waits;
    # individual AWS calls also have their own CLI timeouts/retry behavior.
    for ($attempt = 1; $attempt -le 25; $attempt++) {
        if ($null -eq (Get-PlatformCleanupLeafMetadata -Config $Config -State $State -Action $Action)) {
            return
        }
        if ($attempt -lt 25) {
            Write-Host "Waiting for final removal: $($Action.Name)"
            & $WaitStep 5 | Out-Null
        }
    }
    throw "Final resource removal could not be confirmed. Retry using the same RunId."
}

function Invoke-PlatformCleanupFinalResourceStage {
    param(
        [object]$Config, [object]$State, [object]$Run,
        [ValidateSet("Data", "Logs")][string]$Stage,
        [scriptblock]$WaitStep = { param($Seconds) Start-Sleep -Seconds $Seconds }
    )

    Assert-PlatformCleanupRunContext -Config $Config -State $State -Run $Run
    $prefix = $Stage.ToUpperInvariant()
    $prerequisite = if ($Stage -ceq "Data") { "AUTH_REMOVED" } else { "DATA_REMOVED" }
    if (@($prerequisite, "${prefix}_REMOVING", "${prefix}_FAILED", "${prefix}_REMOVED") -cnotcontains $Run.Status) {
        throw "Invalid prerequisite for $Stage cleanup."
    }
    $kinds = if ($Stage -ceq "Data") { @("Queue", "Table", "ScheduleGroup") } else { @("LogGroup") }
    $actionProperty = "${Stage}Actions"
    $currentAction = $null

    try {
        # A previous group delete can still be DELETING. Resolve it using a
        # read-only leaf poll before the full inspector (which requires ACTIVE).
        foreach ($pending in @($Run.$actionProperty | Where-Object {
            $null -ne $_ -and $_.Kind -ceq "ScheduleGroup" -and
            $_.Phase -cin @("DELETE_REQUESTED", "DELETE_UNCONFIRMED", "DELETE_OBSERVED")
        })) {
            $metadata = Get-PlatformCleanupLeafMetadata -Config $Config -State $State -Action $pending
            if ($null -ne $metadata -and $metadata.Status -ceq "DELETING") {
                Wait-PlatformCleanupLeafMissing -Config $Config -State $State -Action $pending -WaitStep $WaitStep
            }
        }

        $inspection = Get-PlatformCleanupInspection -Config $Config -State $State
        if ($Stage -ceq "Data") {
            Assert-PlatformCleanupAuthRemovedScope -Config $Config -State $State -Run $Run -Inspection $inspection
        } else {
            Assert-PlatformCleanupDataRemovedScope -Config $Config -State $State -Run $Run -Inspection $inspection
        }
        if ($null -eq $Run.PSObject.Properties[$actionProperty]) {
            $Run | Add-Member -NotePropertyName $actionProperty -NotePropertyValue @()
        }
        foreach ($kind in $kinds) {
            foreach ($resource in @($inspection.Resources | Where-Object { $_.Exists -and $_.Kind -ceq $kind } | Sort-Object Name)) {
                $candidate = $resource.Candidate
                $action = [PSCustomObject]@{
                    Key = "${Stage}:$($candidate.StateKey)"
                    StateKey = $candidate.StateKey
                    Kind = $kind
                    Name = $candidate.Name
                    Identifier = $candidate.Identifier
                    Arn = $candidate.Arn
                    Phase = "PENDING"
                }
                $existing = @($Run.$actionProperty | Where-Object { $_.Key -ceq $action.Key })
                if ($existing.Count -gt 1) { throw "Duplicate final cleanup journal entry." }
                if ($existing.Count -eq 0) {
                    $Run.$actionProperty = @($Run.$actionProperty) + @($action)
                } else {
                    foreach ($field in @("StateKey", "Kind", "Name", "Identifier", "Arn")) {
                        if ($existing[0].$field -cne $action.$field) { throw "Final journal identity differs." }
                    }
                }
            }
        }
        $seen = @{}
        foreach ($action in $Run.$actionProperty) {
            if ($kinds -cnotcontains $action.Kind -or $seen.ContainsKey($action.Key)) {
                throw "Invalid final cleanup journal scope."
            }
            $seen[$action.Key] = $true
        }
        $Run.$actionProperty = @($Run.$actionProperty | Sort-Object @{
            Expression = { [Array]::IndexOf($kinds, $_.Kind) }
        }, Name)
        $Run.Status = "${prefix}_REMOVING"
        $Run.LastErrorCode = $null
        Save-PlatformCleanupRun -Run $Run

        foreach ($action in $Run.$actionProperty) {
            $currentAction = $action
            $current = Get-PlatformCleanupInspection -Config $Config -State $State
            if ($Stage -ceq "Data") {
                Assert-PlatformCleanupAuthRemovedScope -Config $Config -State $State -Run $Run -Inspection $current
            } else {
                Assert-PlatformCleanupDataRemovedScope -Config $Config -State $State -Run $Run -Inspection $current
            }
            $metadata = Get-PlatformCleanupLeafMetadata -Config $Config -State $State -Action $action
            if ($null -ne $metadata) {
                $action.Phase = if ($metadata.Status -ceq "DELETING") { "DELETE_OBSERVED" } else { "DELETE_REQUESTED" }
                Save-PlatformCleanupRun -Run $Run
                if ($action.Phase -ceq "DELETE_REQUESTED") {
                    # Group deletion is cascading: independently recheck every
                    # child immediately before deleting this already-empty group.
                    if ($action.Kind -ceq "ScheduleGroup") {
                        $children = Get-PlatformCleanupScheduleInspection -Config $Config -State $State
                        if ($children.Schedules.Count -gt 0) { throw "Scheduler group is not empty." }
                    }
                    $deleteArgs = switch ($action.Kind) {
                        "Queue" { @("sqs", "delete-queue", "--queue-url", $action.Identifier) }
                        "Table" { @("dynamodb", "delete-table", "--table-name", $action.Identifier) }
                        "ScheduleGroup" { @("scheduler", "delete-schedule-group", "--name", $action.Identifier) }
                        "LogGroup" { @("logs", "delete-log-group", "--log-group-name", $action.Identifier) }
                    }
                    Invoke-PlatformAwsJson -Config $Config -CommandArgs $deleteArgs | Out-Null
                }
                Wait-PlatformCleanupLeafMissing -Config $Config -State $State -Action $action -WaitStep $WaitStep
            }
            $action.Phase = "REMOVED"
            Save-PlatformCleanupRun -Run $Run
        }
        $final = Get-PlatformCleanupInspection -Config $Config -State $State
        if ($Stage -ceq "Data") {
            Assert-PlatformCleanupAuthRemovedScope -Config $Config -State $State -Run $Run -Inspection $final
        } else {
            Assert-PlatformCleanupDataRemovedScope -Config $Config -State $State -Run $Run -Inspection $final
        }
        if (@($final.Resources | Where-Object { $_.Exists -and $kinds -ccontains $_.Kind }).Count -gt 0) {
            throw "Resources remain after $Stage cleanup."
        }
        $Run.Status = "${prefix}_REMOVED"
        $Run | Add-Member -NotePropertyName "${Stage}RemovedAt" `
            -NotePropertyValue ([DateTimeOffset]::UtcNow.ToString("o")) -Force
        Save-PlatformCleanupRun -Run $Run
        return $Run
    }
    catch {
        $failure = $_
        $Run.Status = "${prefix}_FAILED"
        $code = $failure.Exception.Data["AwsErrorCode"]
        $Run.LastErrorCode = if ($code) { [string]$code } else { "UNCLASSIFIED" }
        if ($null -ne $currentAction) { $currentAction.Phase = "DELETE_UNCONFIRMED" }
        try { Save-PlatformCleanupRun -Run $Run }
        catch { Write-Warning "Cleanup journal could not be updated. Preserve terminal output." }
        throw $failure
    }
}

function Complete-PlatformCleanupRun {
    param([object]$Config, [object]$State, [object]$Run)

    Assert-PlatformCleanupRunContext -Config $Config -State $State -Run $Run
    if (@("LOGS_REMOVED", "VERIFY_FAILED", "COMPLETED") -cnotcontains $Run.Status -or
        [string]::IsNullOrWhiteSpace($Run.LogsRemovedAt)) {
        throw "Log cleanup has not completed."
    }
    try {
        $final = Get-PlatformCleanupInspection -Config $Config -State $State
        Assert-PlatformCleanupDataRemovedScope -Config $Config -State $State -Run $Run -Inspection $final
        if (@($final.Resources | Where-Object { $_.Exists }).Count -gt 0 -or $final.Schedules.Count -gt 0) {
            throw "Recorded resources remain or reappeared during final verification."
        }
        $Run | Add-Member -NotePropertyName FinalInspection -NotePropertyValue $final -Force
        $Run.Status = "COMPLETED"
        $Run.LastErrorCode = $null
        Save-PlatformCleanupRun -Run $Run
        return $Run
    }
    catch {
        $failure = $_
        $Run.Status = "VERIFY_FAILED"
        $Run.LastErrorCode = "FINAL_VERIFICATION_FAILED"
        try { Save-PlatformCleanupRun -Run $Run }
        catch { Write-Warning "Final cleanup verification could not be journaled." }
        throw $failure
    }
}
