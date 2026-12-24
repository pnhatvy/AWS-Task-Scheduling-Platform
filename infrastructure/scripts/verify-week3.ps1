[CmdletBinding()]
param(
    [ValidateSet("us-east-1", "us-west-2")]
    [string]$Region = "us-east-1",

    [ValidatePattern('^\d{12}$')]
    [string]$ExpectedAccountId = "411466268282",

    [string]$ManagementApiId = "8ge9076jek",
    [string]$AuthorizerId = "tipmdc",

    [string]$ExpectedIssuer =
        "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_s709jXtBp",

    [string]$ExpectedAudience = "5pslj9sa53bp8ce98r9t2tc9q9",
    [string]$AllowedOrigin = "http://localhost:5174",

    [ValidateRange(1, 3653)]
    [int]$RetentionDays = 30
)

$ErrorActionPreference = "Stop"

$script:Week3Passed = 0
$script:Week3Failed = 0

function Get-AwsJson {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$CommandArgs
    )

    $rawOutput = & aws @CommandArgs `
        --region $Region `
        --output json `
        --no-cli-pager

    if ($LASTEXITCODE -ne 0) {
        throw "AWS CLI failed: $($CommandArgs[0]) $($CommandArgs[1])."
    }

    $jsonText = $rawOutput | Out-String

    if ([string]::IsNullOrWhiteSpace($jsonText)) {
        throw "AWS CLI returned no JSON."
    }

    $parsed = ConvertFrom-Json -InputObject $jsonText -ErrorAction Stop

    # Preserve arrays as one return value for Windows PowerShell.
    return ,$parsed
}

function Assert-Condition {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Assert-Set {
    param(
        [object[]]$Actual,
        [object[]]$Expected,
        [string]$Label
    )

    $actualValues = @(
        $Actual |
            ForEach-Object { [string]$_ } |
            Sort-Object -Unique
    )

    $expectedValues = @(
        $Expected |
            ForEach-Object { [string]$_ } |
            Sort-Object -Unique
    )

    Assert-Condition `
        (($actualValues -join "|") -ceq ($expectedValues -join "|")) `
        "$Label does not match the expected values."
}

function Find-One {
    param(
        [object[]]$Items,
        [string]$Property,
        [string]$Value
    )

    $matches = @(
        foreach ($item in $Items) {
            if ($item.$Property -ceq $Value) {
                $item
            }
        }
    )

    Assert-Condition `
        ($matches.Count -eq 1) `
        "Expected exactly one $Property matching $Value."

    return $matches[0]
}

function Test-Check {
    param(
        [string]$Name,
        [scriptblock]$Body
    )

    try {
        & $Body

        $script:Week3Passed++
        Write-Host "[PASS] $Name" -ForegroundColor Green
    }
    catch {
        $script:Week3Failed++
        Write-Host "[FAIL] $Name" -ForegroundColor Red
        Write-Host "       $($_.Exception.Message)"
    }
}

Write-Host "=== Week 3 Configuration Verification ==="
Write-Host "Read-only AWS configuration checks."
Write-Host "Region: $Region"
Write-Host "Checked at: $([DateTimeOffset]::UtcNow.ToString('o'))"

if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
    Write-Host "[FAIL] AWS CLI is not available." -ForegroundColor Red
    exit 2
}

try {
    $identity = Get-AwsJson @(
        "sts", "get-caller-identity",
        "--query", "{Account:Account}"
    )

    Assert-Condition `
        ($identity.Account -ceq $ExpectedAccountId) `
        "AWS account differs from ExpectedAccountId."

    Write-Host "[PASS] AWS account: $($identity.Account)" -ForegroundColor Green
}
catch {
    Write-Host "[FAIL] AWS identity check" -ForegroundColor Red
    Write-Host $_.Exception.Message
    exit 2
}

$lambdaPrefix = "arn:aws:lambda:${Region}:${ExpectedAccountId}:function:"
$expectedRole = "arn:aws:iam::${ExpectedAccountId}:role/LabRole"

$functions = @(
    @{ Name = "task-scheduling-demo-api"; Memory = 128; Timeout = 15 }
    @{ Name = "task-scheduling-worker"; Memory = 256; Timeout = 60 }
    @{ Name = "task-scheduling-job-api"; Memory = 256; Timeout = 30 }
    @{ Name = "task-scheduling-execution-api"; Memory = 128; Timeout = 15 }
)

foreach ($expectedFunction in $functions) {
    Test-Check "Lambda: $($expectedFunction.Name)" {
        $config = Get-AwsJson @(
            "lambda", "get-function-configuration",
            "--function-name", $expectedFunction.Name,
            "--query",
            "{Name:FunctionName,Runtime:Runtime,Handler:Handler,Role:Role,State:State,Update:LastUpdateStatus,Memory:MemorySize,Timeout:Timeout,ActivationFlag:Environment.Variables.ENABLE_JOB_ACTIVATION}"
        )

        Assert-Condition ($config.Runtime -ceq "nodejs22.x") "Unexpected runtime."
        Assert-Condition ($config.Handler -ceq "index.handler") "Unexpected handler."
        Assert-Condition ($config.Role -ceq $expectedRole) "Unexpected execution role."
        Assert-Condition ($config.State -ceq "Active") "Lambda is not Active."
        Assert-Condition ($config.Update -ceq "Successful") "Last update is not Successful."
        Assert-Condition ($config.Memory -eq $expectedFunction.Memory) "Memory differs."
        Assert-Condition ($config.Timeout -eq $expectedFunction.Timeout) "Timeout differs."

        if ($expectedFunction.Name -ceq "task-scheduling-job-api") {
            Assert-Condition `
                ($config.ActivationFlag -ceq "true") `
                "ENABLE_JOB_ACTIVATION must be exactly true."
        }
    }
}

$tables = @(
    @{ Name = "TaskSchedulingJobs"; Keys = @("jobId:HASH") }
    @{
        Name = "TaskSchedulingExecutions"
        Keys = @("jobId:HASH", "executionKey:RANGE")
    }
)

foreach ($expectedTable in $tables) {
    Test-Check "DynamoDB: $($expectedTable.Name)" {
        $table = Get-AwsJson @(
            "dynamodb", "describe-table",
            "--table-name", $expectedTable.Name,
            "--query", "Table.{State:TableStatus,Keys:KeySchema}"
        )

        Assert-Condition ($table.State -ceq "ACTIVE") "Table is not ACTIVE."

        $actualKeys = @(
            foreach ($key in $table.Keys) {
                "$($key.AttributeName):$($key.KeyType)"
            }
        )

        Assert-Set $actualKeys $expectedTable.Keys "Table key schema"
    }
}

Test-Check "SQS: task-scheduling-dlq" {
    $queue = Get-AwsJson @(
        "sqs", "get-queue-url",
        "--queue-name", "task-scheduling-dlq"
    )

    Assert-Condition `
        (-not [string]::IsNullOrWhiteSpace($queue.QueueUrl)) `
        "Queue URL is missing."

    $queueInfo = Get-AwsJson @(
        "sqs", "get-queue-attributes",
        "--queue-url", $queue.QueueUrl,
        "--attribute-names", "QueueArn",
        "--query", "Attributes"
    )

    $expectedQueueArn =
        "arn:aws:sqs:${Region}:${ExpectedAccountId}:task-scheduling-dlq"

    Assert-Condition `
        ($queueInfo.QueueArn -ceq $expectedQueueArn) `
        "Queue ARN differs."
}

Test-Check "Scheduler group: task-scheduling-group" {
    $group = Get-AwsJson @(
        "scheduler", "get-schedule-group",
        "--name", "task-scheduling-group",
        "--query", "{Name:Name,State:State,Arn:Arn}"
    )

    Assert-Condition ($group.State -ceq "ACTIVE") "Schedule group is not ACTIVE."

    $expectedGroupArn =
        "arn:aws:scheduler:${Region}:${ExpectedAccountId}:schedule-group/task-scheduling-group"

    Assert-Condition ($group.Arn -ceq $expectedGroupArn) "Schedule group ARN differs."
}

Test-Check "Management API and CORS" {
    $api = Get-AwsJson @(
        "apigatewayv2", "get-api",
        "--api-id", $ManagementApiId,
        "--query",
        "{Protocol:ProtocolType,Endpoint:ApiEndpoint,Disabled:DisableExecuteApiEndpoint,Cors:CorsConfiguration}"
    )

    Assert-Condition ($api.Protocol -ceq "HTTP") "Expected an HTTP API."
    Assert-Condition (-not $api.Disabled) "Default execute-api endpoint is disabled."

    $expectedEndpoint =
        "https://${ManagementApiId}.execute-api.${Region}.amazonaws.com"

    Assert-Condition ($api.Endpoint -ceq $expectedEndpoint) "API endpoint differs."

    Assert-Set $api.Cors.AllowOrigins @($AllowedOrigin) "CORS origins"

    Assert-Set `
        $api.Cors.AllowMethods `
        @("GET", "POST", "PATCH", "DELETE", "OPTIONS") `
        "CORS methods"

    $corsHeaders = @(
        foreach ($header in $api.Cors.AllowHeaders) {
            ([string]$header).ToLowerInvariant()
        }
    )

    Assert-Set `
        $corsHeaders `
        @("authorization", "content-type") `
        "CORS headers"

    Assert-Condition (-not $api.Cors.AllowCredentials) "CORS credentials must be disabled."
    Assert-Condition ($api.Cors.MaxAge -eq 300) "CORS MaxAge must be 300."
}

Test-Check 'Management API stage: $default' {
    $stage = Get-AwsJson @(
        "apigatewayv2", "get-stage",
        "--api-id", $ManagementApiId,
        "--stage-name", '$default',
        "--query", "{Name:StageName,AutoDeploy:AutoDeploy}"
    )

    Assert-Condition ($stage.Name -ceq '$default') "Stage name differs."
    Assert-Condition ($stage.AutoDeploy -eq $true) "AutoDeploy must be enabled."
}

Test-Check "Management API JWT authorizer" {
    $authorizer = Get-AwsJson @(
        "apigatewayv2", "get-authorizer",
        "--api-id", $ManagementApiId,
        "--authorizer-id", $AuthorizerId,
        "--query",
        "{Type:AuthorizerType,Sources:IdentitySource,Jwt:JwtConfiguration}"
    )

    Assert-Condition ($authorizer.Type -ceq "JWT") "Expected a JWT authorizer."

    Assert-Set `
        $authorizer.Sources `
        @('$request.header.Authorization') `
        "Authorizer identity source"

    Assert-Condition `
        ($authorizer.Jwt.Issuer -ceq $ExpectedIssuer) `
        "JWT issuer differs."

    Assert-Set `
        $authorizer.Jwt.Audience `
        @($ExpectedAudience) `
        "JWT audience"
}

Test-Check "Management API routes and Lambda integrations" {
    $routes = Get-AwsJson @(
        "apigatewayv2", "get-routes",
        "--api-id", $ManagementApiId,
        "--query",
        "Items[].{Key:RouteKey,Auth:AuthorizationType,Authorizer:AuthorizerId,Scopes:AuthorizationScopes,Target:Target}"
    )

    $integrations = Get-AwsJson @(
        "apigatewayv2", "get-integrations",
        "--api-id", $ManagementApiId,
        "--query",
        "Items[].{Id:IntegrationId,Type:IntegrationType,Method:IntegrationMethod,Uri:IntegrationUri,Payload:PayloadFormatVersion,Timeout:TimeoutInMillis}"
    )

    $expectedRoutes = @(
        @{ Key = "POST /api/v1/jobs"; Function = "task-scheduling-job-api" }
        @{ Key = "GET /api/v1/jobs"; Function = "task-scheduling-job-api" }
        @{ Key = "GET /api/v1/jobs/{jobId}"; Function = "task-scheduling-job-api" }
        @{ Key = "PATCH /api/v1/jobs/{jobId}"; Function = "task-scheduling-job-api" }
        @{ Key = "DELETE /api/v1/jobs/{jobId}"; Function = "task-scheduling-job-api" }
        @{ Key = "POST /api/v1/jobs/{jobId}/activate"; Function = "task-scheduling-job-api" }
        @{ Key = "GET /api/v1/jobs/{jobId}/activation"; Function = "task-scheduling-job-api" }
        @{ Key = "GET /api/v1/jobs/{jobId}/executions"; Function = "task-scheduling-execution-api" }
        @{ Key = "GET /api/v1/jobs/{jobId}/executions/{executionKey}"; Function = "task-scheduling-execution-api" }
    )

    Assert-Condition (@($routes).Count -eq 9) "Expected exactly nine routes."

    foreach ($expectedRoute in $expectedRoutes) {
        $route = Find-One $routes "Key" $expectedRoute.Key

        Assert-Condition ($route.Auth -ceq "JWT") "Route lacks JWT: $($route.Key)"
        Assert-Condition `
            ($route.Authorizer -ceq $AuthorizerId) `
            "Wrong authorizer: $($route.Key)"

        Assert-Set $route.Scopes @("openid") "Scopes for $($route.Key)"

        Assert-Condition `
            ([string]$route.Target -cmatch '^integrations/.+$') `
            "Invalid integration target: $($route.Key)"

        $integrationId = $route.Target.Substring("integrations/".Length)
        $integration = Find-One $integrations "Id" $integrationId

        Assert-Condition ($integration.Type -ceq "AWS_PROXY") "Expected AWS_PROXY."
        Assert-Condition ($integration.Method -ceq "POST") "Integration method differs."
        Assert-Condition ($integration.Payload -ceq "2.0") "Payload version differs."
        Assert-Condition ($integration.Timeout -eq 30000) "Integration timeout differs."

        $expectedUri = "$lambdaPrefix$($expectedRoute.Function)"

        Assert-Condition `
            ($integration.Uri -ceq $expectedUri) `
            "Wrong Lambda target: $($route.Key)"
    }
}

$logFunctions = @(
    "task-scheduling-demo-api"
    "task-scheduling-worker"
    "task-scheduling-job-api"
    "task-scheduling-execution-api"
    "task-scheduling-activation-test"
)

foreach ($functionName in $logFunctions) {
    $logGroupName = "/aws/lambda/$functionName"

    Test-Check "Log retention: $functionName" {
        $logGroups = Get-AwsJson @(
            "logs", "describe-log-groups",
            "--log-group-name-prefix", $logGroupName,
            "--query", "logGroups[].{Name:logGroupName,Days:retentionInDays}"
        )

        $logGroup = Find-One $logGroups "Name" $logGroupName

        Assert-Condition `
            ($logGroup.Days -eq $RetentionDays) `
            "Expected retention of $RetentionDays days."
    }
}

$expectedAlarms = @(
    @{
        Name = "task-scheduling-worker-errors"
        Namespace = "AWS/Lambda"
        Metric = "Errors"
        Statistic = "Sum"
        DimensionName = "FunctionName"
        DimensionValue = "task-scheduling-worker"
    }
    @{
        Name = "task-scheduling-dlq-visible"
        Namespace = "AWS/SQS"
        Metric = "ApproximateNumberOfMessagesVisible"
        Statistic = "Maximum"
        DimensionName = "QueueName"
        DimensionValue = "task-scheduling-dlq"
    }
)

foreach ($expectedAlarm in $expectedAlarms) {
    Test-Check "Alarm configuration: $($expectedAlarm.Name)" {
        $alarms = Get-AwsJson @(
            "cloudwatch", "describe-alarms",
            "--alarm-names", $expectedAlarm.Name,
            "--query",
            "MetricAlarms[].{Name:AlarmName,Namespace:Namespace,Metric:MetricName,Statistic:Statistic,Dimensions:Dimensions,Period:Period,Evaluation:EvaluationPeriods,Datapoints:DatapointsToAlarm,Threshold:Threshold,Operator:ComparisonOperator,Missing:TreatMissingData,ActionsEnabled:ActionsEnabled,AlarmActions:AlarmActions,OkActions:OKActions,InsufficientActions:InsufficientDataActions,State:StateValue}"
        )

        $alarm = Find-One $alarms "Name" $expectedAlarm.Name

        Assert-Condition ($alarm.Namespace -ceq $expectedAlarm.Namespace) "Namespace differs."
        Assert-Condition ($alarm.Metric -ceq $expectedAlarm.Metric) "Metric differs."
        Assert-Condition ($alarm.Statistic -ceq $expectedAlarm.Statistic) "Statistic differs."
        Assert-Condition ($alarm.Period -eq 300) "Expected period of 300 seconds."
        Assert-Condition ($alarm.Evaluation -eq 1) "Expected one evaluation period."
        Assert-Condition ($alarm.Datapoints -eq 1) "Expected one datapoint to alarm."
        Assert-Condition ($alarm.Threshold -eq 1) "Expected threshold of 1."

        Assert-Condition `
            ($alarm.Operator -ceq "GreaterThanOrEqualToThreshold") `
            "Comparison operator differs."

        Assert-Condition ($alarm.Missing -ceq "notBreaching") "Missing-data handling differs."
        Assert-Condition ($alarm.ActionsEnabled -eq $false) "Actions must be disabled."
        Assert-Condition (@($alarm.AlarmActions).Count -eq 0) "Alarm actions are configured."
        Assert-Condition (@($alarm.OkActions).Count -eq 0) "OK actions are configured."
        Assert-Condition (@($alarm.InsufficientActions).Count -eq 0) "Insufficient-data actions are configured."
        Assert-Condition (@($alarm.Dimensions).Count -eq 1) "Expected one metric dimension."

        $dimension = Find-One `
            $alarm.Dimensions `
            "Name" `
            $expectedAlarm.DimensionName

        Assert-Condition `
            ($dimension.Value -ceq $expectedAlarm.DimensionValue) `
            "Metric dimension value differs."

        Write-Host "       Observed alarm state: $($alarm.State)"
    }
}

Write-Host ""
Write-Host "=== Verification Summary ==="
Write-Host "Passed: $script:Week3Passed"
Write-Host "Failed: $script:Week3Failed"
Write-Host "This checks configuration, not end-to-end execution or cleanup."

if ($script:Week3Failed -gt 0) {
    exit 1
}

exit 0