$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")
. (Join-Path $PSScriptRoot "platform.api.ps1")

$config = Read-PlatformConfig -Path (
    Join-Path $PSScriptRoot "../platform.config.json"
)

function Assert-PlatformApiLocalThrows {
    param(
        [scriptblock]$Action,
        [string]$Label
    )

    $rejected = $false

    try {
        & $Action | Out-Null
    }
    catch {
        $rejected = $true
    }

    if (-not $rejected) {
        throw "Expected rejection: $Label"
    }

    Write-Host "[PASS] $Label"
}

$management = Get-PlatformApiDefinition -Config $config -Kind Management
$demo = Get-PlatformApiDefinition -Config $config -Kind Demo

# Compare the route list with the real backend handler switches.
$backendRoutes = @()

foreach ($source in @("job-api", "execution-api")) {
    $handlerPath = Join-Path (Get-PlatformRoot) "backend/functions/$source/index.mjs"
    $handlerText = [System.IO.File]::ReadAllText(
        $handlerPath,
        [System.Text.Encoding]::UTF8
    )

    foreach ($match in [regex]::Matches($handlerText, 'case "([^"]+)":')) {
        $backendRoutes += $match.Groups[1].Value
    }
}

Assert-PlatformStringSet `
    -Actual @($management.Routes | ForEach-Object { $_.RouteKey }) `
    -Expected $backendRoutes `
    -Label "Management routes versus backend handlers"

Write-Host "[PASS] Management route definitions match backend handlers."

foreach ($route in $management.Routes) {
    $request = New-PlatformApiRouteRequest `
        -Config $config -Kind Management `
        -ApiId "api123" -RouteKey $route.RouteKey `
        -IntegrationId "int123" -AuthorizerId "auth123"

    if (
        $request.AuthorizationType -cne "JWT" -or
        $request.AuthorizerId -cne "auth123"
    ) {
        throw "Management route is not protected."
    }

    Assert-PlatformStringSet -Actual @($request.AuthorizationScopes) `
        -Expected @("openid") -Label "Management route scope"
}

Write-Host "[PASS] Every Management route requires JWT and openid."

foreach ($route in $demo.Routes) {
    $request = New-PlatformApiRouteRequest `
        -Config $config -Kind Demo `
        -ApiId "api123" -RouteKey $route.RouteKey `
        -IntegrationId "int123"

    if (
        $request.AuthorizationType -cne "NONE" -or
        $request.Contains("AuthorizerId")
    ) {
        throw "Unexpected Demo route authorization."
    }
}

Write-Host "[PASS] Demo routes remain separate from Management authorization."

$apiRequest = New-PlatformHttpApiRequest -Config $config -Kind Management

Assert-PlatformStringSet `
    -Actual @($apiRequest.CorsConfiguration.AllowOrigins) `
    -Expected @($config.frontendOrigin) -Label "CORS origins"

if ($apiRequest.CorsConfiguration.AllowCredentials -ne $false) {
    throw "Unexpected credentialed CORS."
}

Write-Host "[PASS] CORS uses the configured origin without credentials."

$jwt = New-PlatformJwtAuthorizerRequest `
    -Config $config -ApiId "api123" `
    -PoolId "$($config.region)_TestPool1" -ClientId "client123"

if (
    $jwt.AuthorizerType -cne "JWT" -or
    $jwt.JwtConfiguration.Issuer -cne
        "https://cognito-idp.$($config.region).amazonaws.com/$($config.region)_TestPool1"
) {
    throw "JWT configuration differs."
}

Assert-PlatformStringSet -Actual @($jwt.IdentitySource) `
    -Expected @('$request.header.Authorization') -Label "JWT identity source"

Assert-PlatformStringSet -Actual @($jwt.JwtConfiguration.Audience) `
    -Expected @("client123") -Label "JWT audience"

Write-Host "[PASS] JWT issuer, audience and identity source are explicit."

Assert-PlatformApiLocalThrows -Label "Management route without authorizer rejected" -Action {
    New-PlatformApiRouteRequest -Config $config -Kind Management `
        -ApiId "api123" -RouteKey "GET /api/v1/jobs" `
        -IntegrationId "int123"
}

Assert-PlatformApiLocalThrows -Label "Management route on Demo API rejected" -Action {
    New-PlatformApiRouteRequest -Config $config -Kind Demo `
        -ApiId "api123" -RouteKey "GET /api/v1/jobs" `
        -IntegrationId "int123"
}

