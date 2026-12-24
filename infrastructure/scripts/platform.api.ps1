function Assert-PlatformApiIdentifier {
    param(
        [string]$Value,
        [string]$Label
    )

    if (
        [string]::IsNullOrWhiteSpace($Value) -or
        $Value -cnotmatch '^[a-z0-9]{1,64}$'
    ) {
        throw "Invalid API identifier: $Label"
    }
}

function Get-PlatformApiDefinition {
    param(
        [object]$Config,

        [ValidateSet("Demo", "Management")]
        [string]$Kind
    )

    if ($Kind -eq "Demo") {
        return [PSCustomObject]@{
            Kind = "Demo"
            Name = $Config.resources.demoApiName
            Routes = @(
                [PSCustomObject]@{
                    RouteKey = "GET /health"
                    Source = "demo-api"
                }
                [PSCustomObject]@{
                    RouteKey = "GET /error"
                    Source = "demo-api"
                }
            )
        }
    }

    return [PSCustomObject]@{
        Kind = "Management"
        Name = $Config.resources.managementApiName
        Routes = @(
            [PSCustomObject]@{
                RouteKey = "POST /api/v1/jobs"
                Source = "job-api"
            }
            [PSCustomObject]@{
                RouteKey = "GET /api/v1/jobs"
                Source = "job-api"
            }
            [PSCustomObject]@{
                RouteKey = "GET /api/v1/jobs/{jobId}"
                Source = "job-api"
            }
            [PSCustomObject]@{
                RouteKey = "PATCH /api/v1/jobs/{jobId}"
                Source = "job-api"
            }
            [PSCustomObject]@{
                RouteKey = "DELETE /api/v1/jobs/{jobId}"
                Source = "job-api"
            }
            [PSCustomObject]@{
                RouteKey = "POST /api/v1/jobs/{jobId}/activate"
                Source = "job-api"
            }
            [PSCustomObject]@{
                RouteKey = "GET /api/v1/jobs/{jobId}/activation"
                Source = "job-api"
            }
            [PSCustomObject]@{
                RouteKey = "GET /api/v1/jobs/{jobId}/executions"
                Source = "execution-api"
            }
            [PSCustomObject]@{
                RouteKey = "GET /api/v1/jobs/{jobId}/executions/{executionKey}"
                Source = "execution-api"
            }
        )
    }
}

function New-PlatformHttpApiRequest {
    param(
        [object]$Config,

        [ValidateSet("Demo", "Management")]
        [string]$Kind
    )

    Assert-PlatformConfig -Config $Config
    $definition = Get-PlatformApiDefinition -Config $Config -Kind $Kind

    $request = [ordered]@{
        Name = $definition.Name
        ProtocolType = "HTTP"
        DisableExecuteApiEndpoint = $false
        Tags = Get-PlatformTagMap -Config $Config
    }

    if ($definition.Kind -ceq "Management") {
        $request.CorsConfiguration = @{
            AllowOrigins = @($Config.frontendOrigin)
            AllowMethods = @("GET", "POST", "PATCH", "DELETE", "OPTIONS")
            AllowHeaders = @("authorization", "content-type")
            AllowCredentials = $false
            MaxAge = 300
        }
    }

    return ,$request
}

function New-PlatformApiIntegrationRequest {
    param(
        [object]$Config,
        [string]$ApiId,

        [ValidateSet("demo-api", "job-api", "execution-api")]
        [string]$Source,

        [string]$FunctionArn
    )

    Assert-PlatformApiIdentifier -Value $ApiId -Label "ApiId"

    $definitions = @(
        $Config.functions | Where-Object { $_.source -ceq $Source }
    )

    if ($definitions.Count -ne 1) {
        throw "Lambda source definition is missing or ambiguous."
    }

    $expectedArn = "arn:aws:lambda:$($Config.region):$($Config.expectedAccountId):function:$($definitions[0].name)"

    if ($FunctionArn -cne $expectedArn) {
        throw "Integration target does not match the configured Lambda."
    }

    return @{
        ApiId = $ApiId
        IntegrationType = "AWS_PROXY"
        IntegrationMethod = "POST"
        IntegrationUri = $FunctionArn
        PayloadFormatVersion = "2.0"
        TimeoutInMillis = 30000
    }
}

