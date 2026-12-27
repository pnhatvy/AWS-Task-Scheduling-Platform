function Get-PlatformMonitoringLogGroup {
    param(
        [object]$Config,
        [string]$Name
    )

    $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "logs", "describe-log-groups",
        "--log-group-name-prefix", $Name
    )

    $matches = @(
        $response.logGroups |
            Where-Object { $_.logGroupName -ceq $Name }
    )

    if ($matches.Count -gt 1) {
        throw "Multiple matching log groups: $Name"
    }

    if ($matches.Count -eq 0) {
        return $null
    }

    return $matches[0]
}

function Get-PlatformMonitoringAlarm {
    param(
        [object]$Config,
        [string]$Name
    )

    $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "cloudwatch", "describe-alarms",
        "--alarm-names", $Name,
        "--alarm-types", "MetricAlarm", "CompositeAlarm"
    )

    if (@(
        $response.CompositeAlarms |
            Where-Object { $null -ne $_ }
    ).Count -gt 0) {
        throw "A composite alarm already uses the configured name: $Name"
    }

    $matches = @(
        $response.MetricAlarms |
            Where-Object { $_.AlarmName -ceq $Name }
    )

    if ($matches.Count -gt 1) {
        throw "Multiple matching alarms: $Name"
    }

    if ($matches.Count -eq 0) {
        return $null
    }

    return $matches[0]
}

function Get-PlatformRecoveryScheduleOrNull {
    param([object]$Config)

    try {
        return Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "scheduler", "get-schedule",
            "--group-name", $Config.resources.scheduleGroup,
            "--name", $Config.resources.recoverySchedule
        )
    }
    catch {
        if (
            $_.Exception.Data["AwsErrorCode"] -ceq
            "ResourceNotFoundException"
        ) {
            return $null
        }

        throw
    }
}

function Assert-PlatformMonitoringRecord {
    param(
        [object]$State,
        [string]$Key,
        [string]$Name,
        [string]$Arn,
        [switch]$Required
    )

    $record = $State.resources.PSObject.Properties[$Key]

    if ($null -eq $record) {
        if ($Required) {
            throw "Resource exists without deployment state: $Name"
        }

        return
    }

    if (
        $record.Value.Name -cne $Name -or
        $record.Value.Arn -cne $Arn
    ) {
        throw "Monitoring deployment state differs: $Name"
    }
}

function Assert-PlatformMonitoringLogGroup {
    param(
        [object]$Config,
        [object]$Definition,
        [object]$Actual,
        [switch]$AllowUnsetRetention
    )

    $expectedArn = "arn:aws:logs:{0}:{1}:log-group:{2}" -f (
        $Config.region,
        $Config.expectedAccountId,
        $Definition.Name
    )

    if (
        $Actual.logGroupName -cne $Definition.Name -or
        @($expectedArn, "${expectedArn}:*") -cnotcontains $Actual.arn -or
        $Actual.kmsKeyId -or
        $Actual.deletionProtectionEnabled -eq $true -or
        (
            $Actual.logGroupClass -and
            $Actual.logGroupClass -cne "STANDARD"
        )
    ) {
        throw "Log group identity or configuration differs: $($Definition.Name)"
    }

    if (
        -not (
            $AllowUnsetRetention -and
            $null -eq $Actual.retentionInDays
        ) -and
        $Actual.retentionInDays -ne $Definition.RetentionDays
    ) {
        throw "Log retention differs: $($Definition.Name)"
    }

    $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "logs", "list-tags-for-resource",
        "--resource-arn", $expectedArn
    )

    Assert-PlatformTagMap -Config $Config `
        -TagMap $tags.tags -Resource $Definition.Name
}

function Assert-PlatformMonitoringAlarmTags {
    param(
        [object]$Config,
        [string]$Arn
    )

    $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "cloudwatch", "list-tags-for-resource",
        "--resource-arn", $Arn
    )

    $tagMap = @{}
    foreach ($tag in $response.Tags) {
        $tagMap[$tag.Key] = $tag.Value
    }

    Assert-PlatformTagMap -Config $Config `
        -TagMap $tagMap -Resource $Arn
}

