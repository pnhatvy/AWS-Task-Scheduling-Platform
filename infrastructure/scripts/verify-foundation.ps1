
$ErrorActionPreference = "Stop"

$Region = "us-east-1"
$env:AWS_PAGER = ""

$Passed = 0
$Failed = 0

function Invoke-Aws {
    $result = & aws @args --region $Region

    if ($LASTEXITCODE -ne 0) {
        throw "AWS CLI command failed: $($args -join ' ')"
    }

    return $result
}

function Test-Resource {
    param(
        [string]$Name,
        [scriptblock]$Check
    )

    try {
        $result = & $Check

        if ($result -ne $true) {
            throw "Unexpected resource configuration."
        }

        Write-Host "[PASS] $Name" -ForegroundColor Green
        $script:Passed++
    }
    catch {
        Write-Host "[FAIL] $Name" -ForegroundColor Red
        Write-Host "       $($_.Exception.Message)"
        $script:Failed++
    }
}

Write-Host "=== AWS Foundation Verification ===" -ForegroundColor Cyan

# 1. AWS environment

$AccountId = Invoke-Aws sts get-caller-identity `
    --query Account --output text

Write-Host "Account: $AccountId"
Write-Host "Region: $Region"
Write-Host ""

Test-Resource "IAM LabRole" {
    $Role = Invoke-Aws iam get-role `
        --role-name LabRole `
        --query Role.RoleName --output text

    $Role -eq "LabRole"
}

# 2. DynamoDB

Test-Resource "DynamoDB Jobs Table" {
    $Table = (
        Invoke-Aws dynamodb describe-table `
            --table-name TaskSchedulingJobs `
            --output json |
        Out-String | ConvertFrom-Json
    ).Table

    ($Table.TableStatus -eq "ACTIVE") -and
    ($Table.KeySchema.Count -eq 1) -and
    ($Table.KeySchema[0].AttributeName -eq "jobId") -and
    ($Table.KeySchema[0].KeyType -eq "HASH") -and
    ($Table.BillingModeSummary.BillingMode -eq "PAY_PER_REQUEST")
}

Test-Resource "DynamoDB Executions Table" {
    $Table = (
        Invoke-Aws dynamodb describe-table `
            --table-name TaskSchedulingExecutions `
            --output json |
        Out-String | ConvertFrom-Json
    ).Table

    ($Table.TableStatus -eq "ACTIVE") -and
    ($Table.KeySchema.Count -eq 2) -and
    ($Table.KeySchema[0].AttributeName -eq "jobId") -and
    ($Table.KeySchema[0].KeyType -eq "HASH") -and
    ($Table.KeySchema[1].AttributeName -eq "executionKey") -and
    ($Table.KeySchema[1].KeyType -eq "RANGE") -and
    ($Table.BillingModeSummary.BillingMode -eq "PAY_PER_REQUEST")
}

# 3. SQS

Test-Resource "SQS Dead Letter Queue" {
    $QueueUrl = Invoke-Aws sqs get-queue-url `
        --queue-name task-scheduling-dlq `
        --query QueueUrl --output text

    $Attributes = (
        Invoke-Aws sqs get-queue-attributes `
            --queue-url $QueueUrl `
            --attribute-names All `
            --output json |
        Out-String | ConvertFrom-Json
    ).Attributes

    ($Attributes.VisibilityTimeout -eq "30") -and
    ($Attributes.MessageRetentionPeriod -eq "345600") -and
    ($Attributes.SqsManagedSseEnabled -eq "true")
}

# 4. Lambda Functions

Test-Resource "Lambda Demo API" {
    $Config = Invoke-Aws lambda get-function-configuration `
        --function-name task-scheduling-demo-api `
        --output json |
        Out-String | ConvertFrom-Json

    ($Config.State -eq "Active") -and
    ($Config.Runtime -eq "nodejs22.x") -and
    ($Config.Handler -eq "index.handler") -and
    ($Config.MemorySize -eq 128) -and
    ($Config.Timeout -eq 15) -and
    ($Config.Role -eq "arn:aws:iam::${AccountId}:role/LabRole")
}

Test-Resource "Lambda Worker" {
    $Config = Invoke-Aws lambda get-function-configuration `
        --function-name task-scheduling-worker `
        --output json |
        Out-String | ConvertFrom-Json

    ($Config.State -eq "Active") -and
    ($Config.Runtime -eq "nodejs22.x") -and
    ($Config.Handler -eq "index.handler") -and
    ($Config.MemorySize -eq 128) -and
    ($Config.Timeout -eq 60) -and
    ($Config.Role -eq "arn:aws:iam::${AccountId}:role/LabRole")
}

# 5. API Gateway

$Apis = (
    Invoke-Aws apigatewayv2 get-apis --output json |
    Out-String | ConvertFrom-Json
).Items

