function Invoke-PlatformApiCreate {
    param(
        [object]$Config,

        [ValidateSet(
            "create-api", "create-authorizer",
            "create-integration", "create-route", "create-stage"
        )]
        [string]$Operation,

        [string]$FileName,
        [object]$Request
    )

    $requestPath = Write-PlatformJson `
        -RelativePath "requests/$FileName.json" -Value $Request

    return Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "apigatewayv2", $Operation,
        "--cli-input-json", "file://$requestPath"
    )
}

function Assert-PlatformHttpApi {
    param(
        [object]$Config,
        [object]$Expected,
        [object]$Actual
    )

    Assert-PlatformApiIdentifier -Value $Actual.ApiId -Label "ApiId"

    $expectedEndpoint = "https://$($Actual.ApiId).execute-api.$($Config.region).amazonaws.com"

    if (
        $Actual.Name -cne $Expected.Name -or
        $Actual.ProtocolType -cne "HTTP" -or
        $Actual.DisableExecuteApiEndpoint -eq $true -or
        $Actual.ApiEndpoint -cne $expectedEndpoint
    ) {
        throw "HTTP API identity or endpoint differs."
    }

    Assert-PlatformTagMap -Config $Config `
        -TagMap $Actual.Tags -Resource $Actual.Name

    if ($Expected.Contains("CorsConfiguration")) {
        $cors = $Actual.CorsConfiguration
        $desired = $Expected.CorsConfiguration

        if ($cors.AllowCredentials -eq $true -or $cors.MaxAge -ne $desired.MaxAge) {
            throw "Management CORS settings differ."
        }

        foreach ($field in @("AllowOrigins", "AllowMethods", "AllowHeaders")) {
            Assert-PlatformStringSet -Actual @($cors.$field) `
                -Expected @($desired.$field) -Label "CORS $field"
        }
    }
}

function Assert-PlatformApiIntegration {
    param(
        [object]$Expected,
        [object]$Actual
    )

    foreach ($field in @(
        "IntegrationType", "IntegrationMethod", "IntegrationUri",
        "PayloadFormatVersion", "TimeoutInMillis"
    )) {
        if ($Actual.$field -cne $Expected.$field) {
            throw "API integration differs: $field"
        }
    }

    if (
        $Actual.CredentialsArn -or
        $Actual.ConnectionId -or
        $Actual.ConnectionType -ceq "VPC_LINK"
    ) {
        throw "Unexpected integration credentials or network connection."
    }

    Assert-PlatformApiIdentifier `
        -Value $Actual.IntegrationId -Label "IntegrationId"
}

function Assert-PlatformApiRoute {
    param(
        [object]$Expected,
        [object]$Actual
    )

    foreach ($field in @("RouteKey", "Target", "AuthorizationType")) {
        if ($Actual.$field -cne $Expected.$field) {
            throw "API route differs: $field"
        }
    }

    if ($Expected.AuthorizationType -ceq "JWT") {
        if ($Actual.AuthorizerId -cne $Expected.AuthorizerId) {
            throw "Route authorizer differs."
        }

        Assert-PlatformStringSet -Actual @($Actual.AuthorizationScopes) `
            -Expected @($Expected.AuthorizationScopes) -Label "Route scopes"
    }
    else {
        if ($Actual.AuthorizerId) {
            throw "Unexpected authorizer on Demo route."
        }

        Assert-PlatformStringSet -Actual @($Actual.AuthorizationScopes) `
            -Expected @() -Label "Demo route scopes"
    }
}

function Set-PlatformDemoEndpoint {
    param(
        [object]$Config,
        [object]$State
    )

    if ([string]::IsNullOrWhiteSpace($State.resources.DemoApi.Endpoint)) {
        throw "A verified Demo API endpoint is required."
    }

    $roleArn = "arn:aws:iam::$($Config.expectedAccountId):role/LabRole"
    $pending = @()

    foreach ($source in @("worker", "job-api", "activation-recovery")) {
        $definitions = @(
            $Config.functions | Where-Object { $_.source -ceq $source }
        )

        if ($definitions.Count -ne 1) {
            throw "Missing Lambda definition: $source"
        }

        $definition = $definitions[0]
        $stateKey = "Lambda-$source"
        $record = $State.resources.PSObject.Properties[$stateKey]

        if ($null -eq $record) {
            throw "Missing Lambda deployment state: $source"
        }

        $variables = Get-PlatformComputeEnvironment `
            -Config $Config -State $State `
            -Definition $definition -RoleArn $roleArn

        $metadata = Get-PlatformComputeMetadata `
            -Config $Config -Name $definition.name `
            -VariableNames @($variables.Keys)

        Assert-PlatformComputeMetadata `
            -Config $Config -Definition $definition `
            -Metadata $metadata -Variables $variables -RoleArn $roleArn

        if (
            $metadata.State -cne "Active" -or
            $metadata.Update -cne "Successful" -or
            $metadata.CodeSha256 -cne $record.Value.CodeSha256 -or
            $metadata.Memory -ne $definition.memoryMB -or
            $metadata.Timeout -ne $definition.timeoutSeconds
        ) {
            throw "Lambda changed since Compute bootstrap: $source"
        }

        $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "lambda", "list-tags", "--resource", $metadata.Arn
        )

        Assert-PlatformTagMap -Config $Config `
            -TagMap $tags.Tags -Resource $definition.name

        $pending += [PSCustomObject]@{
            Definition = $definition
            Variables = $variables
            Metadata = $metadata
            StateKey = $stateKey
            Record = $record.Value
        }
    }

    foreach ($item in $pending) {
        $definition = $item.Definition

        $requestPath = Write-PlatformJson `
            -RelativePath "requests/api-environment-$($definition.source).json" `
            -Value @{ Variables = $item.Variables }

        Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "lambda", "update-function-configuration",
            "--function-name", $definition.name,
            "--revision-id", $item.Metadata.Revision,
            "--environment", "file://$requestPath"
        ) | Out-Null

        Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "lambda", "wait", "function-updated-v2",
            "--function-name", $definition.name
        ) | Out-Null

        $confirmed = Get-PlatformComputeMetadata `
            -Config $Config -Name $definition.name `
            -VariableNames @($item.Variables.Keys)

        Assert-PlatformComputeMetadata `
            -Config $Config -Definition $definition `
            -Metadata $confirmed -Variables $item.Variables `
            -RoleArn $roleArn -CheckEnvironmentValues

        if (
            $confirmed.State -cne "Active" -or
            $confirmed.Update -cne "Successful" -or
            $confirmed.CodeSha256 -cne $item.Metadata.CodeSha256
        ) {
            throw "Lambda API wiring could not be confirmed."
        }

        $item.Record.PhaseState = "DEMO_API_WIRED"

        Set-PlatformDeploymentResource -State $State `
            -Key $item.StateKey -Value $item.Record

        Write-Host "[PASS] Demo API URL wired: $($definition.name)"
    }
}

function Invoke-PlatformApiDeployment {
    param([object]$Config)

    Assert-PlatformConfig -Config $Config
    $state = Get-PlatformDeploymentState -Config $Config

    foreach ($phase in @("Data", "ComputeBootstrap", "Auth")) {
        if (@($state.completedPhases) -cnotcontains $phase) {
            throw "Required deployment phase is incomplete: $phase"
        }
    }

    Assert-PlatformAccount -Config $Config | Out-Null

    $poolId = [string]$state.resources.UserPool.Id
    $clientId = [string]$state.resources.UserPoolClient.Id

    $client = Get-PlatformCognitoClient `
        -Config $Config -PoolId $poolId -ClientId $clientId

    Assert-PlatformCognitoClient -Config $Config `
        -PoolId $poolId -Actual $client

    $pool = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "cognito-idp", "describe-user-pool",
        "--user-pool-id", $poolId,
        "--query", "UserPool.{Id:Id,Arn:Arn,Name:Name,Tags:UserPoolTags}"
    )

    $expectedPoolArn = "arn:aws:cognito-idp:$($Config.region):$($Config.expectedAccountId):userpool/$poolId"

    if (
        $pool.Id -cne $poolId -or
        $pool.Arn -cne $expectedPoolArn -or
        $pool.Name -cne $Config.resources.userPoolName
    ) {
        throw "Cognito pool identity differs."
    }

    Assert-PlatformTagMap -Config $Config `
        -TagMap $pool.Tags -Resource $pool.Name

    $listedApis = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "apigatewayv2", "get-apis"
    )

    # Check both API names before creating either API.
    foreach ($kind in @("Demo", "Management")) {
        $definition = Get-PlatformApiDefinition -Config $Config -Kind $kind
        $stateKey = "$($definition.Kind)Api"
        $record = $state.resources.PSObject.Properties[$stateKey]

        $matching = @(
            $listedApis.Items | Where-Object { $_.Name -ceq $definition.Name }
        )

        if ($matching.Count -gt 1) {
            throw "Multiple APIs have the configured name: $($definition.Name)"
        }

        if ($matching.Count -eq 1) {
            if (
                $null -eq $record -or
                $record.Value.Id -cne $matching[0].ApiId -or
                $record.Value.Name -cne $definition.Name
            ) {
                throw "API exists without matching deployment state."
            }
        }
    }

    foreach ($kind in @("Demo", "Management")) {
        $definition = Get-PlatformApiDefinition -Config $Config -Kind $kind
        $stateKey = "$($definition.Kind)Api"
        $apiRequest = New-PlatformHttpApiRequest -Config $Config -Kind $kind

        $matching = @(
            $listedApis.Items | Where-Object { $_.Name -ceq $definition.Name }
        )

        if ($matching.Count -eq 0) {
            $api = Invoke-PlatformApiCreate -Config $Config `
                -Operation "create-api" -FileName "api-$kind" `
                -Request $apiRequest

            Assert-PlatformApiIdentifier -Value $api.ApiId -Label "ApiId"

            $apiRecord = [PSCustomObject]@{
                Name = $definition.Name
                Id = $api.ApiId
                Arn = "arn:aws:apigateway:$($Config.region)::/apis/$($api.ApiId)"
                Endpoint = $api.ApiEndpoint
            }

            Set-PlatformDeploymentResource -State $state `
                -Key $stateKey -Value $apiRecord
        }
        else {
            $apiRecord = $state.resources.PSObject.Properties[$stateKey].Value
        }

        $apiId = $apiRecord.Id

        $api = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "apigatewayv2", "get-api", "--api-id", $apiId
        )

        Assert-PlatformHttpApi -Config $Config `
            -Expected $apiRequest -Actual $api

        $apiRecord.Endpoint = $api.ApiEndpoint
        Set-PlatformDeploymentResource -State $state `
            -Key $stateKey -Value $apiRecord

        $listedAuthorizers = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "apigatewayv2", "get-authorizers", "--api-id", $apiId
        )
        $authorizers = @(
            $listedAuthorizers.Items | Where-Object { $null -ne $_ }
        )

        $authorizerId = $null

        if ($kind -ceq "Management") {
            $expectedAuthorizer = New-PlatformJwtAuthorizerRequest `
                -Config $Config -ApiId $apiId `
                -PoolId $poolId -ClientId $clientId

            if (
                $authorizers.Count -gt 1 -or
                (
                    $authorizers.Count -eq 1 -and
                    $authorizers[0].Name -cne $expectedAuthorizer.Name
                )
            ) {
                throw "Unexpected Management authorizer."
            }

            if ($authorizers.Count -eq 0) {
                $authorizer = Invoke-PlatformApiCreate -Config $Config `
                    -Operation "create-authorizer" `
                    -FileName "management-authorizer" `
                    -Request $expectedAuthorizer
            }
            else {
                $authorizer = $authorizers[0]
            }

            if (
                $authorizer.AuthorizerType -cne "JWT" -or
                $authorizer.JwtConfiguration.Issuer -cne
                    $expectedAuthorizer.JwtConfiguration.Issuer
            ) {
                throw "JWT authorizer type or issuer differs."
            }

            Assert-PlatformStringSet -Actual @($authorizer.IdentitySource) `
                -Expected @($expectedAuthorizer.IdentitySource) `
                -Label "JWT identity source"

            Assert-PlatformStringSet -Actual @($authorizer.JwtConfiguration.Audience) `
                -Expected @($expectedAuthorizer.JwtConfiguration.Audience) `
                -Label "JWT audience"

            $authorizerId = $authorizer.AuthorizerId
            Assert-PlatformApiIdentifier -Value $authorizerId -Label "AuthorizerId"

            $apiRecord | Add-Member -NotePropertyName "AuthorizerId" `
                -NotePropertyValue $authorizerId -Force

            Set-PlatformDeploymentResource -State $state `
                -Key $stateKey -Value $apiRecord
        }
        elseif ($authorizers.Count -ne 0) {
            throw "Unexpected authorizer on Demo API."
        }

        $sources = @(
            $definition.Routes |
                ForEach-Object { $_.Source } |
                Select-Object -Unique
        )

        $expectedArns = @(
            foreach ($source in $sources) {
                "arn:aws:lambda:$($Config.region):$($Config.expectedAccountId):function:task-scheduling-$source"
            }
        )

        $listedIntegrations = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "apigatewayv2", "get-integrations", "--api-id", $apiId
        )
        $existingIntegrations = @(
            $listedIntegrations.Items | Where-Object { $null -ne $_ }
        )

        foreach ($integration in $existingIntegrations) {
            if ($expectedArns -cnotcontains $integration.IntegrationUri) {
                throw "Unexpected Lambda integration on API."
            }
        }

        $integrationIds = @{}

        foreach ($source in $sources) {
            $lambdaKey = "Lambda-$source"
            $lambdaRecord = $state.resources.PSObject.Properties[$lambdaKey]

            if ($null -eq $lambdaRecord) {
                throw "Missing Lambda state: $source"
            }

            $functionArn = $lambdaRecord.Value.Arn

            $expectedIntegration = New-PlatformApiIntegrationRequest `
                -Config $Config -ApiId $apiId `
                -Source $source -FunctionArn $functionArn

            $matches = @(
                $existingIntegrations | Where-Object {
                    $_.IntegrationUri -ceq $functionArn
                }
            )

            if ($matches.Count -gt 1) {
                throw "Duplicate Lambda integrations."
            }

            if ($matches.Count -eq 0) {
                $integration = Invoke-PlatformApiCreate -Config $Config `
                    -Operation "create-integration" `
                    -FileName "integration-$kind-$source" `
                    -Request $expectedIntegration
            }
            else {
                $integration = $matches[0]
            }

            Assert-PlatformApiIntegration `
                -Expected $expectedIntegration -Actual $integration

            $integrationIds[$source] = $integration.IntegrationId

            Ensure-PlatformApiInvokePermission `
                -Config $Config -Kind $kind -ApiId $apiId `
                -Source $source -FunctionArn $functionArn
        }

        $listedRoutes = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "apigatewayv2", "get-routes", "--api-id", $apiId
        )
        $existingRoutes = @(
            $listedRoutes.Items | Where-Object { $null -ne $_ }
        )
        $allowedRouteKeys = @(
            $definition.Routes | ForEach-Object { $_.RouteKey }
        )

        foreach ($route in $existingRoutes) {
            if ($allowedRouteKeys -cnotcontains $route.RouteKey) {
                throw "Unexpected API route; refusing to overwrite."
            }
        }

        $routeNumber = 0

        foreach ($routeDefinition in $definition.Routes) {
            $expectedRoute = New-PlatformApiRouteRequest `
                -Config $Config -Kind $kind -ApiId $apiId `
                -RouteKey $routeDefinition.RouteKey `
                -IntegrationId $integrationIds[$routeDefinition.Source] `
                -AuthorizerId $authorizerId

            $matches = @(
                $existingRoutes | Where-Object {
                    $_.RouteKey -ceq $routeDefinition.RouteKey
                }
            )

            if ($matches.Count -gt 1) {
                throw "Duplicate API route."
            }

            if ($matches.Count -eq 0) {
                $route = Invoke-PlatformApiCreate -Config $Config `
                    -Operation "create-route" `
                    -FileName "route-$kind-$routeNumber" `
                    -Request $expectedRoute
            }
            else {
                $route = $matches[0]
            }

            Assert-PlatformApiRoute -Expected $expectedRoute -Actual $route
            $routeNumber += 1
        }

        $listedStages = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "apigatewayv2", "get-stages", "--api-id", $apiId
        )
        $stages = @(
            $listedStages.Items | Where-Object { $null -ne $_ }
        )

        if (
            $stages.Count -gt 1 -or
            ($stages.Count -eq 1 -and $stages[0].StageName -cne '$default')
        ) {
            throw "Unexpected API stages."
        }

        if ($stages.Count -eq 0) {
            Invoke-PlatformApiCreate -Config $Config `
                -Operation "create-stage" -FileName "stage-$kind" `
                -Request @{
                    ApiId = $apiId
                    StageName = '$default'
                    AutoDeploy = $true
                    Tags = Get-PlatformTagMap -Config $Config
                } | Out-Null
        }

        $stage = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "apigatewayv2", "get-stage",
            "--api-id", $apiId,
            "--stage-name", '$default'
        )

        if ($stage.StageName -cne '$default' -or $stage.AutoDeploy -ne $true) {
            throw "API default stage configuration differs."
        }

        Assert-PlatformTagMap -Config $Config `
            -TagMap $stage.Tags -Resource "$kind stage"

        Write-Host "[PASS] $kind API configuration."

        if ($kind -ceq "Demo") {
            Set-PlatformDemoEndpoint -Config $Config -State $state
        }
    }

    Complete-PlatformDeploymentPhase -State $state -Phase "Api"

    Write-Host "API configuration completed."
    Write-Host "Activation and recovery remain disabled."
    Write-Host "End-to-end API and sign-in testing remain pending."
}