Assert-PlatformApiLocalThrows -Label "Unknown route rejected" -Action {
    New-PlatformApiRouteRequest -Config $config -Kind Management `
        -ApiId "api123" -RouteKey 'ANY /{proxy+}' `
        -IntegrationId "int123" -AuthorizerId "auth123"
}

Assert-PlatformApiLocalThrows -Label "Cross-account integration target rejected" -Action {
    New-PlatformApiIntegrationRequest -Config $config `
        -ApiId "api123" -Source "job-api" `
        -FunctionArn "arn:aws:lambda:$($config.region):999999999999:function:task-scheduling-job-api"
}

Assert-PlatformApiLocalThrows -Label "Recovery Lambda HTTP integration rejected" -Action {
    New-PlatformApiIntegrationRequest -Config $config `
        -ApiId "api123" -Source "activation-recovery" `
        -FunctionArn "arn:aws:lambda:$($config.region):$($config.expectedAccountId):function:task-scheduling-activation-recovery"
}

Write-Host "API request tests passed. These builders do not call AWS."

$functionArn = "arn:aws:lambda:$($config.region):$($config.expectedAccountId):function:task-scheduling-job-api"

$permission = New-PlatformApiPermissionRequest `
    -Config $config -Kind Management -ApiId "api123" `
    -Source "job-api" -FunctionArn $functionArn

function New-PlatformLocalApiPolicy {
    param(
        [object]$Permission,

        [ValidateSet("ArnLike", "StringLike")]
        [string]$SourceOperator = "ArnLike"
    )

    $conditions = [ordered]@{
        StringEquals = [PSCustomObject]@{
            "AWS:SourceAccount" = $Permission.SourceAccount
        }
    }

    $conditions[$SourceOperator] = [PSCustomObject]@{
        "AWS:SourceArn" = $Permission.SourceArn
    }

    return [PSCustomObject]@{
        Version = "2012-10-17"
        Statement = @(
            [PSCustomObject]@{
                Sid = $Permission.StatementId
                Effect = "Allow"
                Principal = [PSCustomObject]@{
                    Service = $Permission.Principal
                }
                Action = $Permission.Action
                Resource = $Permission.FunctionName
                Condition = [PSCustomObject]$conditions
            }
        )
    }
}

foreach ($sourceOperator in @("ArnLike", "StringLike")) {
    $validPolicy = New-PlatformLocalApiPolicy `
        -Permission $permission -SourceOperator $sourceOperator

    Assert-PlatformApiInvokePolicy `
        -Expected $permission -Policy $validPolicy

    Write-Host "[PASS] Scoped permission accepted with $sourceOperator."
}

$widePolicy = New-PlatformLocalApiPolicy -Permission $permission
$widePolicy.Statement[0].Condition.ArnLike.'AWS:SourceArn' = "*"

Assert-PlatformApiLocalThrows -Label "Wildcard permission source rejected" -Action {
    Assert-PlatformApiInvokePolicy -Expected $permission -Policy $widePolicy
}

$wrongAccountPolicy = New-PlatformLocalApiPolicy -Permission $permission
$wrongAccountPolicy.Statement[0].Condition.StringEquals.'AWS:SourceAccount' = "999999999999"

Assert-PlatformApiLocalThrows -Label "Wrong permission source account rejected" -Action {
    Assert-PlatformApiInvokePolicy -Expected $permission -Policy $wrongAccountPolicy
}

$extraPolicy = New-PlatformLocalApiPolicy -Permission $permission
$extraPolicy.Statement = @($extraPolicy.Statement) + (
    [PSCustomObject]@{ Sid = "UnexpectedStatement" }
)

Assert-PlatformApiLocalThrows -Label "Additional permission statement rejected" -Action {
    Assert-PlatformApiInvokePolicy -Expected $permission -Policy $extraPolicy
}

# Mock only policy reads for the following tests.
$script:PlatformLocalPolicyMode = "Missing"

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    if (
        $CommandArgs.Count -ne 4 -or
        $CommandArgs[0] -cne "lambda" -or
        $CommandArgs[1] -cne "get-policy"
    ) {
        throw "Unexpected AWS command in policy local tests."
    }

    if ($script:PlatformLocalPolicyMode -ceq "Missing") {
        throw (New-PlatformAwsFailure `
            -Service "lambda" -Operation "get-policy" `
            -Details "An error occurred (ResourceNotFoundException) when calling GetPolicy: absent")
    }

    throw (New-PlatformAwsFailure `
        -Service "lambda" -Operation "get-policy" `
        -Details "An error occurred (AccessDeniedException) when calling GetPolicy: denied")
}

