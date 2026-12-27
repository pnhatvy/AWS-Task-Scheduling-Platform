[CmdletBinding()]
param(
    [ValidateSet("Data", "Compute", "Auth", "Api", "Monitoring")]
    [string]$Phase = "Data",

    [string]$ConfigPath = (
        Join-Path $PSScriptRoot "../platform.config.json"
    ),

    [switch]$Execute
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")

$config = Read-PlatformConfig -Path $ConfigPath
$tagMap = Get-PlatformTagMap -Config $config

$tagList = @(
    foreach ($key in $tagMap.Keys) {
        @{
            Key = [string]$key
            Value = [string]$tagMap[$key]
        }
    }
)

if ($Phase -ceq "Monitoring") {
    . (Join-Path $PSScriptRoot "platform.monitoring.ps1")

    if (-not $Execute) {
        Write-Host "PLAN ONLY - Monitoring"
        Write-Host "Account: $($config.expectedAccountId)"
        Write-Host "Region: $($config.region)"
        Write-Host "Prerequisites: Data, ComputeBootstrap, Auth, Api"

        Get-PlatformLogGroupDefinitions -Config $config |
            Select-Object Name, RetentionDays |
            Format-Table -AutoSize

        foreach ($alarmKind in @("WorkerErrors", "DlqVisible")) {
            $alarmRequest = New-PlatformAlarmRequest `
                -Config $config -Kind $alarmKind

            [PSCustomObject]@{
                Alarm = $alarmRequest.AlarmName
                Metric = $alarmRequest.MetricName
                PeriodSeconds = $alarmRequest.Period
                Threshold = $alarmRequest.Threshold
                ActionsEnabled = $alarmRequest.ActionsEnabled
            } | Format-List
        }

        Write-Host "Recovery schedule: $($config.resources.recoverySchedule)"
        Write-Host "Recovery cadence: $($config.recovery.scheduleExpression)"
        Write-Host "Recovery schedule state: DISABLED"
        Write-Host "Activation/recovery Lambda flags: disabled"
        Write-Host "PLAN ONLY. No AWS command was executed."
        return
    }

    . (Join-Path $PSScriptRoot "platform.compute.ps1")
    . (Join-Path $PSScriptRoot "platform.monitoring-deploy.ps1")

    Invoke-PlatformMonitoringDeployment -Config $config
    return
}

if ($Phase -ceq "Api") {
    . (Join-Path $PSScriptRoot "platform.api.ps1")

    if (-not $Execute) {
        Write-Host "PLAN ONLY - HTTP APIs"
        Write-Host "Account: $($config.expectedAccountId)"
        Write-Host "Region: $($config.region)"
        Write-Host "Prerequisites: Data, ComputeBootstrap, Auth"

        foreach ($apiKind in @("Demo", "Management")) {
            $apiDefinition = Get-PlatformApiDefinition `
                -Config $config -Kind $apiKind

            Write-Host "$($apiDefinition.Kind): $($apiDefinition.Name)"
            $apiDefinition.Routes | Format-Table RouteKey, Source -AutoSize
        }

        Write-Host "Management authorization: JWT + openid"
        Write-Host "Activation/recovery: disabled"
        Write-Host "PLAN ONLY. No AWS command was executed."
        return
    }

    . (Join-Path $PSScriptRoot "platform.compute.ps1")
    . (Join-Path $PSScriptRoot "platform.auth.ps1")
    . (Join-Path $PSScriptRoot "platform.api-deploy.ps1")

    Invoke-PlatformApiDeployment -Config $config
    return
}

if ($Phase -ceq "Auth") {
    if (-not $Execute) {
        [PSCustomObject]@{
            Mode = "PLAN ONLY"
            Phase = "Auth"
            Account = $config.expectedAccountId
            Region = $config.region
            UserPool = $config.resources.userPoolName
            Client = $config.resources.userPoolClientName
            ClientSecret = "NOT GENERATED"
            OAuthFlow = "code"
            Scope = "openid"
            Callback = "$($config.frontendOrigin)/auth/callback"
            Logout = "$($config.frontendOrigin)/"
            HostedUiVersion = 1
            DemoUser = "Separate manual step"
        } | Format-List

        Write-Host "PLAN ONLY. No AWS command was executed."
        return
    }

    . (Join-Path $PSScriptRoot "platform.auth.ps1")
    Invoke-PlatformAuthDeployment -Config $config
    return
}

if ($Phase -ceq "Compute") {
    if (-not $Execute) {
        Write-Host "PLAN ONLY - Compute bootstrap"
        Write-Host "Account: $($config.expectedAccountId)"
        Write-Host "Region: $($config.region)"
        Write-Host "Prerequisite: verified Data phase"

        $config.functions |
            Select-Object source, name, memoryMB, timeoutSeconds |
            Format-Table -AutoSize

        Write-Host "Activation: disabled"
        Write-Host "Recovery: disabled"
        Write-Host "Demo API URL: wired in the API phase"
        Write-Host "PLAN ONLY. No build, packaging or AWS command was executed."
        return
    }

    . (Join-Path $PSScriptRoot "platform.compute.ps1")
    Invoke-PlatformComputeDeployment -Config $config
    return
}

if (-not $Execute) {
    [PSCustomObject]@{
        Mode = "PLAN ONLY"
        Phase = $Phase
        Account = $config.expectedAccountId
        Region = $config.region
        JobsTable = $config.resources.jobsTable
        ExecutionsTable = $config.resources.executionsTable
        RecoveryIndex = $config.resources.recoveryIndex
        IndexPartitionKey = "status"
        IndexSortKey = "updatedAt"
        IndexProjection = "KEYS_ONLY"
        Queue = $config.resources.queueName
        ScheduleGroup = $config.resources.scheduleGroup
    } | Format-List

    Write-Host "PLAN ONLY. No AWS command was executed."
    return
}

function Convert-DataTagsToMap {
    param([object[]]$Tags)

    $map = @{}

    foreach ($tag in $Tags) {
        if ($null -ne $tag) {
            $map[[string]$tag.Key] = [string]$tag.Value
        }
    }

    return $map
}

function Assert-DataKeySchema {
    param(
        [object[]]$Actual,
        [object[]]$Expected,
        [string]$Resource
    )

    $actualKeys = @(
        $Actual |
            ForEach-Object { "$($_.AttributeName):$($_.KeyType)" } |
            Sort-Object
    )

    $expectedKeys = @(
        $Expected |
            ForEach-Object { "$($_.AttributeName):$($_.KeyType)" } |
            Sort-Object
    )

    if (($actualKeys -join "|") -cne ($expectedKeys -join "|")) {
        throw "Key schema differs: $Resource"
    }
}

Assert-PlatformAccount -Config $config | Out-Null
$state = Get-PlatformDeploymentState -Config $config

$tables = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
    "dynamodb", "list-tables"
)

