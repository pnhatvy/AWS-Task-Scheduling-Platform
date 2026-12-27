function Get-PlatformLogGroupDefinitions {
    param([object]$Config)

    Assert-PlatformConfig -Config $Config

    foreach ($definition in $Config.functions) {
        [PSCustomObject]@{
            Name = "/aws/lambda/$($definition.name)"
            RetentionDays = [int]$Config.logRetentionDays
            Tags = Get-PlatformTagMap -Config $Config
        }
    }
}

function New-PlatformAlarmRequest {
    param(
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [ValidateSet("WorkerErrors", "DlqVisible")]
        [string]$Kind
    )

    Assert-PlatformConfig -Config $Config

    $tagMap = Get-PlatformTagMap -Config $Config
    $alarmTags = @(
        foreach ($tagKey in $tagMap.Keys) {
            @{
                Key = [string]$tagKey
                Value = [string]$tagMap[$tagKey]
            }
        }
    )

    $request = @{
        ActionsEnabled = $false
        AlarmActions = @()
        OKActions = @()
        InsufficientDataActions = @()
        Period = 300
        EvaluationPeriods = 1
        DatapointsToAlarm = 1
        Threshold = 1
        ComparisonOperator = "GreaterThanOrEqualToThreshold"
        TreatMissingData = "notBreaching"
        Tags = $alarmTags
    }

    if ($Kind -ieq "WorkerErrors") {
        $workers = @(
            $Config.functions |
                Where-Object { $_.source -ceq "worker" }
        )

        if ($workers.Count -ne 1) {
            throw "Expected exactly one Worker definition."
        }

        $request.AlarmName = $Config.resources.workerErrorAlarm
        $request.AlarmDescription = "Project Worker Lambda invocation errors."
        $request.Namespace = "AWS/Lambda"
        $request.MetricName = "Errors"
        $request.Statistic = "Sum"
        $request.Dimensions = @(
            @{
                Name = "FunctionName"
                Value = $workers[0].name
            }
        )
    }
    else {
        $request.AlarmName = $Config.resources.dlqVisibleAlarm
        $request.AlarmDescription = "Visible messages in the project DLQ."
        $request.Namespace = "AWS/SQS"
        $request.MetricName = "ApproximateNumberOfMessagesVisible"
        $request.Statistic = "Maximum"
        $request.Dimensions = @(
            @{
                Name = "QueueName"
                Value = $Config.resources.queueName
            }
        )
    }

    return $request
}

