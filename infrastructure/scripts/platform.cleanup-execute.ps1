function Get-PlatformCleanupLambdaConcurrency {
    param(
        [object]$Config,
        [string]$FunctionArn
    )

    $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "lambda", "get-function-concurrency",
        "--function-name", $FunctionArn,
        "--query",
        "{ReservedConcurrentExecutions:ReservedConcurrentExecutions}"
    )

    if ($null -eq $response) {
        throw "Missing Lambda concurrency response."
    }

    $property = $response.PSObject.Properties["ReservedConcurrentExecutions"]

    if ($null -eq $property -or $null -eq $property.Value) {
        return [PSCustomObject]@{
            HasReserved = $false
            Reserved = $null
        }
    }

    Assert-PlatformInteger -Value $property.Value `
        -Name "ReservedConcurrentExecutions" `
        -Minimum 0 -Maximum ([int]::MaxValue)

    return [PSCustomObject]@{
        HasReserved = $true
        Reserved = $property.Value
    }
}

function Save-PlatformCleanupRun {
    param([object]$Run)

    if ([string]$Run.RunId -cnotmatch '^[0-9a-f]{32}$') {
        throw "Invalid cleanup run identifier."
    }

    $Run.UpdatedAt = [DateTimeOffset]::UtcNow.ToString("o")

    Write-PlatformJson `
        -RelativePath "cleanup/runs/$($Run.RunId).json" `
        -Value $Run | Out-Null
}

