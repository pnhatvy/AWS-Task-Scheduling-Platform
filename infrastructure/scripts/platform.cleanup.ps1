function Get-PlatformCleanupManifest {
    param(
        [object]$Config,
        [object]$State
    )

    Assert-PlatformConfig -Config $Config

    if (
        $State.schemaVersion -ne 1 -or
        $State.accountId -cne $Config.expectedAccountId -or
        $State.region -cne $Config.region -or
        $State.project -cne $Config.project -or
        $State.owner -cne $Config.owner -or
        $null -eq $State.resources
    ) {
        throw "Cleanup state does not match the configured environment."
    }

    $expectedConfig = ConvertTo-Json -InputObject $Config -Depth 32 -Compress
    $recordedConfig = ConvertTo-Json `
        -InputObject $State.configuration -Depth 32 -Compress

    if ($expectedConfig -cne $recordedConfig) {
        throw "Cleanup state configuration differs."
    }

    $region = [string]$Config.region
    $accountId = [string]$Config.expectedAccountId
    $resources = $Config.resources

    $specs = @(
        @{
            Key = "JobsTable"
            Kind = "Table"
            Name = $resources.jobsTable
            Arn = "arn:aws:dynamodb:${region}:${accountId}:table/$($resources.jobsTable)"
        }
        @{
            Key = "ExecutionsTable"
            Kind = "Table"
            Name = $resources.executionsTable
            Arn = "arn:aws:dynamodb:${region}:${accountId}:table/$($resources.executionsTable)"
        }
        @{
            Key = "Queue"
            Kind = "Queue"
            Name = $resources.queueName
            Arn = "arn:aws:sqs:${region}:${accountId}:$($resources.queueName)"
        }
        @{
            Key = "ScheduleGroup"
            Kind = "ScheduleGroup"
            Name = $resources.scheduleGroup
            Arn = "arn:aws:scheduler:${region}:${accountId}:schedule-group/$($resources.scheduleGroup)"
        }
        @{
            Key = "RecoverySchedule"
            Kind = "Schedule"
            Name = $resources.recoverySchedule
            Arn = "arn:aws:scheduler:${region}:${accountId}:schedule/$($resources.scheduleGroup)/$($resources.recoverySchedule)"
        }
        @{
            Key = "Alarm-WorkerErrors"
            Kind = "Alarm"
            Name = $resources.workerErrorAlarm
            Arn = "arn:aws:cloudwatch:${region}:${accountId}:alarm:$($resources.workerErrorAlarm)"
        }
        @{
            Key = "Alarm-DlqVisible"
            Kind = "Alarm"
            Name = $resources.dlqVisibleAlarm
            Arn = "arn:aws:cloudwatch:${region}:${accountId}:alarm:$($resources.dlqVisibleAlarm)"
        }
    )

    foreach ($definition in $Config.functions) {
        $specs += @{
            Key = "Lambda-$($definition.source)"
            Kind = "Lambda"
            Name = $definition.name
            Arn = "arn:aws:lambda:${region}:${accountId}:function:$($definition.name)"
        }

        $logName = "/aws/lambda/$($definition.name)"

        $specs += @{
            Key = "LogGroup-$($definition.name)"
            Kind = "LogGroup"
            Name = $logName
            Arn = "arn:aws:logs:${region}:${accountId}:log-group:$logName"
        }
    }

    $allowedKeys = @($specs | ForEach-Object { $_.Key }) + @(
        "DemoApi", "ManagementApi",
        "UserPool", "UserPoolClient", "CognitoDomain"
    )

    foreach ($property in $State.resources.PSObject.Properties) {
        if ($allowedKeys -cnotcontains $property.Name) {
            throw "Unsupported deployment resource key: $($property.Name)"
        }
    }

    $items = @()

    foreach ($spec in $specs) {
        $property = $State.resources.PSObject.Properties[$spec.Key]

        if ($null -eq $property) {
            continue
        }

        $record = $property.Value

        if (
            $record.Name -cne $spec.Name -or
            $record.Arn -cne $spec.Arn
        ) {
            throw "Cleanup record identity differs: $($spec.Key)"
        }

        $identifier = [string]$spec.Name
        $groupName = $null

        if ($spec.Kind -ceq "Queue") {
            $identifier = "https://sqs.${region}.amazonaws.com/$accountId/$($spec.Name)"

            if ($record.Url -cne $identifier) {
                throw "Cleanup queue URL differs."
            }
        }

        if ($spec.Kind -ceq "Schedule") {
            $groupName = [string]$resources.scheduleGroup

            if ($record.GroupName -cne $groupName) {
                throw "Cleanup recovery schedule group differs."
            }
        }

        $items += [PSCustomObject]@{
            StateKey = $spec.Key
            Kind = $spec.Kind
            Name = $spec.Name
            Identifier = $identifier
            Arn = $spec.Arn
            ParentArn = $null
            GroupName = $groupName
        }
    }

    foreach ($apiSpec in @(
        @{ Key = "DemoApi"; Name = $resources.demoApiName }
        @{ Key = "ManagementApi"; Name = $resources.managementApiName }
    )) {
        $property = $State.resources.PSObject.Properties[$apiSpec.Key]

        if ($null -eq $property) {
            continue
        }

        $record = $property.Value
        $apiId = [string]$record.Id

        if ($apiId -cnotmatch '^[a-z0-9]{1,64}$') {
            throw "Invalid recorded cleanup API ID."
        }

        $apiArn = "arn:aws:apigateway:${region}::/apis/$apiId"

        if (
            $record.Name -cne $apiSpec.Name -or
            $record.Arn -cne $apiArn
        ) {
            throw "Cleanup API record identity differs."
        }

        $items += [PSCustomObject]@{
            StateKey = $apiSpec.Key
            Kind = "HttpApi"
            Name = $apiSpec.Name
            Identifier = $apiId
            Arn = $apiArn
            ParentArn = $null
            GroupName = $null
        }
    }

    $poolProperty = $State.resources.PSObject.Properties["UserPool"]
    $clientProperty = $State.resources.PSObject.Properties["UserPoolClient"]
    $domainProperty = $State.resources.PSObject.Properties["CognitoDomain"]

    if ($null -eq $poolProperty) {
        if ($null -ne $clientProperty -or $null -ne $domainProperty) {
            throw "Cognito child record exists without its pool record."
        }
    }
    else {
        $pool = $poolProperty.Value
        $poolId = [string]$pool.Id
        $poolPattern = "^" + [regex]::Escape($region) + "_[A-Za-z0-9]+$"

        if ($poolId -cnotmatch $poolPattern) {
            throw "Invalid recorded cleanup pool ID."
        }

        $poolArn = "arn:aws:cognito-idp:${region}:${accountId}:userpool/$poolId"

        if (
            $pool.Name -cne $resources.userPoolName -or
            $pool.Arn -cne $poolArn
        ) {
            throw "Cleanup pool record identity differs."
        }

        $items += [PSCustomObject]@{
            StateKey = "UserPool"
            Kind = "UserPool"
            Name = $resources.userPoolName
            Identifier = $poolId
            Arn = $poolArn
            ParentArn = $null
            GroupName = $null
        }

        if ($null -ne $clientProperty) {
            $client = $clientProperty.Value

            if (
                $client.Name -cne $resources.userPoolClientName -or
                $client.PoolId -cne $poolId -or
                [string]$client.Id -cnotmatch '^[A-Za-z0-9]{1,128}$'
            ) {
                throw "Cleanup client record identity differs."
            }
        }

        if ($null -ne $domainProperty) {
            $domain = $domainProperty.Value
            $suffix = $poolId.Split("_")[-1].ToLowerInvariant()
            $domainName = "$($resources.cognitoDomainPrefix)-$suffix"
            $domainUrl = "https://$domainName.auth.${region}.amazoncognito.com"

            if (
                $domain.Name -cne $domainName -or
                $domain.PoolId -cne $poolId -or
                $domain.Url -cne $domainUrl
            ) {
                throw "Cleanup domain record identity differs."
            }

            $items += [PSCustomObject]@{
                StateKey = "CognitoDomain"
                Kind = "CognitoDomain"
                Name = $domainName
                Identifier = $domainName
                Arn = $null
                ParentArn = $poolArn
                GroupName = $null
            }
        }
    }

    return $items | Sort-Object Kind, Name
}