[CmdletBinding(DefaultParameterSetName = "Plan")]
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot "../platform.config.json"),
    [Parameter(ParameterSetName = "Inspect", Mandatory = $true)][switch]$Inspect,
    [Parameter(ParameterSetName = "Execute", Mandatory = $true)][switch]$Execute,
    [Parameter(ParameterSetName = "Execute")][string]$Confirmation,
    [Parameter(ParameterSetName = "Execute")][ValidatePattern('^[0-9a-f]{32}$')][string]$RunId
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "platform.common.ps1")
. (Join-Path $PSScriptRoot "platform.cleanup.ps1")
$config = Read-PlatformConfig -Path $ConfigPath
$state = Get-PlatformDeploymentState -Config $config
$manifest = @(Get-PlatformCleanupManifest -Config $config -State $state)

if (-not $Inspect -and -not $Execute) {
    Write-Host "PLAN ONLY - Recorded cleanup scope"
    Write-Host "Account: $($config.expectedAccountId)"
    Write-Host "Region: $($config.region)"
    Write-Host "Recorded candidates: $($manifest.Count)"
    if ($manifest.Count -gt 0) {
        $manifest | Select-Object Kind, Name, Identifier | Format-Table -AutoSize
    } else { Write-Host "No resources are recorded in the local deployment state." }
    Write-Host "This local manifest is not an AWS inventory or ownership check."
    Write-Host "Use -Inspect for read-only AWS inspection when the Lab is available."
    Write-Host "Use -Execute only after preserving evidence, cost and data."
    Write-Host "LabRole and other IAM resources are outside this scope."
    Write-Host "No AWS command, resource deletion or state write was executed."
    return
}

. (Join-Path $PSScriptRoot "platform.monitoring.ps1")
. (Join-Path $PSScriptRoot "platform.cleanup-inspect.ps1")
if ($Inspect) {
    $inspection = Get-PlatformCleanupInspection -Config $config -State $state
    Write-Host "=== Read-only Cleanup Inspection ==="
    Write-Host "Account: $($inspection.AccountId)"
    Write-Host "Region: $($inspection.Region)"
    Write-Host "Checked at: $($inspection.CheckedAt)"
    Write-Host "Recorded candidates: $($inspection.ManifestCount)"
    $inspection.Resources | Select-Object Kind, Name, Exists, Status, Protected | Format-Table -AutoSize
    if ($inspection.Schedules.Count -gt 0) {
        $inspection.Schedules | Select-Object Kind, Name, State | Format-Table -AutoSize
    }
    Write-Host "Dynamic Job schedules: $($inspection.DynamicScheduleCount)"
    Write-Host "Protected resources: $($inspection.ProtectedCount)"
    Write-Host "Scope: recorded resources and schedules in the owned group."
    Write-Host "Resources outside that scope require a separate audit."
    Write-Host "No resource changes, deletion or state writes were performed."
    return
}

if ($Confirmation -cne "DELETE-$($config.expectedAccountId)") {
    throw "Explicit confirmation required: -Confirmation DELETE-<configured-account-id>."
}
if ($manifest.Count -eq 0) { throw "No recorded resources; refusing to claim AWS cleanup." }
. (Join-Path $PSScriptRoot "platform.cleanup-execute.ps1")
. (Join-Path $PSScriptRoot "platform.cleanup-resources.ps1")
. (Join-Path $PSScriptRoot "platform.cleanup-finalize.ps1")
. (Join-Path $PSScriptRoot "platform.cleanup-runner.ps1")

$lockPath = Resolve-PlatformStatePath -RelativePath "cleanup/execution.lock"
[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($lockPath)) | Out-Null
$lockHandle = $null
try {
    # OS lock is released even if the process dies. Do not remove this file
    # while another process holds the lock.
    $lockHandle = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate,
        [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    $run = $null
    if ($RunId) {
        $journalPath = Resolve-PlatformStatePath -RelativePath "cleanup/runs/$RunId.json"
        $run = Get-Content -LiteralPath $journalPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ($run.RunId -cne $RunId) { throw "Journal filename does not match RunId." }
    } else {
        # Prevent a fresh run from replacing the original concurrency history
        # of a failed cleanup. Resume it explicitly instead.
        $journalDirectory = Resolve-PlatformStatePath -RelativePath "cleanup/runs"
        if (Test-Path -LiteralPath $journalDirectory -PathType Container) {
            foreach ($file in Get-ChildItem -LiteralPath $journalDirectory -Filter "*.json" -File) {
                $previous = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                if ($previous.AccountId -ceq $config.expectedAccountId -and $previous.Region -ceq $config.region -and
                    $previous.Project -ceq $config.project -and $previous.Status -cne "COMPLETED") {
                    throw "Unfinished cleanup exists. Inspect its journal and resume using -RunId $($previous.RunId)."
                }
            }
        }
    }
    $result = Invoke-PlatformCleanupExecution -Config $config -State $state -Run $run
    Write-Host "=== Cleanup verified ==="
    Write-Host "Account: $($result.AccountId) | Region: $($result.Region)"
    Write-Host "RunId: $($result.RunId) | Checked at: $($result.FinalInspection.CheckedAt)"
    Write-Host "Recorded candidates absent: $($result.FinalInspection.ManifestCount)"
    Write-Host "Scope: recorded resources and schedules in the owned group; not an account-wide audit."
    Write-Host "Deployment state retained for audit. Archive it before a new deployment."
}
finally {
    if ($null -ne $lockHandle) { $lockHandle.Dispose() }
}