function New-PlatformJwtAuthorizerRequest {
    param(
        [object]$Config,
        [string]$ApiId,
        [string]$PoolId,
        [string]$ClientId
    )

    Assert-PlatformApiIdentifier -Value $ApiId -Label "ApiId"

    $poolPattern = "^" + [regex]::Escape($Config.region) + "_[A-Za-z0-9]+$"

    if (
        $PoolId -cnotmatch $poolPattern -or
        $ClientId -cnotmatch '^[A-Za-z0-9_+]{1,128}$'
    ) {
        throw "Invalid Cognito identity for JWT authorizer."
    }

    return @{
        ApiId = $ApiId
        Name = "task-scheduling-jwt"
        AuthorizerType = "JWT"
        IdentitySource = @('$request.header.Authorization')
        JwtConfiguration = @{
            Audience = @($ClientId)
            Issuer = "https://cognito-idp.$($Config.region).amazonaws.com/$PoolId"
        }
    }
}

function New-PlatformApiRouteRequest {
    param(
        [object]$Config,

        [ValidateSet("Demo", "Management")]
        [string]$Kind,

        [string]$ApiId,
        [string]$RouteKey,
        [string]$IntegrationId,
        [string]$AuthorizerId
    )

    Assert-PlatformApiIdentifier -Value $ApiId -Label "ApiId"
    Assert-PlatformApiIdentifier -Value $IntegrationId -Label "IntegrationId"

    $definition = Get-PlatformApiDefinition -Config $Config -Kind $Kind
    $allowedKeys = @($definition.Routes | ForEach-Object { $_.RouteKey })

    if ($allowedKeys -cnotcontains $RouteKey) {
        throw "Route is not allowed for this API."
    }

    $request = [ordered]@{
        ApiId = $ApiId
        RouteKey = $RouteKey
        Target = "integrations/$IntegrationId"
    }

    if ($definition.Kind -ceq "Management") {
        Assert-PlatformApiIdentifier -Value $AuthorizerId -Label "AuthorizerId"

        $request.AuthorizationType = "JWT"
        $request.AuthorizerId = $AuthorizerId
        $request.AuthorizationScopes = @("openid")
    }
    else {
        if (-not [string]::IsNullOrEmpty($AuthorizerId)) {
            throw "Demo routes must not reference a Management authorizer."
        }

        $request.AuthorizationType = "NONE"
    }

    return ,$request
}

function New-PlatformApiPermissionRequest {
    param(
        [object]$Config,

        [ValidateSet("Demo", "Management")]
        [string]$Kind,

        [string]$ApiId,

        [ValidateSet("demo-api", "job-api", "execution-api")]
        [string]$Source,

        [string]$FunctionArn
    )

    $definition = Get-PlatformApiDefinition -Config $Config -Kind $Kind
    $allowedSources = @(
        $definition.Routes |
            ForEach-Object { $_.Source } |
            Select-Object -Unique
    )

    if ($allowedSources -cnotcontains $Source) {
        throw "Lambda source is not allowed for this API."
    }

    New-PlatformApiIntegrationRequest `
        -Config $Config -ApiId $ApiId `
        -Source $Source -FunctionArn $FunctionArn | Out-Null

    if ($Source -ceq "demo-api") {
        $routePattern = "GET/*"
    }
    elseif ($Source -ceq "execution-api") {
        $routePattern = "GET/api/v1/jobs/*/executions*"
    }
    else {
        $routePattern = "*/api/v1/jobs*"
    }

    return @{
        FunctionName = $FunctionArn
        StatementId = "AllowApi-$ApiId-$Source"
        Action = "lambda:InvokeFunction"
        Principal = "apigateway.amazonaws.com"
        SourceAccount = [string]$Config.expectedAccountId
        SourceArn = "arn:aws:execute-api:$($Config.region):$($Config.expectedAccountId):$ApiId/*/$routePattern"
    }
}

