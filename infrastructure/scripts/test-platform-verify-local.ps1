$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")
. (Join-Path $PSScriptRoot "platform.compute.ps1")
. (Join-Path $PSScriptRoot "platform.auth.ps1")
. (Join-Path $PSScriptRoot "platform.verify.ps1")

$config = Read-PlatformConfig -Path (
    Join-Path $PSScriptRoot "../platform.config.json"
)

function Invoke-PlatformAwsJson {
    throw "Unexpected AWS call during verification validator tests."
}

function Copy-VerificationFixture {
    param([object]$Value)

    return ConvertFrom-Json -InputObject (
        ConvertTo-Json -InputObject $Value -Depth 20
    )
}

function Assert-VerificationRejected {
    param(
        [scriptblock]$Action,
        [string]$ExpectedMessage,
        [string]$Label
    )

    $failure = $null

    try {
        & $Action | Out-Null
    }
    catch {
        $failure = $_
    }

    if (
        $null -eq $failure -or
        $failure.Exception.Message -notlike $ExpectedMessage
    ) {
        throw "Expected verification rejection: $Label"
    }

    Write-Host "[PASS] $Label"
}

$jobsArn = "arn:aws:dynamodb:{0}:{1}:table/{2}" -f (
    $config.region,
    $config.expectedAccountId,
    $config.resources.jobsTable
)

$jobsTable = Copy-VerificationFixture -Value @{
    TableName = $config.resources.jobsTable
    TableArn = $jobsArn
    TableStatus = "ACTIVE"
    BillingModeSummary = @{ BillingMode = "PAY_PER_REQUEST" }
    KeySchema = @(
        @{ AttributeName = "jobId"; KeyType = "HASH" }
    )
    AttributeDefinitions = @(
        @{ AttributeName = "jobId"; AttributeType = "S" }
        @{ AttributeName = "status"; AttributeType = "S" }
        @{ AttributeName = "updatedAt"; AttributeType = "S" }
    )
    GlobalSecondaryIndexes = @(
        @{
            IndexName = $config.resources.recoveryIndex
            IndexArn = "$jobsArn/index/$($config.resources.recoveryIndex)"
            IndexStatus = "ACTIVE"
            KeySchema = @(
                @{ AttributeName = "status"; KeyType = "HASH" }
                @{ AttributeName = "updatedAt"; KeyType = "RANGE" }
            )
            Projection = @{ ProjectionType = "KEYS_ONLY" }
        }
    )
}

Assert-PlatformVerifiedTable -Config $config -Kind Jobs -Actual $jobsTable
Write-Host "[PASS] Matching Jobs table and active recovery GSI accepted."

$executionsTable = Copy-VerificationFixture -Value @{
    TableName = $config.resources.executionsTable
    TableArn = (
        "arn:aws:dynamodb:{0}:{1}:table/{2}" -f
        $config.region,
        $config.expectedAccountId,
        $config.resources.executionsTable
    )
    TableStatus = "ACTIVE"
    BillingModeSummary = @{ BillingMode = "PAY_PER_REQUEST" }
    KeySchema = @(
        @{ AttributeName = "jobId"; KeyType = "HASH" }
        @{ AttributeName = "executionKey"; KeyType = "RANGE" }
    )
    AttributeDefinitions = @(
        @{ AttributeName = "jobId"; AttributeType = "S" }
        @{ AttributeName = "executionKey"; AttributeType = "S" }
    )
}