function Invoke-PlatformCleanupQuiesce {
    param(
        [object]$Config,
        [object]$State,
        [string]$DeploymentFingerprint
    )

    $manifest = @(Get-PlatformCleanupManifest -Config $Config -State $State)

    Assert-PlatformAccount -Config $Config | Out-Null

    # Obtain a fresh inspection; do not accept a caller-supplied snapshot.
    $inspection = Get-PlatformCleanupInspection -Config $Config -State $State

    if (
        $inspection.SchemaVersion -ne 1 -or
        $inspection.AccountId -cne $Config.expectedAccountId -or
        $inspection.Region -cne $Config.region -or
        $inspection.Scope -cne "RECORDED_RESOURCES_AND_OWNED_GROUP_SCHEDULES"
    ) {
        throw "Invalid cleanup preflight inspection."
    }

    Assert-PlatformStringSet `
        -Actual @($inspection.Resources | ForEach-Object { $_.Candidate.StateKey }) `
        -Expected @($manifest | ForEach-Object { $_.StateKey }) `
        -Label "Cleanup quiesce coverage"

    if (@(
        $inspection.Resources | Where-Object { $_.Protected }
    ).Count -gt 0) {
        throw "Protected resources prevent cleanup execution."
    }

    $liveLambdas = @(
        $inspection.Resources |
            Where-Object { $_.Kind -ceq "Lambda" -and $_.Exists } |
            Sort-Object Name
    )

    $rows = @()
    $maximumTimeout = 0L

    # Read all original settings before the first mutation.
    foreach ($resource in $liveLambdas) {
        Assert-PlatformInteger -Value $resource.TimeoutSeconds `
            -Name "ObservedLambdaTimeout" `
            -Minimum 1 -Maximum ([int]::MaxValue)

        $concurrency = Get-PlatformCleanupLambdaConcurrency `
            -Config $Config -FunctionArn $resource.Candidate.Arn

        $rows += [PSCustomObject]@{
            StateKey = $resource.Candidate.StateKey
            Name = $resource.Name
            Arn = $resource.Candidate.Arn
            TimeoutSeconds = $resource.TimeoutSeconds
            PriorHasReserved = $concurrency.HasReserved
            PriorReserved = $concurrency.Reserved
            Phase = "PENDING"
        }

        $maximumTimeout = [Math]::Max(
            $maximumTimeout,
            [long]$resource.TimeoutSeconds
        )
    }

    $now = [DateTimeOffset]::UtcNow.ToString("o")
    $drainSeconds = 0L

    if ($rows.Count -gt 0) {
        $drainSeconds = $maximumTimeout + 10
    }

    $run = [PSCustomObject]@{
        SchemaVersion = 1
        RunId = [Guid]::NewGuid().ToString("N")
        AccountId = $Config.expectedAccountId
        Region = $Config.region
        Project = $Config.project
        Owner = $Config.owner
        CreatedAt = $now
        UpdatedAt = $now
        InspectionAt = $inspection.CheckedAt
        Scope = $inspection.Scope
        ManifestCount = $manifest.Count
        DeploymentFingerprint = $DeploymentFingerprint
        DynamicScheduleCount = $inspection.DynamicScheduleCount
        Status = "PREPARED"
        QuiescedAt = $null
        DrainSeconds = $drainSeconds
        Lambdas = @($rows)
        LastErrorCode = $null
    }

    $currentRow = $null

    try {
        Write-Host "Cleanup journal RunId: $($run.RunId)"
        # The original concurrency settings must be durable first.
        Save-PlatformCleanupRun -Run $run
        $run.Status = "QUIESCING"

        foreach ($row in $run.Lambdas) {
            $currentRow = $row

            $metadata = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "lambda", "get-function-configuration",
                "--function-name", $row.Name,
                "--query",
                "{Name:FunctionName,Arn:FunctionArn,TimeoutSeconds:Timeout}"
            )

            if (
                $metadata.Name -cne $row.Name -or
                $metadata.Arn -cne $row.Arn -or
                $metadata.TimeoutSeconds -ne $row.TimeoutSeconds
            ) {
                throw "Lambda metadata changed after cleanup preflight."
            }

            $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "lambda", "list-tags", "--resource", $row.Arn
            )

            Assert-PlatformTagMap -Config $Config `
                -TagMap $tags.Tags -Resource $row.Name

            $current = Get-PlatformCleanupLambdaConcurrency `
                -Config $Config -FunctionArn $row.Arn

            if (
                $current.HasReserved -ne $row.PriorHasReserved -or
                $current.Reserved -ne $row.PriorReserved
            ) {
                throw "Lambda concurrency changed after cleanup preflight."
            }

            $needsPause = (
                -not $current.HasReserved -or
                $current.Reserved -ne 0
            )

            $row.Phase = if ($needsPause) {
                "PAUSE_REQUESTED"
            }
            else {
                "VERIFYING_PAUSE"
            }

            Save-PlatformCleanupRun -Run $run

            if ($needsPause) {
                $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                    "lambda", "put-function-concurrency",
                    "--function-name", $row.Arn,
                    "--reserved-concurrent-executions", "0"
                )

                if ($response.ReservedConcurrentExecutions -ne 0) {
                    throw "Lambda pause response could not be confirmed."
                }
            }

            $confirmed = Get-PlatformCleanupLambdaConcurrency `
                -Config $Config -FunctionArn $row.Arn

            if (-not $confirmed.HasReserved -or $confirmed.Reserved -ne 0) {
                throw "Lambda pause readback could not be confirmed."
            }

            $row.Phase = if ($needsPause) {
                "PAUSED"
            }
            else {
                "ALREADY_PAUSED"
            }

            Save-PlatformCleanupRun -Run $run
        }

        # Check every pause again before reporting success.
        foreach ($row in $run.Lambdas) {
            $currentRow = $row
            $confirmed = Get-PlatformCleanupLambdaConcurrency `
                -Config $Config -FunctionArn $row.Arn

            if (-not $confirmed.HasReserved -or $confirmed.Reserved -ne 0) {
                throw "Lambda pause verification changed."
            }
        }

        $run.Status = "QUIESCED"
        $run.QuiescedAt = [DateTimeOffset]::UtcNow.ToString("o")
        Save-PlatformCleanupRun -Run $run

        return $run
    }
    catch {
        $failure = $_
        $run.Status = "QUIESCE_FAILED"

        $code = $failure.Exception.Data["AwsErrorCode"]
        $run.LastErrorCode = if ($code) { [string]$code } else { "UNCLASSIFIED" }

        if ($null -ne $currentRow) {
            $currentRow.Phase = if ($currentRow.Phase -ceq "PENDING") {
                "PREFLIGHT_CHANGED"
            }
            else {
                "PAUSE_UNCONFIRMED"
            }
        }

        try {
            Save-PlatformCleanupRun -Run $run
        }
        catch {
            Write-Warning "Cleanup journal could not be updated. Preserve the terminal output."
        }

        throw $failure
    }
}
function Assert-PlatformCleanupRunContext {
    param(
        [object]$Config,
        [object]$State,
        [object]$Run
    )

    Get-PlatformCleanupManifest -Config $Config -State $State | Out-Null

    if (
        $Run.SchemaVersion -ne 1 -or
        [string]$Run.RunId -cnotmatch '^[0-9a-f]{32}$' -or
        $Run.AccountId -cne $Config.expectedAccountId -or
        $Run.Region -cne $Config.region -or
        $Run.Project -cne $Config.project -or
        $Run.Owner -cne $Config.owner -or
        $Run.Scope -cne "RECORDED_RESOURCES_AND_OWNED_GROUP_SCHEDULES" -or
        [string]::IsNullOrWhiteSpace($Run.QuiescedAt)
    ) {
        throw "Cleanup run does not match this environment."
    }
}

