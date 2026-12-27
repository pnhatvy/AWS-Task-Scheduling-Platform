$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")
. (Join-Path $PSScriptRoot "platform.monitoring.ps1")

$config = Read-PlatformConfig -Path (
    Join-Path $PSScriptRoot "../platform.config.json"
)

# Any accidental AWS call must fail this local test.
function Invoke-PlatformAwsJson {
    throw "Unexpected AWS call during monitoring builder tests."
}

function Assert-MonitoringLocal {
    param(
        [bool]$Condition,
        [string]$Label
    )

    if (-not $Condition) {
        throw "FAILED: $Label"
    }

    Write-Host "[PASS] $Label"
}

$logGroups = @(Get-PlatformLogGroupDefinitions -Config $config)

$expectedLogNames = @(
    "/aws/lambda/task-scheduling-demo-api"
    "/aws/lambda/task-scheduling-worker"
    "/aws/lambda/task-scheduling-job-api"
    "/aws/lambda/task-scheduling-execution-api"
    "/aws/lambda/task-scheduling-activation-recovery"
)

Assert-PlatformStringSet `
    -Actual @($logGroups | ForEach-Object { $_.Name }) `
    -Expected $expectedLogNames `
    -Label "Project Lambda log groups"

Write-Host "[PASS] Exactly five current Lambda log groups."

foreach ($logGroup in $logGroups) {
    if ($logGroup.RetentionDays -ne 30) {
        throw "Unexpected log retention: $($logGroup.Name)"
    }

    Assert-PlatformTagMap -Config $config `
        -TagMap $logGroup.Tags -Resource $logGroup.Name
}

Write-Host "[PASS] Log retention and ownership tags."

$workerAlarm = New-PlatformAlarmRequest `
    -Config $config -Kind WorkerErrors

$dlqAlarm = New-PlatformAlarmRequest `
    -Config $config -Kind DlqVisible

Assert-MonitoringLocal -Condition (
    $workerAlarm.AlarmName -ceq "task-scheduling-worker-errors" -and
    $workerAlarm.Namespace -ceq "AWS/Lambda" -and
    $workerAlarm.MetricName -ceq "Errors" -and
    $workerAlarm.Statistic -ceq "Sum" -and
    @($workerAlarm.Dimensions).Count -eq 1 -and
    $workerAlarm.Dimensions[0].Name -ceq "FunctionName" -and
    $workerAlarm.Dimensions[0].Value -ceq "task-scheduling-worker"
) -Label "Worker alarm targets Lambda Errors for the project Worker."

Assert-MonitoringLocal -Condition (
    $dlqAlarm.AlarmName -ceq "task-scheduling-dlq-visible" -and
    $dlqAlarm.Namespace -ceq "AWS/SQS" -and
    $dlqAlarm.MetricName -ceq "ApproximateNumberOfMessagesVisible" -and
    $dlqAlarm.Statistic -ceq "Maximum" -and
    @($dlqAlarm.Dimensions).Count -eq 1 -and
    $dlqAlarm.Dimensions[0].Name -ceq "QueueName" -and
    $dlqAlarm.Dimensions[0].Value -ceq "task-scheduling-dlq"
) -Label "DLQ alarm targets visible messages in the project queue."