Assert-PlatformVerifiedTable -Config $config `
    -Kind Executions -Actual $executionsTable

Write-Host "[PASS] Matching Executions table accepted."

$changedJobs = Copy-VerificationFixture -Value $jobsTable
$changedJobs.GlobalSecondaryIndexes[0].Projection.ProjectionType = "ALL"

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedTable -Config $config `
        -Kind Jobs -Actual $changedJobs
} -ExpectedMessage "*projection differs*" `
    -Label "Recovery GSI with ALL projection rejected"

$changedJobs = Copy-VerificationFixture -Value $jobsTable
$changedJobs.GlobalSecondaryIndexes[0].KeySchema[1].AttributeName = "jobId"

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedTable -Config $config `
        -Kind Jobs -Actual $changedJobs
} -ExpectedMessage "*Recovery GSI key*" `
    -Label "Wrong recovery GSI sort key rejected"

$changedJobs = Copy-VerificationFixture -Value $jobsTable
$changedJobs.GlobalSecondaryIndexes[0].IndexStatus = "CREATING"

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedTable -Config $config `
        -Kind Jobs -Actual $changedJobs
} -ExpectedMessage "*readiness*" `
    -Label "Recovery GSI that is not active rejected"

$changedJobs = Copy-VerificationFixture -Value $jobsTable
$changedJobs.TableArn = $jobsArn.Replace(
    $config.expectedAccountId,
    "000000000000"
)

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedTable -Config $config `
        -Kind Jobs -Actual $changedJobs
} -ExpectedMessage "*Table identity*" `
    -Label "Cross-account table identity rejected"

$queueAttributes = Copy-VerificationFixture -Value @{
    QueueArn = (
        "arn:aws:sqs:{0}:{1}:{2}" -f
        $config.region,
        $config.expectedAccountId,
        $config.resources.queueName
    )
    VisibilityTimeout = "30"
    MessageRetentionPeriod = "345600"
    DelaySeconds = "0"
    ReceiveMessageWaitTimeSeconds = "0"
    SqsManagedSseEnabled = "true"
}

Assert-PlatformVerifiedQueue -Config $config -Actual $queueAttributes
Write-Host "[PASS] Matching DLQ attributes accepted."

$queueAttributes.SqsManagedSseEnabled = "false"

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedQueue -Config $config -Actual $queueAttributes
} -ExpectedMessage "*SqsManagedSseEnabled*" `
    -Label "DLQ without configured managed encryption rejected"

$group = Copy-VerificationFixture -Value @{
    Name = $config.resources.scheduleGroup
    Arn = (
        "arn:aws:scheduler:{0}:{1}:schedule-group/{2}" -f
        $config.region,
        $config.expectedAccountId,
        $config.resources.scheduleGroup
    )
    State = "ACTIVE"
}

Assert-PlatformVerifiedScheduleGroup -Config $config -Actual $group
Write-Host "[PASS] Matching active Scheduler group accepted."

$group.State = "DELETING"

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedScheduleGroup -Config $config -Actual $group
} -ExpectedMessage "*Scheduler group identity or state differs*" `
    -Label "Deleting Scheduler group rejected"

Write-Host "Data verification validator tests passed. No AWS command was executed."
$fixtureState = [PSCustomObject]@{
    resources = [PSCustomObject]@{
        Queue = [PSCustomObject]@{
            Arn = (
                "arn:aws:sqs:{0}:{1}:{2}" -f
                $config.region,
                $config.expectedAccountId,
                $config.resources.queueName
            )
        }
        DemoApi = [PSCustomObject]@{
            Endpoint = "https://demo123.execute-api.$($config.region).amazonaws.com"
        }
    }
}

$lambdaFixtures = @{}
$fixtureRoleArn = "arn:aws:iam::$($config.expectedAccountId):role/LabRole"

foreach ($definition in $config.functions) {
    $functionArn = "arn:aws:lambda:{0}:{1}:function:{2}" -f (
        $config.region,
        $config.expectedAccountId,
        $definition.name
    )

    $fixtureState.resources | Add-Member `
        -NotePropertyName "Lambda-$($definition.source)" `
        -NotePropertyValue ([PSCustomObject]@{
            Name = $definition.name
            Arn = $functionArn
            CodeSha256 = "local-test-package"
        })

    $environment = Get-PlatformComputeEnvironment `
        -Config $config -State $fixtureState `
        -Definition $definition -RoleArn $fixtureRoleArn

    $metadata = [PSCustomObject]@{
        Name = $definition.name
        Arn = $functionArn
        Runtime = "nodejs22.x"
        Role = $fixtureRoleArn
        Handler = "index.handler"
        Architecture = "x86_64"
        State = "Active"
        Update = "Successful"
        Memory = $definition.memoryMB
        Timeout = $definition.timeoutSeconds
        CodeSha256 = "local-test-package"
        EnvironmentKeys = @($environment.Keys)
        EnvironmentValues = [PSCustomObject]$environment
        ActivationFlag = $environment.ENABLE_JOB_ACTIVATION
        RecoveryFlag = $environment.ENABLE_ACTIVATION_RECOVERY
    }

    $lambdaFixtures[$definition.source] = $metadata

    Assert-PlatformVerifiedLambda -Config $config `
        -State $fixtureState -Definition $definition -Actual $metadata
}

Write-Host "[PASS] Five matching bootstrap Lambda configurations accepted."

$workerDefinition = @(
    $config.functions | Where-Object { $_.source -ceq "worker" }
)[0]