$queues = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
    "sqs", "list-queues",
    "--queue-name-prefix", $config.resources.queueName
)

$groups = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
    "scheduler", "list-schedule-groups"
)

$matchingQueues = @(
    $queues.QueueUrls | Where-Object {
        $_ -and ([string]$_).EndsWith(
            "/$($config.resources.queueName)",
            [StringComparison]::Ordinal
        )
    }
)

$matchingGroups = @(
    $groups.ScheduleGroups | Where-Object {
        $_.Name -ceq $config.resources.scheduleGroup
    }
)

if ($matchingQueues.Count -gt 1 -or $matchingGroups.Count -gt 1) {
    throw "Ambiguous resource discovery."
}

$targets = @(
    @{
        Key = "JobsTable"
        Name = $config.resources.jobsTable
        Exists = @($tables.TableNames) -ccontains $config.resources.jobsTable
    }
    @{
        Key = "ExecutionsTable"
        Name = $config.resources.executionsTable
        Exists = @($tables.TableNames) -ccontains $config.resources.executionsTable
    }
    @{
        Key = "Queue"
        Name = $config.resources.queueName
        Exists = $matchingQueues.Count -eq 1
    }
    @{
        Key = "ScheduleGroup"
        Name = $config.resources.scheduleGroup
        Exists = $matchingGroups.Count -eq 1
    }
)

# Do not adopt pre-existing resources without a recorded deployment entry.
foreach ($target in $targets) {
    $record = $state.resources.PSObject.Properties[$target.Key]

    if ($null -ne $record -and $record.Value.Name -cne $target.Name) {
        throw "Recorded resource name differs: $($target.Key)"
    }

    if ($target.Exists -and $null -eq $record) {
        throw "Resource already exists without deployment state: $($target.Name). Review before continuing."
    }
}

