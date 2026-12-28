function Assert-PlatformCleanupJobSchedule {
    param(
        [object]$Config,
        [object]$Actual
    )

    $nameMatch = [regex]::Match(
        [string]$Actual.Name,
        '^job-(?<JobId>[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$'
    )

    if (-not $nameMatch.Success) {
        throw "Unrecognized Job schedule name."
    }

    $jobId = $nameMatch.Groups["JobId"].Value
    $region = [string]$Config.region
    $accountId = [string]$Config.expectedAccountId
    $groupName = [string]$Config.resources.scheduleGroup

    $expectedArn = "arn:aws:scheduler:${region}:${accountId}:schedule/$groupName/$($Actual.Name)"
    $workerArn = "arn:aws:lambda:${region}:${accountId}:function:task-scheduling-worker"
    $roleArn = "arn:aws:iam::${accountId}:role/$($Config.labRoleName)"
    $dlqArn = "arn:aws:sqs:${region}:${accountId}:$($Config.resources.queueName)"

    if (
        $Actual.Arn -cne $expectedArn -or
        $Actual.GroupName -cne $groupName -or
        @("ENABLED", "DISABLED") -cnotcontains $Actual.State
    ) {
        throw "Job schedule identity or state differs."
    }

    Assert-PlatformStringSet `
        -Actual @($Actual.Target.PSObject.Properties.Name) `
        -Expected @(
            "Arn", "RoleArn", "Input",
            "DeadLetterConfig", "RetryPolicy"
        ) -Label "Job schedule target fields"

    if (
        $Actual.Target.Arn -cne $workerArn -or
        $Actual.Target.RoleArn -cne $roleArn -or
        $Actual.Target.DeadLetterConfig.Arn -cne $dlqArn -or
        $Actual.Target.RetryPolicy.MaximumEventAgeInSeconds -ne 300 -or
        $Actual.Target.RetryPolicy.MaximumRetryAttempts -ne 2
    ) {
        throw "Job schedule target differs."
    }

    $payload = ConvertFrom-Json `
        -InputObject $Actual.Target.Input -ErrorAction Stop

    Assert-PlatformStringSet `
        -Actual @($payload.PSObject.Properties.Name) `
        -Expected @("jobId", "scheduledAt", "schedulerExecutionId") `
        -Label "Job schedule payload fields"

    if (
        $payload.jobId -cne $jobId -or
        $payload.scheduledAt -cne "<aws.scheduler.scheduled-time>" -or
        $payload.schedulerExecutionId -cne "<aws.scheduler.execution-id>"
    ) {
        throw "Job schedule payload differs."
    }
}