$changedLambda = Copy-VerificationFixture -Value $lambdaFixtures["worker"]
$changedLambda.CodeSha256 = "different-package"

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedLambda -Config $config `
        -State $fixtureState -Definition $workerDefinition `
        -Actual $changedLambda
} -ExpectedMessage "*Lambda package, sizing or readiness differs*" `
    -Label "Changed Lambda package rejected"

$changedLambda = Copy-VerificationFixture -Value $lambdaFixtures["worker"]
$changedLambda.Role = $fixtureRoleArn.Replace("LabRole", "OtherRole")

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedLambda -Config $config `
        -State $fixtureState -Definition $workerDefinition `
        -Actual $changedLambda
} -ExpectedMessage "*Lambda identity/runtime/role differs*" `
    -Label "Unexpected Lambda role rejected"

$recoveryDefinition = @(
    $config.functions |
        Where-Object { $_.source -ceq "activation-recovery" }
)[0]

$changedLambda = Copy-VerificationFixture `
    -Value $lambdaFixtures["activation-recovery"]

$changedLambda.RecoveryFlag = "true"
$changedLambda.EnvironmentValues.ENABLE_ACTIVATION_RECOVERY = "true"

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedLambda -Config $config `
        -State $fixtureState -Definition $recoveryDefinition `
        -Actual $changedLambda
} -ExpectedMessage "*enabled for application use*" `
    -Label "Enabled recovery rejected by bootstrap verification"

$fixturePoolId = "$($config.region)_TestPool1"
$fixturePoolArn = "arn:aws:cognito-idp:{0}:{1}:userpool/{2}" -f (
    $config.region,
    $config.expectedAccountId,
    $fixturePoolId
)

$fixtureDomainName = "$($config.resources.cognitoDomainPrefix)-testpool1"

$fixtureState.resources | Add-Member -NotePropertyName UserPool `
    -NotePropertyValue ([PSCustomObject]@{
        Name = $config.resources.userPoolName
        Id = $fixturePoolId
        Arn = $fixturePoolArn
        Issuer = "https://cognito-idp.$($config.region).amazonaws.com/$fixturePoolId"
    })

$fixtureState.resources | Add-Member -NotePropertyName CognitoDomain `
    -NotePropertyValue ([PSCustomObject]@{
        Name = $fixtureDomainName
        PoolId = $fixturePoolId
        Url = "https://$fixtureDomainName.auth.$($config.region).amazoncognito.com"
    })

$poolFixture = Copy-VerificationFixture -Value @{
    Id = $fixturePoolId
    Arn = $fixturePoolArn
    Name = $config.resources.userPoolName
    UserPoolTier = "LITE"
    MfaConfiguration = "OFF"
    DeletionProtection = "INACTIVE"
    AdminCreateUserConfig = @{ AllowAdminCreateUserOnly = $true }
    UserPoolTags = Get-PlatformTagMap -Config $config
}

Assert-PlatformVerifiedUserPool -Config $config `
    -State $fixtureState -Actual $poolFixture

Write-Host "[PASS] Matching Cognito pool configuration and ownership accepted."

$changedPool = Copy-VerificationFixture -Value $poolFixture
$changedPool.AdminCreateUserConfig.AllowAdminCreateUserOnly = $false

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedUserPool -Config $config `
        -State $fixtureState -Actual $changedPool
} -ExpectedMessage "*Cognito pool identity or configuration differs*" `
    -Label "Unexpected public sign-up configuration rejected"

$domainFixture = [PSCustomObject]@{
    UserPoolId = $fixturePoolId
    AWSAccountId = $config.expectedAccountId
    Status = "ACTIVE"
    ManagedLoginVersion = 1
}

Assert-PlatformVerifiedCognitoDomain -Config $config `
    -State $fixtureState -Actual $domainFixture

Write-Host "[PASS] Matching active classic Hosted UI domain accepted."

$domainFixture.AWSAccountId = "000000000000"

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedCognitoDomain -Config $config `
        -State $fixtureState -Actual $domainFixture
} -ExpectedMessage "*Cognito domain identity*" `
    -Label "Cross-account Cognito domain rejected"

$domainFixture.AWSAccountId = $config.expectedAccountId
$domainFixture.ManagedLoginVersion = 2

Assert-VerificationRejected -Action {
    Assert-PlatformVerifiedCognitoDomain -Config $config `
        -State $fixtureState -Actual $domainFixture
} -ExpectedMessage "*Cognito domain identity*" `
    -Label "Unexpected Hosted UI version rejected"

Write-Host "Lambda and Cognito verification tests passed. No AWS command was executed."