Save-PlatformDeploymentState -State $state

$tableSpecs = @(
    @{
        Key = "JobsTable"
        Request = @{
            TableName = $config.resources.jobsTable
            BillingMode = "PAY_PER_REQUEST"
            AttributeDefinitions = @(
                @{ AttributeName = "jobId"; AttributeType = "S" }
                @{ AttributeName = "status"; AttributeType = "S" }
                @{ AttributeName = "updatedAt"; AttributeType = "S" }
            )
            KeySchema = @(
                @{ AttributeName = "jobId"; KeyType = "HASH" }
            )
            GlobalSecondaryIndexes = @(
                @{
                    IndexName = $config.resources.recoveryIndex
                    KeySchema = @(
                        @{ AttributeName = "status"; KeyType = "HASH" }
                        @{ AttributeName = "updatedAt"; KeyType = "RANGE" }
                    )
                    Projection = @{ ProjectionType = "KEYS_ONLY" }
                }
            )
            Tags = $tagList
        }
    }
    @{
        Key = "ExecutionsTable"
        Request = @{
            TableName = $config.resources.executionsTable
            BillingMode = "PAY_PER_REQUEST"
            AttributeDefinitions = @(
                @{ AttributeName = "jobId"; AttributeType = "S" }
                @{ AttributeName = "executionKey"; AttributeType = "S" }
            )
            KeySchema = @(
                @{ AttributeName = "jobId"; KeyType = "HASH" }
                @{ AttributeName = "executionKey"; KeyType = "RANGE" }
            )
            Tags = $tagList
        }
    }
)

foreach ($spec in $tableSpecs) {
    $name = $spec.Request.TableName
    $expectedArn = "arn:aws:dynamodb:$($config.region):$($config.expectedAccountId):table/$name"

    if (@($tables.TableNames) -cnotcontains $name) {
        $requestPath = Write-PlatformJson `
            -RelativePath "requests/create-$($spec.Key).json" `
            -Value $spec.Request

        $created = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
            "dynamodb", "create-table",
            "--cli-input-json", "file://$requestPath"
        )

        if ($created.TableDescription.TableArn -cne $expectedArn) {
            throw "Unexpected table creation response: $name"
        }

        Set-PlatformDeploymentResource -State $state -Key $spec.Key -Value (
            [PSCustomObject]@{ Name = $name; Arn = $expectedArn }
        )
    }

    Invoke-PlatformAwsJson -Config $config -CommandArgs @(
        "dynamodb", "wait", "table-exists",
        "--table-name", $name
    ) | Out-Null

    $description = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
        "dynamodb", "describe-table",
        "--table-name", $name
    )
    $table = $description.Table

    if (
        $table.TableArn -cne $expectedArn -or
        $table.TableStatus -cne "ACTIVE" -or
        $table.BillingModeSummary.BillingMode -cne "PAY_PER_REQUEST"
    ) {
        throw "Table identity, state or billing mode differs: $name"
    }

    $tableTags = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
        "dynamodb", "list-tags-of-resource",
        "--resource-arn", $expectedArn
    )

    Assert-PlatformTagMap -Config $config `
        -TagMap (Convert-DataTagsToMap -Tags @($tableTags.Tags)) `
        -Resource $name

    Assert-DataKeySchema `
        -Actual @($table.KeySchema) `
        -Expected @($spec.Request.KeySchema) `
        -Resource $name

    foreach ($attribute in $spec.Request.AttributeDefinitions) {
        $matches = @(
            $table.AttributeDefinitions | Where-Object {
                $_.AttributeName -ceq $attribute.AttributeName -and
                $_.AttributeType -ceq $attribute.AttributeType
            }
        )

        if ($matches.Count -ne 1) {
            throw "Attribute definition differs: $name/$($attribute.AttributeName)"
        }
    }

    $indexes = @(
        $table.GlobalSecondaryIndexes | Where-Object { $null -ne $_ }
    )

    if ($spec.Key -eq "JobsTable") {
        $index = @(
            $indexes | Where-Object {
                $_.IndexName -ceq $config.resources.recoveryIndex
            }
        )

        if (
            $indexes.Count -ne 1 -or
            $index.Count -ne 1 -or
            $index[0].IndexStatus -cne "ACTIVE" -or
            $index[0].Projection.ProjectionType -cne "KEYS_ONLY"
        ) {
            throw "Recovery GSI is missing, not ready or differs."
        }

        Assert-DataKeySchema `
            -Actual @($index[0].KeySchema) `
            -Expected @($spec.Request.GlobalSecondaryIndexes[0].KeySchema) `
            -Resource $config.resources.recoveryIndex
    }
    elseif ($indexes.Count -ne 0) {
        throw "Unexpected index on Executions table."
    }

    Write-Host "[PASS] Table: $name"
}

