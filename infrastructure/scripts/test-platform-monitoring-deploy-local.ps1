$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")
. (Join-Path $PSScriptRoot "platform.compute.ps1")
. (Join-Path $PSScriptRoot "platform.monitoring.ps1")
. (Join-Path $PSScriptRoot "platform.monitoring-deploy.ps1")

$config = Read-PlatformConfig -Path (
    Join-Path $PSScriptRoot "../platform.config.json"
)

function Copy-MonitoringMockObject {
    param([object]$Value)

    return ConvertFrom-Json -InputObject (
        ConvertTo-Json -InputObject $Value -Depth 32
    )
}

function Assert-MonitoringDeployLocal {
    param(
        [bool]$Condition,
        [string]$Label
    )

    if (-not $Condition) {
        throw "FAILED: $Label"
    }

    Write-Host "[PASS] $Label"
}

$mockRegion = [string]$config.region
$mockAccount = [string]$config.expectedAccountId
$mockGroup = [string]$config.resources.scheduleGroup
$mockQueue = [string]$config.resources.queueName

$mockState = [PSCustomObject]@{
    completedPhases = @("Data", "ComputeBootstrap", "Auth", "Api")
    resources = [PSCustomObject]@{
        ScheduleGroup = [PSCustomObject]@{
            Name = $mockGroup
            Arn = "arn:aws:scheduler:${mockRegion}:${mockAccount}:schedule-group/$mockGroup"
        }
        Queue = [PSCustomObject]@{
            Name = $mockQueue
            Arn = "arn:aws:sqs:${mockRegion}:${mockAccount}:$mockQueue"
            Url = "https://sqs.${mockRegion}.amazonaws.com/$mockAccount/$mockQueue"
        }
        DemoApi = [PSCustomObject]@{
            Endpoint = "https://demo123.execute-api.${mockRegion}.amazonaws.com"
        }
    }
}

foreach ($source in @("job-api", "activation-recovery")) {
    $mockState.resources | Add-Member `
        -NotePropertyName "Lambda-$source" `
        -NotePropertyValue ([PSCustomObject]@{
            Name = "task-scheduling-$source"
            Arn = "arn:aws:lambda:${mockRegion}:${mockAccount}:function:task-scheduling-$source"
            CodeSha256 = "local-test-package"
        })
}

$script:MonitoringMock = @{
    State = $mockState
    Logs = @{}
    Alarms = @{}
    Schedule = $null
    Requests = @{}
    Mutations = 0
    SavedStates = 0
    FailOperation = ""
    ForeignLogTags = $false
}

# Replace filesystem/state writes inside this test's child script scope.
function Get-PlatformDeploymentState {
    param([object]$Config)

    return $script:MonitoringMock.State
}

function Save-PlatformDeploymentState {
    param([object]$State)

    $script:MonitoringMock.SavedStates++
}

function Write-PlatformJson {
    param(
        [string]$RelativePath,
        [object]$Value
    )

    $memoryPath = "memory-$($script:MonitoringMock.Requests.Count).json"
    $script:MonitoringMock.Requests["file://$memoryPath"] = (
        Copy-MonitoringMockObject -Value $Value
    )

    return $memoryPath
}

function Get-MonitoringMockArgument {
    param(
        [string[]]$CommandArgs,
        [string]$Flag
    )

    $position = [Array]::IndexOf($CommandArgs, $Flag)

    if ($position -lt 0 -or $position + 1 -ge $CommandArgs.Count) {
        throw "Missing mock command argument: $Flag"
    }

    return $CommandArgs[$position + 1]
}

