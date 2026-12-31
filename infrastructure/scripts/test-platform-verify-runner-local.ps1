$ErrorActionPreference = "Stop"

# Reuse local fixtures. Both setup scripts use mocks, not AWS.
. (Join-Path $PSScriptRoot "test-platform-verify-local.ps1") 6>$null
. (Join-Path $PSScriptRoot "test-platform-monitoring-deploy-local.ps1") 6>$null

. (Join-Path $PSScriptRoot "platform.api.ps1")
. (Join-Path $PSScriptRoot "platform.api-deploy.ps1")

Write-Host "[PASS] Existing local fixtures initialized."

# Preserve the monitoring AWS mock before wrapping it.
$script:VerifierBaseAwsMock = ${function:Invoke-PlatformAwsJson}

$state = $script:MonitoringMock.State
$initialMutations = $script:MonitoringMock.Mutations

# Restore valid fixtures after the negative validator tests.
$queueAttributes.SqsManagedSseEnabled = "true"
$domainFixture.AWSAccountId = $config.expectedAccountId
$domainFixture.ManagedLoginVersion = 1

foreach ($definition in $config.functions) {
    $state.resources | Add-Member `
        -NotePropertyName "Lambda-$($definition.source)" `
        -NotePropertyValue ([PSCustomObject]@{
            Name = $definition.name
            Arn = $lambdaFixtures[$definition.source].Arn
            CodeSha256 = "local-test-package"
        }) -Force
}

foreach ($tableSpec in @(
    @{ Key = "JobsTable"; Value = $jobsTable }
    @{ Key = "ExecutionsTable"; Value = $executionsTable }
)) {
    $state.resources | Add-Member `
        -NotePropertyName $tableSpec.Key `
        -NotePropertyValue ([PSCustomObject]@{
            Name = $tableSpec.Value.TableName
            Arn = $tableSpec.Value.TableArn
        }) -Force
}

foreach ($resourceKey in @("UserPool", "CognitoDomain")) {
    $state.resources | Add-Member `
        -NotePropertyName $resourceKey `
        -NotePropertyValue $fixtureState.resources.PSObject.Properties[
            $resourceKey
        ].Value -Force
}