function Get-PlatformCleanupScheduleInspection {
    param(
        [object]$Config,
        [object]$State
    )

    # Validate all recorded identities before using the state.
    $manifest = @(Get-PlatformCleanupManifest -Config $Config -State $State)

    $groupItems = @(
        $manifest | Where-Object { $_.Kind -ceq "ScheduleGroup" }
    )

    if ($groupItems.Count -eq 0) {
        if (
            $null -ne $State.resources.PSObject.Properties["RecoverySchedule"]
        ) {
            throw "Recovery schedule record exists without its group record."
        }

        return [PSCustomObject]@{
            GroupRecorded = $false
            GroupExists = $null
            Schedules = @()
        }
    }

    $groupItem = $groupItems[0]

    try {
        $group = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "scheduler", "get-schedule-group",
            "--name", $groupItem.Name
        )
    }
    catch {
        if (
            $_.Exception.Data["AwsErrorCode"] -ceq
            "ResourceNotFoundException"
        ) {
            return [PSCustomObject]@{
                GroupRecorded = $true
                GroupExists = $false
                Schedules = @()
            }
        }

        throw
    }

    if (
        $group.Name -cne $groupItem.Name -or
        $group.Arn -cne $groupItem.Arn -or
        $group.State -cne "ACTIVE"
    ) {
        throw "Cleanup Scheduler group identity or readiness differs."
    }

    $tagResponse = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "scheduler", "list-tags-for-resource",
        "--resource-arn", $groupItem.Arn
    )

    $tagMap = @{}
    foreach ($tag in $tagResponse.Tags) {
        $tagMap[$tag.Key] = $tag.Value
    }

    Assert-PlatformTagMap -Config $Config `
        -TagMap $tagMap -Resource $groupItem.Name

    # No state/name-prefix filter: inspect every child in the owned group.
    $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "scheduler", "list-schedules",
        "--group-name", $groupItem.Name,
        "--page-size", "100"
    )

    if ($null -eq $response -or $null -eq $response.PSObject.Properties["Schedules"]) {
        throw "Missing schedule listing response."
    }

    if ($response.NextToken) {
        throw "Incomplete schedule listing; cleanup inspection cannot continue."
    }

    $summaries = @(
        $response.Schedules | Where-Object { $null -ne $_ }
    )

    $seen = @{}
    $inspected = @()

    foreach ($summary in $summaries) {
        $scheduleName = [string]$summary.Name

        if ($seen.ContainsKey($scheduleName)) {
            throw "Duplicate schedule in cleanup inspection."
        }

        $seen[$scheduleName] = $true

        if ($scheduleName -ceq $Config.resources.recoverySchedule) {
            $kind = "RecoverySchedule"
            $source = "activation-recovery"
            $record = $State.resources.PSObject.Properties["RecoverySchedule"]

            if ($null -eq $record) {
                throw "Recovery schedule exists without deployment state."
            }
        }
        elseif ($scheduleName -cmatch '^job-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$') {
            $kind = "JobSchedule"
            $source = "worker"
        }
        else {
            throw "Unrecognized schedule name: $scheduleName"
        }

        $lambdaRecord = $State.resources.PSObject.Properties["Lambda-$source"]

        if ($null -eq $lambdaRecord) {
            throw "Missing recorded schedule target: $source"
        }

        $expectedArn = "arn:aws:scheduler:{0}:{1}:schedule/{2}/{3}" -f (
            $Config.region,
            $Config.expectedAccountId,
            $groupItem.Name,
            $scheduleName
        )

        if ($summary.Arn -cne $expectedArn) {
            throw "Schedule summary identity differs."
        }

        $actual = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "scheduler", "get-schedule",
            "--group-name", $groupItem.Name,
            "--name", $scheduleName
        )

        if (
            $actual.Name -cne $scheduleName -or
            $actual.Arn -cne $expectedArn -or
            $actual.GroupName -cne $groupItem.Name -or
            @("ENABLED", "DISABLED") -cnotcontains $actual.State -or
            $actual.Target.Arn -cne $lambdaRecord.Value.Arn -or
            $summary.Target.Arn -cne $actual.Target.Arn
        ) {
            throw "Schedule identity or target changed during inspection."
        }

        if ($kind -ceq "JobSchedule") {
            Assert-PlatformCleanupJobSchedule -Config $Config -Actual $actual
        }
        else {
            $expected = New-PlatformRecoveryScheduleRequest `
                -Config $Config `
                -FunctionArn $lambdaRecord.Value.Arn `
                -RoleArn (
                    "arn:aws:iam::{0}:role/{1}" -f
                    $Config.expectedAccountId,
                    $Config.labRoleName
                ) `
                -DlqArn (
                    "arn:aws:sqs:{0}:{1}:{2}" -f
                    $Config.region,
                    $Config.expectedAccountId,
                    $Config.resources.queueName
                )

            # Cleanup may inspect an enabled recovery schedule.
            $expected.State = $actual.State

            Assert-PlatformRecoverySchedule `
                -Config $Config -Expected $expected -Actual $actual
        }

        $inspected += [PSCustomObject]@{
            Kind = $kind
            Name = $scheduleName
            Arn = $expectedArn
            GroupName = $groupItem.Name
            State = $actual.State
            Snapshot = $actual
        }
    }

    return [PSCustomObject]@{
        GroupRecorded = $true
        GroupExists = $true
        Schedules = @($inspected)
    }
}
function Invoke-PlatformCleanupOptionalRead {
    param(
        [object]$Config,
        [string[]]$CommandArgs,
        [string[]]$MissingCodes = @(),
        [switch]$RequireResponse
    )

    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"

    $allowedOperations = @(
        "dynamodb describe-table"
        "dynamodb list-tags-of-resource"
        "lambda get-function-configuration"
        "lambda list-tags"
        "sqs list-queues"
        "sqs get-queue-attributes"
        "sqs list-queue-tags"
        "apigatewayv2 get-api"
        "cognito-idp describe-user-pool"
        "cognito-idp describe-user-pool-domain"
        "cloudwatch describe-alarms"
        "cloudwatch list-tags-for-resource"
        "logs describe-log-groups"
        "logs list-tags-for-resource"
    )

    if ($allowedOperations -cnotcontains $operation) {
        throw "Unsupported cleanup inspection read operation."
    }

    try {
        $response = Invoke-PlatformAwsJson -Config $Config `
            -CommandArgs $CommandArgs
        if ($RequireResponse -and $null -eq $response) {
            throw "Missing cleanup inspection response: $operation"
        }
        return $response
    }
    catch {
        $code = $_.Exception.Data["AwsErrorCode"]

        if (
            $null -ne $code -and
            $MissingCodes -ccontains $code
        ) {
            return $null
        }

        throw
    }
}

function Convert-PlatformCleanupTagList {
    param([object[]]$Tags)

    $tagMap = @{}

    foreach ($tag in $Tags) {
        if ($null -ne $tag) {
            $tagMap[$tag.Key] = $tag.Value
        }
    }

    return $tagMap
}

function Get-PlatformCleanupCoreInspection {
    param(
        [object]$Config,
        [object]$State
    )

    $manifest = @(Get-PlatformCleanupManifest -Config $Config -State $State)

    Assert-PlatformAccount -Config $Config | Out-Null

    $items = @(
        $manifest |
            Where-Object { $_.Kind -cin @("Table", "Queue", "Lambda") }
    )

    $reports = @()

    foreach ($item in $items) {
        $value = $null
        $tagMap = @{}

        switch ($item.Kind) {
            "Table" {
                $value = Invoke-PlatformCleanupOptionalRead -Config $Config `
                    -MissingCodes @("ResourceNotFoundException") `
                    -CommandArgs @(
                        "dynamodb", "describe-table",
                        "--table-name", $item.Identifier,
                        "--query",
                        "Table.{Name:TableName,Arn:TableArn,Status:TableStatus,Protected:DeletionProtectionEnabled}"
                    )

                if ($null -ne $value) {
                    $tags = Invoke-PlatformCleanupOptionalRead `
                        -Config $Config -CommandArgs @(
                            "dynamodb", "list-tags-of-resource",
                            "--resource-arn", $item.Arn
                        )

                    $tagMap = Convert-PlatformCleanupTagList -Tags @($tags.Tags)
                }
            }

            "Lambda" {
                $value = Invoke-PlatformCleanupOptionalRead -Config $Config `
                    -MissingCodes @("ResourceNotFoundException") `
                    -CommandArgs @(
                        "lambda", "get-function-configuration",
                        "--function-name", $item.Identifier,
                        "--query",
                        "{Name:FunctionName,Arn:FunctionArn,Status:State,TimeoutSeconds:Timeout}"
                    )

                if ($null -ne $value) {
                    $tags = Invoke-PlatformCleanupOptionalRead `
                        -Config $Config -CommandArgs @(
                            "lambda", "list-tags",
                            "--resource", $item.Arn
                        )

                    $tagMap = $tags.Tags
                }
            }

            "Queue" {
                $listed = Invoke-PlatformCleanupOptionalRead `
                    -Config $Config -CommandArgs @(
                        "sqs", "list-queues",
                        "--queue-name-prefix", $item.Name,
                        "--page-size", "1000"
                    )

                if ($listed.NextToken) {
                    throw "Incomplete queue listing during cleanup inspection."
                }

                $matches = @(
                    $listed.QueueUrls |
                        Where-Object { $_ -ceq $item.Identifier }
                )

                if ($matches.Count -gt 1) {
                    throw "Ambiguous queue listing during cleanup inspection."
                }
                if ($matches.Count -eq 1) {
                    $attributes = Invoke-PlatformCleanupOptionalRead `
                        -Config $Config -CommandArgs @(
                            "sqs", "get-queue-attributes",
                            "--queue-url", $item.Identifier,
                            "--attribute-names", "QueueArn"
                        ) -RequireResponse -MissingCodes @(
                            "AWS.SimpleQueueService.NonExistentQueue",
                            "QueueDoesNotExist"
                        )

                    if ($null -ne $attributes) {
                        $actualArn = [string]$attributes.Attributes.QueueArn

                        $value = [PSCustomObject]@{
                            Name = $actualArn.Split(":")[-1]
                            Arn = $actualArn
                            Status = "AVAILABLE"
                        }

                        $tags = Invoke-PlatformCleanupOptionalRead `
                            -Config $Config -CommandArgs @(
                                "sqs", "list-queue-tags",
                                "--queue-url", $item.Identifier
                            )

                        $tagMap = $tags.Tags
                    }
                }
            }
        }

        if ($null -eq $value) {
            $reports += [PSCustomObject]@{
                Candidate = $item
                Kind = $item.Kind
                Name = $item.Name
                Exists = $false
                Status = "MISSING"
                Protected = $false
                TimeoutSeconds = 0
            }

            continue
        }

        if (
            $value.Name -cne $item.Name -or
            $value.Arn -cne $item.Arn
        ) {
            throw "Live cleanup resource identity differs: $($item.Name)"
        }

        Assert-PlatformTagMap -Config $Config `
            -TagMap $tagMap -Resource $item.Name

        $timeoutSeconds = 0

        if ($item.Kind -ceq "Lambda") {
            $timeoutSeconds = [int]$value.TimeoutSeconds

            if ($timeoutSeconds -lt 1) {
                throw "Invalid observed Lambda timeout."
            }
        }

        $reports += [PSCustomObject]@{
            Candidate = $item
            Kind = $item.Kind
            Name = $item.Name
            Exists = $true
            Status = [string]$value.Status
            Protected = (
                $item.Kind -ceq "Table" -and
                $value.Protected -eq $true
            )
            TimeoutSeconds = $timeoutSeconds
        }
    }

    return $reports
}
function Get-PlatformCleanupPoolMetadata {
    param(
        [object]$Config,
        [object]$State
    )

    $poolId = [string]$State.resources.UserPool.Id
    $pattern = "^" + [regex]::Escape($Config.region) + "_[A-Za-z0-9]+$"

    if ($poolId -cnotmatch $pattern) {
        throw "Invalid cleanup pool identifier."
    }

    $pool = Invoke-PlatformCleanupOptionalRead -Config $Config `
        -MissingCodes @("ResourceNotFoundException") `
        -CommandArgs @(
            "cognito-idp", "describe-user-pool",
            "--user-pool-id", $poolId,
            "--query",
            "UserPool.{Name:Name,Id:Id,Arn:Arn,Protection:DeletionProtection,Tags:UserPoolTags,Domain:Domain,CustomDomain:CustomDomain}"
        )

    if ($null -eq $pool) {
        return $null
    }

    $expectedArn = "arn:aws:cognito-idp:{0}:{1}:userpool/{2}" -f (
        $Config.region,
        $Config.expectedAccountId,
        $poolId
    )

    if (
        $pool.Id -cne $poolId -or
        $pool.Name -cne $Config.resources.userPoolName -or
        $pool.Arn -cne $expectedArn -or
        @("ACTIVE", "INACTIVE") -cnotcontains $pool.Protection
    ) {
        throw "Live cleanup pool identity or protection metadata differs."
    }

    if ($pool.CustomDomain) {
        throw "Unexpected Cognito custom domain prevents cleanup inspection."
    }

    if (
        $pool.Domain -and
        $pool.Domain -cne $State.resources.CognitoDomain.Name
    ) {
        throw "Cognito domain exists without matching deployment state."
    }

    Assert-PlatformTagMap -Config $Config `
        -TagMap $pool.Tags -Resource $pool.Name

    return $pool
}

