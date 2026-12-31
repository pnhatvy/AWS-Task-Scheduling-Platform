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

# Demo deployment must expose exactly the routes implemented by its handler.
$demoHandlerPath = Join-Path (Get-PlatformRoot) `
    "backend/functions/demo-api/index.mjs"

$demoHandlerText = [System.IO.File]::ReadAllText(
    $demoHandlerPath,
    [System.Text.Encoding]::UTF8
)

$demoHandlerRoutes = @(
    foreach ($routeMatch in [regex]::Matches(
        $demoHandlerText,
        'case "(GET|POST) (/[^"]+)":'
    )) {
        $routeMatch.Groups[1].Value + " " + $routeMatch.Groups[2].Value
    }
)

if ($demoHandlerRoutes.Count -eq 0) {
    throw "No Demo handler routes discovered. Check the contract test."
}

# Every endpoint accepted by validation must have a matching handler.
$endpointValidatorPath = Join-Path (Get-PlatformRoot) `
    "backend/shared/validators/endpoint.validator.mjs"

$endpointValidatorText = [System.IO.File]::ReadAllText(
    $endpointValidatorPath,
    [System.Text.Encoding]::UTF8
)

$allowedEndpointRoutes = @(
    foreach ($methodMatch in [regex]::Matches(
        $endpointValidatorText,
        '(?s)\b(GET|POST):\s*Object\.freeze\(\[(.*?)\]\)'
    )) {
        foreach ($pathMatch in [regex]::Matches(
            $methodMatch.Groups[2].Value,
            '"(/[^"]+)"'
        )) {
            $methodMatch.Groups[1].Value + " " + $pathMatch.Groups[1].Value
        }
    }
)

if ($allowedEndpointRoutes.Count -eq 0) {
    throw "No allowed endpoints discovered. Check the contract test."
}

Assert-PlatformStringSet `
    -Actual $demoHandlerRoutes `
    -Expected $allowedEndpointRoutes `
    -Label "Demo handlers versus endpoint allowlist"

Assert-PlatformStringSet `
    -Actual @($demo.Routes | ForEach-Object { $_.RouteKey }) `
    -Expected $demoHandlerRoutes `
    -Label "Demo deployed routes versus backend handlers"

Write-Host "[PASS] Demo routes match handlers and endpoint allowlist."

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

$demoFunctionArn = "arn:aws:lambda:$($config.region):$($config.expectedAccountId):function:task-scheduling-demo-api"

$demoPermissions = @(Get-PlatformApiPermissionRequests `
    -Config $config -Kind Demo -ApiId "api123" `
    -Source "demo-api" -FunctionArn $demoFunctionArn)

foreach ($demoRoute in $demo.Routes) {
    $demoMethod, $demoPath = $demoRoute.RouteKey -split " ", 2

    $demoInvokeArn = (
        "arn:aws:execute-api:{0}:{1}:api123/prod/{2}{3}" -f
        $config.region,
        $config.expectedAccountId,
        $demoMethod,
        $demoPath
    )

    if (@($demoPermissions | Where-Object {
        $demoInvokeArn -clike $_.SourceArn
    }).Count -eq 0) {
        throw "Demo invoke permission does not cover route: $($demoRoute.RouteKey)"
    }
}

Write-Host "[PASS] Demo invoke permission covers every deployed route."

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

$demoPolicy = [PSCustomObject]@{
    Version = "2012-10-17"
    Statement = @(
        foreach ($permissionItem in $demoPermissions) {
            (New-PlatformLocalApiPolicy -Permission $permissionItem).Statement
        }
    )
}
Assert-PlatformApiInvokePolicy -Expected $demoPermissions -Policy $demoPolicy
Write-Host "[PASS] Complete GET and exact POST Demo permissions accepted."