$state.resources | Add-Member -NotePropertyName UserPoolClient `
    -NotePropertyValue ([PSCustomObject]@{
        Name = $config.resources.userPoolClientName
        Id = "testpublicclient"
        PoolId = $fixturePoolId
        UiInitialized = $true
    }) -Force

$clientFixture = [PSCustomObject]@{
    Id = "testpublicclient"
    Name = $config.resources.userPoolClientName
    PoolId = $fixturePoolId
    HasSecret = $false
    OAuthEnabled = $true
    Flows = @("code")
    Scopes = @("openid")
    Providers = @("COGNITO")
    Callbacks = @("$($config.frontendOrigin)/auth/callback")
    Logout = @("$($config.frontendOrigin)/")
    AccessMinutes = 15
    IdMinutes = 15
    RefreshDays = 1
    Units = [PSCustomObject]@{
        AccessToken = "minutes"
        IdToken = "minutes"
        RefreshToken = "days"
    }
    ExistenceErrors = "ENABLED"
    Revocation = $true
}

$script:VerifierRunnerMock = @{
    Jobs = $jobsTable
    Executions = $executionsTable
    Queue = $queueAttributes
    Pool = $poolFixture
    Client = $clientFixture
    Domain = $domainFixture
    Account = [string]$config.expectedAccountId
    Apis = @{}
    Authorizers = @{}
    Integrations = @{}
    Routes = @{}
    Policies = @{}
    MissingPolicyArn = ""
    Writes = 0
    Calls = [System.Collections.Generic.List[string]]::new()
}

$tagMap = Get-PlatformTagMap -Config $config
$tagList = @(
    foreach ($tagKey in $tagMap.Keys) {
        [PSCustomObject]@{
            Key = $tagKey
            Value = $tagMap[$tagKey]
        }
    }
)

foreach ($kind in @("Demo", "Management")) {
    $definition = Get-PlatformApiDefinition -Config $config -Kind $kind
    $apiId = if ($kind -ceq "Demo") { "demo123" } else { "mgmt123" }
    $authorizerId = if ($kind -ceq "Management") { "auth123" } else { $null }

    $record = [PSCustomObject]@{
        Name = $definition.Name
        Id = $apiId
        Arn = "arn:aws:apigateway:$($config.region)::/apis/$apiId"
        Endpoint = "https://$apiId.execute-api.$($config.region).amazonaws.com"
        AuthorizerId = $authorizerId
    }

    $state.resources | Add-Member `
        -NotePropertyName "$($definition.Kind)Api" `
        -NotePropertyValue $record -Force

    $api = Copy-VerificationFixture -Value (
        New-PlatformHttpApiRequest -Config $config -Kind $kind
    )

    $api | Add-Member -NotePropertyName ApiId -NotePropertyValue $apiId
    $api | Add-Member -NotePropertyName ApiEndpoint `
        -NotePropertyValue $record.Endpoint

    $script:VerifierRunnerMock.Apis[$apiId] = $api
    $script:VerifierRunnerMock.Authorizers[$apiId] = @()

    if ($kind -ceq "Management") {
        $authorizer = Copy-VerificationFixture -Value (
            New-PlatformJwtAuthorizerRequest -Config $config `
                -ApiId $apiId -PoolId $fixturePoolId `
                -ClientId $clientFixture.Id
        )

        $authorizer | Add-Member -NotePropertyName AuthorizerId `
            -NotePropertyValue $authorizerId

        $script:VerifierRunnerMock.Authorizers[$apiId] = @($authorizer)
    }

    $integrations = @()
    $integrationIds = @{}
    $sources = @(
        $definition.Routes |
            ForEach-Object { $_.Source } |
            Select-Object -Unique
    )

    foreach ($source in $sources) {
        $functionArn = $state.resources.PSObject.Properties[
            "Lambda-$source"
        ].Value.Arn

        $integrationId = "int$($integrationIds.Count + 1)"
        $integrationIds[$source] = $integrationId

        $integration = Copy-VerificationFixture -Value (
            New-PlatformApiIntegrationRequest -Config $config `
                -ApiId $apiId -Source $source -FunctionArn $functionArn
        )

        $integration | Add-Member -NotePropertyName IntegrationId `
            -NotePropertyValue $integrationId

        $integrations += $integration

        $permissionRequests = @(Get-PlatformApiPermissionRequests -Config $config `
            -Kind $kind -ApiId $apiId -Source $source `
            -FunctionArn $functionArn)

        $policy = @{
            Version = "2012-10-17"
            Statement = @(
                foreach ($permission in $permissionRequests) {
                @{
                    Sid = $permission.StatementId
                    Effect = "Allow"
                    Action = $permission.Action
                    Resource = $permission.FunctionName
                    Principal = @{ Service = $permission.Principal }
                    Condition = @{
                        ArnLike = @{
                            "AWS:SourceArn" = $permission.SourceArn
                        }
                        StringEquals = @{
                            "AWS:SourceAccount" = $permission.SourceAccount
                        }
                    }
                }
                }
            )
        }

        $script:VerifierRunnerMock.Policies[$functionArn] = (
            ConvertTo-Json -InputObject $policy -Depth 10 -Compress
        )
    }

    $script:VerifierRunnerMock.Integrations[$apiId] = $integrations

    $script:VerifierRunnerMock.Routes[$apiId] = @(
        foreach ($routeDefinition in $definition.Routes) {
            Copy-VerificationFixture -Value (
                New-PlatformApiRouteRequest -Config $config `
                    -Kind $kind -ApiId $apiId `
                    -RouteKey $routeDefinition.RouteKey `
                    -IntegrationId $integrationIds[$routeDefinition.Source] `
                    -AuthorizerId $authorizerId
            )
        }
    )
}

# Any attempt to write generated files/state must fail the test.
function Save-PlatformDeploymentState {
    param([object]$State)

    $script:VerifierRunnerMock.Writes++
    throw "Unexpected state write during verification."
}

function Write-PlatformJson {
    param(
        [string]$RelativePath,
        [object]$Value
    )

    $script:VerifierRunnerMock.Writes++
    throw "Unexpected generated-file write during verification."
}

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"
    $mock = $script:VerifierRunnerMock

    $readOperations = @(
        "sts get-caller-identity"
        "dynamodb describe-table"
        "dynamodb list-tags-of-resource"
        "sqs get-queue-attributes"
        "sqs list-queue-tags"
        "scheduler get-schedule-group"
        "scheduler list-tags-for-resource"
        "scheduler get-schedule"
        "lambda get-function-configuration"
        "lambda list-tags"
        "lambda get-policy"
        "cognito-idp describe-user-pool"
        "cognito-idp describe-user-pool-client"
        "cognito-idp describe-user-pool-domain"
        "apigatewayv2 get-api"
        "apigatewayv2 get-authorizers"
        "apigatewayv2 get-integrations"
        "apigatewayv2 get-routes"
        "apigatewayv2 get-stages"
        "apigatewayv2 get-stage"
        "logs describe-log-groups"
        "logs list-tags-for-resource"
        "cloudwatch describe-alarms"
        "cloudwatch list-tags-for-resource"
    )

    if ($readOperations -cnotcontains $operation) {
        $mock.Writes++
        throw "Forbidden or unknown AWS operation: $operation"
    }

    $mock.Calls.Add($operation)

    switch ($operation) {
        "sts get-caller-identity" {
            return [PSCustomObject]@{ Account = $mock.Account }
        }

        "dynamodb describe-table" {
            $tableName = Get-MonitoringMockArgument `
                -CommandArgs $CommandArgs -Flag "--table-name"

            if ($tableName -ceq $Config.resources.jobsTable) {
                return [PSCustomObject]@{ Table = $mock.Jobs }
            }

            if ($tableName -ceq $Config.resources.executionsTable) {
                return [PSCustomObject]@{ Table = $mock.Executions }
            }

            throw "Unexpected table in verification mock."
        }

        "dynamodb list-tags-of-resource" {
            return [PSCustomObject]@{ Tags = $tagList }
        }

        "sqs get-queue-attributes" {
            return [PSCustomObject]@{ Attributes = $mock.Queue }
        }

        "cognito-idp describe-user-pool" {
            return $mock.Pool
        }

        "cognito-idp describe-user-pool-client" {
            return $mock.Client
        }

        "cognito-idp describe-user-pool-domain" {
            return $mock.Domain
        }

        "lambda get-policy" {
            $functionArn = Get-MonitoringMockArgument `
                -CommandArgs $CommandArgs -Flag "--function-name"

            if ($mock.MissingPolicyArn -ceq $functionArn) {
                throw (New-PlatformAwsFailure `
                    -Service "lambda" -Operation "get-policy" `
                    -Details (
                        "An error occurred (ResourceNotFoundException) " +
                        "when calling the GetPolicy operation: missing"
                    ))
            }

            if (-not $mock.Policies.ContainsKey($functionArn)) {
                throw "Unexpected Lambda policy target."
            }

            return [PSCustomObject]@{
                Policy = $mock.Policies[$functionArn]
            }
        }
    }

    if ($CommandArgs[0] -ceq "apigatewayv2") {
        $apiId = Get-MonitoringMockArgument `
            -CommandArgs $CommandArgs -Flag "--api-id"

        if (-not $mock.Apis.ContainsKey($apiId)) {
            throw "Unexpected API ID in verification mock."
        }

        switch ($CommandArgs[1]) {
            "get-api" {
                return $mock.Apis[$apiId]
            }
            "get-authorizers" {
                return [PSCustomObject]@{
                    Items = @($mock.Authorizers[$apiId])
                }
            }
            "get-integrations" {
                return [PSCustomObject]@{
                    Items = @($mock.Integrations[$apiId])
                }
            }
            "get-routes" {
                return [PSCustomObject]@{
                    Items = @($mock.Routes[$apiId])
                }
            }
            "get-stages" {
                return [PSCustomObject]@{
                    Items = @([PSCustomObject]@{ StageName = '$default' })
                }
            }
            "get-stage" {
                return [PSCustomObject]@{
                    StageName = '$default'
                    AutoDeploy = $true
                    Tags = Get-PlatformTagMap -Config $Config
                }
            }
        }
    }

    return & $script:VerifierBaseAwsMock `
        -Config $Config -CommandArgs $CommandArgs
}

function Invoke-VerificationRunnerCase {
    param(
        [int]$ExpectedFailed,
        [string]$FailurePattern = "",
        [string]$Label
    )

    # Capture routine PASS/FAIL messages; show them only if the test fails.
    $captured = @(Invoke-PlatformVerification -Config $config 6>&1)

    $summaries = @(
        $captured | Where-Object {
            $null -ne $_.PSObject.Properties["Passed"] -and
            $null -ne $_.PSObject.Properties["Failed"]
        }
    )

    $failureLines = @(
        $captured | Where-Object {
            $_ -is [System.Management.Automation.InformationRecord] -and
            $_.ToString().StartsWith("[FAIL]")
        }
    )

    $valid = (
        $summaries.Count -eq 1 -and
        $summaries[0].Failed -eq $ExpectedFailed -and
        $summaries[0].Passed -eq (20 - $ExpectedFailed) -and
        $script:VerifierRunnerMock.Writes -eq 0 -and
        $script:MonitoringMock.Mutations -eq $initialMutations
    )

    if ($ExpectedFailed -gt 0) {
        $matchingFailures = @(
            $failureLines |
                Where-Object { $_.ToString() -like $FailurePattern }
        )

        $valid = $valid -and $matchingFailures.Count -gt 0
    }

    if (-not $valid) {
        foreach ($line in $captured) {
            Write-Host $line
        }

        throw "Verification runner test failed: $Label"
    }

    Write-Host "[PASS] $Label"
}

Invoke-VerificationRunnerCase -ExpectedFailed 0 `
    -Label "Healthy bootstrap reports 20 PASS, 0 FAIL without writes."

