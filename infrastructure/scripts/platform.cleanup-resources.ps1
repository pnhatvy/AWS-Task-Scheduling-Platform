function Assert-PlatformCleanupDrainedScope {
    param(
        [object]$Config,
        [object]$State,
        [object]$Run,
        [object]$Inspection
    )

    Assert-PlatformCleanupRunContext -Config $Config -State $State -Run $Run
    Get-PlatformCleanupDrainSeconds -Run $Run | Out-Null

    if ([string]::IsNullOrWhiteSpace($Run.DrainedAt)) {
        throw "Cleanup drain has not completed."
    }

    if (
        $Inspection.SchemaVersion -ne 1 -or
        $Inspection.AccountId -cne $Config.expectedAccountId -or
        $Inspection.Region -cne $Config.region -or
        $Inspection.Scope -cne "RECORDED_RESOURCES_AND_OWNED_GROUP_SCHEDULES"
    ) {
        throw "Invalid post-drain inspection."
    }

    Assert-PlatformCleanupPausedLambdas -Config $Config `
        -State $State -Run $Run -Inspection $Inspection

    if (
        @(
            $Inspection.Resources |
                Where-Object { $_.Kind -ceq "HttpApi" -and $_.Exists }
        ).Count -gt 0 -or
        $Inspection.Schedules.Count -gt 0
    ) {
        throw "Producers reappeared after drain."
    }
}

function Get-PlatformCleanupComputePresence {
    param(
        [object]$Config,
        [object]$State,
        [object]$Action
    )

    if (@("Lambda", "Alarm") -cnotcontains $Action.Kind) {
        throw "Unsupported compute cleanup kind."
    }

    $expected = @(
        Get-PlatformCleanupManifest -Config $Config -State $State |
            Where-Object {
                $_.StateKey -ceq $Action.StateKey -and
                $_.Kind -ceq $Action.Kind -and
                $_.Name -ceq $Action.Name -and
                $_.Identifier -ceq $Action.Identifier -and
                $_.Arn -ceq $Action.Arn
            }
    )

    if (
        $expected.Count -ne 1 -or
        $Action.Key -cne "Compute:$($Action.StateKey)"
    ) {
        throw "Invalid compute cleanup action."
    }

    if ($Action.Kind -ceq "Lambda") {
        try {
            $metadata = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "lambda", "get-function-configuration",
                "--function-name", $Action.Identifier,
                "--query", "{Name:FunctionName,Arn:FunctionArn}"
            )
        }
        catch {
            if (
                $_.Exception.Data["AwsErrorCode"] -ceq
                "ResourceNotFoundException"
            ) {
                return $false
            }

            throw
        }

        if ($null -eq $metadata) {
            throw "Missing Lambda cleanup readback response."
        }

        if (
            $metadata.Name -cne $Action.Name -or
            $metadata.Arn -cne $Action.Arn
        ) {
            throw "Lambda cleanup readback identity differs."
        }

        return $true
    }

    $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "cloudwatch", "describe-alarms",
        "--alarm-names", $Action.Identifier,
        "--alarm-types", "MetricAlarm", "CompositeAlarm"
    )

    if (
        $null -eq $response -or
        $null -eq $response.PSObject.Properties["MetricAlarms"]
    ) {
        throw "Missing alarm cleanup readback response."
    }

    if (@(
        $response.CompositeAlarms |
            Where-Object { $null -ne $_ }
    ).Count -gt 0) {
        throw "Unexpected composite alarm during cleanup readback."
    }

    $matches = @(
        $response.MetricAlarms |
            Where-Object { $_.AlarmName -ceq $Action.Name }
    )

    if ($matches.Count -gt 1) {
        throw "Ambiguous alarm cleanup readback."
    }

    if ($matches.Count -eq 0) {
        return $false
    }

    if ($matches[0].AlarmArn -cne $Action.Arn) {
        throw "Alarm cleanup readback identity differs."
    }

    return $true
}

function Invoke-PlatformCleanupRemoveCompute {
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
        "DRAINED", "COMPUTE_REMOVING", "COMPUTE_FAILED", "COMPUTE_REMOVED"
    ) -cnotcontains $Run.Status) {
        throw "Compute removal requires a completed drain."
    }

    $currentAction = $null

    try {
        $inspection = Get-PlatformCleanupInspection -Config $Config -State $State

        Assert-PlatformCleanupDrainedScope -Config $Config `
            -State $State -Run $Run -Inspection $inspection

        $planned = @()

        # Keep Lambda actions before alarm actions.
        foreach ($kind in @("Lambda", "Alarm")) {
            foreach ($resource in @(
                $inspection.Resources |
                    Where-Object { $_.Kind -ceq $kind -and $_.Exists } |
                    Sort-Object Name
            )) {
                $planned += [PSCustomObject]@{
                    Key = "Compute:$($resource.Candidate.StateKey)"
                    StateKey = $resource.Candidate.StateKey
                    Kind = $resource.Kind
                    Name = $resource.Name
                    Identifier = $resource.Candidate.Identifier
                    Arn = $resource.Candidate.Arn
                    Phase = "PENDING"
                }
            }
        }

        if ($null -eq $Run.PSObject.Properties["ComputeActions"]) {
            $Run | Add-Member -NotePropertyName ComputeActions `
                -NotePropertyValue @()
        }

        foreach ($action in $planned) {
            $existing = @(
                $Run.ComputeActions |
                    Where-Object { $_.Key -ceq $action.Key }
            )

            if ($existing.Count -gt 1) {
                throw "Duplicate compute cleanup journal entry."
            }

            if ($existing.Count -eq 0) {
                $Run.ComputeActions = @($Run.ComputeActions) + @($action)
            }
            else {
                foreach ($field in @(
                    "StateKey", "Kind", "Name", "Identifier", "Arn"
                )) {
                    if ($existing[0].$field -cne $action.$field) {
                        throw "Compute cleanup journal identity differs."
                    }
                }
            }
        }

        $Run.Status = "COMPUTE_REMOVING"
        $Run.LastErrorCode = $null
        Save-PlatformCleanupRun -Run $Run

        foreach ($action in $Run.ComputeActions) {
            $currentAction = $action

            $currentInspection = Get-PlatformCleanupInspection `
                -Config $Config -State $State

            Assert-PlatformCleanupDrainedScope -Config $Config `
                -State $State -Run $Run -Inspection $currentInspection

            $present = Get-PlatformCleanupComputePresence `
                -Config $Config -State $State -Action $action

            if ($present) {
                $action.Phase = "DELETE_REQUESTED"
                Save-PlatformCleanupRun -Run $Run

                if ($action.Kind -ceq "Lambda") {
                    Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                        "lambda", "delete-function",
                        "--function-name", $action.Arn
                    ) | Out-Null
                }
                else {
                    Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                        "cloudwatch", "delete-alarms",
                        "--alarm-names", $action.Identifier
                    ) | Out-Null
                }

                $confirmedMissing = $false

                for ($attempt = 1; $attempt -le 12; $attempt++) {
                    if (-not (Get-PlatformCleanupComputePresence `
                        -Config $Config -State $State -Action $action)) {
                        $confirmedMissing = $true
                        break
                    }

                    if ($attempt -lt 12) {
                        Write-Host "Waiting for compute removal: $($action.Name)"
                        & $WaitStep 5 | Out-Null
                    }
                }

                if (-not $confirmedMissing) {
                    throw "Compute removal could not be confirmed."
                }
            }

            $action.Phase = "REMOVED"
            Save-PlatformCleanupRun -Run $Run
        }

        $finalInspection = Get-PlatformCleanupInspection `
            -Config $Config -State $State

        Assert-PlatformCleanupDrainedScope -Config $Config `
            -State $State -Run $Run -Inspection $finalInspection

        if (@(
            $finalInspection.Resources |
                Where-Object {
                    $_.Kind -cin @("Lambda", "Alarm") -and $_.Exists
                }
        ).Count -gt 0) {
            throw "Compute resources remain after cleanup batch."
        }

        $Run.Status = "COMPUTE_REMOVED"
        $Run | Add-Member -NotePropertyName ComputeRemovedAt `
            -NotePropertyValue ([DateTimeOffset]::UtcNow.ToString("o")) -Force

        Save-PlatformCleanupRun -Run $Run
        return $Run
    }
    catch {
        $failure = $_
        $Run.Status = "COMPUTE_FAILED"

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
function Assert-PlatformCleanupComputeRemovedScope {
    param(
        [object]$Config,
        [object]$State,
        [object]$Run,
        [object]$Inspection
    )

    Assert-PlatformCleanupDrainedScope -Config $Config `
        -State $State -Run $Run -Inspection $Inspection

    if ([string]::IsNullOrWhiteSpace($Run.ComputeRemovedAt)) {
        throw "Compute cleanup has not completed."
    }

    if (@(
        $Inspection.Resources |
            Where-Object {
                $_.Kind -cin @("Lambda", "Alarm") -and $_.Exists
            }
    ).Count -gt 0) {
        throw "Compute resources remain or reappeared before Auth cleanup."
    }
}

function Get-PlatformCleanupAuthPresence {
    param(
        [object]$Config,
        [object]$State,
        [object]$Action
    )

    if (@("CognitoDomain", "UserPool") -cnotcontains $Action.Kind) {
        throw "Unsupported Auth cleanup kind."
    }

    $expected = @(
        Get-PlatformCleanupManifest -Config $Config -State $State |
            Where-Object {
                $_.StateKey -ceq $Action.StateKey -and
                $_.Kind -ceq $Action.Kind -and
                $_.Name -ceq $Action.Name -and
                $_.Identifier -ceq $Action.Identifier -and
                $_.Arn -ceq $Action.Arn -and
                $_.ParentArn -ceq $Action.ParentArn
            }
    )

    if (
        $expected.Count -ne 1 -or
        $Action.Key -cne "Auth:$($Action.StateKey)"
    ) {
        throw "Invalid Auth cleanup action."
    }

    if ($Action.Kind -ceq "UserPool") {
        try {
            $pool = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "cognito-idp", "describe-user-pool",
                "--user-pool-id", $Action.Identifier,
                "--query", "UserPool.{Name:Name,Id:Id,Arn:Arn}"
            )
        }
        catch {
            if (
                $_.Exception.Data["AwsErrorCode"] -ceq
                "ResourceNotFoundException"
            ) {
                return $false
            }

            throw
        }

        if ($null -eq $pool) {
            throw "Missing pool cleanup readback response."
        }

        if (
            $pool.Name -cne $Action.Name -or
            $pool.Id -cne $Action.Identifier -or
            $pool.Arn -cne $Action.Arn
        ) {
            throw "Pool cleanup readback identity differs."
        }

        return $true
    }

    try {
        $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "cognito-idp", "describe-user-pool-domain",
            "--domain", $Action.Identifier
        )
    }
    catch {
        if (
            $_.Exception.Data["AwsErrorCode"] -ceq
            "ResourceNotFoundException"
        ) {
            return $false
        }

        throw
    }

    if (
        $null -eq $response -or
        $null -eq $response.PSObject.Properties["DomainDescription"] -or
        $null -eq $response.DomainDescription
    ) {
        throw "Missing domain cleanup readback response."
    }

    $domain = $response.DomainDescription

    if (@($domain.PSObject.Properties).Count -eq 0) {
        return $false
    }

    if (
        $domain.Domain -cne $Action.Identifier -or
        $domain.UserPoolId -cne $State.resources.UserPool.Id -or
        $domain.AWSAccountId -cne $Config.expectedAccountId
    ) {
        throw "Domain cleanup readback identity differs."
    }

    return $true
}

function Invoke-PlatformCleanupRemoveAuth {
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
        "COMPUTE_REMOVED", "AUTH_REMOVING", "AUTH_FAILED", "AUTH_REMOVED"
    ) -cnotcontains $Run.Status) {
        throw "Auth removal requires completed compute cleanup."
    }

    $currentAction = $null

    try {
        $inspection = Get-PlatformCleanupInspection -Config $Config -State $State

        Assert-PlatformCleanupComputeRemovedScope -Config $Config `
            -State $State -Run $Run -Inspection $inspection

        $planned = @()

        foreach ($kind in @("CognitoDomain", "UserPool")) {
            foreach ($resource in @(
                $inspection.Resources |
                    Where-Object { $_.Kind -ceq $kind -and $_.Exists }
            )) {
                $planned += [PSCustomObject]@{
                    Key = "Auth:$($resource.Candidate.StateKey)"
                    StateKey = $resource.Candidate.StateKey
                    Kind = $resource.Kind
                    Name = $resource.Name
                    Identifier = $resource.Candidate.Identifier
                    Arn = $resource.Candidate.Arn
                    ParentArn = $resource.Candidate.ParentArn
                    Phase = "PENDING"
                }
            }
        }

        if ($null -eq $Run.PSObject.Properties["AuthActions"]) {
            $Run | Add-Member -NotePropertyName AuthActions `
                -NotePropertyValue @()
        }

        foreach ($action in $planned) {
            $existing = @(
                $Run.AuthActions | Where-Object { $_.Key -ceq $action.Key }
            )

            if ($existing.Count -gt 1) {
                throw "Duplicate Auth cleanup journal entry."
            }

            if ($existing.Count -eq 0) {
                $Run.AuthActions = @($Run.AuthActions) + @($action)
            }
            else {
                foreach ($field in @(
                    "StateKey", "Kind", "Name",
                    "Identifier", "Arn", "ParentArn"
                )) {
                    if ($existing[0].$field -cne $action.$field) {
                        throw "Auth cleanup journal identity differs."
                    }
                }
            }
        }

        # Preserve domain-before-pool order on retries too.
        $Run.AuthActions = @($Run.AuthActions | Sort-Object Kind, Name)
        $Run.Status = "AUTH_REMOVING"
        $Run.LastErrorCode = $null
        Save-PlatformCleanupRun -Run $Run

        foreach ($action in $Run.AuthActions) {
            $currentAction = $action

            $currentInspection = Get-PlatformCleanupInspection `
                -Config $Config -State $State

            Assert-PlatformCleanupComputeRemovedScope -Config $Config `
                -State $State -Run $Run -Inspection $currentInspection

            $present = Get-PlatformCleanupAuthPresence `
                -Config $Config -State $State -Action $action

            if ($present) {
                $observed = @(
                    $currentInspection.Resources |
                        Where-Object {
                            $_.Candidate.StateKey -ceq $action.StateKey
                        }
                )

                if ($observed.Count -ne 1) {
                    throw "Missing Auth inspection result."
                }

                $alreadyDeleting = $observed[0].Status -ceq "DELETING"

                if ($alreadyDeleting) {
                    $action.Phase = "DELETE_OBSERVED"
                    Save-PlatformCleanupRun -Run $Run
                }
                else {
                    # Refresh parent ownership and protection immediately
                    # before sending a Cognito delete request.
                    $pool = Get-PlatformCleanupPoolMetadata `
                        -Config $Config -State $State

                    $expectedPoolArn = if ($action.Kind -ceq "CognitoDomain") {
                        $action.ParentArn
                    }
                    else {
                        $action.Arn
                    }

                    if (
                        $null -eq $pool -or
                        $pool.Arn -cne $expectedPoolArn -or
                        $pool.Protection -cne "INACTIVE"
                    ) {
                        throw "Cognito parent ownership or protection changed."
                    }

                    if ($action.Kind -ceq "UserPool" -and $pool.Domain) {
                        throw "Pool still has an associated domain; retry after domain removal propagates."
                    }

                    $action.Phase = "DELETE_REQUESTED"
                    Save-PlatformCleanupRun -Run $Run

                    if ($action.Kind -ceq "CognitoDomain") {
                        Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                            "cognito-idp", "delete-user-pool-domain",
                            "--user-pool-id", $State.resources.UserPool.Id,
                            "--domain", $action.Identifier
                        ) | Out-Null
                    }
                    else {
                        Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                            "cognito-idp", "delete-user-pool",
                            "--user-pool-id", $action.Identifier
                        ) | Out-Null
                    }
                }

                $confirmedMissing = $false

                for ($attempt = 1; $attempt -le 12; $attempt++) {
                    if (-not (Get-PlatformCleanupAuthPresence `
                        -Config $Config -State $State -Action $action)) {
                        $confirmedMissing = $true
                        break
                    }

                    if ($attempt -lt 12) {
                        Write-Host "Waiting for Auth removal: $($action.Name)"
                        & $WaitStep 5 | Out-Null
                    }
                }

                if (-not $confirmedMissing) {
                    throw "Auth removal could not be confirmed."
                }
            }

            $action.Phase = "REMOVED"
            Save-PlatformCleanupRun -Run $Run
        }

        $finalInspection = Get-PlatformCleanupInspection `
            -Config $Config -State $State

        Assert-PlatformCleanupComputeRemovedScope -Config $Config `
            -State $State -Run $Run -Inspection $finalInspection

        if (@(
            $finalInspection.Resources |
                Where-Object {
                    $_.Kind -cin @("CognitoDomain", "UserPool") -and $_.Exists
                }
        ).Count -gt 0) {
            throw "Auth resources remain after cleanup batch."
        }

        $Run.Status = "AUTH_REMOVED"
        $Run | Add-Member -NotePropertyName AuthRemovedAt `
            -NotePropertyValue ([DateTimeOffset]::UtcNow.ToString("o")) -Force

        Save-PlatformCleanupRun -Run $Run
        return $Run
    }
    catch {
        $failure = $_
        $Run.Status = "AUTH_FAILED"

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
