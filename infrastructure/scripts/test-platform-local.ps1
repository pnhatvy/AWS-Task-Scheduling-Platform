$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")
. (Join-Path $PSScriptRoot "platform.compute.ps1")

$config = Read-PlatformConfig -Path (
    Join-Path $PSScriptRoot "../platform.config.json"
)

# Replace the AWS wrapper in this test script's scope.
# No native AWS CLI command is called.
$script:PlatformLocalMetadataRequests = @()

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    if (
        $CommandArgs.Count -ne 6 -or
        $CommandArgs[0] -cne "lambda" -or
        $CommandArgs[1] -cne "get-function-configuration" -or
        $CommandArgs[2] -cne "--function-name" -or
        $CommandArgs[4] -cne "--query"
    ) {
        throw "Unexpected AWS request in local test."
    }

    $script:PlatformLocalMetadataRequests += ,$CommandArgs

    return [PSCustomObject]@{
        Name = $CommandArgs[3]
    }
}

function Assert-PlatformLocalThrows {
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

Get-PlatformComputeMetadata `
    -Config $config `
    -Name "task-scheduling-worker" `
    -VariableNames @("JOBS_TABLE", "DLQ_NAME") | Out-Null

$firstRequest = $script:PlatformLocalMetadataRequests[0]

if ($firstRequest[3] -cne "task-scheduling-worker") {
    throw "Environment variable iteration overwrote the Lambda name."
}

if (
    -not $firstRequest[5].Contains(
        "JOBS_TABLE:Environment.Variables.JOBS_TABLE"
    ) -or
    -not $firstRequest[5].Contains(
        "DLQ_NAME:Environment.Variables.DLQ_NAME"
    )
) {
    throw "Managed environment projection differs."
}

Write-Host "[PASS] Lambda name preserved with environment projection."

Get-PlatformComputeMetadata `
    -Config $config `
    -Name "task-scheduling-demo-api" | Out-Null

if (
    $script:PlatformLocalMetadataRequests[1][3] -cne
    "task-scheduling-demo-api"
) {
    throw "Lambda name differs without environment projection."
}

Write-Host "[PASS] Lambda name preserved without environment projection."

Assert-PlatformLocalThrows -Label "Invalid environment key rejected" -Action {
    Get-PlatformComputeMetadata `
        -Config $config `
        -Name "task-scheduling-worker" `
        -VariableNames @("INVALID-NAME")
}

if ($script:PlatformLocalMetadataRequests.Count -ne 2) {
    throw "Invalid input reached the AWS wrapper."
}

$roleArn = "arn:aws:iam::$($config.expectedAccountId):role/LabRole"
$fakeState = [PSCustomObject]@{
    resources = [PSCustomObject]@{
        Queue = [PSCustomObject]@{
            Arn = "arn:aws:sqs:$($config.region):$($config.expectedAccountId):$($config.resources.queueName)"
        }
    }
}

$workerDefinition = $null
$workerVariables = $null

foreach ($definition in $config.functions) {
    $variables = Get-PlatformComputeEnvironment `
        -Config $config -State $fakeState `
        -Definition $definition -RoleArn $roleArn

    if ($variables -isnot [System.Collections.IDictionary]) {
        throw "Lambda environment must be a dictionary."
    }

    if (
        $definition.source -ceq "job-api" -and
        $variables.ENABLE_JOB_ACTIVATION -cne "false"
    ) {
        throw "Job activation must remain disabled."
    }

    if (
        $definition.source -ceq "activation-recovery" -and
        $variables.ENABLE_ACTIVATION_RECOVERY -cne "false"
    ) {
        throw "Recovery must remain disabled."
    }

    if ($definition.source -ceq "worker") {
        $workerDefinition = $definition
        $workerVariables = $variables

        if ($variables.DEMO_API_URL -cne "") {
            throw "Bootstrap unexpectedly contains a Demo API URL."
        }
    }
}

Write-Host "[PASS] Five bootstrap environment maps and disabled flags."

$metadata = [PSCustomObject]@{
    Name = $workerDefinition.name
    Arn = "arn:aws:lambda:$($config.region):$($config.expectedAccountId):function:$($workerDefinition.name)"
    Runtime = "nodejs22.x"
    Role = $roleArn
    Handler = "index.handler"
    Architecture = "x86_64"
    ActivationFlag = $null
    RecoveryFlag = $null
    EnvironmentKeys = @($workerVariables.Keys)
    EnvironmentValues = [PSCustomObject]$workerVariables
}

Assert-PlatformComputeMetadata `
    -Config $config -Definition $workerDefinition `
    -Metadata $metadata -Variables $workerVariables `
    -RoleArn $roleArn -CheckEnvironmentValues

Write-Host "[PASS] Matching managed metadata accepted."

$enabledMetadata = $metadata |
    ConvertTo-Json -Depth 32 |
    ConvertFrom-Json

$enabledMetadata.ActivationFlag = "true"

Assert-PlatformLocalThrows -Label "Enabled application protected from bootstrap overwrite" -Action {
    Assert-PlatformComputeMetadata `
        -Config $config -Definition $workerDefinition `
        -Metadata $enabledMetadata -Variables $workerVariables `
        -RoleArn $roleArn
}

$extraMetadata = $metadata |
    ConvertTo-Json -Depth 32 |
    ConvertFrom-Json

$extraMetadata.EnvironmentKeys = @($extraMetadata.EnvironmentKeys) +
    "UNMANAGED_SETTING"

Assert-PlatformLocalThrows -Label "Unmanaged environment key protected from overwrite" -Action {
    Assert-PlatformComputeMetadata `
        -Config $config -Definition $workerDefinition `
        -Metadata $extraMetadata -Variables $workerVariables `
        -RoleArn $roleArn
}

Write-Host "Local deployment tests passed. AWS CLI was mocked; no AWS request was sent."
