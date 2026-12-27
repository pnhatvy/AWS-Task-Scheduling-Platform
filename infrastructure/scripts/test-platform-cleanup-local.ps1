$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")
. (Join-Path $PSScriptRoot "platform.cleanup.ps1")

$config = Read-PlatformConfig -Path (
    Join-Path $PSScriptRoot "../platform.config.json"
)

function Invoke-PlatformAwsJson {
    throw "Unexpected AWS call during local cleanup manifest tests."
}

function Write-PlatformJson {
    throw "Unexpected generated-file write during cleanup manifest tests."
}

function Save-PlatformDeploymentState {
    throw "Unexpected deployment-state write during cleanup manifest tests."
}

function Copy-CleanupFixture {
    param([object]$Value)

    return ConvertFrom-Json -InputObject (
        ConvertTo-Json -InputObject $Value -Depth 32
    )
}

function Assert-CleanupLocal {
    param(
        [bool]$Condition,
        [string]$Label
    )

    if (-not $Condition) {
        throw "FAILED: $Label"
    }

    Write-Host "[PASS] $Label"
}

function Assert-CleanupManifestRejected {
    param(
        [object]$State,
        [string]$ExpectedMessage,
        [string]$Label
    )

    $failure = $null

    try {
        Get-PlatformCleanupManifest -Config $config -State $State |
            Out-Null
    }
    catch {
        $failure = $_
    }

    Assert-CleanupLocal -Condition (
        $null -ne $failure -and
        $failure.Exception.Message -like $ExpectedMessage
    ) -Label $Label
}

$state = [PSCustomObject]@{
    schemaVersion = 1
    accountId = $config.expectedAccountId
    region = $config.region
    project = $config.project
    owner = $config.owner
    configuration = $config
    completedPhases = @()
    resources = [PSCustomObject]@{}
}

Assert-CleanupLocal -Condition (
    @(Get-PlatformCleanupManifest -Config $config -State $state).Count -eq 0
) -Label "Empty state produces an empty manifest."

$region = [string]$config.region
$accountId = [string]$config.expectedAccountId

$partialResources = @{
    JobsTable = @{
        Name = $config.resources.jobsTable
        Arn = "arn:aws:dynamodb:${region}:${accountId}:table/$($config.resources.jobsTable)"
    }
    Queue = @{
        Name = $config.resources.queueName
        Arn = "arn:aws:sqs:${region}:${accountId}:$($config.resources.queueName)"
        Url = "https://sqs.${region}.amazonaws.com/$accountId/$($config.resources.queueName)"
    }
    "Lambda-worker" = @{
        Name = "task-scheduling-worker"
        Arn = "arn:aws:lambda:${region}:${accountId}:function:task-scheduling-worker"
    }
    DemoApi = @{
        Name = $config.resources.demoApiName
        Id = "demo123"
        Arn = "arn:aws:apigateway:${region}::/apis/demo123"
    }
}

foreach ($resourceKey in $partialResources.Keys) {
    $state.resources | Add-Member -NotePropertyName $resourceKey `
        -NotePropertyValue (Copy-CleanupFixture -Value $partialResources[$resourceKey])
}

$manifest = @(Get-PlatformCleanupManifest -Config $config -State $state)

Assert-CleanupLocal -Condition (
    $manifest.Count -eq 4 -and
    @($state.completedPhases).Count -eq 0 -and
    @($manifest | Where-Object { $_.Kind -eq "HttpApi" })[0].Identifier -ceq "demo123"
) -Label "Partial deployment is supported without completed phases."

Assert-CleanupLocal -Condition (
    @($manifest | Where-Object { $_.Kind -match "IAM|Role" }).Count -eq 0
) -Label "IAM resources are excluded."

$changed = Copy-CleanupFixture -Value $state
$changed.accountId = "000000000000"

Assert-CleanupManifestRejected -State $changed `
    -ExpectedMessage "*does not match the configured environment*" `
    -Label "Wrong account state rejected"

$changed = Copy-CleanupFixture -Value $state
$changed.region = "us-west-2"

Assert-CleanupManifestRejected -State $changed `
    -ExpectedMessage "*does not match the configured environment*" `
    -Label "Wrong region state rejected"

$changed = Copy-CleanupFixture -Value $state
$changed.resources.'Lambda-worker'.Arn = (
    $changed.resources.'Lambda-worker'.Arn.Replace(
        $accountId, "000000000000"
    )
)

Assert-CleanupManifestRejected -State $changed `
    -ExpectedMessage "*Cleanup record identity differs*" `
    -Label "Cross-account resource ARN rejected"

$changed = Copy-CleanupFixture -Value $state
$changed.resources.DemoApi.Id = "../another-api"

Assert-CleanupManifestRejected -State $changed `
    -ExpectedMessage "*Invalid recorded cleanup API ID*" `
    -Label "Malformed API identifier rejected"

$changed = Copy-CleanupFixture -Value $state
$changed.resources | Add-Member -NotePropertyName UnexpectedResource `
    -NotePropertyValue ([PSCustomObject]@{ Name = "unrelated" })

Assert-CleanupManifestRejected -State $changed `
    -ExpectedMessage "*Unsupported deployment resource key*" `
    -Label "Unknown state resource rejected"

$changed = Copy-CleanupFixture -Value $state
$changed.resources | Add-Member -NotePropertyName CognitoDomain `
    -NotePropertyValue ([PSCustomObject]@{
        Name = "orphan-domain"
        PoolId = "${region}_TestPool1"
    })

Assert-CleanupManifestRejected -State $changed `
    -ExpectedMessage "*Cognito child record exists without its pool record*" `
    -Label "Orphan Cognito child record rejected"

$poolId = "${region}_TestPool1"
$poolArn = "arn:aws:cognito-idp:${region}:${accountId}:userpool/$poolId"
$domainName = "$($config.resources.cognitoDomainPrefix)-testpool1"

$state.resources | Add-Member -NotePropertyName UserPool `
    -NotePropertyValue ([PSCustomObject]@{
        Name = $config.resources.userPoolName
        Id = $poolId
        Arn = $poolArn
    })

$state.resources | Add-Member -NotePropertyName UserPoolClient `
    -NotePropertyValue ([PSCustomObject]@{
        Name = $config.resources.userPoolClientName
        Id = "testpublicclient"
        PoolId = $poolId
    })

$state.resources | Add-Member -NotePropertyName CognitoDomain `
    -NotePropertyValue ([PSCustomObject]@{
        Name = $domainName
        PoolId = $poolId
        Url = "https://$domainName.auth.${region}.amazoncognito.com"
    })

$manifest = @(Get-PlatformCleanupManifest -Config $config -State $state)

Assert-CleanupLocal -Condition (
    $manifest.Count -eq 6 -and
    @($manifest | Where-Object { $_.Kind -ceq "CognitoDomain" })[0].ParentArn -ceq $poolArn
) -Label "Cognito pool/domain scope is anchored to the recorded pool."

Write-Host "Cleanup manifest tests passed. No AWS command or file write was executed."