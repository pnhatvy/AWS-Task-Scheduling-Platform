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
                foreach ($demoRouteKey in @(
                    "GET /health"
                    "GET /error"
                    "GET /demo/health"
                    "GET /demo/error"
                    "GET /demo/unstable"
                    "GET /demo/timeout"
                    "GET /demo/reports"
                    "POST /demo/reports"
                )) {
                    [PSCustomObject]@{
                        RouteKey = $demoRouteKey
                        Source = "demo-api"
                    }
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

function Get-PlatformApiPermissionRequests {
    param(
        [object]$Config,
        [ValidateSet("Demo", "Management")][string]$Kind,
        [string]$ApiId,
        [ValidateSet("demo-api", "job-api", "execution-api")][string]$Source,
        [string]$FunctionArn
    )

    $primary = New-PlatformApiPermissionRequest `
        -Config $Config -Kind $Kind -ApiId $ApiId `
        -Source $Source -FunctionArn $FunctionArn

    $primary

    if ($Kind -ceq "Demo" -and $Source -ceq "demo-api") {
        $post = @{} + $primary
        $post.StatementId = "$($primary.StatementId)-PostReports"
        $post.SourceArn = "arn:aws:execute-api:$($Config.region):$($Config.expectedAccountId):$ApiId/*/POST/demo/reports"
        $post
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

function Assert-PlatformApiInvokeSinglePolicy {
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

function Assert-PlatformApiInvokePolicy {
    param([object]$Expected, [object]$Policy, [switch]$AllowMissing)

    $expectedItems = @($Expected)
    $statements = @($Policy.Statement | Where-Object { $null -ne $_ })
    $expectedIds = @($expectedItems | ForEach-Object { $_.StatementId })

    if (
        $Policy.Version -cne "2012-10-17" -or
        $expectedItems.Count -eq 0 -or
        @($expectedIds | Select-Object -Unique).Count -ne $expectedItems.Count
    ) {
        throw "Unexpected Lambda policy structure or expected statements."
    }

    if (-not $AllowMissing -and $statements.Count -ne $expectedItems.Count) {
        throw "Unexpected Lambda policy structure or additional statements."
    }

    foreach ($statement in $statements) {
        $matches = @($expectedItems | Where-Object {
            $_.StatementId -ceq $statement.Sid
        })
        $duplicates = @($statements | Where-Object {
            $_.Sid -ceq $statement.Sid
        })

        if ($matches.Count -ne 1 -or $duplicates.Count -ne 1) {
            throw "Unexpected Lambda permission statement."
        }

        Assert-PlatformApiInvokeSinglePolicy -Expected $matches[0] -Policy (
            [PSCustomObject]@{
                Version = $Policy.Version
                Statement = @($statement)
            }
        )
    }
}

function Ensure-PlatformApiInvokePermission {
    param(
        [object]$Config,
        [ValidateSet("Demo", "Management")][string]$Kind,
        [string]$ApiId,
        [ValidateSet("demo-api", "job-api", "execution-api")][string]$Source,
        [string]$FunctionArn
    )

    $expected = @(Get-PlatformApiPermissionRequests `
        -Config $Config -Kind $Kind -ApiId $ApiId `
        -Source $Source -FunctionArn $FunctionArn)

    $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "lambda", "list-tags", "--resource", $FunctionArn
    )
    Assert-PlatformTagMap -Config $Config `
        -TagMap $tags.Tags -Resource $FunctionArn

    foreach ($permission in $expected) {
        $current = Get-PlatformLambdaPolicyOrNull `
            -Config $Config -FunctionArn $FunctionArn
        $request = @{} + $permission

        if ($null -ne $current) {
            $policy = ConvertFrom-Json -InputObject $current.Policy -ErrorAction Stop
            # A known subset is accepted only while adding missing statements.
            # The read-only verifier always requires the complete policy.
            Assert-PlatformApiInvokePolicy -Expected $expected `
                -Policy $policy -AllowMissing

            $present = @($policy.Statement | Where-Object {
                $_.Sid -ceq $permission.StatementId
            })
            if ($present.Count -eq 1) { continue }

            if ([string]::IsNullOrWhiteSpace([string]$current.RevisionId)) {
                throw "Lambda policy revision is required before adding permission."
            }
            $request.RevisionId = [string]$current.RevisionId
        }

        $requestPath = Write-PlatformJson `
            -RelativePath "requests/permission-$($permission.StatementId).json" `
            -Value $request

        Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "lambda", "add-permission", "--cli-input-json", "file://$requestPath"
        ) | Out-Null

        $confirmed = Get-PlatformLambdaPolicyOrNull `
            -Config $Config -FunctionArn $FunctionArn
        if ($null -eq $confirmed) {
            throw "Lambda permission could not be confirmed."
        }

        $confirmedPolicy = ConvertFrom-Json -InputObject $confirmed.Policy -ErrorAction Stop
        Assert-PlatformApiInvokePolicy -Expected $expected `
            -Policy $confirmedPolicy -AllowMissing
        $added = @($confirmedPolicy.Statement | Where-Object {
            $_.Sid -ceq $permission.StatementId
        })
        if ($added.Count -ne 1) {
            throw "Added Lambda permission is not visible on readback."
        }
    }

    $final = Get-PlatformLambdaPolicyOrNull -Config $Config -FunctionArn $FunctionArn
    if ($null -eq $final) { throw "Lambda invoke policy is missing after update." }
    $finalPolicy = ConvertFrom-Json -InputObject $final.Policy -ErrorAction Stop
    Assert-PlatformApiInvokePolicy -Expected $expected -Policy $finalPolicy
}
