function Assert-PlatformVerifiedTable {
    param(
        [object]$Config,

        [ValidateSet("Jobs", "Executions")]
        [string]$Kind,

        [object]$Actual
    )

    Assert-PlatformConfig -Config $Config

    if ($Kind -ieq "Jobs") {
        $tableName = $Config.resources.jobsTable
        $expectedKeys = @("HASH:jobId")
        $expectedAttributes = @("jobId:S", "status:S", "updatedAt:S")
    }
    else {
        $tableName = $Config.resources.executionsTable
        $expectedKeys = @("HASH:jobId", "RANGE:executionKey")
        $expectedAttributes = @("jobId:S", "executionKey:S")
    }

    $expectedArn = "arn:aws:dynamodb:{0}:{1}:table/{2}" -f (
        $Config.region,
        $Config.expectedAccountId,
        $tableName
    )

    if (
        $Actual.TableName -cne $tableName -or
        $Actual.TableArn -cne $expectedArn -or
        $Actual.TableStatus -cne "ACTIVE" -or
        $Actual.BillingModeSummary.BillingMode -cne "PAY_PER_REQUEST"
    ) {
        throw "Table identity, status or billing mode differs: $tableName"
    }

    Assert-PlatformStringSet -Actual @(
        $Actual.KeySchema |
            ForEach-Object { "$($_.KeyType):$($_.AttributeName)" }
    ) -Expected $expectedKeys -Label "$tableName primary key"

    Assert-PlatformStringSet -Actual @(
        $Actual.AttributeDefinitions |
            ForEach-Object { "$($_.AttributeName):$($_.AttributeType)" }
    ) -Expected $expectedAttributes -Label "$tableName attributes"

    $localIndexes = @(
        $Actual.LocalSecondaryIndexes |
            Where-Object { $null -ne $_ }
    )

    if ($localIndexes.Count -ne 0) {
        throw "Unexpected local secondary index: $tableName"
    }

    $globalIndexes = @(
        $Actual.GlobalSecondaryIndexes |
            Where-Object { $null -ne $_ }
    )

    if ($Kind -ieq "Executions") {
        if ($globalIndexes.Count -ne 0) {
            throw "Unexpected execution table GSI."
        }

        return
    }

    if ($globalIndexes.Count -ne 1) {
        throw "Expected exactly one Jobs recovery GSI."
    }

    $index = $globalIndexes[0]
    $expectedIndexArn = "$expectedArn/index/$($Config.resources.recoveryIndex)"

    if (
        $index.IndexName -cne $Config.resources.recoveryIndex -or
        $index.IndexArn -cne $expectedIndexArn -or
        $index.IndexStatus -cne "ACTIVE" -or
        $index.Backfilling -eq $true -or
        $index.Projection.ProjectionType -cne "KEYS_ONLY"
    ) {
        throw "Recovery GSI identity, readiness or projection differs."
    }

    Assert-PlatformStringSet -Actual @(
        $index.KeySchema |
            ForEach-Object { "$($_.KeyType):$($_.AttributeName)" }
    ) -Expected @("HASH:status", "RANGE:updatedAt") `
        -Label "Recovery GSI key"

    Assert-PlatformStringSet `
        -Actual @($index.Projection.NonKeyAttributes) `
        -Expected @() -Label "Recovery GSI non-key attributes"
}

function Assert-PlatformVerifiedQueue {
    param(
        [object]$Config,
        [object]$Actual
    )

    Assert-PlatformConfig -Config $Config

    $expected = @{
        QueueArn = "arn:aws:sqs:{0}:{1}:{2}" -f (
            $Config.region,
            $Config.expectedAccountId,
            $Config.resources.queueName
        )
        VisibilityTimeout = "30"
        MessageRetentionPeriod = "345600"
        DelaySeconds = "0"
        ReceiveMessageWaitTimeSeconds = "0"
        SqsManagedSseEnabled = "true"
    }

    foreach ($field in $expected.Keys) {
        if ($Actual.$field -cne $expected[$field]) {
            throw "Queue attribute differs: $field"
        }
    }

    if (
        ($Actual.FifoQueue -and $Actual.FifoQueue -cne "false") -or
        $Actual.KmsMasterKeyId -or
        $Actual.RedrivePolicy
    ) {
        throw "Unexpected DLQ type, encryption or redrive configuration."
    }
}

function Assert-PlatformVerifiedScheduleGroup {
    param(
        [object]$Config,
        [object]$Actual
    )

    Assert-PlatformConfig -Config $Config

    $expectedArn = "arn:aws:scheduler:{0}:{1}:schedule-group/{2}" -f (
        $Config.region,
        $Config.expectedAccountId,
        $Config.resources.scheduleGroup
    )

    if (
        $Actual.Name -cne $Config.resources.scheduleGroup -or
        $Actual.Arn -cne $expectedArn -or
        $Actual.State -cne "ACTIVE"
    ) {
        throw "Scheduler group identity or state differs."
    }
}
function Assert-PlatformVerifiedLambda {
    param(
        [object]$Config,
        [object]$State,
        [object]$Definition,
        [object]$Actual
    )

    Assert-PlatformConfig -Config $Config

    $stateKey = "Lambda-$($Definition.source)"
    $record = $State.resources.PSObject.Properties[$stateKey]

    if (
        $null -eq $record -or
        $record.Value.Name -cne $Definition.name -or
        [string]::IsNullOrWhiteSpace($record.Value.CodeSha256)
    ) {
        throw "Missing or invalid Lambda deployment record: $stateKey"
    }

    if (
        $Definition.source -in @("worker", "job-api", "activation-recovery") -and
        [string]::IsNullOrWhiteSpace($State.resources.DemoApi.Endpoint)
    ) {
        throw "Verified Demo API endpoint is required."
    }

    $roleArn = "arn:aws:iam::{0}:role/{1}" -f (
        $Config.expectedAccountId,
        $Config.labRoleName
    )

    $variables = Get-PlatformComputeEnvironment `
        -Config $Config -State $State `
        -Definition $Definition -RoleArn $roleArn

    Assert-PlatformComputeMetadata -Config $Config `
        -Definition $Definition -Metadata $Actual `
        -Variables $variables -RoleArn $roleArn `
        -CheckEnvironmentValues

    Assert-PlatformStringSet -Actual @($Actual.EnvironmentKeys) `
        -Expected @($variables.Keys) `
        -Label "$($Definition.name) environment keys"

    if (
        $Actual.Arn -cne $record.Value.Arn -or
        $Actual.CodeSha256 -cne $record.Value.CodeSha256 -or
        $Actual.Memory -ne $Definition.memoryMB -or
        $Actual.Timeout -ne $Definition.timeoutSeconds -or
        $Actual.State -cne "Active" -or
        $Actual.Update -cne "Successful"
    ) {
        throw "Lambda package, sizing or readiness differs: $($Definition.name)"
    }
}

