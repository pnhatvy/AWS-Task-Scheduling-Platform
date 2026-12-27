[CmdletBinding()]
param(
    [string]$ConfigPath = (
        Join-Path $PSScriptRoot "../platform.config.json"
    ),

    [switch]$Inspect
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")
. (Join-Path $PSScriptRoot "platform.cleanup.ps1")

$config = Read-PlatformConfig -Path $ConfigPath
$state = Get-PlatformDeploymentState -Config $config
$manifest = @(Get-PlatformCleanupManifest -Config $config -State $state)

if ($Inspect) {
    . (Join-Path $PSScriptRoot "platform.monitoring.ps1")
    . (Join-Path $PSScriptRoot "platform.cleanup-inspect.ps1")

    $inspection = Get-PlatformCleanupInspection -Config $config -State $state

    Write-Host "=== Read-only Cleanup Inspection ==="
    Write-Host "Account: $($inspection.AccountId)"
    Write-Host "Region: $($inspection.Region)"
    Write-Host "Checked at: $($inspection.CheckedAt)"
    Write-Host "Recorded candidates: $($inspection.ManifestCount)"

    $inspection.Resources |
        Select-Object Kind, Name, Exists, Status, Protected |
        Format-Table -AutoSize

    if ($inspection.Schedules.Count -gt 0) {
        Write-Host "=== Inspected schedules ==="

        $inspection.Schedules |
            Select-Object Kind, Name, State |
            Format-Table -AutoSize
    }

    Write-Host "Dynamic Job schedules: $($inspection.DynamicScheduleCount)"
    Write-Host "Protected resources: $($inspection.ProtectedCount)"
    Write-Host "Scope: recorded resources and schedules in the owned group."
    Write-Host "Resources outside that scope require a separate audit."
    Write-Host "No resource changes, deletion or state writes were performed."
    return
}

Write-Host "PLAN ONLY - Recorded cleanup scope"
Write-Host "Account: $($config.expectedAccountId)"
Write-Host "Region: $($config.region)"
Write-Host "Recorded candidates: $($manifest.Count)"

if ($manifest.Count -gt 0) {
    $manifest |
        Select-Object Kind, Name, Identifier |
        Format-Table -AutoSize
}
else {
    Write-Host "No resources are recorded in the local deployment state."
}

Write-Host ""
Write-Host "This local manifest is not an AWS inventory or ownership check."
Write-Host "Use -Inspect for read-only AWS inspection when the Lab is available."
Write-Host "LabRole and other IAM resources are outside this scope."
Write-Host "No AWS command, resource deletion or state write was executed."