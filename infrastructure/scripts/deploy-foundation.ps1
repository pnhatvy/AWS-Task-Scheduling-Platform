
$ErrorActionPreference = "Stop"

$Region = "us-east-1"
$Project = "AWS-Task-Scheduling-Platform"
$Owner = "24110392"
$Week = "2"

$JobsTable = "TaskSchedulingJobs"
$ExecutionsTable = "TaskSchedulingExecutions"
$QueueName = "task-scheduling-dlq"
$DemoFunction = "task-scheduling-demo-api"
$WorkerFunction = "task-scheduling-worker"
$ApiName = "task-scheduling-http-api"
$ScheduleGroup = "task-scheduling-group"

$env:AWS_PAGER = ""

$Root = (Resolve-Path "$PSScriptRoot/../..").Path
$Backend = Join-Path $Root "backend"

$Tags = "Project=$Project,Owner=$Owner,Environment=Development,Week=$Week"

$ResourceTags = @(
    "Key=Project,Value=$Project"
    "Key=Owner,Value=$Owner"
    "Key=Environment,Value=Development"
    "Key=Week,Value=$Week"
)

function Invoke-Aws {
    $result = & aws @args --region $Region

    if ($LASTEXITCODE -ne 0) {
        throw "AWS CLI command failed: $($args -join ' ')"
    }

    return $result
}

Write-Host "=== AWS Foundation Deployment ===" -ForegroundColor Cyan

# 1. Verify AWS environment