foreach ($alarm in @($workerAlarm, $dlqAlarm)) {
    Assert-MonitoringLocal -Condition (
        $alarm.Period -eq 300 -and
        $alarm.EvaluationPeriods -eq 1 -and
        $alarm.DatapointsToAlarm -eq 1 -and
        $alarm.Threshold -eq 1 -and
        $alarm.ComparisonOperator -ceq "GreaterThanOrEqualToThreshold" -and
        $alarm.TreatMissingData -ceq "notBreaching"
    ) -Label "Evaluation settings: $($alarm.AlarmName)"

    Assert-MonitoringLocal -Condition (
        $alarm.ActionsEnabled -eq $false -and
        @($alarm.AlarmActions).Count -eq 0 -and
        @($alarm.OKActions).Count -eq 0 -and
        @($alarm.InsufficientDataActions).Count -eq 0
    ) -Label "No alarm actions: $($alarm.AlarmName)"

    $alarmTagMap = @{}
    foreach ($alarmTag in $alarm.Tags) {
        $alarmTagMap[$alarmTag.Key] = $alarmTag.Value
    }

    Assert-PlatformTagMap -Config $config `
        -TagMap $alarmTagMap -Resource $alarm.AlarmName
}

Write-Host "[PASS] Alarm ownership tags."

$roundTrip = ConvertFrom-Json -InputObject (
    ConvertTo-Json -InputObject $workerAlarm -Depth 10
)

Assert-MonitoringLocal -Condition (
    $roundTrip.ActionsEnabled -is [bool] -and
    $roundTrip.ActionsEnabled -eq $false -and
    $roundTrip.Period -eq 300 -and
    @($roundTrip.AlarmActions).Count -eq 0 -and
    $roundTrip.Dimensions[0].Value -ceq "task-scheduling-worker"
) -Label "JSON preserves disabled actions and metric configuration."

$invalidKindRejected = $false
try {
    New-PlatformAlarmRequest -Config $config -Kind "Unknown" |
        Out-Null
}
catch [System.Management.Automation.ParameterBindingException] {
    $invalidKindRejected = $true
}

Assert-MonitoringLocal -Condition $invalidKindRejected `
    -Label "Unknown alarm kind rejected."

Write-Host "Monitoring builder tests passed. No AWS command was executed."
$recoveryFunctionArn = (
    "arn:aws:lambda:{0}:{1}:function:task-scheduling-activation-recovery" -f
    $config.region, $config.expectedAccountId
)

$recoveryRoleArn = (
    "arn:aws:iam::{0}:role/LabRole" -f
    $config.expectedAccountId
)

$recoveryDlqArn = (
    "arn:aws:sqs:{0}:{1}:task-scheduling-dlq" -f
    $config.region, $config.expectedAccountId
)

$recoveryRequest = New-PlatformRecoveryScheduleRequest `
    -Config $config `
    -FunctionArn $recoveryFunctionArn `
    -RoleArn $recoveryRoleArn `
    -DlqArn $recoveryDlqArn

Assert-MonitoringLocal -Condition (
    $recoveryRequest.Name -ceq "task-scheduling-activation-recovery" -and
    $recoveryRequest.GroupName -ceq "task-scheduling-group" -and
    $recoveryRequest.ScheduleExpression -ceq "rate(1 minute)" -and
    $recoveryRequest.ScheduleExpressionTimezone -ceq "UTC" -and
    $recoveryRequest.State -ceq "DISABLED" -and
    $recoveryRequest.FlexibleTimeWindow.Mode -ceq "OFF" -and
    $recoveryRequest.ActionAfterCompletion -ceq "NONE"
) -Label "Recovery schedule starts disabled with the configured cadence."

Assert-MonitoringLocal -Condition (
    $recoveryRequest.Target.Arn -ceq $recoveryFunctionArn -and
    $recoveryRequest.Target.RoleArn -ceq $recoveryRoleArn -and
    $recoveryRequest.Target.DeadLetterConfig.Arn -ceq $recoveryDlqArn -and
    $recoveryRequest.Target.RetryPolicy.MaximumEventAgeInSeconds -eq 300 -and
    $recoveryRequest.Target.RetryPolicy.MaximumRetryAttempts -eq 2
) -Label "Recovery target, LabRole, DLQ and delivery retry settings."

$recoveryPayload = ConvertFrom-Json `
    -InputObject $recoveryRequest.Target.Input

Assert-PlatformStringSet `
    -Actual @($recoveryPayload.PSObject.Properties.Name) `
    -Expected @("source", "version") `
    -Label "Recovery payload fields"

Assert-MonitoringLocal -Condition (
    $recoveryPayload.source -ceq "task-scheduling.activation-recovery" -and
    $recoveryPayload.version -is [int] -and
    $recoveryPayload.version -eq 1
) -Label "Recovery payload matches the handler contract."

$recoveryRoundTrip = ConvertFrom-Json -InputObject (
    ConvertTo-Json -InputObject $recoveryRequest -Depth 10
)

Assert-MonitoringLocal -Condition (
    $recoveryRoundTrip.Target.Input -is [string] -and
    $recoveryRoundTrip.Target.Input -ceq $recoveryRequest.Target.Input -and
    $recoveryRoundTrip.State -ceq "DISABLED"
) -Label "Schedule JSON preserves the nested payload string."

$invalidRecoveryTargets = @(
    @{
        Label = "Worker cannot replace the recovery target"
        FunctionArn = $recoveryFunctionArn.Replace(
            "task-scheduling-activation-recovery",
            "task-scheduling-worker"
        )
        RoleArn = $recoveryRoleArn
        DlqArn = $recoveryDlqArn
    }
    @{
        Label = "Cross-account recovery target rejected"
        FunctionArn = $recoveryFunctionArn.Replace(
            $config.expectedAccountId,
            "000000000000"
        )
        RoleArn = $recoveryRoleArn
        DlqArn = $recoveryDlqArn
    }
    @{
        Label = "Unexpected execution role rejected"
        FunctionArn = $recoveryFunctionArn
        RoleArn = $recoveryRoleArn.Replace("LabRole", "OtherRole")
        DlqArn = $recoveryDlqArn
    }
    @{
        Label = "Unexpected DLQ rejected"
        FunctionArn = $recoveryFunctionArn
        RoleArn = $recoveryRoleArn
        DlqArn = $recoveryDlqArn + "-other"
    }
)

foreach ($invalidTarget in $invalidRecoveryTargets) {
    $targetRejected = $false

    try {
        New-PlatformRecoveryScheduleRequest `
            -Config $config `
            -FunctionArn $invalidTarget.FunctionArn `
            -RoleArn $invalidTarget.RoleArn `
            -DlqArn $invalidTarget.DlqArn |
            Out-Null
    }
    catch {
        $targetRejected = $true
    }

    Assert-MonitoringLocal -Condition $targetRejected `
        -Label $invalidTarget.Label
}

Write-Host "Recovery schedule builder tests passed. No AWS command was executed."
function Assert-MonitoringLocalThrows {
    param(
        [scriptblock]$Action,
        [string]$Label
    )

    $wasRejected = $false

    try {
        & $Action | Out-Null
    }
    catch {
        $wasRejected = $true
    }

    Assert-MonitoringLocal -Condition $wasRejected -Label $Label
}

$alarmResponse = ConvertFrom-Json -InputObject (
    ConvertTo-Json -InputObject $workerAlarm -Depth 10
)

$alarmResponse | Add-Member -NotePropertyName AlarmArn `
    -NotePropertyValue (
        "arn:aws:cloudwatch:{0}:{1}:alarm:{2}" -f
        $config.region,
        $config.expectedAccountId,
        $workerAlarm.AlarmName
    )

Assert-PlatformMonitoringAlarm -Config $config `
    -Expected $workerAlarm -Actual $alarmResponse

Write-Host "[PASS] Matching alarm response accepted."

$alarmResponse.AlarmActions = @(
    "arn:aws:sns:us-east-1:411466268282:unexpected"
)

Assert-MonitoringLocalThrows -Action {
    Assert-PlatformMonitoringAlarm -Config $config `
        -Expected $workerAlarm -Actual $alarmResponse
} -Label "Unexpected alarm action rejected"

$alarmResponse.AlarmActions = @()
$alarmResponse.Dimensions[0].Value = "another-worker"

Assert-MonitoringLocalThrows -Action {
    Assert-PlatformMonitoringAlarm -Config $config `
        -Expected $workerAlarm -Actual $alarmResponse
} -Label "Alarm monitoring another Lambda rejected"

$scheduleResponse = ConvertFrom-Json -InputObject (
    ConvertTo-Json -InputObject $recoveryRequest -Depth 10
)

$scheduleResponse | Add-Member -NotePropertyName Arn `
    -NotePropertyValue (
        "arn:aws:scheduler:{0}:{1}:schedule/{2}/{3}" -f
        $config.region,
        $config.expectedAccountId,
        $recoveryRequest.GroupName,
        $recoveryRequest.Name
    )

Assert-PlatformRecoverySchedule -Config $config `
    -Expected $recoveryRequest -Actual $scheduleResponse

Write-Host "[PASS] Matching disabled recovery schedule accepted."

$scheduleResponse.State = "ENABLED"

Assert-MonitoringLocalThrows -Action {
    Assert-PlatformRecoverySchedule -Config $config `
        -Expected $recoveryRequest -Actual $scheduleResponse
} -Label "Enabled recovery schedule rejected during bootstrap"

$scheduleResponse.State = "DISABLED"
$scheduleResponse.Target.Input = (
    '{"source":"task-scheduling.activation-recovery","version":1,"extra":true}'
)

Assert-MonitoringLocalThrows -Action {
    Assert-PlatformRecoverySchedule -Config $config `
        -Expected $recoveryRequest -Actual $scheduleResponse
} -Label "Unexpected recovery payload field rejected"

$scheduleResponse.Target.Input = $recoveryRequest.Target.Input
$scheduleResponse.Target.Arn = $recoveryFunctionArn.Replace(
    "task-scheduling-activation-recovery",
    "task-scheduling-worker"
)

Assert-MonitoringLocalThrows -Action {
    Assert-PlatformRecoverySchedule -Config $config `
        -Expected $recoveryRequest -Actual $scheduleResponse
} -Label "Changed recovery target rejected"

Write-Host "Monitoring response tests passed. No AWS command was executed."