function Assert-PlatformCleanupPausedLambdas {
    param(
        [object]$Config,
        [object]$State,
        [object]$Run,
        [object]$Inspection
    )

    Assert-PlatformCleanupRunContext -Config $Config -State $State -Run $Run

    if (@(
        $Inspection.Resources | Where-Object { $_.Protected }
    ).Count -gt 0) {
        throw "Protected resources prevent cleanup execution."
    }

    $manifest = @(Get-PlatformCleanupManifest -Config $Config -State $State)
    $seen = @{}

    foreach ($row in $Run.Lambdas) {
        $expected = @(
            $manifest | Where-Object {
                $_.Kind -ceq "Lambda" -and
                $_.StateKey -ceq $row.StateKey
            }
        )

        if (
            $expected.Count -ne 1 -or
            $expected[0].Name -cne $row.Name -or
            $expected[0].Arn -cne $row.Arn -or
            $seen.ContainsKey($row.StateKey) -or
            @("PAUSED", "ALREADY_PAUSED") -cnotcontains $row.Phase
        ) {
            throw "Invalid paused Lambda journal entry."
        }

        $seen[$row.StateKey] = $true
    }

    foreach ($resource in @(
        $Inspection.Resources |
            Where-Object { $_.Kind -ceq "Lambda" -and $_.Exists }
    )) {
        $rows = @(
            $Run.Lambdas |
                Where-Object { $_.StateKey -ceq $resource.Candidate.StateKey }
        )

        if (
            $rows.Count -ne 1 -or
            $rows[0].Arn -cne $resource.Candidate.Arn -or
            $rows[0].TimeoutSeconds -ne $resource.TimeoutSeconds
        ) {
            throw "Lambda scope or timeout changed after quiesce."
        }

        $concurrency = Get-PlatformCleanupLambdaConcurrency `
            -Config $Config -FunctionArn $resource.Candidate.Arn

        if (-not $concurrency.HasReserved -or $concurrency.Reserved -ne 0) {
            throw "Lambda is no longer paused."
        }
    }
}

function Get-PlatformCleanupProducerPresence {
    param(
        [object]$Config,
        [object]$State,
        [object]$Action
    )

    if ($Action.Kind -ceq "HttpApi") {
        $apiMatches = @(
            Get-PlatformCleanupManifest -Config $Config -State $State |
                Where-Object {
                    $_.Kind -ceq "HttpApi" -and
                    $_.Identifier -ceq $Action.Identifier -and
                    $_.Name -ceq $Action.Name -and
                    $_.Arn -ceq $Action.Arn
                }
        )

        if (
            $apiMatches.Count -ne 1 -or
            $Action.Key -cne "HttpApi:$($Action.Identifier)"
        ) {
            throw "Invalid cleanup API action."
        }

        $api = Invoke-PlatformCleanupOptionalRead -Config $Config `
            -MissingCodes @("NotFoundException") `
            -CommandArgs @(
                "apigatewayv2", "get-api",
                "--api-id", $Action.Identifier,
                "--query",
                "{Name:Name,Id:ApiId,Protocol:ProtocolType,Tags:Tags}"
            )

        if ($null -eq $api) {
            return $false
        }

        if (
            $api.Id -cne $Action.Identifier -or
            $api.Name -cne $Action.Name -or
            $api.Protocol -cne "HTTP"
        ) {
            throw "Cleanup API identity changed."
        }

        Assert-PlatformTagMap -Config $Config `
            -TagMap $api.Tags -Resource $api.Name

        return $true
    }

    if ($Action.Kind -cne "Schedule") {
        throw "Unsupported cleanup producer kind."
    }

    $groupName = [string]$Config.resources.scheduleGroup
    $expectedArn = "arn:aws:scheduler:{0}:{1}:schedule/{2}/{3}" -f (
        $Config.region,
        $Config.expectedAccountId,
        $groupName,
        $Action.Name
    )

    $isJobName = [regex]::IsMatch(
        [string]$Action.Name,
        '^job-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    )

    if (
        $Action.GroupName -cne $groupName -or
        $Action.Identifier -cne $Action.Name -or
        $Action.Arn -cne $expectedArn -or
        $Action.Key -cne "Schedule:$groupName/$($Action.Name)" -or
        (
            -not $isJobName -and
            $Action.Name -cne $Config.resources.recoverySchedule
        )
    ) {
        throw "Invalid cleanup schedule action."
    }

    $scope = Get-PlatformCleanupScheduleInspection -Config $Config -State $State

    if ($scope.GroupRecorded -ne $true) {
        throw "Missing recorded group for cleanup schedule action."
    }

    $scheduleMatches = @(
        $scope.Schedules | Where-Object { $_.Name -ceq $Action.Name }
    )

    if ($scheduleMatches.Count -gt 1) {
        throw "Ambiguous cleanup schedule presence."
    }

    if ($scheduleMatches.Count -eq 0) {
        return $false
    }

    if ($scheduleMatches[0].Arn -cne $Action.Arn) {
        throw "Cleanup schedule identity changed."
    }

    return $true
}

function Invoke-PlatformCleanupRemoveProducers {
    param(
        [object]$Config,
        [object]$State,
        [object]$Run,

        [scriptblock]$WaitStep = {
            param($Seconds)
            Start-Sleep -Seconds $Seconds
        }
    )

    Assert-PlatformCleanupRunContext -Config $Config -State $State -Run $Run

    if (@(
        "QUIESCED", "PRODUCERS_STOPPING", "PRODUCERS_FAILED",
        "PRODUCERS_STOPPED", "DRAINING", "DRAIN_FAILED"
    ) -cnotcontains $Run.Status) {
        throw "Cleanup run has not completed quiesce."
    }

    $currentAction = $null

    try {
        $inspection = Get-PlatformCleanupInspection -Config $Config -State $State

        Assert-PlatformCleanupPausedLambdas -Config $Config `
            -State $State -Run $Run -Inspection $inspection

        $planned = @()

        foreach ($resource in @(
            $inspection.Resources |
                Where-Object { $_.Kind -ceq "HttpApi" -and $_.Exists } |
                Sort-Object Name
        )) {
            $planned += [PSCustomObject]@{
                Key = "HttpApi:$($resource.Candidate.Identifier)"
                Kind = "HttpApi"
                Name = $resource.Name
                Identifier = $resource.Candidate.Identifier
                Arn = $resource.Candidate.Arn
                GroupName = $null
                Phase = "PENDING"
            }
        }

        foreach ($schedule in @(
            $inspection.Schedules | Sort-Object Kind, Name
        )) {
            $planned += [PSCustomObject]@{
                Key = "Schedule:$($schedule.GroupName)/$($schedule.Name)"
                Kind = "Schedule"
                Name = $schedule.Name
                Identifier = $schedule.Name
                Arn = $schedule.Arn
                GroupName = $schedule.GroupName
                Phase = "PENDING"
            }
        }

        if ($null -eq $Run.PSObject.Properties["ProducerActions"]) {
            $Run | Add-Member -NotePropertyName ProducerActions `
                -NotePropertyValue @()
        }

        foreach ($action in $planned) {
            $existing = @(
                $Run.ProducerActions | Where-Object { $_.Key -ceq $action.Key }
            )

            if ($existing.Count -gt 1) {
                throw "Duplicate cleanup producer journal entry."
            }

            if ($existing.Count -eq 0) {
                $Run.ProducerActions = @($Run.ProducerActions) + @($action)
            }
            else {
                foreach ($field in @(
                    "Kind", "Name", "Identifier", "Arn", "GroupName"
                )) {
                    if ($existing[0].$field -cne $action.$field) {
                        throw "Cleanup producer journal identity differs."
                    }
                }
            }
        }

        $Run.Status = "PRODUCERS_STOPPING"
        $Run.LastErrorCode = $null
        Save-PlatformCleanupRun -Run $Run

        foreach ($action in $Run.ProducerActions) {
            $currentAction = $action

            # Refresh ownership, protection and pause checks before each action.
            $currentInspection = Get-PlatformCleanupInspection `
                -Config $Config -State $State

            Assert-PlatformCleanupPausedLambdas -Config $Config `
                -State $State -Run $Run -Inspection $currentInspection

            $present = Get-PlatformCleanupProducerPresence `
                -Config $Config -State $State -Action $action

            if ($present) {
                $action.Phase = "DELETE_REQUESTED"
                Save-PlatformCleanupRun -Run $Run

                if ($action.Kind -ceq "HttpApi") {
                    Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                        "apigatewayv2", "delete-api",
                        "--api-id", $action.Identifier
                    ) | Out-Null
                }
                else {
                    Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                        "scheduler", "delete-schedule",
                        "--group-name", $action.GroupName,
                        "--name", $action.Identifier
                    ) | Out-Null
                }

                $confirmedMissing = $false

                for ($attempt = 1; $attempt -le 12; $attempt++) {
                    if (-not (Get-PlatformCleanupProducerPresence `
                        -Config $Config -State $State -Action $action)) {
                        $confirmedMissing = $true
                        break
                    }

                    if ($attempt -lt 12) {
                        Write-Host "Waiting for producer removal: $($action.Name)"
                        & $WaitStep 5 | Out-Null
                    }
                }

                if (-not $confirmedMissing) {
                    throw "Producer removal could not be confirmed."
                }
            }

            $action.Phase = "REMOVED"
            Save-PlatformCleanupRun -Run $Run
        }

        $Run.Status = "PRODUCERS_STOPPED"
        $Run | Add-Member -NotePropertyName ProducersStoppedAt `
            -NotePropertyValue ([DateTimeOffset]::UtcNow.ToString("o")) -Force

        Save-PlatformCleanupRun -Run $Run
        return $Run
    }
    catch {
        $failure = $_
        $Run.Status = "PRODUCERS_FAILED"

        $code = $failure.Exception.Data["AwsErrorCode"]
        $Run.LastErrorCode = if ($code) { [string]$code } else { "UNCLASSIFIED" }

        if ($null -ne $currentAction) {
            $currentAction.Phase = if ($currentAction.Phase -ceq "PENDING") {
                "PREFLIGHT_CHANGED"
            }
            else {
                "DELETE_UNCONFIRMED"
            }
        }

        try {
            Save-PlatformCleanupRun -Run $Run
        }
        catch {
            Write-Warning "Cleanup journal could not be updated. Preserve the terminal output."
        }

        throw $failure
    }
}
function Get-PlatformCleanupDrainSeconds {
    param([object]$Run)

    $maximumTimeout = 0L
    $rows = @($Run.Lambdas)

    foreach ($row in $rows) {
        Assert-PlatformInteger -Value $row.TimeoutSeconds `
            -Name "JournalLambdaTimeout" `
            -Minimum 1 -Maximum ([int]::MaxValue)

        $maximumTimeout = [Math]::Max(
            $maximumTimeout,
            [long]$row.TimeoutSeconds
        )
    }

    $expected = 0L

    if ($rows.Count -gt 0) {
        $expected = $maximumTimeout + 10
    }

    Assert-PlatformInteger -Value $Run.DrainSeconds `
        -Name "DrainSeconds" `
        -Minimum 0 -Maximum ([long]::MaxValue)

    if ($Run.DrainSeconds -ne $expected) {
        throw "Cleanup drain budget differs from recorded Lambda timeouts."
    }

    return $expected
}

function Invoke-PlatformCleanupDrain {
    param(
        [object]$Config,
        [object]$State,
        [object]$Run,

        [ValidateRange(1, 5)]
        [int]$MaximumRescanPasses = 2,

        [scriptblock]$ElapsedSeconds,

        [scriptblock]$WaitStep = {
            param($Seconds)
            Start-Sleep -Seconds $Seconds
        }
    )

    Assert-PlatformCleanupRunContext -Config $Config -State $State -Run $Run

    if (@(
        "PRODUCERS_STOPPED", "DRAINING", "DRAIN_FAILED", "DRAINED"
    ) -cnotcontains $Run.Status) {
        throw "Producer removal must finish before drain."
    }

    $drainSeconds = Get-PlatformCleanupDrainSeconds -Run $Run
    $drainStopwatch = $null

    try {
        $inspection = Get-PlatformCleanupInspection -Config $Config -State $State

        Assert-PlatformCleanupPausedLambdas -Config $Config `
            -State $State -Run $Run -Inspection $inspection

        $Run.Status = "DRAINING"
        $Run.LastErrorCode = $null

        $Run | Add-Member -NotePropertyName DrainStartedAt `
            -NotePropertyValue ([DateTimeOffset]::UtcNow.ToString("o")) -Force

        Save-PlatformCleanupRun -Run $Run

        if ($null -eq $ElapsedSeconds) {
            $drainStopwatch = [System.Diagnostics.Stopwatch]::StartNew()
            $ElapsedSeconds = { $drainStopwatch.Elapsed.TotalSeconds }
        }

        $sample = & $ElapsedSeconds

        if ($null -eq $sample) {
            throw "Invalid drain timer."
        }

        $started = [double]$sample

        if (
            [double]::IsNaN($started) -or
            [double]::IsInfinity($started) -or
            $started -lt 0
        ) {
            throw "Invalid drain timer."
        }

        $current = $started
        $requestedWait = 0L

        while (($current - $started) -lt $drainSeconds) {
            $remaining = $drainSeconds - ($current - $started)
            $seconds = [int][Math]::Min(5, [Math]::Ceiling($remaining))

            if (($requestedWait + $seconds) -gt ($drainSeconds + 5)) {
                throw "Drain timer failed to advance within the wait budget."
            }

            Write-Host "Drain wait: $([int][Math]::Ceiling($remaining)) seconds remaining."

            & $WaitStep $seconds | Out-Null
            $requestedWait += $seconds

            $sample = & $ElapsedSeconds

            if ($null -eq $sample) {
                throw "Invalid drain timer."
            }

            $next = [double]$sample

            if (
                [double]::IsNaN($next) -or
                [double]::IsInfinity($next) -or
                $next -le $current
            ) {
                throw "Drain timer did not advance monotonically."
            }

            $current = $next
        }

        # Reinspect after the full drain window.
        # Permit a bounded number of removal batches for late producers.
        for ($pass = 0; $pass -le $MaximumRescanPasses; $pass++) {
            $inspection = Get-PlatformCleanupInspection `
                -Config $Config -State $State

            Assert-PlatformCleanupPausedLambdas -Config $Config `
                -State $State -Run $Run -Inspection $inspection

            $remainingApis = @(
                $inspection.Resources |
                    Where-Object { $_.Kind -ceq "HttpApi" -and $_.Exists }
            )

            if (
                $remainingApis.Count -eq 0 -and
                $inspection.Schedules.Count -eq 0
            ) {
                $Run.Status = "DRAINED"

                $Run | Add-Member -NotePropertyName DrainedAt `
                    -NotePropertyValue ([DateTimeOffset]::UtcNow.ToString("o")) -Force

                Save-PlatformCleanupRun -Run $Run
                return $Run
            }

            if ($pass -ge $MaximumRescanPasses) {
                throw "Producers remain after bounded drain rescans."
            }

            $Run = Invoke-PlatformCleanupRemoveProducers `
                -Config $Config -State $State -Run $Run `
                -WaitStep $WaitStep

            $Run.Status = "DRAINING"
            Save-PlatformCleanupRun -Run $Run
        }
    }
    catch {
        $failure = $_
        $Run.Status = "DRAIN_FAILED"

        $code = $failure.Exception.Data["AwsErrorCode"]
        $Run.LastErrorCode = if ($code) { [string]$code } else { "UNCLASSIFIED" }

        try {
            Save-PlatformCleanupRun -Run $Run
        }
        catch {
            Write-Warning "Cleanup journal could not be updated. Preserve the terminal output."
        }

        throw $failure
    }
    finally {
        if ($null -ne $drainStopwatch) {
            $drainStopwatch.Stop()
        }
    }
}