function Assert-PlatformVerifiedUserPool {
    param(
        [object]$Config,
        [object]$State,
        [object]$Actual
    )

    Assert-PlatformConfig -Config $Config

    $poolId = [string]$State.resources.UserPool.Id
    $poolPattern = "^" + [regex]::Escape($Config.region) + "_[A-Za-z0-9]+$"

    if ($poolId -cnotmatch $poolPattern) {
        throw "Invalid recorded Cognito pool ID."
    }

    $expectedArn = "arn:aws:cognito-idp:{0}:{1}:userpool/{2}" -f (
        $Config.region,
        $Config.expectedAccountId,
        $poolId
    )

    $expectedIssuer = "https://cognito-idp.{0}.amazonaws.com/{1}" -f (
        $Config.region,
        $poolId
    )

    if (
        $State.resources.UserPool.Name -cne $Config.resources.userPoolName -or
        $State.resources.UserPool.Arn -cne $expectedArn -or
        $State.resources.UserPool.Issuer -cne $expectedIssuer -or
        $Actual.Id -cne $poolId -or
        $Actual.Arn -cne $expectedArn -or
        $Actual.Name -cne $Config.resources.userPoolName -or
        $Actual.UserPoolTier -cne "LITE" -or
        $Actual.MfaConfiguration -cne "OFF" -or
        $Actual.DeletionProtection -cne "INACTIVE" -or
        $Actual.AdminCreateUserConfig.AllowAdminCreateUserOnly -ne $true -or
        $Actual.CustomDomain
    ) {
        throw "Cognito pool identity or configuration differs."
    }

    Assert-PlatformTagMap -Config $Config `
        -TagMap $Actual.UserPoolTags -Resource $Actual.Name
}

function Assert-PlatformVerifiedCognitoDomain {
    param(
        [object]$Config,
        [object]$State,
        [object]$Actual
    )

    $poolId = [string]$State.resources.UserPool.Id
    $poolPattern = "^" + [regex]::Escape($Config.region) + "_[A-Za-z0-9]+$"

    if ($poolId -cnotmatch $poolPattern) {
        throw "Invalid recorded Cognito pool ID."
    }

    $suffix = $poolId.Split("_")[-1].ToLowerInvariant()
    $expectedName = "$($Config.resources.cognitoDomainPrefix)-$suffix"
    $expectedUrl = "https://$expectedName.auth.$($Config.region).amazoncognito.com"
    $record = $State.resources.CognitoDomain

    if (
        $record.Name -cne $expectedName -or
        $record.PoolId -cne $poolId -or
        $record.Url -cne $expectedUrl -or
        $Actual.UserPoolId -cne $poolId -or
        $Actual.AWSAccountId -cne $Config.expectedAccountId -or
        $Actual.Status -cne "ACTIVE" -or
        $Actual.ManagedLoginVersion -ne 1
    ) {
        throw "Cognito domain identity, readiness or login version differs."
    }
}
function Convert-PlatformVerificationTags {
    param([object[]]$Tags)

    $tagMap = @{}

    foreach ($tag in $Tags) {
        if ($null -ne $tag) {
            $tagMap[$tag.Key] = $tag.Value
        }
    }

    return $tagMap
}

function Invoke-PlatformVerificationCheck {
    param(
        [object]$Results,
        [string]$Label,
        [scriptblock]$Action
    )

    try {
        & $Action | Out-Null
        $Results.Passed++
        Write-Host "[PASS] $Label"
    }
    catch {
        $Results.Failed++
        Write-Host "[FAIL] ${Label}: $($_.Exception.Message)"
    }
}

function Assert-PlatformVerifiedHttpApi {
    param(
        [object]$Config,
        [object]$State,

        [ValidateSet("Demo", "Management")]
        [string]$Kind
    )

    $definition = Get-PlatformApiDefinition -Config $Config -Kind $Kind
    $stateKey = "$($definition.Kind)Api"
    $property = $State.resources.PSObject.Properties[$stateKey]

    if ($null -eq $property) {
        throw "Missing API deployment record: $stateKey"
    }

    $record = $property.Value
    $apiId = [string]$record.Id

    Assert-PlatformApiIdentifier -Value $apiId -Label "ApiId"

    $expectedArn = "arn:aws:apigateway:$($Config.region)::/apis/$apiId"

    Assert-PlatformMonitoringRecord -State $State `
        -Key $stateKey -Name $definition.Name `
        -Arn $expectedArn -Required

    $api = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "apigatewayv2", "get-api", "--api-id", $apiId
    )

    $expectedApi = New-PlatformHttpApiRequest -Config $Config -Kind $Kind
    Assert-PlatformHttpApi -Config $Config -Expected $expectedApi -Actual $api

    if ($record.Endpoint -cne $api.ApiEndpoint) {
        throw "Recorded API endpoint differs."
    }

    $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "apigatewayv2", "get-authorizers", "--api-id", $apiId
    )

    $authorizers = @(
        $response.Items | Where-Object { $null -ne $_ }
    )

    $authorizerId = $null

    if ($Kind -ieq "Management") {
        $expectedAuthorizer = New-PlatformJwtAuthorizerRequest `
            -Config $Config -ApiId $apiId `
            -PoolId $State.resources.UserPool.Id `
            -ClientId $State.resources.UserPoolClient.Id

        if ($authorizers.Count -ne 1) {
            throw "Expected exactly one Management JWT authorizer."
        }

        $authorizer = $authorizers[0]
        $authorizerId = [string]$record.AuthorizerId

        Assert-PlatformApiIdentifier `
            -Value $authorizerId -Label "AuthorizerId"

        if (
            $authorizer.AuthorizerId -cne $authorizerId -or
            $authorizer.Name -cne $expectedAuthorizer.Name -or
            $authorizer.AuthorizerType -cne "JWT" -or
            $authorizer.JwtConfiguration.Issuer -cne
                $expectedAuthorizer.JwtConfiguration.Issuer
        ) {
            throw "Management JWT authorizer differs."
        }

        Assert-PlatformStringSet -Actual @($authorizer.IdentitySource) `
            -Expected @($expectedAuthorizer.IdentitySource) `
            -Label "JWT identity source"

        Assert-PlatformStringSet -Actual @($authorizer.JwtConfiguration.Audience) `
            -Expected @($expectedAuthorizer.JwtConfiguration.Audience) `
            -Label "JWT audience"
    }
    elseif ($authorizers.Count -ne 0) {
        throw "Unexpected Demo API authorizer."
    }

    $sources = @(
        $definition.Routes |
            ForEach-Object { $_.Source } |
            Select-Object -Unique
    )

    $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "apigatewayv2", "get-integrations", "--api-id", $apiId
    )

    $integrations = @(
        $response.Items | Where-Object { $null -ne $_ }
    )

    if ($integrations.Count -ne $sources.Count) {
        throw "API integration count differs."
    }

    $integrationIds = @{}

    foreach ($source in $sources) {
        $lambdaProperty = $State.resources.PSObject.Properties["Lambda-$source"]

        if ($null -eq $lambdaProperty) {
            throw "Missing Lambda deployment record: $source"
        }

        $functionArn = [string]$lambdaProperty.Value.Arn

        $expectedIntegration = New-PlatformApiIntegrationRequest `
            -Config $Config -ApiId $apiId `
            -Source $source -FunctionArn $functionArn

        $matches = @(
            $integrations |
                Where-Object { $_.IntegrationUri -ceq $functionArn }
        )

        if ($matches.Count -ne 1) {
            throw "Expected one integration for Lambda: $source"
        }

        Assert-PlatformApiIntegration `
            -Expected $expectedIntegration -Actual $matches[0]

        $integrationIds[$source] = $matches[0].IntegrationId

        $expectedPermission = Get-PlatformApiPermissionRequests `
            -Config $Config -Kind $Kind -ApiId $apiId `
            -Source $source -FunctionArn $functionArn

        $policyResponse = Get-PlatformLambdaPolicyOrNull `
            -Config $Config -FunctionArn $functionArn

        if ($null -eq $policyResponse) {
            throw "Missing API invoke permission: $source"
        }

        $policy = ConvertFrom-Json `
            -InputObject $policyResponse.Policy -ErrorAction Stop

        Assert-PlatformApiInvokePolicy `
            -Expected $expectedPermission -Policy $policy
    }

    $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "apigatewayv2", "get-routes", "--api-id", $apiId
    )

    $routes = @(
        $response.Items | Where-Object { $null -ne $_ }
    )

    Assert-PlatformStringSet `
        -Actual @($routes | ForEach-Object { $_.RouteKey }) `
        -Expected @($definition.Routes | ForEach-Object { $_.RouteKey }) `
        -Label "$Kind API routes"

    foreach ($routeDefinition in $definition.Routes) {
        $matches = @(
            $routes |
                Where-Object { $_.RouteKey -ceq $routeDefinition.RouteKey }
        )

        if ($matches.Count -ne 1) {
            throw "Expected one route: $($routeDefinition.RouteKey)"
        }

        $expectedRoute = New-PlatformApiRouteRequest `
            -Config $Config -Kind $Kind -ApiId $apiId `
            -RouteKey $routeDefinition.RouteKey `
            -IntegrationId $integrationIds[$routeDefinition.Source] `
            -AuthorizerId $authorizerId

        Assert-PlatformApiRoute -Expected $expectedRoute -Actual $matches[0]
    }

    $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "apigatewayv2", "get-stages", "--api-id", $apiId
    )

    Assert-PlatformStringSet `
        -Actual @($response.Items | ForEach-Object { $_.StageName }) `
        -Expected @('$default') -Label "$Kind API stages"

    $stage = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "apigatewayv2", "get-stage",
        "--api-id", $apiId, "--stage-name", '$default'
    )

    if ($stage.StageName -cne '$default' -or $stage.AutoDeploy -ne $true) {
        throw "API default stage configuration differs."
    }

    Assert-PlatformTagMap -Config $Config `
        -TagMap $stage.Tags -Resource "$Kind API stage"
}

function Invoke-PlatformVerification {
    param([object]$Config)

    Assert-PlatformConfig -Config $Config
    $state = Get-PlatformDeploymentState -Config $Config

    foreach ($phase in @("Data", "ComputeBootstrap", "Auth", "Api", "Monitoring")) {
        if (@($state.completedPhases) -cnotcontains $phase) {
            throw "Required deployment phase is incomplete: $phase"
        }
    }

    Assert-PlatformAccount -Config $Config | Out-Null

    $results = [PSCustomObject]@{ Passed = 0; Failed = 0 }
    $region = [string]$Config.region
    $accountId = [string]$Config.expectedAccountId

    foreach ($kind in @("Jobs", "Executions")) {
        if ($kind -ceq "Jobs") {
            $tableName = [string]$Config.resources.jobsTable
            $tableKey = "JobsTable"
        }
        else {
            $tableName = [string]$Config.resources.executionsTable
            $tableKey = "ExecutionsTable"
        }

        Invoke-PlatformVerificationCheck -Results $results `
            -Label "DynamoDB: $tableName" -Action {
                $tableArn = "arn:aws:dynamodb:${region}:${accountId}:table/$tableName"

                Assert-PlatformMonitoringRecord -State $state `
                    -Key $tableKey -Name $tableName -Arn $tableArn -Required

                $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                    "dynamodb", "describe-table", "--table-name", $tableName
                )

                Assert-PlatformVerifiedTable `
                    -Config $Config -Kind $kind -Actual $response.Table

                $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                    "dynamodb", "list-tags-of-resource",
                    "--resource-arn", $tableArn
                )

                Assert-PlatformTagMap -Config $Config `
                    -TagMap (Convert-PlatformVerificationTags -Tags @($tags.Tags)) `
                    -Resource $tableName
            }
    }

    Invoke-PlatformVerificationCheck -Results $results -Label "Project DLQ" -Action {
        $queueName = [string]$Config.resources.queueName
        $queueArn = "arn:aws:sqs:${region}:${accountId}:$queueName"
        $queueUrl = "https://sqs.${region}.amazonaws.com/$accountId/$queueName"

        Assert-PlatformMonitoringRecord -State $state `
            -Key "Queue" -Name $queueName -Arn $queueArn -Required

        if ($state.resources.Queue.Url -cne $queueUrl) {
            throw "Recorded queue URL differs."
        }

        $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "sqs", "get-queue-attributes",
            "--queue-url", $queueUrl, "--attribute-names", "All"
        )

        Assert-PlatformVerifiedQueue -Config $Config -Actual $response.Attributes

        $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "sqs", "list-queue-tags", "--queue-url", $queueUrl
        )

        Assert-PlatformTagMap -Config $Config `
            -TagMap $tags.Tags -Resource $queueName
    }

    Invoke-PlatformVerificationCheck -Results $results `
        -Label "Scheduler group" -Action {
            $groupName = [string]$Config.resources.scheduleGroup
            $groupArn = "arn:aws:scheduler:${region}:${accountId}:schedule-group/$groupName"

            Assert-PlatformMonitoringRecord -State $state `
                -Key "ScheduleGroup" -Name $groupName -Arn $groupArn -Required

            $response = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "scheduler", "get-schedule-group", "--name", $groupName
            )

            Assert-PlatformVerifiedScheduleGroup -Config $Config -Actual $response

            $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "scheduler", "list-tags-for-resource", "--resource-arn", $groupArn
            )

            Assert-PlatformTagMap -Config $Config `
                -TagMap (Convert-PlatformVerificationTags -Tags @($tags.Tags)) `
                -Resource $groupName
        }

    foreach ($definition in $Config.functions) {
        Invoke-PlatformVerificationCheck -Results $results `
            -Label "Lambda: $($definition.name)" -Action {
                $roleArn = "arn:aws:iam::${accountId}:role/$($Config.labRoleName)"

                $variables = Get-PlatformComputeEnvironment `
                    -Config $Config -State $state `
                    -Definition $definition -RoleArn $roleArn

                $metadata = Get-PlatformComputeMetadata `
                    -Config $Config -Name $definition.name `
                    -VariableNames @($variables.Keys)

                Assert-PlatformVerifiedLambda -Config $Config `
                    -State $state -Definition $definition -Actual $metadata

                $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                    "lambda", "list-tags", "--resource", $metadata.Arn
                )

                Assert-PlatformTagMap -Config $Config `
                    -TagMap $tags.Tags -Resource $definition.name
            }
    }

    Invoke-PlatformVerificationCheck -Results $results `
        -Label "Cognito pool, client and domain" -Action {
            $poolId = [string]$state.resources.UserPool.Id
            $clientId = [string]$state.resources.UserPoolClient.Id
            $poolPattern = "^" + [regex]::Escape($region) + "_[A-Za-z0-9]+$"

            if (
                $poolId -cnotmatch $poolPattern -or
                $clientId -cnotmatch '^[A-Za-z0-9]{1,128}$' -or
                $state.resources.UserPoolClient.Name -cne
                    $Config.resources.userPoolClientName -or
                $state.resources.UserPoolClient.PoolId -cne $poolId -or
                $state.resources.UserPoolClient.UiInitialized -ne $true
            ) {
                throw "Cognito deployment state is incomplete or invalid."
            }

            $poolQuery = 'UserPool.{Id:Id,Arn:Arn,Name:Name,UserPoolTier:UserPoolTier,MfaConfiguration:MfaConfiguration,DeletionProtection:DeletionProtection,AdminCreateUserConfig:AdminCreateUserConfig,CustomDomain:CustomDomain,UserPoolTags:UserPoolTags}'

            $pool = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "cognito-idp", "describe-user-pool",
                "--user-pool-id", $poolId, "--query", $poolQuery
            )

            Assert-PlatformVerifiedUserPool -Config $Config `
                -State $state -Actual $pool

            $client = Get-PlatformCognitoClient `
                -Config $Config -PoolId $poolId -ClientId $clientId

            if ($client.Id -cne $clientId) {
                throw "Cognito client ID differs."
            }

            Assert-PlatformCognitoClient `
                -Config $Config -PoolId $poolId -Actual $client

            $suffix = $poolId.Split("_")[-1].ToLowerInvariant()
            $domainName = "$($Config.resources.cognitoDomainPrefix)-$suffix"

            $domain = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "cognito-idp", "describe-user-pool-domain",
                "--domain", $domainName,
                "--query",
                "DomainDescription.{UserPoolId:UserPoolId,AWSAccountId:AWSAccountId,Status:Status,ManagedLoginVersion:ManagedLoginVersion}"
            )

            Assert-PlatformVerifiedCognitoDomain -Config $Config `
                -State $state -Actual $domain
        }

    foreach ($kind in @("Demo", "Management")) {
        Invoke-PlatformVerificationCheck -Results $results `
            -Label "$kind API configuration and invoke permissions" -Action {
                Assert-PlatformVerifiedHttpApi `
                    -Config $Config -State $state -Kind $kind
            }
    }

    foreach ($logDefinition in @(Get-PlatformLogGroupDefinitions -Config $Config)) {
        Invoke-PlatformVerificationCheck -Results $results `
            -Label "Log retention: $($logDefinition.Name)" -Action {
                $logArn = "arn:aws:logs:${region}:${accountId}:log-group:$($logDefinition.Name)"
                $logKey = "LogGroup-" + $logDefinition.Name.Substring(
                    "/aws/lambda/".Length
                )

                Assert-PlatformMonitoringRecord -State $state `
                    -Key $logKey -Name $logDefinition.Name -Arn $logArn -Required

                $actualLog = Get-PlatformMonitoringLogGroup `
                    -Config $Config -Name $logDefinition.Name

                Assert-PlatformMonitoringLogGroup -Config $Config `
                    -Definition $logDefinition -Actual $actualLog
            }
    }

    foreach ($kind in @("WorkerErrors", "DlqVisible")) {
        Invoke-PlatformVerificationCheck -Results $results `
            -Label "Alarm configuration: $kind" -Action {
                $expected = New-PlatformAlarmRequest -Config $Config -Kind $kind
                $alarmArn = "arn:aws:cloudwatch:${region}:${accountId}:alarm:$($expected.AlarmName)"

                Assert-PlatformMonitoringRecord -State $state `
                    -Key "Alarm-$kind" -Name $expected.AlarmName `
                    -Arn $alarmArn -Required

                $actual = Get-PlatformMonitoringAlarm `
                    -Config $Config -Name $expected.AlarmName

                Assert-PlatformMonitoringAlarm `
                    -Config $Config -Expected $expected -Actual $actual

                Assert-PlatformMonitoringAlarmTags -Config $Config -Arn $alarmArn

                Write-Host "       Observed alarm state: $($actual.StateValue)"
            }
    }

    Invoke-PlatformVerificationCheck -Results $results `
        -Label "Recovery schedule: DISABLED" -Action {
            $lambdaRecord = $state.resources.PSObject.Properties[
                "Lambda-activation-recovery"
            ]

            if ($null -eq $lambdaRecord) {
                throw "Missing recovery Lambda deployment record."
            }

            $expected = New-PlatformRecoveryScheduleRequest -Config $Config `
                -FunctionArn $lambdaRecord.Value.Arn `
                -RoleArn "arn:aws:iam::${accountId}:role/$($Config.labRoleName)" `
                -DlqArn "arn:aws:sqs:${region}:${accountId}:$($Config.resources.queueName)"

            $scheduleArn = "arn:aws:scheduler:{0}:{1}:schedule/{2}/{3}" -f (
                $region, $accountId, $expected.GroupName, $expected.Name
            )

            Assert-PlatformMonitoringRecord -State $state `
                -Key "RecoverySchedule" -Name $expected.Name `
                -Arn $scheduleArn -Required

            if (
                $state.resources.RecoverySchedule.GroupName -cne
                $expected.GroupName
            ) {
                throw "Recorded recovery schedule group differs."
            }

            $actual = Get-PlatformRecoveryScheduleOrNull -Config $Config

            Assert-PlatformRecoverySchedule `
                -Config $Config -Expected $expected -Actual $actual
        }

    return $results
}