$demoPermissionArn = $state.resources.PSObject.Properties["Lambda-demo-api"].Value.Arn
$savedDemoPolicyJson = $script:VerifierRunnerMock.Policies[$demoPermissionArn]
$getOnlyDemoPolicy = ConvertFrom-Json -InputObject $savedDemoPolicyJson
$getOnlyDemoPolicy.Statement = @($getOnlyDemoPolicy.Statement | Where-Object {
    $_.Sid -cnotlike "*-PostReports"
})
$script:VerifierRunnerMock.Policies[$demoPermissionArn] = (
    ConvertTo-Json -InputObject $getOnlyDemoPolicy -Depth 12 -Compress
)
Invoke-VerificationRunnerCase -ExpectedFailed 1 `
    -FailurePattern "*policy structure*" `
    -Label "Missing Demo POST permission fails read-only verification."
$script:VerifierRunnerMock.Policies[$demoPermissionArn] = $savedDemoPolicyJson


$script:VerifierRunnerMock.Jobs = Copy-VerificationFixture -Value $jobsTable
$script:VerifierRunnerMock.Jobs.GlobalSecondaryIndexes[0].Projection.ProjectionType = "ALL"

Invoke-VerificationRunnerCase -ExpectedFailed 1 `
    -FailurePattern "*projection differs*" `
    -Label "GSI drift is reported while remaining checks continue."

