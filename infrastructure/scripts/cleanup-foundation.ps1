
param(
    [switch]$Execute
)

$ErrorActionPreference = "Stop"
$Region = "us-east-1"
$env:AWS_PAGER = ""

$Project = "AWS-Task-Scheduling-Platform"
$Group = "task-scheduling-group"
$ApiName = "task-scheduling-http-api"
$QueueName = "task-scheduling-dlq"

$Functions = @(
    "task-scheduling-demo-api",
    "task-scheduling-worker"
)

$Tables = @(
    "TaskSchedulingJobs",
    "TaskSchedulingExecutions"
)

function Invoke-Aws {
    $result = & aws @args --region $Region

    if ($LASTEXITCODE -ne 0) {
        throw "AWS CLI command failed: $($args -join ' ')"
    }

    return $result
}

function Assert-ProjectTag {
    param(
        [string]$Resource,
        [string]$ProjectTag
    )

    if ($ProjectTag -ne $Project) {
        throw "Project tag mismatch: $Resource"
    }
}

Write-Host "=== AWS Foundation Cleanup ===" -ForegroundColor Cyan

$AccountId = Invoke-Aws sts get-caller-identity `
    --query Account --output text

Write-Host "Account: $AccountId"
Write-Host "Region: $Region"

# 1. Discover project resources

$Groups = (
    Invoke-Aws scheduler list-schedule-groups --output json |
    Out-String | ConvertFrom-Json
).ScheduleGroups

$ExistingGroup = $Groups | Where-Object {
    $_.Name -eq $Group
}

$Schedules = @()

if ($ExistingGroup) {
    $GroupTags = (
        Invoke-Aws scheduler list-tags-for-resource `
            --resource-arn $ExistingGroup.Arn --output json |
        Out-String | ConvertFrom-Json
    ).Tags

    Assert-ProjectTag $Group (
        ($GroupTags | Where-Object Key -eq "Project").Value
    )

    $Schedules = @(
        (
            Invoke-Aws scheduler list-schedules `
                --group-name $Group --output json |
            Out-String | ConvertFrom-Json
        ).Schedules
    )
}

$Apis = @(
    (
        Invoke-Aws apigatewayv2 get-apis --output json |
        Out-String | ConvertFrom-Json
    ).Items | Where-Object Name -eq $ApiName
)

if ($Apis.Count -gt 1) {
    throw "Duplicate project APIs found."
}

foreach ($Api in $Apis) {
    Assert-ProjectTag $Api.Name $Api.Tags.Project
}

$ExistingFunctions = @(
    (
        Invoke-Aws lambda list-functions --output json |
        Out-String | ConvertFrom-Json
    ).Functions | Where-Object {
        $Functions -contains $_.FunctionName
    }
)

foreach ($Function in $ExistingFunctions) {
    $Tags = (
        Invoke-Aws lambda list-tags `
            --resource $Function.FunctionArn --output json |
        Out-String | ConvertFrom-Json
    ).Tags

    Assert-ProjectTag $Function.FunctionName $Tags.Project
}

$QueueUrls = @(
    (
        Invoke-Aws sqs list-queues `
            --queue-name-prefix $QueueName --output json |
        Out-String | ConvertFrom-Json
    ).QueueUrls | Where-Object {
        $_ -and $_.EndsWith("/$QueueName")
    }
)

foreach ($QueueUrl in $QueueUrls) {
    $Tags = (
        Invoke-Aws sqs list-queue-tags `
            --queue-url $QueueUrl --output json |
        Out-String | ConvertFrom-Json
    ).Tags

    Assert-ProjectTag $QueueName $Tags.Project
}

$ExistingTables = @(
    (
        Invoke-Aws dynamodb list-tables --output json |
        Out-String | ConvertFrom-Json
    ).TableNames | Where-Object {
        $Tables -contains $_
    }
)