function Invoke-PlatformMonitoringDeployment {
    param([object]$Config)

    Assert-PlatformConfig -Config $Config
    $state = Get-PlatformDeploymentState -Config $Config

    foreach ($phase in @("Data", "ComputeBootstrap", "Auth", "Api")) {
        if (@($state.completedPhases) -cnotcontains $phase) {
            throw "Required deployment phase is incomplete: $phase"
        }
    }

    Assert-PlatformAccount -Config $Config | Out-Null

    $region = [string]$Config.region
    $accountId = [string]$Config.expectedAccountId
    $roleArn = "arn:aws:iam::${accountId}:role/$($Config.labRoleName)"
    $groupName = [string]$Config.resources.scheduleGroup
    $groupArn = "arn:aws:scheduler:${region}:${accountId}:schedule-group/$groupName"
    $queueName = [string]$Config.resources.queueName
    $queueArn = "arn:aws:sqs:${region}:${accountId}:$queueName"
    $queueUrl = "https://sqs.${region}.amazonaws.com/$accountId/$queueName"

    if (
        $state.resources.ScheduleGroup.Name -cne $groupName -or
        $state.resources.ScheduleGroup.Arn -cne $groupArn -or
        $state.resources.Queue.Name -cne $queueName -or
        $state.resources.Queue.Arn -cne $queueArn -or
        $state.resources.Queue.Url -cne $queueUrl
    ) {
        throw "Data deployment state differs from monitoring prerequisites."
    }

    $group = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "scheduler", "get-schedule-group", "--name", $groupName
    )

    if (
        $group.Name -cne $groupName -or
        $group.Arn -cne $groupArn -or
        $group.State -cne "ACTIVE"
    ) {
        throw "Scheduler group identity or state differs."
    }

    $groupTags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "scheduler", "list-tags-for-resource",
        "--resource-arn", $groupArn
    )

    $groupTagMap = @{}
    foreach ($tag in $groupTags.Tags) {
        $groupTagMap[$tag.Key] = $tag.Value
    }

    Assert-PlatformTagMap -Config $Config `
        -TagMap $groupTagMap -Resource $groupName

    $queueDetails = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "sqs", "get-queue-attributes",
        "--queue-url", $queueUrl,
        "--attribute-names", "QueueArn"
    )

    if ($queueDetails.Attributes.QueueArn -cne $queueArn) {
        throw "Monitoring DLQ identity differs."
    }

    $queueTags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "sqs", "list-queue-tags", "--queue-url", $queueUrl
    )

    Assert-PlatformTagMap -Config $Config `
        -TagMap $queueTags.Tags -Resource $queueName

    # Confirm both application switches remain disabled.
    foreach ($source in @("job-api", "activation-recovery")) {
        $definitions = @(
            $Config.functions |
                Where-Object { $_.source -ceq $source }
        )

        if ($definitions.Count -ne 1) {
            throw "Missing Lambda definition: $source"
        }

        $definition = $definitions[0]
        $lambdaRecord = $state.resources.PSObject.Properties["Lambda-$source"]

        if ($null -eq $lambdaRecord) {
            throw "Missing Lambda state: $source"
        }

        $variables = Get-PlatformComputeEnvironment `
            -Config $Config -State $state `
            -Definition $definition -RoleArn $roleArn

        $metadata = Get-PlatformComputeMetadata `
            -Config $Config -Name $definition.name `
            -VariableNames @($variables.Keys)

        Assert-PlatformComputeMetadata `
            -Config $Config -Definition $definition `
            -Metadata $metadata -Variables $variables `
            -RoleArn $roleArn -CheckEnvironmentValues

        if (
            $metadata.Arn -cne $lambdaRecord.Value.Arn -or
            $metadata.CodeSha256 -cne $lambdaRecord.Value.CodeSha256 -or
            $metadata.State -cne "Active" -or
            $metadata.Update -cne "Successful" -or
            $metadata.Memory -ne $definition.memoryMB -or
            $metadata.Timeout -ne $definition.timeoutSeconds
        ) {
            throw "Lambda changed since bootstrap: $source"
        }

        $lambdaTags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "lambda", "list-tags", "--resource", $metadata.Arn
        )

        Assert-PlatformTagMap -Config $Config `
            -TagMap $lambdaTags.Tags -Resource $definition.name
    }

    $recoveryRecord = $state.resources.PSObject.Properties[
        "Lambda-activation-recovery"
    ]

    $scheduleRequest = New-PlatformRecoveryScheduleRequest `
        -Config $Config `
        -FunctionArn $recoveryRecord.Value.Arn `
        -RoleArn $roleArn `
        -DlqArn $queueArn

    $scheduleArn = "arn:aws:scheduler:{0}:{1}:schedule/{2}/{3}" -f (
        $region,
        $accountId,
        $scheduleRequest.GroupName,
        $scheduleRequest.Name
    )

    # Preflight every monitoring resource before the first mutation.
    $pendingLogs = @()

    foreach ($logDefinition in @(Get-PlatformLogGroupDefinitions -Config $Config)) {
        $logArn = "arn:aws:logs:${region}:${accountId}:log-group:$($logDefinition.Name)"
        $logKey = "LogGroup-" + $logDefinition.Name.Substring(
            "/aws/lambda/".Length
        )

        $actualLog = Get-PlatformMonitoringLogGroup `
            -Config $Config -Name $logDefinition.Name

        Assert-PlatformMonitoringRecord -State $state `
            -Key $logKey -Name $logDefinition.Name -Arn $logArn `
            -Required:($null -ne $actualLog)

        if ($null -ne $actualLog) {
            Assert-PlatformMonitoringLogGroup -Config $Config `
                -Definition $logDefinition -Actual $actualLog `
                -AllowUnsetRetention
        }

        $pendingLogs += [PSCustomObject]@{
            Definition = $logDefinition
            Key = $logKey
            Arn = $logArn
            Actual = $actualLog
        }
    }

    $pendingAlarms = @()

    foreach ($kind in @("WorkerErrors", "DlqVisible")) {
        $request = New-PlatformAlarmRequest -Config $Config -Kind $kind
        $alarmArn = "arn:aws:cloudwatch:${region}:${accountId}:alarm:$($request.AlarmName)"
        $alarmKey = "Alarm-$kind"

        $actualAlarm = Get-PlatformMonitoringAlarm `
            -Config $Config -Name $request.AlarmName

        Assert-PlatformMonitoringRecord -State $state `
            -Key $alarmKey -Name $request.AlarmName -Arn $alarmArn `
            -Required:($null -ne $actualAlarm)

        if ($null -ne $actualAlarm) {
            Assert-PlatformMonitoringAlarm -Config $Config `
                -Expected $request -Actual $actualAlarm

            Assert-PlatformMonitoringAlarmTags `
                -Config $Config -Arn $alarmArn
        }

        $pendingAlarms += [PSCustomObject]@{
            Request = $request
            Key = $alarmKey
            Arn = $alarmArn
            Actual = $actualAlarm
        }
    }

    $actualSchedule = Get-PlatformRecoveryScheduleOrNull -Config $Config

    Assert-PlatformMonitoringRecord -State $state `
        -Key "RecoverySchedule" -Name $scheduleRequest.Name `
        -Arn $scheduleArn -Required:($null -ne $actualSchedule)

    if ($null -ne $actualSchedule) {
        Assert-PlatformRecoverySchedule -Config $Config `
            -Expected $scheduleRequest -Actual $actualSchedule
    }

    # Create missing log groups and set their retention.
    foreach ($item in $pendingLogs) {
        $logDefinition = $item.Definition

        if ($null -eq $item.Actual) {
            $requestPath = Write-PlatformJson `
                -RelativePath "requests/$($item.Key).json" `
                -Value @{
                    logGroupName = $logDefinition.Name
                    logGroupClass = "STANDARD"
                    tags = $logDefinition.Tags
                }

            Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "logs", "create-log-group",
                "--cli-input-json", "file://$requestPath"
            ) | Out-Null

            Set-PlatformDeploymentResource -State $state `
                -Key $item.Key -Value ([PSCustomObject]@{
                    Name = $logDefinition.Name
                    Arn = $item.Arn
                })
        }

        if (
            $null -eq $item.Actual -or
            $null -eq $item.Actual.retentionInDays
        ) {
            Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "logs", "put-retention-policy",
                "--log-group-name", $logDefinition.Name,
                "--retention-in-days", [string]$logDefinition.RetentionDays
            ) | Out-Null
        }

        $confirmedLog = Get-PlatformMonitoringLogGroup `
            -Config $Config -Name $logDefinition.Name

        Assert-PlatformMonitoringLogGroup -Config $Config `
            -Definition $logDefinition -Actual $confirmedLog

        Write-Host "[PASS] Log group: $($logDefinition.Name)"
    }

    # Existing alarms were already checked; do not overwrite drift.
    foreach ($item in $pendingAlarms) {
        if ($null -eq $item.Actual) {
            $requestPath = Write-PlatformJson `
                -RelativePath "requests/$($item.Key).json" `
                -Value $item.Request

            Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "cloudwatch", "put-metric-alarm",
                "--cli-input-json", "file://$requestPath"
            ) | Out-Null

            Set-PlatformDeploymentResource -State $state `
                -Key $item.Key -Value ([PSCustomObject]@{
                    Name = $item.Request.AlarmName
                    Arn = $item.Arn
                })
        }

        $confirmedAlarm = Get-PlatformMonitoringAlarm `
            -Config $Config -Name $item.Request.AlarmName

        Assert-PlatformMonitoringAlarm -Config $Config `
            -Expected $item.Request -Actual $confirmedAlarm

        Assert-PlatformMonitoringAlarmTags `
            -Config $Config -Arn $item.Arn

        Write-Host "[PASS] Alarm configuration: $($item.Request.AlarmName)"
    }

    if ($null -eq $actualSchedule) {
        $requestPath = Write-PlatformJson `
            -RelativePath "requests/recovery-schedule.json" `
            -Value $scheduleRequest

        $created = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "scheduler", "create-schedule",
            "--cli-input-json", "file://$requestPath"
        )

        if ($created.ScheduleArn -cne $scheduleArn) {
            throw "Unexpected recovery schedule creation response."
        }

        Set-PlatformDeploymentResource -State $state `
            -Key "RecoverySchedule" -Value ([PSCustomObject]@{
                Name = $scheduleRequest.Name
                Arn = $scheduleArn
                GroupName = $scheduleRequest.GroupName
            })
    }

    $confirmedSchedule = Get-PlatformRecoveryScheduleOrNull -Config $Config

    Assert-PlatformRecoverySchedule -Config $Config `
        -Expected $scheduleRequest -Actual $confirmedSchedule

    Write-Host "[PASS] Recovery schedule: DISABLED"

    Complete-PlatformDeploymentPhase -State $state -Phase "Monitoring"

    Write-Host "Monitoring configuration completed."
    Write-Host "Activation and recovery remain disabled."
    Write-Host "Alarm transitions and recovery execution remain untested."
}