function Get-PlatformComputeMetadata {
    param(
        [object]$Config,
        [string]$Name,
        [string[]]$VariableNames = @()
    )

    $definitions = @(
        $Config.functions | Where-Object { $_.name -ceq $Name }
    )

    if ($definitions.Count -ne 1) {
        throw "Unexpected mock Lambda name: $Name"
    }

    $definition = $definitions[0]
    $roleArn = "arn:aws:iam::$($Config.expectedAccountId):role/LabRole"

    $variables = Get-PlatformComputeEnvironment `
        -Config $Config -State $script:MonitoringMock.State `
        -Definition $definition -RoleArn $roleArn

    return [PSCustomObject]@{
        Name = $Name
        Arn = "arn:aws:lambda:$($Config.region):$($Config.expectedAccountId):function:$Name"
        Runtime = "nodejs22.x"
        Role = $roleArn
        Handler = "index.handler"
        Architecture = "x86_64"
        State = "Active"
        Update = "Successful"
        Memory = $definition.memoryMB
        Timeout = $definition.timeoutSeconds
        CodeSha256 = "local-test-package"
        Revision = "local-revision"
        EnvironmentKeys = @($variables.Keys)
        EnvironmentValues = [PSCustomObject]$variables
        ActivationFlag = $variables.ENABLE_JOB_ACTIVATION
        RecoveryFlag = $variables.ENABLE_ACTIVATION_RECOVERY
    }
}

