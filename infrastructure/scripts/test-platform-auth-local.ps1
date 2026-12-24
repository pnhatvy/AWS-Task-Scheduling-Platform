$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")
. (Join-Path $PSScriptRoot "platform.auth.ps1")

$config = Read-PlatformConfig -Path (
    Join-Path $PSScriptRoot "../platform.config.json"
)

$poolId = "$($config.region)_TestPool1"
$clientId = "testpublicclient"

$script:PlatformAuthClientMock = [PSCustomObject]@{
    Id = $clientId
    Name = $config.resources.userPoolClientName
    PoolId = $poolId
    HasSecret = $false
    OAuthEnabled = $true
    Flows = @("code")
    Scopes = @("openid")
    Providers = @("COGNITO")
    Callbacks = @("$($config.frontendOrigin)/auth/callback")
    Logout = @("$($config.frontendOrigin)/")
    AccessMinutes = 15
    IdMinutes = 15
    RefreshDays = 1
    Units = [PSCustomObject]@{
        AccessToken = "minutes"
        IdToken = "minutes"
        RefreshToken = "days"
    }
    ExistenceErrors = "ENABLED"
    Revocation = $true
}

$script:PlatformAuthRequest = $null

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    if (
        $CommandArgs.Count -ne 8 -or
        $CommandArgs[0] -cne "cognito-idp" -or
        $CommandArgs[1] -cne "describe-user-pool-client"
    ) {
        throw "Unexpected AWS command in Auth local tests."
    }

    $script:PlatformAuthRequest = $CommandArgs
    return $script:PlatformAuthClientMock
}

$actual = Get-PlatformCognitoClient `
    -Config $config -PoolId $poolId -ClientId $clientId

if (
    $script:PlatformAuthRequest[3] -cne $poolId -or
    $script:PlatformAuthRequest[5] -cne $clientId -or
    -not $script:PlatformAuthRequest[7].Contains(
        'HasSecret:ClientSecret != `null`'
    )
) {
    throw "Cognito client request projection differs."
}

Write-Host "[PASS] Client identity and safe secret-presence projection."

Assert-PlatformCognitoClient -Config $config `
    -PoolId $poolId -Actual $actual

Write-Host "[PASS] Matching public OAuth client accepted."

$changes = @(
    @{ Field = "HasSecret"; Value = $true; Label = "Secret-bearing client rejected" }
    @{ Field = "Flows"; Value = @("implicit"); Label = "Unexpected OAuth flow rejected" }
    @{ Field = "Scopes"; Value = @("openid", "email"); Label = "Unexpected OAuth scope rejected" }
    @{ Field = "Callbacks"; Value = @("https://other.example/auth/callback"); Label = "Unexpected callback rejected" }
    @{ Field = "PoolId"; Value = "another-pool"; Label = "Wrong user pool rejected" }
)

foreach ($change in $changes) {
    $invalid = $script:PlatformAuthClientMock |
        ConvertTo-Json -Depth 32 |
        ConvertFrom-Json

    $invalid.($change.Field) = $change.Value
    $rejected = $false

    try {
        Assert-PlatformCognitoClient -Config $config `
            -PoolId $poolId -Actual $invalid
    }
    catch {
        $rejected = $true
    }

    if (-not $rejected) {
        throw "Expected rejection: $($change.Label)"
    }

    Write-Host "[PASS] $($change.Label)"
}

Write-Host "Auth local tests passed. AWS CLI was mocked; no AWS request was sent."