function Get-PlatformCleanupServiceInspection {
    param(
        [object]$Config,
        [object]$State
    )

    $manifest = @(Get-PlatformCleanupManifest -Config $Config -State $State)

    Assert-PlatformAccount -Config $Config | Out-Null

    $items = @(
        $manifest | Where-Object {
            $_.Kind -cin @(
                "HttpApi", "UserPool", "CognitoDomain", "Alarm", "LogGroup"
            )
        }
    )

    $reports = @()

    foreach ($item in $items) {
        $value = $null
        $tagMap = @{}
        $protected = $false

        switch ($item.Kind) {
            "HttpApi" {
                $api = Invoke-PlatformCleanupOptionalRead -Config $Config `
                    -MissingCodes @("NotFoundException") `
                    -CommandArgs @(
                        "apigatewayv2", "get-api",
                        "--api-id", $item.Identifier,
                        "--query",
                        "{Name:Name,Id:ApiId,Protocol:ProtocolType,Tags:Tags}"
                    )

                if ($null -ne $api) {
                    if (
                        $api.Id -cne $item.Identifier -or
                        $api.Protocol -cne "HTTP"
                    ) {
                        throw "Live cleanup API identity or protocol differs."
                    }

                    $value = [PSCustomObject]@{
                        Name = $api.Name
                        Arn = "arn:aws:apigateway:$($Config.region)::/apis/$($api.Id)"
                        Status = "FOUND"
                    }

                    $tagMap = $api.Tags
                }
            }

            "UserPool" {
                $pool = Get-PlatformCleanupPoolMetadata `
                    -Config $Config -State $State

                if ($null -ne $pool) {
                    $value = [PSCustomObject]@{
                        Name = $pool.Name
                        Arn = $pool.Arn
                        Status = "FOUND"
                    }

                    $tagMap = $pool.Tags
                    $protected = $pool.Protection -ceq "ACTIVE"
                }
            }

            "CognitoDomain" {
                $domain = Invoke-PlatformCleanupOptionalRead `
                    -Config $Config `
                    -MissingCodes @("ResourceNotFoundException") `
                    -CommandArgs @(
                        "cognito-idp", "describe-user-pool-domain",
                        "--domain", $item.Identifier,
                        "--query",
                        "DomainDescription.{Name:Domain,PoolId:UserPoolId,AccountId:AWSAccountId,Status:Status}"
                    )

                $emptyDescription = (
                    $null -eq $domain -or
                    (
                        -not $domain.Name -and
                        -not $domain.PoolId -and
                        -not $domain.AccountId -and
                        -not $domain.Status
                    )
                )

                if (-not $emptyDescription) {
                    if (
                        $domain.Name -cne $item.Name -or
                        $domain.PoolId -cne $State.resources.UserPool.Id -or
                        $domain.AccountId -cne $Config.expectedAccountId
                    ) {
                        throw "Live cleanup Cognito domain identity differs."
                    }

                    $pool = Get-PlatformCleanupPoolMetadata `
                        -Config $Config -State $State

                    if (
                        $null -eq $pool -or
                        $pool.Arn -cne $item.ParentArn
                    ) {
                        throw "Cognito domain parent pool cannot be verified."
                    }

                    $value = [PSCustomObject]@{
                        Name = $domain.Name
                        Arn = $null
                        Status = $domain.Status
                    }

                    $tagMap = $pool.Tags
                }
            }

            "Alarm" {
                $response = Invoke-PlatformCleanupOptionalRead `
                    -Config $Config -CommandArgs @(
                        "cloudwatch", "describe-alarms",
                        "--alarm-names", $item.Identifier,
                        "--alarm-types", "MetricAlarm", "CompositeAlarm"
                    )

                if (@(
                    $response.CompositeAlarms |
                        Where-Object { $null -ne $_ }
                ).Count -gt 0) {
                    throw "Unexpected composite alarm in cleanup scope."
                }

                $matches = @(
                    $response.MetricAlarms |
                        Where-Object { $_.AlarmName -ceq $item.Name }
                )

                if ($matches.Count -gt 1) {
                    throw "Ambiguous cleanup alarm response."
                }

                if ($matches.Count -eq 1) {
                    $value = [PSCustomObject]@{
                        Name = $matches[0].AlarmName
                        Arn = $matches[0].AlarmArn
                        Status = $matches[0].StateValue
                    }

                    $tags = Invoke-PlatformCleanupOptionalRead `
                        -Config $Config -CommandArgs @(
                            "cloudwatch", "list-tags-for-resource",
                            "--resource-arn", $item.Arn
                        )

                    $tagMap = Convert-PlatformCleanupTagList -Tags @($tags.Tags)
                }
            }

            "LogGroup" {
                $response = Invoke-PlatformCleanupOptionalRead `
                    -Config $Config -CommandArgs @(
                        "logs", "describe-log-groups",
                        "--log-group-name-prefix", $item.Identifier,
                        "--no-include-linked-accounts"
                    )

                if ($response.nextToken) {
                    throw "Incomplete log group listing during cleanup inspection."
                }

                $matches = @(
                    $response.logGroups |
                        Where-Object { $_.logGroupName -ceq $item.Name }
                )

                if ($matches.Count -gt 1) {
                    throw "Ambiguous cleanup log group response."
                }

                if ($matches.Count -eq 1) {
                    $log = $matches[0]
                    $actualArn = [string]$log.arn

                    if ($actualArn -ceq "$($item.Arn):*") {
                        $actualArn = $item.Arn
                    }

                    $value = [PSCustomObject]@{
                        Name = $log.logGroupName
                        Arn = $actualArn
                        Status = "FOUND"
                    }

                    $protected = $log.deletionProtectionEnabled -eq $true

                    $tags = Invoke-PlatformCleanupOptionalRead `
                        -Config $Config -CommandArgs @(
                            "logs", "list-tags-for-resource",
                            "--resource-arn", $item.Arn
                        )

                    $tagMap = $tags.tags
                }
            }
        }

        if ($null -eq $value) {
            $reports += [PSCustomObject]@{
                Candidate = $item
                Kind = $item.Kind
                Name = $item.Name
                Exists = $false
                Status = "MISSING"
                Protected = $false
                TimeoutSeconds = 0
            }

            continue
        }

        if (
            $value.Name -cne $item.Name -or
            $value.Arn -cne $item.Arn
        ) {
            throw "Live cleanup service identity differs: $($item.Name)"
        }

        Assert-PlatformTagMap -Config $Config `
            -TagMap $tagMap -Resource $item.Name

        $reports += [PSCustomObject]@{
            Candidate = $item
            Kind = $item.Kind
            Name = $item.Name
            Exists = $true
            Status = [string]$value.Status
            Protected = $protected
            TimeoutSeconds = 0
        }
    }

    return $reports
}
function Get-PlatformCleanupInspection {
    param(
        [object]$Config,
        [object]$State
    )

    $manifest = @(Get-PlatformCleanupManifest -Config $Config -State $State)

    Assert-PlatformAccount -Config $Config | Out-Null

    $scheduler = Get-PlatformCleanupScheduleInspection `
        -Config $Config -State $State

    $reports = @(
        Get-PlatformCleanupCoreInspection -Config $Config -State $State
    ) + @(
        Get-PlatformCleanupServiceInspection -Config $Config -State $State
    )

    foreach ($item in @(
        $manifest |
            Where-Object { $_.Kind -cin @("ScheduleGroup", "Schedule") }
    )) {
        $exists = $false
        $status = "MISSING"

        if ($item.Kind -ceq "ScheduleGroup") {
            $exists = $scheduler.GroupExists -eq $true

            if ($exists) {
                $status = "ACTIVE"
            }
        }
        else {
            $matches = @(
                $scheduler.Schedules |
                    Where-Object {
                        $_.Kind -ceq "RecoverySchedule" -and
                        $_.Name -ceq $item.Name -and
                        $_.Arn -ceq $item.Arn
                    }
            )

            if ($matches.Count -gt 1) {
                throw "Ambiguous recovery schedule inspection."
            }

            if ($matches.Count -eq 1) {
                $exists = $true
                $status = $matches[0].State
            }
        }

        $reports += [PSCustomObject]@{
            Candidate = $item
            Kind = $item.Kind
            Name = $item.Name
            Exists = $exists
            Status = $status
            Protected = $false
            TimeoutSeconds = 0
        }
    }

    Assert-PlatformStringSet `
        -Actual @($reports | ForEach-Object { $_.Candidate.StateKey }) `
        -Expected @($manifest | ForEach-Object { $_.StateKey }) `
        -Label "Cleanup inspection coverage"

    foreach ($report in $reports) {
        $expected = @(
            $manifest |
                Where-Object {
                    $_.StateKey -ceq $report.Candidate.StateKey
                }
        )

        if ($expected.Count -ne 1) {
            throw "Invalid cleanup inspection candidate."
        }

        foreach ($field in @(
            "StateKey", "Kind", "Name", "Identifier",
            "Arn", "ParentArn", "GroupName"
        )) {
            if ($report.Candidate.$field -cne $expected[0].$field) {
                throw "Cleanup inspection candidate identity differs."
            }
        }

        if (
            $report.Kind -cne $expected[0].Kind -or
            $report.Name -cne $expected[0].Name -or
            $report.Exists -isnot [bool] -or
            $report.Protected -isnot [bool]
        ) {
            throw "Invalid cleanup inspection report."
        }
    }

    return [PSCustomObject]@{
        SchemaVersion = 1
        AccountId = $Config.expectedAccountId
        Region = $Config.region
        CheckedAt = [DateTimeOffset]::UtcNow.ToString("o")
        Scope = "RECORDED_RESOURCES_AND_OWNED_GROUP_SCHEDULES"
        ManifestCount = $manifest.Count
        Resources = @($reports | Sort-Object Kind, Name)
        Schedules = @($scheduler.Schedules)
        DynamicScheduleCount = @(
            $scheduler.Schedules |
                Where-Object { $_.Kind -ceq "JobSchedule" }
        ).Count
        ProtectedCount = @(
            $reports | Where-Object { $_.Protected }
        ).Count
    }
}