$missingPolicy = Get-PlatformLambdaPolicyOrNull `
    -Config $config -FunctionArn $functionArn

if ($null -ne $missingPolicy) {
    throw "A missing policy was not represented as null."
}

Write-Host "[PASS] Only ResourceNotFound is treated as missing policy."

$script:PlatformLocalPolicyMode = "Denied"

Assert-PlatformApiLocalThrows -Label "AccessDenied is preserved as failure" -Action {
    Get-PlatformLambdaPolicyOrNull -Config $config -FunctionArn $functionArn
}

$unknownFailure = New-PlatformAwsFailure `
    -Service "lambda" -Operation "get-policy" `
    -Details "Unrecognized command failure"

if ($null -ne $unknownFailure.Data["AwsErrorCode"]) {
    throw "Unknown failure was incorrectly classified."
}

Write-Host "[PASS] Unknown CLI failure is not classified as missing."
Write-Host "API permission tests passed. AWS CLI was mocked; no AWS request was sent."

. (Join-Path $PSScriptRoot "platform.api-deploy.ps1")

$httpExpected = New-PlatformHttpApiRequest -Config $config -Kind Management
$httpActual = [PSCustomObject]@{
    ApiId = "api123"
    Name = $httpExpected.Name
    ProtocolType = "HTTP"
    DisableExecuteApiEndpoint = $false
    ApiEndpoint = "https://api123.execute-api.$($config.region).amazonaws.com"
    Tags = [PSCustomObject](Get-PlatformTagMap -Config $config)
    CorsConfiguration = [PSCustomObject]$httpExpected.CorsConfiguration
}

Assert-PlatformHttpApi -Config $config `
    -Expected $httpExpected -Actual $httpActual

Write-Host "[PASS] Matching HTTP API response accepted."

$badCors = $httpActual |
    ConvertTo-Json -Depth 32 |
    ConvertFrom-Json

$badCors.CorsConfiguration.AllowOrigins = @("*")

Assert-PlatformApiLocalThrows -Label "Wildcard CORS response rejected" -Action {
    Assert-PlatformHttpApi -Config $config `
        -Expected $httpExpected -Actual $badCors
}

$integrationExpected = New-PlatformApiIntegrationRequest `
    -Config $config -ApiId "api123" -Source "job-api" `
    -FunctionArn $functionArn

$integrationActual = [PSCustomObject]@{
    IntegrationId = "int123"
    IntegrationType = "AWS_PROXY"
    IntegrationMethod = "POST"
    IntegrationUri = $functionArn
    PayloadFormatVersion = "2.0"
    TimeoutInMillis = 30000
    CredentialsArn = $null
    ConnectionId = $null
    ConnectionType = "INTERNET"
}

Assert-PlatformApiIntegration `
    -Expected $integrationExpected -Actual $integrationActual

Write-Host "[PASS] Matching Lambda integration response accepted."

$integrationActual.IntegrationUri = "arn:another-function"

Assert-PlatformApiLocalThrows -Label "Changed integration response rejected" -Action {
    Assert-PlatformApiIntegration `
        -Expected $integrationExpected -Actual $integrationActual
}

$routeExpected = New-PlatformApiRouteRequest `
    -Config $config -Kind Management -ApiId "api123" `
    -RouteKey "GET /api/v1/jobs" `
    -IntegrationId "int123" -AuthorizerId "auth123"

$routeActual = [PSCustomObject]@{
    RouteKey = "GET /api/v1/jobs"
    Target = "integrations/int123"
    AuthorizationType = "JWT"
    AuthorizerId = "auth123"
    AuthorizationScopes = @("openid")
}

Assert-PlatformApiRoute -Expected $routeExpected -Actual $routeActual
Write-Host "[PASS] Matching protected route response accepted."

$routeActual.AuthorizationType = "NONE"

Assert-PlatformApiLocalThrows -Label "Management authorization downgrade rejected" -Action {
    Assert-PlatformApiRoute -Expected $routeExpected -Actual $routeActual
}

Write-Host "API response tests passed. No deployment function was executed."