# This replaces the AWS gateway. Unknown operations fail immediately.
function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"
    $mock = $script:MonitoringMock
    $tagMap = Get-PlatformTagMap -Config $Config

    if ($mock.FailOperation -ceq $operation) {
        throw (New-PlatformAwsFailure `
            -Service $CommandArgs[0] `
            -Operation $CommandArgs[1] `
            -Details (
                "An error occurred (AccessDeniedException) when calling " +
                "the operation: local test denial"
            ))
    }

    $tagList = @(
        foreach ($tagKey in $tagMap.Keys) {
            [PSCustomObject]@{
                Key = $tagKey
                Value = $tagMap[$tagKey]
            }
        }
    )

    switch ($operation) {
        "sts get-caller-identity" {
            return [PSCustomObject]@{
                Account = $Config.expectedAccountId
            }
        }

        "scheduler get-schedule-group" {
            return [PSCustomObject]@{
                Name = $mock.State.resources.ScheduleGroup.Name
                Arn = $mock.State.resources.ScheduleGroup.Arn
                State = "ACTIVE"
            }
        }

        "scheduler list-tags-for-resource" {
            return [PSCustomObject]@{ Tags = $tagList }
        }

        "sqs get-queue-attributes" {
            return [PSCustomObject]@{
                Attributes = [PSCustomObject]@{
                    QueueArn = $mock.State.resources.Queue.Arn
                }
            }
        }

        "sqs list-queue-tags" {
            return [PSCustomObject]@{ Tags = $tagMap }
        }

        "lambda list-tags" {
            return [PSCustomObject]@{ Tags = $tagMap }
        }

        "logs describe-log-groups" {
            $prefix = Get-MonitoringMockArgument `
                -CommandArgs $CommandArgs -Flag "--log-group-name-prefix"

            return [PSCustomObject]@{
                logGroups = @(
                    $mock.Logs.Values |
                        Where-Object { $_.logGroupName.StartsWith($prefix) }
                )
            }
        }

        "logs list-tags-for-resource" {
            if ($mock.ForeignLogTags) {
                $tagMap.Owner = "another-owner"
            }

            return [PSCustomObject]@{ tags = $tagMap }
        }

        "logs create-log-group" {
            $fileKey = Get-MonitoringMockArgument `
                -CommandArgs $CommandArgs -Flag "--cli-input-json"

            $request = $mock.Requests[$fileKey]
            if ($null -eq $request) {
                throw "Missing in-memory log group request."
            }

            $logName = $request.logGroupName

            if ($mock.Logs.ContainsKey($logName)) {
                throw "Mock detected duplicate log group creation."
            }

            $mock.Logs[$logName] = [PSCustomObject]@{
                logGroupName = $logName
                arn = "arn:aws:logs:$($Config.region):$($Config.expectedAccountId):log-group:${logName}:*"
                logGroupClass = $request.logGroupClass
                retentionInDays = $null
            }

            $mock.Mutations++
            return
        }

        "logs put-retention-policy" {
            $logName = Get-MonitoringMockArgument `
                -CommandArgs $CommandArgs -Flag "--log-group-name"

            if (-not $mock.Logs.ContainsKey($logName)) {
                throw "Cannot set retention on a missing mock log group."
            }

            $retention = Get-MonitoringMockArgument `
                -CommandArgs $CommandArgs -Flag "--retention-in-days"

            $mock.Logs[$logName].retentionInDays = [int]$retention
            $mock.Mutations++
            return
        }

        "cloudwatch describe-alarms" {
            $alarmName = Get-MonitoringMockArgument `
                -CommandArgs $CommandArgs -Flag "--alarm-names"

            $alarms = @()
            if ($mock.Alarms.ContainsKey($alarmName)) {
                $alarms = @($mock.Alarms[$alarmName])
            }

            return [PSCustomObject]@{
                MetricAlarms = $alarms
                CompositeAlarms = @()
            }
        }

        "cloudwatch list-tags-for-resource" {
            return [PSCustomObject]@{ Tags = $tagList }
        }

        "cloudwatch put-metric-alarm" {
            $fileKey = Get-MonitoringMockArgument `
                -CommandArgs $CommandArgs -Flag "--cli-input-json"

            $request = $mock.Requests[$fileKey]
            if ($null -eq $request) {
                throw "Missing in-memory alarm request."
            }

            $alarmName = $request.AlarmName

            if ($mock.Alarms.ContainsKey($alarmName)) {
                throw "Mock detected an unexpected alarm overwrite."
            }

            $alarm = Copy-MonitoringMockObject -Value $request

            $alarm | Add-Member -NotePropertyName AlarmArn `
                -NotePropertyValue (
                    "arn:aws:cloudwatch:{0}:{1}:alarm:{2}" -f
                    $Config.region, $Config.expectedAccountId, $alarmName
                )

            $mock.Alarms[$alarmName] = $alarm
            $mock.Mutations++
            return
        }

        "scheduler get-schedule" {
            if ($null -eq $mock.Schedule) {
                throw (New-PlatformAwsFailure `
                    -Service "scheduler" -Operation "get-schedule" `
                    -Details (
                        "An error occurred (ResourceNotFoundException) " +
                        "when calling the GetSchedule operation: missing"
                    ))
            }

            return Copy-MonitoringMockObject -Value $mock.Schedule
        }

        "scheduler create-schedule" {
            if ($null -ne $mock.Schedule) {
                throw "Mock detected duplicate recovery schedule creation."
            }

            $fileKey = Get-MonitoringMockArgument `
                -CommandArgs $CommandArgs -Flag "--cli-input-json"

            $request = $mock.Requests[$fileKey]
            if ($null -eq $request) {
                throw "Missing in-memory schedule request."
            }

            $schedule = Copy-MonitoringMockObject -Value $request
            $scheduleArn = "arn:aws:scheduler:{0}:{1}:schedule/{2}/{3}" -f (
                $Config.region,
                $Config.expectedAccountId,
                $schedule.GroupName,
                $schedule.Name
            )

            $schedule | Add-Member -NotePropertyName Arn `
                -NotePropertyValue $scheduleArn

            $mock.Schedule = $schedule
            $mock.Mutations++

            return [PSCustomObject]@{ ScheduleArn = $scheduleArn }
        }

        default {
            throw "Unexpected AWS operation in local test: $operation"
        }
    }
}

function Assert-MonitoringDeploymentRejected {
    param(
        [string]$ExpectedMessage,
        [string]$Label
    )

    $beforeMutations = $script:MonitoringMock.Mutations
    $beforeSaves = $script:MonitoringMock.SavedStates
    $failure = $null

    try {
        Invoke-PlatformMonitoringDeployment -Config $config
    }
    catch {
        $failure = $_
    }

    Assert-MonitoringDeployLocal -Condition (
        $null -ne $failure -and
        $failure.Exception.Message -like $ExpectedMessage -and
        $script:MonitoringMock.Mutations -eq $beforeMutations -and
        $script:MonitoringMock.SavedStates -eq $beforeSaves
    ) -Label $Label
}