$AccountId = Invoke-Aws sts get-caller-identity `
    --query Account --output text

$LabRoleArn = Invoke-Aws iam get-role `
    --role-name LabRole `
    --query Role.Arn --output text

Write-Host "Account: $AccountId"
Write-Host "Region: $Region"

# 2. Build Lambda packages

Push-Location $Backend

try {
    npm ci
    if ($LASTEXITCODE -ne 0) {
        throw "Dependency installation failed."
    }

    npm run build
    if ($LASTEXITCODE -ne 0) {
        throw "Lambda build failed."
    }

    Compress-Archive `
        -Path dist/demo-api/* `
        -DestinationPath dist/demo-api.zip `
        -Force

    Compress-Archive `
        -Path dist/worker/* `
        -DestinationPath dist/worker.zip `
        -Force
}
finally {
    Pop-Location
}

$DemoZip = Join-Path $Backend "dist/demo-api.zip"
$WorkerZip = Join-Path $Backend "dist/worker.zip"

# 3. DynamoDB tables

$Tables = (
    Invoke-Aws dynamodb list-tables --output json |
    Out-String | ConvertFrom-Json
).TableNames

if ($Tables -notcontains $JobsTable) {
    Invoke-Aws dynamodb create-table `
        --table-name $JobsTable `
        --attribute-definitions AttributeName=jobId,AttributeType=S `
        --key-schema AttributeName=jobId,KeyType=HASH `
        --billing-mode PAY_PER_REQUEST `
        --tags @ResourceTags | Out-Null
}

if ($Tables -notcontains $ExecutionsTable) {
    Invoke-Aws dynamodb create-table `
        --table-name $ExecutionsTable `
        --attribute-definitions `
            AttributeName=jobId,AttributeType=S `
            AttributeName=executionKey,AttributeType=S `
        --key-schema `
            AttributeName=jobId,KeyType=HASH `
            AttributeName=executionKey,KeyType=RANGE `
        --billing-mode PAY_PER_REQUEST `
        --tags @ResourceTags | Out-Null
}

Invoke-Aws dynamodb wait table-exists `
    --table-name $JobsTable

Invoke-Aws dynamodb wait table-exists `
    --table-name $ExecutionsTable

Write-Host "[OK] DynamoDB tables" -ForegroundColor Green

# 4. SQS Dead Letter Queue

$QueueUrl = Invoke-Aws sqs create-queue `
    --queue-name $QueueName `
    --attributes "VisibilityTimeout=30,MessageRetentionPeriod=345600,DelaySeconds=0,ReceiveMessageWaitTimeSeconds=0,SqsManagedSseEnabled=true" `
    --tags $Tags `
    --query QueueUrl --output text

Write-Host "[OK] SQS DLQ" -ForegroundColor Green

# 5. Lambda Demo API

$Functions = (
    Invoke-Aws lambda list-functions --output json |
    Out-String | ConvertFrom-Json
).Functions.FunctionName

if ($Functions -notcontains $DemoFunction) {
    Invoke-Aws lambda create-function `
        --function-name $DemoFunction `
        --runtime nodejs22.x `
        --role $LabRoleArn `
        --handler index.handler `
        --zip-file "fileb://$DemoZip" `
        --architectures x86_64 `
        --memory-size 128 `
        --timeout 15 `
        --description "Task Scheduling Platform - Demo HTTP API" `
        --tags $Tags | Out-Null
}

Invoke-Aws lambda wait function-active-v2 `
    --function-name $DemoFunction

$DemoArn = Invoke-Aws lambda get-function `
    --function-name $DemoFunction `
    --query Configuration.FunctionArn --output text

Write-Host "[OK] Lambda Demo API" -ForegroundColor Green

# 6. API Gateway

$Apis = (
    Invoke-Aws apigatewayv2 get-apis --output json |
    Out-String | ConvertFrom-Json
).Items

$ExistingApi = @(
    $Apis | Where-Object { $_.Name -eq $ApiName }
)

if ($ExistingApi.Count -gt 1) {
    throw "Multiple APIs found with the project name."
}

if ($ExistingApi.Count -eq 0) {
    $ApiId = Invoke-Aws apigatewayv2 create-api `
        --name $ApiName `
        --protocol-type HTTP `
        --description "Task Scheduling Platform HTTP API" `
        --tags $Tags `
        --query ApiId --output text

    $IntegrationId = Invoke-Aws apigatewayv2 create-integration `
        --api-id $ApiId `
        --integration-type AWS_PROXY `
        --integration-uri $DemoArn `
        --integration-method POST `
        --payload-format-version "2.0" `
        --query IntegrationId --output text

    foreach ($Route in @("GET /health", "GET /error")) {
        Invoke-Aws apigatewayv2 create-route `
            --api-id $ApiId `
            --route-key $Route `
            --target "integrations/$IntegrationId" | Out-Null
    }

    Invoke-Aws lambda add-permission `
        --function-name $DemoFunction `
        --statement-id "AllowApiGateway-$ApiId" `
        --action lambda:InvokeFunction `
        --principal apigateway.amazonaws.com `
        --source-arn "arn:aws:execute-api:${Region}:${AccountId}:${ApiId}/*/GET/*" |
        Out-Null

    Invoke-Aws apigatewayv2 create-stage `
        --api-id $ApiId `
        --stage-name '$default' `
        --auto-deploy | Out-Null
}
else {
    $ApiId = $ExistingApi[0].ApiId
}

$ApiUrl = Invoke-Aws apigatewayv2 get-api `
    --api-id $ApiId `
    --query ApiEndpoint --output text

Write-Host "[OK] API Gateway" -ForegroundColor Green

# 7. Lambda Worker

if ($Functions -notcontains $WorkerFunction) {
    Invoke-Aws lambda create-function `
        --function-name $WorkerFunction `
        --runtime nodejs22.x `
        --role $LabRoleArn `
        --handler index.handler `
        --zip-file "fileb://$WorkerZip" `
        --architectures x86_64 `
        --memory-size 128 `
        --timeout 60 `
        --environment "Variables={DEMO_API_URL=$ApiUrl,JOBS_TABLE=$JobsTable,EXECUTIONS_TABLE=$ExecutionsTable,DLQ_NAME=$QueueName}" `
        --description "Task Scheduling Platform - Job Execution Worker" `
        --tags $Tags | Out-Null
}

Invoke-Aws lambda wait function-active-v2 `
    --function-name $WorkerFunction

Write-Host "[OK] Lambda Worker" -ForegroundColor Green

# 8. EventBridge Schedule Group

$Groups = (
    Invoke-Aws scheduler list-schedule-groups --output json |
    Out-String | ConvertFrom-Json
).ScheduleGroups.Name

if ($Groups -notcontains $ScheduleGroup) {
    Invoke-Aws scheduler create-schedule-group `
        --name $ScheduleGroup `
        --tags @ResourceTags | Out-Null
}

Write-Host "[OK] EventBridge Schedule Group" -ForegroundColor Green

# 9. CloudWatch Logs

foreach ($Function in @($DemoFunction, $WorkerFunction)) {
    $LogGroup = "/aws/lambda/$Function"

    $ExistingLogs = (
        Invoke-Aws logs describe-log-groups `
            --log-group-name-prefix $LogGroup `
            --output json |
        Out-String | ConvertFrom-Json
    ).logGroups.logGroupName

    if ($ExistingLogs -notcontains $LogGroup) {
        Invoke-Aws logs create-log-group `
            --log-group-name $LogGroup | Out-Null
    }

    Invoke-Aws logs put-retention-policy `
        --log-group-name $LogGroup `
        --retention-in-days 7

    Invoke-Aws logs tag-log-group `
        --log-group-name $LogGroup `
        --tags $Tags
}

Write-Host "[OK] CloudWatch Logs" -ForegroundColor Green

# 10. Deployment summary

Write-Host ""
Write-Host "=== Foundation Deployment Finished ===" -ForegroundColor Cyan
Write-Host "Region: $Region"
Write-Host "Jobs Table: $JobsTable"
Write-Host "Executions Table: $ExecutionsTable"
Write-Host "Queue URL: $QueueUrl"
Write-Host "Demo API: $DemoFunction"
Write-Host "Worker: $WorkerFunction"
Write-Host "API Endpoint: $ApiUrl"
Write-Host "Schedule Group: $ScheduleGroup"
Write-Host "Log Retention: 7 days"
Write-Host "Run verification before using the system."
