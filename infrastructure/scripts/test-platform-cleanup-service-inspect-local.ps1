$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "test-platform-cleanup-local.ps1") 6>$null
. (Join-Path $PSScriptRoot "platform.cleanup-inspect.ps1")

$alarmName = [string]$config.resources.workerErrorAlarm
$alarmArn = "arn:aws:cloudwatch:${region}:${accountId}:alarm:$alarmName"
$logName = "/aws/lambda/task-scheduling-worker"
$logArn = "arn:aws:logs:${region}:${accountId}:log-group:$logName"

$state.resources | Add-Member -NotePropertyName "Alarm-WorkerErrors" `
    -NotePropertyValue ([PSCustomObject]@{
        Name = $alarmName
        Arn = $alarmArn
    })

$state.resources | Add-Member `
    -NotePropertyName "LogGroup-task-scheduling-worker" `
    -NotePropertyValue ([PSCustomObject]@{
        Name = $logName
        Arn = $logArn
    })

$script:CleanupServiceMock = @{
    ApiMissing = $false
    PoolMissing = $false
    DomainMissing = $false
    AlarmMissing = $false
    LogMissing = $false
    PoolProtection = "INACTIVE"
    LogProtected = $false
    ForeignTags = $false
    WrongApiId = $false
    WrongDomainPool = $false
    CustomDomain = ""
    CompositeAlarm = $false
    IncompleteLogs = $false
    DeniedOperation = ""
    ForbiddenCalls = 0
}

function Assert-ServiceReadTarget {
    param(
        [string[]]$CommandArgs,
        [string]$Flag,
        [string]$Expected
    )

    $position = [Array]::IndexOf($CommandArgs, $Flag)

    if (
        $position -lt 0 -or
        $position + 1 -ge $CommandArgs.Count -or
        $CommandArgs[$position + 1] -cne $Expected
    ) {
        throw "Unexpected service inspection target: $Flag"
    }
}

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"
    $mock = $script:CleanupServiceMock
    $tags = Get-PlatformTagMap -Config $Config

    if ($mock.ForeignTags) {
        $tags.Owner = "another-owner"
    }

    $tagList = @(
        foreach ($tagKey in $tags.Keys) {
            [PSCustomObject]@{
                Key = $tagKey
                Value = $tags[$tagKey]
            }
        }
    )

    if ($mock.DeniedOperation -ceq $operation) {
        throw (New-PlatformAwsFailure `
            -Service $CommandArgs[0] -Operation $CommandArgs[1] `
            -Details (
                "An error occurred (AccessDeniedException) " +
                "when calling the operation: local test denial"
            ))
    }

    switch ($operation) {
        "sts get-caller-identity" {
            return [PSCustomObject]@{
                Account = $Config.expectedAccountId
            }
        }

        "apigatewayv2 get-api" {
            Assert-ServiceReadTarget -CommandArgs $CommandArgs `
                -Flag "--api-id" -Expected "demo123"

            if ($mock.ApiMissing) {
                throw (New-PlatformAwsFailure `
                    -Service "apigatewayv2" -Operation "get-api" `
                    -Details (
                        "An error occurred (NotFoundException) " +
                        "when calling the GetApi operation: missing"
                    ))
            }

            return [PSCustomObject]@{
                Name = $Config.resources.demoApiName
                Id = if ($mock.WrongApiId) { "other123" } else { "demo123" }
                Protocol = "HTTP"
                Tags = $tags
            }
        }

        "cognito-idp describe-user-pool" {
            Assert-ServiceReadTarget -CommandArgs $CommandArgs `
                -Flag "--user-pool-id" -Expected $poolId

            if ($mock.PoolMissing) {
                throw (New-PlatformAwsFailure `
                    -Service "cognito-idp" -Operation "describe-user-pool" `
                    -Details (
                        "An error occurred (ResourceNotFoundException) " +
                        "when calling the DescribeUserPool operation: missing"
                    ))
            }

            return [PSCustomObject]@{
                Name = $Config.resources.userPoolName
                Id = $poolId
                Arn = $poolArn
                Protection = $mock.PoolProtection
                Tags = $tags
                Domain = $domainName
                CustomDomain = $mock.CustomDomain
            }
        }

        "cognito-idp describe-user-pool-domain" {
            Assert-ServiceReadTarget -CommandArgs $CommandArgs `
                -Flag "--domain" -Expected $domainName

            if ($mock.DomainMissing) {
                return [PSCustomObject]@{
                    Name = $null
                    PoolId = $null
                    AccountId = $null
                    Status = $null
                }
            }

            return [PSCustomObject]@{
                Name = $domainName
                PoolId = if ($mock.WrongDomainPool) {
                    "${region}_OtherPool"
                }
                else {
                    $poolId
                }
                AccountId = $Config.expectedAccountId
                Status = "ACTIVE"
            }
        }

        "cloudwatch describe-alarms" {
            Assert-ServiceReadTarget -CommandArgs $CommandArgs `
                -Flag "--alarm-names" -Expected $alarmName

            $metricAlarms = @()
            $compositeAlarms = @()

            if (-not $mock.AlarmMissing) {
                $metricAlarms = @(
                    [PSCustomObject]@{
                        AlarmName = $alarmName
                        AlarmArn = $alarmArn
                        StateValue = "ALARM"
                    }
                )
            }

            if ($mock.CompositeAlarm) {
                $compositeAlarms = @(
                    [PSCustomObject]@{ AlarmName = $alarmName }
                )
            }

            return [PSCustomObject]@{
                MetricAlarms = $metricAlarms
                CompositeAlarms = $compositeAlarms
            }
        }

        "cloudwatch list-tags-for-resource" {
            Assert-ServiceReadTarget -CommandArgs $CommandArgs `
                -Flag "--resource-arn" -Expected $alarmArn

            return [PSCustomObject]@{ Tags = $tagList }
        }

        "logs describe-log-groups" {
            Assert-ServiceReadTarget -CommandArgs $CommandArgs `
                -Flag "--log-group-name-prefix" -Expected $logName

            $logGroups = @()

            if (-not $mock.LogMissing) {
                $logGroups = @(
                    [PSCustomObject]@{
                        logGroupName = $logName
                        arn = "${logArn}:*"
                        deletionProtectionEnabled = $mock.LogProtected
                    }
                )
            }

            return [PSCustomObject]@{
                logGroups = $logGroups
                nextToken = if ($mock.IncompleteLogs) {
                    "unfinished"
                }
                else {
                    $null
                }
            }
        }

        "logs list-tags-for-resource" {
            Assert-ServiceReadTarget -CommandArgs $CommandArgs `
                -Flag "--resource-arn" -Expected $logArn

            return [PSCustomObject]@{ tags = $tags }
        }

        default {
            $mock.ForbiddenCalls++
            throw "Forbidden or unexpected service inspection operation."
        }
    }
}

