[CmdletBinding()]
param([switch]$IncludeApplicationChecks)

$ErrorActionPreference = "Stop"
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "../.."))
$windowsPowerShell = Join-Path $env:WINDIR "System32/WindowsPowerShell/v1.0/powershell.exe"
$results = [System.Collections.Generic.List[object]]::new()

function Invoke-PlatformLocalCheck {
    param([string]$Label, [string]$Command)
    # Fresh process per suite avoids mock/function leakage. Every infrastructure
    # suite replaces the AWS gateway; block native AWS discovery as a backstop.
    $childCode = @"
`$ErrorActionPreference = 'Stop'
`$ProgressPreference = 'SilentlyContinue'
function global:Get-Command { throw 'Native command discovery forbidden in local validation.' }
try {
    & { $Command } *>&1 | Out-String -Stream | ForEach-Object { [Console]::WriteLine(`$_) }
    if (-not `$?) { exit 1 }
} catch {
    [Console]::Error.WriteLine(`$_.Exception.Message)
    exit 1
}
"@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childCode))
    Write-Host "=== $Label ==="
    & $windowsPowerShell -NoProfile -NonInteractive -OutputFormat Text -EncodedCommand $encoded
    if ($LASTEXITCODE -ne 0) { throw "Local check failed: $Label" }
    $results.Add([PSCustomObject]@{ Check = $Label; Result = "PASS" })
}

$scripts = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter "*.ps1" -File)
foreach ($scriptFile in $scripts) {
    $tokens = $null
    $parseErrors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($scriptFile.FullName, [ref]$tokens, [ref]$parseErrors) | Out-Null
    if ($parseErrors.Count -gt 0) { $parseErrors | Format-List; throw "Syntax error: $($scriptFile.Name)" }
}
$results.Add([PSCustomObject]@{ Check = "PowerShell syntax ($($scripts.Count) scripts)"; Result = "PASS" })

foreach ($suite in @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter "test-platform*-local.ps1" -File | Sort-Object Name)) {
    $quotedPath = $suite.FullName.Replace("'", "''")
    Invoke-PlatformLocalCheck -Label $suite.BaseName -Command "& '$quotedPath'"
}
foreach ($phase in @("Data", "Compute", "Auth", "Api", "Monitoring")) {
    $entry = (Join-Path $PSScriptRoot "deploy-platform.ps1").Replace("'", "''")
    Invoke-PlatformLocalCheck -Label "Plan $phase" -Command "& '$entry' -Phase $phase"
}
foreach ($entryName in @("verify-platform.ps1", "cleanup-platform.ps1")) {
    $entry = (Join-Path $PSScriptRoot $entryName).Replace("'", "''")
    Invoke-PlatformLocalCheck -Label "Plan $entryName" -Command "& '$entry'"
}
if ($IncludeApplicationChecks) {
    foreach ($application in @("backend", "frontend")) {
        Push-Location -LiteralPath (Join-Path $repositoryRoot $application)
        try {
            $commands = if ($application -ceq "backend") { @("test", "lint", "build") } else { @("lint", "build") }
            foreach ($command in $commands) {
                & npm.cmd run $command
                if ($LASTEXITCODE -ne 0) { throw "$application $command failed." }
                $results.Add([PSCustomObject]@{ Check = "$application $command"; Result = "PASS" })
            }
        }
        finally { Pop-Location }
    }
}
Push-Location -LiteralPath $repositoryRoot
try {
    & git --no-pager diff --check
    if ($LASTEXITCODE -ne 0) { throw "Git whitespace check failed." }
    & git check-ignore --quiet .local/platform/readiness-check.json
    if ($LASTEXITCODE -ne 0) { throw "Generated state is not ignored." }
}
finally { Pop-Location }
$results.Add([PSCustomObject]@{ Check = "Diff whitespace and generated-state ignore"; Result = "PASS" })
$results | Format-Table -AutoSize
Write-Host "Local validation completed: $($results.Count) checks passed. No AWS request was sent."