$MatchingApis = @(
    $Apis | Where-Object {
        $_.Name -eq "task-scheduling-http-api"
    }
)

$Api = $null

if ($MatchingApis.Count -eq 1) {
    $Api = $MatchingApis[0]
}

Test-Resource "API Gateway HTTP API" {
    ($null -ne $Api) -and
    ($Api.ProtocolType -eq "HTTP")
}

Test-Resource "API Gateway Routes" {
    if ($null -eq $Api) {
        throw "API not found or duplicate API names."
    }

    $Routes = (
        Invoke-Aws apigatewayv2 get-routes `
            --api-id $Api.ApiId `
            --output json |
        Out-String | ConvertFrom-Json
    ).Items.RouteKey

    ($Routes -contains "GET /health") -and
    ($Routes -contains "GET /error")
}

Test-Resource "API Gateway Integration" {
    if ($null -eq $Api) {
        throw "API not found or duplicate API names."
    }

    $DemoArn = Invoke-Aws lambda get-function `
        --function-name task-scheduling-demo-api `
        --query Configuration.FunctionArn `
        --output text

    $Integrations = (
        Invoke-Aws apigatewayv2 get-integrations `
            --api-id $Api.ApiId `
            --output json |
        Out-String | ConvertFrom-Json
    ).Items

    $Matching = @(
        $Integrations | Where-Object {
            ($_.IntegrationType -eq "AWS_PROXY") -and
            ($_.IntegrationUri -eq $DemoArn) -and
            ($_.PayloadFormatVersion -eq "2.0")
        }
    )

    if ($Matching.Count -eq 0) {
        return $false
    }

    $Targets = @(
        $Matching | ForEach-Object {
            "integrations/$($_.IntegrationId)"
        }
    )

    $Routes = (
        Invoke-Aws apigatewayv2 get-routes `
            --api-id $Api.ApiId `
            --output json |
        Out-String | ConvertFrom-Json
    ).Items

    $Health = $Routes | Where-Object {
        $_.RouteKey -eq "GET /health"
    }

    $ErrorRoute = $Routes | Where-Object {
        $_.RouteKey -eq "GET /error"
    }

    ($Targets -contains $Health.Target) -and
    ($Targets -contains $ErrorRoute.Target)
}

Test-Resource "API Gateway Default Stage" {
    if ($null -eq $Api) {
        throw "API not found or duplicate API names."
    }

    $Stage = Invoke-Aws apigatewayv2 get-stage `
        --api-id $Api.ApiId `
        --stage-name '$default' `
        --output json |
        Out-String | ConvertFrom-Json

    $Stage.AutoDeploy -eq $true
}

# 6. Worker Environment Variables

Test-Resource "Worker Environment Variables" {
    if ($null -eq $Api) {
        throw "API not found or duplicate API names."
    }

    $Variables = Invoke-Aws lambda get-function-configuration `
        --function-name task-scheduling-worker `
        --query Environment.Variables `
        --output json |
        Out-String | ConvertFrom-Json

    ($Variables.DEMO_API_URL -eq $Api.ApiEndpoint) -and
    ($Variables.JOBS_TABLE -eq "TaskSchedulingJobs") -and
    ($Variables.EXECUTIONS_TABLE -eq "TaskSchedulingExecutions") -and
    ($Variables.DLQ_NAME -eq "task-scheduling-dlq")
}

# 7. EventBridge Scheduler

Test-Resource "EventBridge Schedule Group" {
    $Group = Invoke-Aws scheduler get-schedule-group `
        --name task-scheduling-group `
        --output json |
        Out-String | ConvertFrom-Json

    $Group.State -eq "ACTIVE"
}

# 8. CloudWatch

foreach ($Function in @(
    "task-scheduling-demo-api",
    "task-scheduling-worker"
)) {
    Test-Resource "CloudWatch Retention - $Function" {
        $LogGroup = "/aws/lambda/$Function"

        $Logs = (
            Invoke-Aws logs describe-log-groups `
                --log-group-name-prefix $LogGroup `
                --output json |
            Out-String | ConvertFrom-Json
        ).logGroups

        $Matching = @(
            $Logs | Where-Object {
                $_.logGroupName -eq $LogGroup
            }
        )

        ($Matching.Count -eq 1) -and
        ($Matching[0].retentionInDays -eq 7)
    }
}

# 9. Verification summary

Write-Host ""
Write-Host "=== Verification Summary ===" -ForegroundColor Cyan
Write-Host "Total: $($Passed + $Failed)"
Write-Host "Passed: $Passed" -ForegroundColor Green
Write-Host "Failed: $Failed" -ForegroundColor Red

if ($Failed -gt 0) {
    Write-Host "Foundation verification FAILED." -ForegroundColor Red
    exit 1
}

Write-Host "Foundation verification PASSED." -ForegroundColor Green
exit 0