$queueName = $config.resources.queueName
$queueArn = "arn:aws:sqs:$($config.region):$($config.expectedAccountId):$queueName"

if ($matchingQueues.Count -eq 0) {
    $queueRequest = @{
        QueueName = $queueName
        Attributes = @{
            VisibilityTimeout = "30"
            MessageRetentionPeriod = "345600"
            DelaySeconds = "0"
            ReceiveMessageWaitTimeSeconds = "0"
            SqsManagedSseEnabled = "true"
        }
        tags = $tagMap
    }

    $requestPath = Write-PlatformJson `
        -RelativePath "requests/create-queue.json" `
        -Value $queueRequest

    $createdQueue = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
        "sqs", "create-queue",
        "--cli-input-json", "file://$requestPath"
    )
    $queueUrl = $createdQueue.QueueUrl

    if ([string]::IsNullOrWhiteSpace($queueUrl)) {
        throw "Queue creation URL could not be confirmed."
    }

    Set-PlatformDeploymentResource -State $state -Key "Queue" -Value (
        [PSCustomObject]@{
            Name = $queueName
            Arn = $queueArn
            Url = $queueUrl
        }
    )

    Start-Sleep -Seconds 2
}
else {
    $queueUrl = $matchingQueues[0]
}

$queueTags = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
    "sqs", "list-queue-tags",
    "--queue-url", $queueUrl
)

Assert-PlatformTagMap -Config $config `
    -TagMap $queueTags.Tags -Resource $queueName

$queueDetails = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
    "sqs", "get-queue-attributes",
    "--queue-url", $queueUrl,
    "--attribute-names", "All"
)

$attributes = $queueDetails.Attributes

if (
    $attributes.QueueArn -cne $queueArn -or
    $attributes.VisibilityTimeout -cne "30" -or
    $attributes.MessageRetentionPeriod -cne "345600" -or
    $attributes.DelaySeconds -cne "0" -or
    $attributes.ReceiveMessageWaitTimeSeconds -cne "0" -or
    $attributes.SqsManagedSseEnabled -cne "true" -or
    $attributes.FifoQueue -ceq "true"
) {
    throw "Queue configuration differs."
}

Write-Host "[PASS] Queue: $queueName"

$groupName = $config.resources.scheduleGroup
$groupArn = "arn:aws:scheduler:$($config.region):$($config.expectedAccountId):schedule-group/$groupName"

if ($matchingGroups.Count -eq 0) {
    $groupRequest = @{
        Name = $groupName
        Tags = $tagList
    }

    $requestPath = Write-PlatformJson `
        -RelativePath "requests/create-schedule-group.json" `
        -Value $groupRequest

    $createdGroup = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
        "scheduler", "create-schedule-group",
        "--cli-input-json", "file://$requestPath"
    )

    if ($createdGroup.ScheduleGroupArn -cne $groupArn) {
        throw "Unexpected schedule group creation response."
    }

    Set-PlatformDeploymentResource -State $state -Key "ScheduleGroup" -Value (
        [PSCustomObject]@{ Name = $groupName; Arn = $groupArn }
    )
}

$group = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
    "scheduler", "get-schedule-group",
    "--name", $groupName
)

if ($group.Arn -cne $groupArn -or $group.State -cne "ACTIVE") {
    throw "Schedule group identity or state differs."
}

$groupTags = Invoke-PlatformAwsJson -Config $config -CommandArgs @(
    "scheduler", "list-tags-for-resource",
    "--resource-arn", $groupArn
)

Assert-PlatformTagMap -Config $config `
    -TagMap (Convert-DataTagsToMap -Tags @($groupTags.Tags)) `
    -Resource $groupName

Complete-PlatformDeploymentPhase -State $state -Phase "Data"

Write-Host "[PASS] Schedule group: $groupName"
Write-Host "Data phase completed and verified."
Write-Host "Compute, authentication/API and monitoring phases remain pending."