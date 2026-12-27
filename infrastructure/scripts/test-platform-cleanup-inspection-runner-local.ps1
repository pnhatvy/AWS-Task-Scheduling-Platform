$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "test-platform-cleanup-inspect-local.ps1") 6>$null
$script:CleanupRunnerSchedulerAws = ${function:Invoke-PlatformAwsJson}
$schedulerState = Copy-CleanupFixture -Value $state

. (Join-Path $PSScriptRoot "test-platform-cleanup-core-inspect-local.ps1") 6>$null
$script:CleanupRunnerCoreAws = ${function:Invoke-PlatformAwsJson}
$coreState = Copy-CleanupFixture -Value $state

. (Join-Path $PSScriptRoot "test-platform-cleanup-service-inspect-local.ps1") 6>$null
$script:CleanupRunnerServiceAws = ${function:Invoke-PlatformAwsJson}

# The service fixture already contains API, Cognito, alarm and log records.
foreach ($sourceState in @($schedulerState, $coreState)) {
    foreach ($property in $sourceState.resources.PSObject.Properties) {
        if ($null -eq $state.resources.PSObject.Properties[$property.Name]) {
            $state.resources | Add-Member `
                -NotePropertyName $property.Name `
                -NotePropertyValue $property.Value
        }
    }
}

$script:CleanupRunnerServiceInspector = ${function:Get-PlatformCleanupServiceInspection}

$script:CleanupInspectionRunnerMock = @{
    Writes = 0
    DropServiceReport = $false
}

function Save-PlatformDeploymentState {
    param([object]$State)

    $script:CleanupInspectionRunnerMock.Writes++
    throw "Unexpected cleanup inspection state write."
}

function Write-PlatformJson {
    param(
        [string]$RelativePath,
        [object]$Value
    )

    $script:CleanupInspectionRunnerMock.Writes++
    throw "Unexpected cleanup inspection file write."
}

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    switch ($CommandArgs[0]) {
        "scheduler" {
            return & $script:CleanupRunnerSchedulerAws `
                -Config $Config -CommandArgs $CommandArgs
        }

        "lambda" {
            if ($CommandArgs[1] -ceq "get-function-configuration") {
                $position = [Array]::IndexOf($CommandArgs, "--function-name")
                $functionName = $CommandArgs[$position + 1]

                if ($functionName -ceq "task-scheduling-activation-recovery") {
                    $queryPosition = [Array]::IndexOf($CommandArgs, "--query")

                    if (
                        $queryPosition -lt 0 -or
                        $CommandArgs[$queryPosition + 1].Contains("Environment")
                    ) {
                        throw "Recovery metadata projection is invalid."
                    }

                    return [PSCustomObject]@{
                        Name = $functionName
                        Arn = $state.resources.'Lambda-activation-recovery'.Arn
                        Status = "Active"
                        TimeoutSeconds = 60
                    }
                }
            }

            return & $script:CleanupRunnerCoreAws `
                -Config $Config -CommandArgs $CommandArgs
        }

        { $_ -cin @("sts", "dynamodb", "sqs") } {
            return & $script:CleanupRunnerCoreAws `
                -Config $Config -CommandArgs $CommandArgs
        }

        { $_ -cin @("apigatewayv2", "cognito-idp", "cloudwatch", "logs") } {
            return & $script:CleanupRunnerServiceAws `
                -Config $Config -CommandArgs $CommandArgs
        }

        default {
            $script:CleanupInspectionRunnerMock.Writes++
            throw "Unexpected AWS service in inspection runner."
        }
    }
}

function Get-PlatformCleanupServiceInspection {
    param(
        [object]$Config,
        [object]$State
    )

    $reports = @(
        & $script:CleanupRunnerServiceInspector -Config $Config -State $State
    )

    if ($script:CleanupInspectionRunnerMock.DropServiceReport) {
        return $reports |
            Where-Object { $_.Candidate.StateKey -cne "DemoApi" }
    }

    return $reports
}