$demoGetOnly = New-PlatformLocalApiPolicy -Permission $demoPermissions[0]
Assert-PlatformApiLocalThrows -Label "Demo GET-only policy rejected by final verification" -Action {
    Assert-PlatformApiInvokePolicy -Expected $demoPermissions -Policy $demoGetOnly
}
Assert-PlatformApiInvokePolicy -Expected $demoPermissions `
    -Policy $demoGetOnly -AllowMissing
Write-Host "[PASS] Existing GET-only policy accepted only for permission migration."

$broadPost = $demoPolicy | ConvertTo-Json -Depth 12 | ConvertFrom-Json
$broadPost.Statement[1].Condition.ArnLike.'AWS:SourceArn' = (
    "arn:aws:execute-api:$($config.region):$($config.expectedAccountId):api123/*/POST/*"
)
Assert-PlatformApiLocalThrows -Label "Overbroad POST permission rejected" -Action {
    Assert-PlatformApiInvokePolicy -Expected $demoPermissions -Policy $broadPost
}

$wrongApiPost = $demoPolicy | ConvertTo-Json -Depth 12 | ConvertFrom-Json
$wrongApiPost.Statement[1].Condition.ArnLike.'AWS:SourceArn' = (
    "arn:aws:execute-api:$($config.region):$($config.expectedAccountId):otherapi/*/POST/demo/reports"
)
Assert-PlatformApiLocalThrows -Label "Cross-API POST permission rejected" -Action {
    Assert-PlatformApiInvokePolicy -Expected $demoPermissions -Policy $wrongApiPost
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

$savedAwsFunction = ${function:Invoke-PlatformAwsJson}
$savedJsonFunction = ${function:Write-PlatformJson}
try {
    $script:PermissionMigrationPolicy = $demoGetOnly
    $script:PermissionMigrationAdds = 0
    $script:PermissionMigrationRevision = 1
    $script:PermissionMigrationMode = "Healthy"
    $script:PermissionMigrationRequest = $null

    function Write-PlatformJson {
        param([string]$RelativePath, [object]$Value)
        $script:PermissionMigrationRequest = $Value
        return "mock-permission.json"
    }

    function Invoke-PlatformAwsJson {
        param([object]$Config, [string[]]$CommandArgs)
        if ($CommandArgs[0] -cne "lambda") { throw "Unexpected migration service." }
        switch ($CommandArgs[1]) {
            "list-tags" {
                return [PSCustomObject]@{
                    Tags = [PSCustomObject](Get-PlatformTagMap -Config $Config)
                }
            }
            "get-policy" {
                return [PSCustomObject]@{
                    Policy = ConvertTo-Json -InputObject $script:PermissionMigrationPolicy -Depth 12
                    RevisionId = [string]$script:PermissionMigrationRevision
                }
            }
            "add-permission" {
                $script:PermissionMigrationAdds++
                $request = $script:PermissionMigrationRequest
                if ($request.RevisionId -cne [string]$script:PermissionMigrationRevision) {
                    throw "Policy revision was not preserved."
                }
                if ($script:PermissionMigrationMode -ceq "Denied") {
                    throw "Simulated permission denial."
                }
                $statement = (New-PlatformLocalApiPolicy -Permission $request).Statement[0]
                $script:PermissionMigrationPolicy.Statement = @(
                    $script:PermissionMigrationPolicy.Statement
                ) + @($statement)
                $script:PermissionMigrationRevision++
                if ($script:PermissionMigrationMode -ceq "LostResponse") {
                    throw "Simulated lost permission response."
                }
                return [PSCustomObject]@{ Statement = "confirmed" }
            }
            default { throw "Unexpected migration operation." }
        }
    }

    Ensure-PlatformApiInvokePermission -Config $config -Kind Demo `
        -ApiId "api123" -Source "demo-api" -FunctionArn $demoFunctionArn
    if ($script:PermissionMigrationAdds -ne 1) {
        throw "Migration must add only the missing POST statement."
    }
    Assert-PlatformApiInvokePolicy -Expected $demoPermissions `
        -Policy $script:PermissionMigrationPolicy
    Write-Host "[PASS] Existing GET permission preserved; exact POST added and read back."

    Ensure-PlatformApiInvokePermission -Config $config -Kind Demo `
        -ApiId "api123" -Source "demo-api" -FunctionArn $demoFunctionArn
    if ($script:PermissionMigrationAdds -ne 1) { throw "Repeated migration added permission." }
    Write-Host "[PASS] Repeated permission migration performs no additional write."

    $script:PermissionMigrationPolicy = New-PlatformLocalApiPolicy -Permission $demoPermissions[0]
    $script:PermissionMigrationMode = "Denied"
    Assert-PlatformApiLocalThrows -Label "Permission denial stops migration without claiming success" -Action {
        Ensure-PlatformApiInvokePermission -Config $config -Kind Demo `
            -ApiId "api123" -Source "demo-api" -FunctionArn $demoFunctionArn
    }
    if (@($script:PermissionMigrationPolicy.Statement).Count -ne 1) {
        throw "Denied migration changed the policy."
    }

    $script:PermissionMigrationMode = "LostResponse"
    Assert-PlatformApiLocalThrows -Label "Lost add-permission response remains a failure" -Action {
        Ensure-PlatformApiInvokePermission -Config $config -Kind Demo `
            -ApiId "api123" -Source "demo-api" -FunctionArn $demoFunctionArn
    }
    $addsBeforeRetry = $script:PermissionMigrationAdds
    $script:PermissionMigrationMode = "Healthy"
    Ensure-PlatformApiInvokePermission -Config $config -Kind Demo `
        -ApiId "api123" -Source "demo-api" -FunctionArn $demoFunctionArn
    if ($script:PermissionMigrationAdds -ne $addsBeforeRetry) {
        throw "Retry repeated an already applied permission."
    }
    Write-Host "[PASS] Retry resolves an already applied permission using fresh readback."
}
finally {
    Set-Item -Path Function:Invoke-PlatformAwsJson -Value $savedAwsFunction
    Set-Item -Path Function:Write-PlatformJson -Value $savedJsonFunction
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