foreach ($Table in $ExistingTables) {
    $TableArn = Invoke-Aws dynamodb describe-table `
        --table-name $Table `
        --query Table.TableArn --output text

    $Tags = (
        Invoke-Aws dynamodb list-tags-of-resource `
            --resource-arn $TableArn --output json |
        Out-String | ConvertFrom-Json
    ).Tags

    Assert-ProjectTag $Table (
        ($Tags | Where-Object Key -eq "Project").Value
    )
}

$ExpectedLogs = @(
    $Functions | ForEach-Object { "/aws/lambda/$_" }
)

$ExistingLogs = @(
    (
        Invoke-Aws logs describe-log-groups `
            --log-group-name-prefix "/aws/lambda/task-scheduling-" `
            --output json |
        Out-String | ConvertFrom-Json
    ).logGroups | Where-Object {
        $ExpectedLogs -contains $_.logGroupName
    }
)

foreach ($Log in $ExistingLogs) {
    $Tags = (
        Invoke-Aws logs list-tags-log-group `
            --log-group-name $Log.logGroupName --output json |
        Out-String | ConvertFrom-Json
    ).tags

    Assert-ProjectTag $Log.logGroupName $Tags.Project
}

# 2. Preview cleanup plan

Write-Host ""
Write-Host "=== Cleanup Plan ===" -ForegroundColor Yellow

foreach ($Schedule in $Schedules) {
    Write-Host "Schedule: $($Schedule.Name)"
}

if ($ExistingGroup) {
    Write-Host "Schedule Group: $Group"
}

foreach ($Api in $Apis) {
    Write-Host "API Gateway: $($Api.Name)"
}

foreach ($Function in $ExistingFunctions) {
    Write-Host "Lambda: $($Function.FunctionName)"
}

foreach ($QueueUrl in $QueueUrls) {
    Write-Host "SQS: $QueueUrl"
}

foreach ($Table in $ExistingTables) {
    Write-Host "DynamoDB: $Table"
}

foreach ($Log in $ExistingLogs) {
    Write-Host "CloudWatch: $($Log.logGroupName)"
}

if (-not $Execute) {
    Write-Host ""
    Write-Host "PREVIEW ONLY. No resources deleted." -ForegroundColor Green
    return
}

Write-Host ""
Write-Host "WARNING: Project data will be permanently deleted." `
    -ForegroundColor Red

$Confirmation = Read-Host "Type DELETE-$AccountId to confirm"

if ($Confirmation -ne "DELETE-$AccountId") {
    Write-Host "Cleanup cancelled."
    return
}

# 3. Delete schedules and schedule group

foreach ($Schedule in $Schedules) {
    Invoke-Aws scheduler delete-schedule `
        --name $Schedule.Name `
        --group-name $Group | Out-Null

    Write-Host "[DELETED] Schedule: $($Schedule.Name)"
}

if ($ExistingGroup) {
    Invoke-Aws scheduler delete-schedule-group `
        --name $Group | Out-Null

    Write-Host "[DELETED] Schedule Group: $Group"
}

# 4. Delete API Gateway

foreach ($Api in $Apis) {
    Invoke-Aws apigatewayv2 delete-api `
        --api-id $Api.ApiId | Out-Null

    Write-Host "[DELETED] API: $($Api.Name)"
}

# 5. Delete Lambda functions

foreach ($Function in $ExistingFunctions) {
    Invoke-Aws lambda delete-function `
        --function-name $Function.FunctionName | Out-Null

    Write-Host "[DELETED] Lambda: $($Function.FunctionName)"
}

# Allow existing Worker invocations to finish

if ($ExistingFunctions.Count -gt 0) {
    Write-Host "Waiting for in-flight Lambda executions..."
    Start-Sleep -Seconds 65
}

# 6. Delete SQS

foreach ($QueueUrl in $QueueUrls) {
    Invoke-Aws sqs delete-queue `
        --queue-url $QueueUrl | Out-Null

    Write-Host "[DELETED] SQS: $QueueName"
}

# 7. Delete DynamoDB

foreach ($Table in $ExistingTables) {
    Invoke-Aws dynamodb delete-table `
        --table-name $Table | Out-Null

    Invoke-Aws dynamodb wait table-not-exists `
        --table-name $Table

    Write-Host "[DELETED] DynamoDB: $Table"
}

# 8. Delete CloudWatch logs

foreach ($Log in $ExistingLogs) {
    Invoke-Aws logs delete-log-group `
        --log-group-name $Log.logGroupName | Out-Null

    Write-Host "[DELETED] CloudWatch: $($Log.logGroupName)"
}

Write-Host ""
Write-Host "=== Cleanup Requests Completed ===" -ForegroundColor Green
Write-Host "Run preview again to verify remaining resources."
Write-Host "IAM LabRole and system resources were not targeted."