function Assert-CleanupRunnerRejected {
    param(
        [string]$ExpectedMessage,
        [string]$Label
    )

    $failure = $null

    try {
        Get-PlatformCleanupInspection -Config $config -State $state |
            Out-Null
    }
    catch {
        $failure = $_
    }

    Assert-CleanupLocal -Condition (
        $null -ne $failure -and
        $failure.Exception.Message -like $ExpectedMessage -and
        $script:CleanupInspectionRunnerMock.Writes -eq 0
    ) -Label $Label
}

$expectedCount = @(
    Get-PlatformCleanupManifest -Config $config -State $state
).Count

$snapshot = Get-PlatformCleanupInspection -Config $config -State $state

Assert-CleanupLocal -Condition (
    $snapshot.ManifestCount -eq $expectedCount -and
    $snapshot.Resources.Count -eq $expectedCount -and
    $snapshot.DynamicScheduleCount -eq 1 -and
    $snapshot.Schedules.Count -eq 2 -and
    $snapshot.ProtectedCount -eq 0
) -Label "Merged inspection covers every recorded candidate and both schedules."

$script:CleanupCoreMock.Protected = $true
$script:CleanupServiceMock.PoolProtection = "ACTIVE"

$snapshot = Get-PlatformCleanupInspection -Config $config -State $state

Assert-CleanupLocal -Condition (
    $snapshot.ProtectedCount -eq 2
) -Label "Protection from different inspectors is aggregated without changes."

$script:CleanupCoreMock.Protected = $false
$script:CleanupServiceMock.PoolProtection = "INACTIVE"
$script:CleanupCoreMock.TableMissing = $true
$script:CleanupServiceMock.ApiMissing = $true

$snapshot = Get-PlatformCleanupInspection -Config $config -State $state

Assert-CleanupLocal -Condition (
    $snapshot.Resources.Count -eq $expectedCount -and
    @($snapshot.Resources | Where-Object { -not $_.Exists }).Count -eq 2
) -Label "Missing resources retain their coverage entries."

$script:CleanupCoreMock.TableMissing = $false
$script:CleanupServiceMock.ApiMissing = $false
$script:CleanupInspectionRunnerMock.DropServiceReport = $true

Assert-CleanupRunnerRejected `
    -ExpectedMessage "*Cleanup inspection coverage*" `
    -Label "Missing inspector result prevents an incomplete snapshot"

$script:CleanupInspectionRunnerMock.DropServiceReport = $false
$script:CleanupServiceMock.ForeignTags = $true

Assert-CleanupRunnerRejected `
    -ExpectedMessage "*Project/Owner tags do not match*" `
    -Label "Ownership failure prevents the combined snapshot"

$script:CleanupServiceMock.ForeignTags = $false
$script:CleanupScheduleMock.GroupMissing = $true

$snapshot = Get-PlatformCleanupInspection -Config $config -State $state

Assert-CleanupLocal -Condition (
    $snapshot.Schedules.Count -eq 0 -and
    $snapshot.DynamicScheduleCount -eq 0 -and
    @(
        $snapshot.Resources |
            Where-Object {
                $_.Kind -cin @("ScheduleGroup", "Schedule") -and
                -not $_.Exists
            }
    ).Count -eq 2
) -Label "Missing group also marks the recorded recovery schedule missing."

$script:CleanupScheduleMock.GroupMissing = $false

Assert-CleanupLocal -Condition (
    $script:CleanupInspectionRunnerMock.Writes -eq 0 -and
    $script:CleanupScheduleMock.ForbiddenCalls -eq 0 -and
    $script:CleanupCoreMock.ForbiddenCalls -eq 0 -and
    $script:CleanupServiceMock.ForbiddenCalls -eq 0
) -Label "All combined scenarios preserved read-only behavior."

Write-Host "Cleanup inspection runner tests passed. AWS and state access were mocked."