# First run: create all missing monitoring resources.
Invoke-PlatformMonitoringDeployment -Config $config

Assert-MonitoringDeployLocal -Condition (
    $script:MonitoringMock.Logs.Count -eq 5 -and
    $script:MonitoringMock.Alarms.Count -eq 2 -and
    $null -ne $script:MonitoringMock.Schedule -and
    $script:MonitoringMock.Schedule.State -ceq "DISABLED" -and
    $script:MonitoringMock.Mutations -eq 13 -and
    @($mockState.completedPhases) -ccontains "Monitoring"
) -Label "Fresh deployment creates five logs, two alarms and one disabled schedule."

# Second run: read/verify existing resources without rewriting them.
$beforeRerun = $script:MonitoringMock.Mutations
Invoke-PlatformMonitoringDeployment -Config $config

Assert-MonitoringDeployLocal -Condition (
    $script:MonitoringMock.Mutations -eq $beforeRerun
) -Label "Repeated deployment does not recreate or overwrite resources."

# Existing resource without a matching state record.
$logStateKey = "LogGroup-task-scheduling-demo-api"
$savedLogRecord = $mockState.resources.PSObject.Properties[$logStateKey].Value
$mockState.resources.PSObject.Properties.Remove($logStateKey)

Assert-MonitoringDeploymentRejected `
    -ExpectedMessage "*without deployment state*" `
    -Label "Unrecorded existing log group stops deployment before changes"

$mockState.resources | Add-Member `
    -NotePropertyName $logStateKey -NotePropertyValue $savedLogRecord

# Wrong ownership tags.
$script:MonitoringMock.ForeignLogTags = $true

Assert-MonitoringDeploymentRejected `
    -ExpectedMessage "*Project/Owner tags do not match*" `
    -Label "Foreign ownership stops deployment before changes"

$script:MonitoringMock.ForeignLogTags = $false

# Drift on the last preflight resource must also stop all mutations.
$script:MonitoringMock.Schedule.State = "ENABLED"

Assert-MonitoringDeploymentRejected `
    -ExpectedMessage "*configuration differs: State*" `
    -Label "Enabled recovery schedule stops bootstrap without disabling it"

$script:MonitoringMock.Schedule.State = "DISABLED"

$workerAlarmName = [string]$config.resources.workerErrorAlarm
$workerDimension = $script:MonitoringMock.Alarms[$workerAlarmName].Dimensions[0]
$savedWorkerName = $workerDimension.Value
$workerDimension.Value = "another-worker"

Assert-MonitoringDeploymentRejected `
    -ExpectedMessage "*Alarm metric dimension differs*" `
    -Label "Changed alarm target stops deployment without overwriting it"

$workerDimension.Value = $savedWorkerName

# AccessDenied must not be mistaken for a missing schedule.
$script:MonitoringMock.FailOperation = "scheduler get-schedule"

Assert-MonitoringDeploymentRejected `
    -ExpectedMessage "*AccessDeniedException*" `
    -Label "AccessDenied remains a failure and cannot trigger schedule creation"

$script:MonitoringMock.FailOperation = ""

$savedPhases = @($mockState.completedPhases)
$mockState.completedPhases = @("Data", "ComputeBootstrap", "Auth")

Assert-MonitoringDeploymentRejected `
    -ExpectedMessage "*Required deployment phase is incomplete: Api*" `
    -Label "Missing API prerequisite rejected before changes"

$mockState.completedPhases = $savedPhases

Write-Host "Monitoring executor tests passed."
Write-Host "AWS and generated-file writes were mocked; no AWS request was sent."