$script:VerifierRunnerMock.Jobs = $jobsTable

$authorizer = $script:VerifierRunnerMock.Authorizers["mgmt123"][0]
$originalAudience = @($authorizer.JwtConfiguration.Audience)
$authorizer.JwtConfiguration.Audience = @("another-client")

Invoke-VerificationRunnerCase -ExpectedFailed 1 `
    -FailurePattern "*JWT audience*" `
    -Label "Wrong JWT audience fails Management API verification."

$authorizer.JwtConfiguration.Audience = $originalAudience

$managementRoute = $script:VerifierRunnerMock.Routes["mgmt123"][0]
$managementRoute.AuthorizationType = "NONE"

Invoke-VerificationRunnerCase -ExpectedFailed 1 `
    -FailurePattern "*API route differs: AuthorizationType*" `
    -Label "Management authorization downgrade is reported."

$managementRoute.AuthorizationType = "JWT"

$clientFixture.HasSecret = $true

Invoke-VerificationRunnerCase -ExpectedFailed 1 `
    -FailurePattern "*Cognito public client configuration differs*" `
    -Label "Secret-bearing OAuth client is reported."

$clientFixture.HasSecret = $false

$script:VerifierRunnerMock.MissingPolicyArn = (
    $state.resources.PSObject.Properties["Lambda-job-api"].Value.Arn
)

Invoke-VerificationRunnerCase -ExpectedFailed 1 `
    -FailurePattern "*Missing API invoke permission: job-api*" `
    -Label "Missing Lambda invoke permission is reported without repair."

$script:VerifierRunnerMock.MissingPolicyArn = ""

$script:MonitoringMock.Schedule.State = "ENABLED"

Invoke-VerificationRunnerCase -ExpectedFailed 1 `
    -FailurePattern "*configuration differs: State*" `
    -Label "Enabled recovery schedule fails bootstrap verification."

$script:MonitoringMock.Schedule.State = "DISABLED"

$script:MonitoringMock.FailOperation = "scheduler get-schedule"

Invoke-VerificationRunnerCase -ExpectedFailed 1 `
    -FailurePattern "*AccessDeniedException*" `
    -Label "AccessDenied is reported as failure, not a missing resource."

$script:MonitoringMock.FailOperation = ""

$beforeCalls = $script:VerifierRunnerMock.Calls.Count
$savedPhases = @($state.completedPhases)
$state.completedPhases = @("Data", "ComputeBootstrap", "Auth", "Monitoring")

Assert-VerificationRejected -Action {
    Invoke-PlatformVerification -Config $config
} -ExpectedMessage "*Required deployment phase is incomplete: Api*" `
    -Label "Incomplete deployment state rejected"

if ($script:VerifierRunnerMock.Calls.Count -ne $beforeCalls) {
    throw "AWS reads occurred before prerequisite validation."
}

$state.completedPhases = $savedPhases
$script:VerifierRunnerMock.Account = "000000000000"

Assert-VerificationRejected -Action {
    Invoke-PlatformVerification -Config $config
} -ExpectedMessage "*AWS account does not match*" `
    -Label "Wrong AWS account rejected"

$script:VerifierRunnerMock.Account = $config.expectedAccountId

if (
    $script:VerifierRunnerMock.Writes -ne 0 -or
    $script:MonitoringMock.Mutations -ne $initialMutations
) {
    throw "Verification attempted to change resources or generated files."
}

Write-Host "[PASS] All verification scenarios preserved read-only behavior."
Write-Host "Verification runner tests passed. AWS and state access were mocked."
