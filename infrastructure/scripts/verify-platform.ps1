[CmdletBinding()]
param(
    [string]$ConfigPath = (
        Join-Path $PSScriptRoot "../platform.config.json"
    ),

    [switch]$Execute
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")

$config = Read-PlatformConfig -Path $ConfigPath

if (-not $Execute) {
    Write-Host "PLAN ONLY - Platform bootstrap verification"
    Write-Host "Account: $($config.expectedAccountId)"
    Write-Host "Region: $($config.region)"
    Write-Host "Required phases: Data, ComputeBootstrap, Auth, Api, Monitoring"
    Write-Host ""
    Write-Host "- DynamoDB schemas, recovery GSI, billing mode and tags"
    Write-Host "- DLQ attributes, Scheduler group and ownership"
    Write-Host "- Five Lambda configurations and recorded package digests"
    Write-Host "- Managed environment values; activation/recovery disabled"
    Write-Host "- Cognito pool, public OAuth client and classic domain"
    Write-Host "- Both HTTP APIs, JWT, routes, integrations and invoke policies"
    Write-Host "- Five log groups, two alarms and disabled recovery schedule"
    Write-Host ""
    Write-Host "Execute mode performs read-only AWS configuration checks."
    Write-Host "No HTTP task, Lambda invocation or cleanup is performed."
    Write-Host "PLAN ONLY. No AWS command or state write was executed."
    return
}

foreach ($module in @(
    "platform.compute.ps1"
    "platform.auth.ps1"
    "platform.api.ps1"
    "platform.api-deploy.ps1"
    "platform.monitoring.ps1"
    "platform.monitoring-deploy.ps1"
    "platform.verify.ps1"
)) {
    . (Join-Path $PSScriptRoot $module)
}

Write-Host "=== Platform Bootstrap Verification ==="
Write-Host "Read-only AWS configuration checks."
Write-Host "Account: $($config.expectedAccountId)"
Write-Host "Region: $($config.region)"
Write-Host "Checked at: $([DateTimeOffset]::UtcNow.ToString('o'))"

$result = Invoke-PlatformVerification -Config $config

Write-Host ""
Write-Host "=== Verification Summary ==="
Write-Host "Passed: $($result.Passed)"
Write-Host "Failed: $($result.Failed)"
Write-Host "This checks bootstrap configuration, not end-to-end behavior."

if ($result.Failed -gt 0) {
    throw "Platform verification failed. Review the failed checks."
}