function Get-PlatformLambdaPolicyOrNull {
    param(
        [object]$Config,
        [string]$FunctionArn
    )

    try {
        return Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "lambda", "get-policy",
            "--function-name", $FunctionArn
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

function Assert-PlatformApiInvokePolicy {
    param(
        [object]$Expected,
        [object]$Policy
    )

    $statements = @(
        $Policy.Statement | Where-Object { $null -ne $_ }
    )

    if (
        $Policy.Version -cne "2012-10-17" -or
        $statements.Count -ne 1
    ) {
        throw "Unexpected Lambda policy structure or additional statements."
    }

    $statement = $statements[0]

    if (
        $statement.Sid -cne $Expected.StatementId -or
        $statement.Effect -cne "Allow"
    ) {
        throw "Lambda permission statement differs."
    }

    Assert-PlatformStringSet -Actual @($statement.Action) `
        -Expected @($Expected.Action) -Label "Lambda permission action"

    Assert-PlatformStringSet -Actual @($statement.Resource) `
        -Expected @($Expected.FunctionName) -Label "Lambda permission resource"

    Assert-PlatformStringSet `
        -Actual @($statement.Principal.PSObject.Properties.Name) `
        -Expected @("Service") -Label "Lambda permission principal type"

    Assert-PlatformStringSet -Actual @($statement.Principal.Service) `
        -Expected @($Expected.Principal) -Label "Lambda permission principal"

    $sourcePatterns = @(
        $statement.Condition.ArnLike.'AWS:SourceArn'
        $statement.Condition.StringLike.'AWS:SourceArn'
    ) | Where-Object { $null -ne $_ }

    Assert-PlatformStringSet -Actual @($sourcePatterns) `
        -Expected @($Expected.SourceArn) -Label "Lambda permission source ARN"

    Assert-PlatformStringSet `
        -Actual @($statement.Condition.StringEquals.'AWS:SourceAccount') `
        -Expected @($Expected.SourceAccount) `
        -Label "Lambda permission source account"
}

function Ensure-PlatformApiInvokePermission {
    param(
        [object]$Config,

        [ValidateSet("Demo", "Management")]
        [string]$Kind,

        [string]$ApiId,

        [ValidateSet("demo-api", "job-api", "execution-api")]
        [string]$Source,

        [string]$FunctionArn
    )

    $expected = New-PlatformApiPermissionRequest `
        -Config $Config -Kind $Kind -ApiId $ApiId `
        -Source $Source -FunctionArn $FunctionArn

    $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "lambda", "list-tags",
        "--resource", $FunctionArn
    )

    Assert-PlatformTagMap -Config $Config `
        -TagMap $tags.Tags -Resource $FunctionArn

    $current = Get-PlatformLambdaPolicyOrNull `
        -Config $Config -FunctionArn $FunctionArn

    if ($null -ne $current) {
        $policy = ConvertFrom-Json -InputObject $current.Policy -ErrorAction Stop
        Assert-PlatformApiInvokePolicy -Expected $expected -Policy $policy
        return
    }

    $requestPath = Write-PlatformJson `
        -RelativePath "requests/permission-$ApiId-$Source.json" `
        -Value $expected

    Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "lambda", "add-permission",
        "--cli-input-json", "file://$requestPath"
    ) | Out-Null

    $confirmed = Get-PlatformLambdaPolicyOrNull `
        -Config $Config -FunctionArn $FunctionArn

    if ($null -eq $confirmed) {
        throw "Lambda permission could not be confirmed."
    }

    $policy = ConvertFrom-Json -InputObject $confirmed.Policy -ErrorAction Stop
    Assert-PlatformApiInvokePolicy -Expected $expected -Policy $policy
}