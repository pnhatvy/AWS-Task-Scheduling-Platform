$ErrorActionPreference = "Stop"
$entry = Join-Path $PSScriptRoot "cleanup-platform.ps1"
# The default plan and argument-validation paths must never discover native AWS.
function Get-Command { throw "Native command discovery is forbidden in cleanup CLI tests." }

& $entry
if (-not $?) { throw "Default cleanup plan failed." }
Write-Host "[PASS] Default plan does not require native AWS."

foreach ($case in @(
    @{ Label = "Missing confirmation"; Arguments = @{ Execute = $true }; Message = "*Explicit confirmation required*" }
    @{ Label = "Wrong confirmation"; Arguments = @{ Execute = $true; Confirmation = "DELETE-000000000000" }; Message = "*Explicit confirmation required*" }
    @{ Label = "Conflicting modes"; Arguments = @{ Execute = $true; Inspect = $true }; Message = "*Parameter set cannot be resolved*" }
    @{ Label = "Journal path traversal"; Arguments = @{ Execute = $true; RunId = "../deployment" }; Message = "*validate argument*" }
)) {
    $failure = $null
    try { $arguments = $case.Arguments; & $entry @arguments | Out-Null } catch { $failure = $_ }
    if ($null -eq $failure -or $failure.Exception.Message -notlike $case.Message) {
        throw "FAILED: $($case.Label): $failure"
    }
    Write-Host "[PASS] $($case.Label) rejected before execution."
}
Write-Host "Cleanup CLI safety tests passed. No AWS operation was executed."