function Assert-ServiceInspectionRejected {
    param(
        [string]$ExpectedMessage,
        [string]$Label
    )

    $failure = $null

    try {
        Get-PlatformCleanupServiceInspection -Config $config -State $state |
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

$reports = @(
    Get-PlatformCleanupServiceInspection -Config $config -State $state
)

Assert-CleanupLocal -Condition (
    $reports.Count -eq 5 -and
    @($reports | Where-Object { $_.Exists -eq $false }).Count -eq 0
) -Label "API, pool, domain, alarm and log group identities/tags accepted."

$script:CleanupServiceMock.PoolProtection = "ACTIVE"
$script:CleanupServiceMock.LogProtected = $true

$reports = @(
    Get-PlatformCleanupServiceInspection -Config $config -State $state
)

Assert-CleanupLocal -Condition (
    @($reports | Where-Object { $_.Protected }).Count -eq 2
) -Label "Pool and log deletion protection reported without changes."

$script:CleanupServiceMock.PoolProtection = "INACTIVE"
$script:CleanupServiceMock.LogProtected = $false
$script:CleanupServiceMock.ApiMissing = $true

$reports = @(
    Get-PlatformCleanupServiceInspection -Config $config -State $state
)

Assert-CleanupLocal -Condition (
    @(
        $reports |
            Where-Object { $_.Kind -ceq "HttpApi" -and -not $_.Exists }
    ).Count -eq 1 -and
    @($reports | Where-Object { -not $_.Exists }).Count -eq 1
) -Label "API NotFound marks only that API as missing."

$script:CleanupServiceMock.ApiMissing = $false
$script:CleanupServiceMock.AlarmMissing = $true
$script:CleanupServiceMock.LogMissing = $true

$reports = @(
    Get-PlatformCleanupServiceInspection -Config $config -State $state
)

Assert-CleanupLocal -Condition (
    @($reports | Where-Object { -not $_.Exists }).Count -eq 2
) -Label "Absent alarm and log group reported as missing."

$script:CleanupServiceMock.AlarmMissing = $false
$script:CleanupServiceMock.LogMissing = $false
$script:CleanupServiceMock.WrongApiId = $true

Assert-ServiceInspectionRejected `
    -ExpectedMessage "*Live cleanup API identity or protocol differs*" `
    -Label "Different live API ID rejected"

$script:CleanupServiceMock.WrongApiId = $false
$script:CleanupServiceMock.ForeignTags = $true

Assert-ServiceInspectionRejected `
    -ExpectedMessage "*Project/Owner tags do not match*" `
    -Label "Foreign service ownership rejected"

$script:CleanupServiceMock.ForeignTags = $false
$script:CleanupServiceMock.WrongDomainPool = $true

Assert-ServiceInspectionRejected `
    -ExpectedMessage "*Live cleanup Cognito domain identity differs*" `
    -Label "Domain attached to another pool rejected"

$script:CleanupServiceMock.WrongDomainPool = $false
$script:CleanupServiceMock.PoolMissing = $true

Assert-ServiceInspectionRejected `
    -ExpectedMessage "*Cognito domain parent pool cannot be verified*" `
    -Label "Existing domain without verifiable parent pool rejected"

$script:CleanupServiceMock.DomainMissing = $true

$reports = @(
    Get-PlatformCleanupServiceInspection -Config $config -State $state
)

Assert-CleanupLocal -Condition (
    @(
        $reports |
            Where-Object {
                $_.Kind -cin @("UserPool", "CognitoDomain") -and
                -not $_.Exists
            }
    ).Count -eq 2
) -Label "Confirmed missing pool and domain handled together."

$script:CleanupServiceMock.PoolMissing = $false
$script:CleanupServiceMock.DomainMissing = $false
$script:CleanupServiceMock.CustomDomain = "auth.other.example"

Assert-ServiceInspectionRejected `
    -ExpectedMessage "*Unexpected Cognito custom domain*" `
    -Label "Unrecorded custom domain blocks inspection"

$script:CleanupServiceMock.CustomDomain = ""
$script:CleanupServiceMock.CompositeAlarm = $true

Assert-ServiceInspectionRejected `
    -ExpectedMessage "*Unexpected composite alarm*" `
    -Label "Unexpected composite alarm rejected"

$script:CleanupServiceMock.CompositeAlarm = $false
$script:CleanupServiceMock.IncompleteLogs = $true

Assert-ServiceInspectionRejected `
    -ExpectedMessage "*Incomplete log group listing*" `
    -Label "Truncated log group listing rejected"

$script:CleanupServiceMock.IncompleteLogs = $false
$script:CleanupServiceMock.DeniedOperation = "cloudwatch list-tags-for-resource"

Assert-ServiceInspectionRejected `
    -ExpectedMessage "*AccessDeniedException*" `
    -Label "Failure reading tags is not treated as a missing resource"

$script:CleanupServiceMock.DeniedOperation = ""

Assert-CleanupLocal -Condition (
    $script:CleanupServiceMock.ForbiddenCalls -eq 0
) -Label "All service inspection scenarios used read-only AWS operations."

Write-Host "Service cleanup inspection tests passed. AWS was mocked; no resources changed."