function New-PlatformRecoveryScheduleRequest {
    param(
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [string]$FunctionArn,

        [Parameter(Mandatory = $true)]
        [string]$RoleArn,

        [Parameter(Mandatory = $true)]
        [string]$DlqArn
    )

    Assert-PlatformConfig -Config $Config

    $definitions = @(
        $Config.functions |
            Where-Object { $_.source -ceq "activation-recovery" }
    )

    if ($definitions.Count -ne 1) {
        throw "Expected exactly one activation recovery Lambda definition."
    }

    $region = [string]$Config.region
    $accountId = [string]$Config.expectedAccountId

    $expectedFunctionArn = (
        "arn:aws:lambda:{0}:{1}:function:{2}" -f
        $region, $accountId, $definitions[0].name
    )

    $expectedRoleArn = (
        "arn:aws:iam::{0}:role/{1}" -f
        $accountId, $Config.labRoleName
    )

    $expectedDlqArn = (
        "arn:aws:sqs:{0}:{1}:{2}" -f
        $region, $accountId, $Config.resources.queueName
    )

    if ($FunctionArn -cne $expectedFunctionArn) {
        throw "Recovery Lambda ARN differs from configured identity."
    }

    if ($RoleArn -cne $expectedRoleArn) {
        throw "Recovery schedule must use the configured LabRole."
    }

    if ($DlqArn -cne $expectedDlqArn) {
        throw "Recovery schedule DLQ ARN differs from configured identity."
    }

    $payload = ConvertTo-Json -InputObject ([ordered]@{
        source = "task-scheduling.activation-recovery"
        version = 1
    }) -Compress

    return @{
        Name = $Config.resources.recoverySchedule
        GroupName = $Config.resources.scheduleGroup
        Description = "Periodic recovery of stale activation operations."
        ScheduleExpression = $Config.recovery.scheduleExpression
        ScheduleExpressionTimezone = "UTC"
        State = "DISABLED"
        FlexibleTimeWindow = @{
            Mode = "OFF"
        }
        ActionAfterCompletion = "NONE"
        Target = @{
            Arn = $FunctionArn
            RoleArn = $RoleArn
            Input = $payload
            DeadLetterConfig = @{
                Arn = $DlqArn
            }
            RetryPolicy = @{
                MaximumEventAgeInSeconds = 300
                MaximumRetryAttempts = 2
            }
        }
    }
}
function Assert-PlatformMonitoringAlarm {
    param(
        [object]$Config,
        [object]$Expected,
        [object]$Actual
    )

    $expectedArn = "arn:aws:cloudwatch:{0}:{1}:alarm:{2}" -f (
        $Config.region,
        $Config.expectedAccountId,
        $Expected.AlarmName
    )

    if ($Actual.AlarmArn -cne $expectedArn) {
        throw "Alarm identity differs."
    }

    foreach ($field in @(
        "AlarmName", "Namespace", "MetricName", "Statistic",
        "Period", "EvaluationPeriods", "DatapointsToAlarm",
        "Threshold", "ComparisonOperator", "TreatMissingData"
    )) {
        if ($Actual.$field -cne $Expected.$field) {
            throw "Alarm configuration differs: $field"
        }
    }

    if (
        $Actual.ActionsEnabled -ne $false -or
        $Actual.ExtendedStatistic -or
        @($Actual.Metrics | Where-Object { $null -ne $_ }).Count -gt 0 -or
        $Actual.ThresholdMetricId -or
        $Actual.Unit
    ) {
        throw "Unexpected alarm actions or metric configuration."
    }

    foreach ($field in @(
        "AlarmActions", "OKActions", "InsufficientDataActions"
    )) {
        Assert-PlatformStringSet -Actual @($Actual.$field) `
            -Expected @() -Label "Alarm $field"
    }

    $dimensions = @(
        $Actual.Dimensions | Where-Object { $null -ne $_ }
    )

    if (
        $dimensions.Count -ne 1 -or
        $dimensions[0].Name -cne $Expected.Dimensions[0].Name -or
        $dimensions[0].Value -cne $Expected.Dimensions[0].Value
    ) {
        throw "Alarm metric dimension differs."
    }
}

function Assert-PlatformRecoverySchedule {
    param(
        [object]$Config,
        [object]$Expected,
        [object]$Actual
    )

    $expectedArn = "arn:aws:scheduler:{0}:{1}:schedule/{2}/{3}" -f (
        $Config.region,
        $Config.expectedAccountId,
        $Expected.GroupName,
        $Expected.Name
    )

    if ($Actual.Arn -cne $expectedArn) {
        throw "Recovery schedule ARN differs."
    }

    foreach ($field in @(
        "Name", "GroupName", "ScheduleExpression",
        "ScheduleExpressionTimezone", "State",
        "ActionAfterCompletion"
    )) {
        if ($Actual.$field -cne $Expected.$field) {
            throw "Recovery schedule configuration differs: $field"
        }
    }

    if (
        $Actual.FlexibleTimeWindow.Mode -cne "OFF" -or
        $null -ne $Actual.FlexibleTimeWindow.MaximumWindowInMinutes -or
        $Actual.StartDate -or
        $Actual.EndDate -or
        $Actual.KmsKeyArn
    ) {
        throw "Unexpected recovery scheduling window or encryption override."
    }

    Assert-PlatformStringSet `
        -Actual @($Actual.Target.PSObject.Properties.Name) `
        -Expected @(
            "Arn", "RoleArn", "Input",
            "DeadLetterConfig", "RetryPolicy"
        ) `
        -Label "Recovery target fields"

    foreach ($field in @("Arn", "RoleArn")) {
        if ($Actual.Target.$field -cne $Expected.Target.$field) {
            throw "Recovery target differs: $field"
        }
    }

    if (
        $Actual.Target.DeadLetterConfig.Arn -cne
            $Expected.Target.DeadLetterConfig.Arn
    ) {
        throw "Recovery delivery DLQ differs."
    }

    foreach ($field in @(
        "MaximumEventAgeInSeconds", "MaximumRetryAttempts"
    )) {
        if (
            $Actual.Target.RetryPolicy.$field -ne
                $Expected.Target.RetryPolicy.$field
        ) {
            throw "Recovery delivery retry policy differs: $field"
        }
    }

    $payload = ConvertFrom-Json `
        -InputObject $Actual.Target.Input -ErrorAction Stop

    Assert-PlatformStringSet `
        -Actual @($payload.PSObject.Properties.Name) `
        -Expected @("source", "version") `
        -Label "Recovery event fields"

    if (
        $payload.source -cne "task-scheduling.activation-recovery" -or
        $payload.version -isnot [int] -or
        $payload.version -ne 1
    ) {
        throw "Recovery event does not match the handler contract."
    }
}