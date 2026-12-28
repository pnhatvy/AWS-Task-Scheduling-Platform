$ErrorActionPreference = "Stop"

# Reuse the valid partial-state fixture; this setup does not call AWS.
. (Join-Path $PSScriptRoot "test-platform-cleanup-local.ps1") 6>$null

. (Join-Path $PSScriptRoot "platform.monitoring.ps1")
. (Join-Path $PSScriptRoot "platform.cleanup-inspect.ps1")

$groupName = [string]$config.resources.scheduleGroup
$groupArn = "arn:aws:scheduler:${region}:${accountId}:schedule-group/$groupName"
$roleArn = "arn:aws:iam::${accountId}:role/LabRole"
$workerArn = "arn:aws:lambda:${region}:${accountId}:function:task-scheduling-worker"
$dlqArn = "arn:aws:sqs:${region}:${accountId}:$($config.resources.queueName)"

$state.resources | Add-Member -NotePropertyName ScheduleGroup `
    -NotePropertyValue ([PSCustomObject]@{
        Name = $groupName
        Arn = $groupArn
    })

$jobId = "11111111-1111-4111-8111-111111111111"
$jobName = "job-$jobId"

$jobSchedule = Copy-CleanupFixture -Value @{
    Name = $jobName
    GroupName = $groupName
    Arn = "arn:aws:scheduler:${region}:${accountId}:schedule/$groupName/$jobName"
    State = "ENABLED"
    Target = @{
        Arn = $workerArn
        RoleArn = $roleArn
        DeadLetterConfig = @{ Arn = $dlqArn }
        RetryPolicy = @{
            MaximumEventAgeInSeconds = 300
            MaximumRetryAttempts = 2
        }
        Input = ConvertTo-Json -InputObject @{
            jobId = $jobId
            scheduledAt = "<aws.scheduler.scheduled-time>"
            schedulerExecutionId = "<aws.scheduler.execution-id>"
        } -Compress
    }
}

$script:CleanupScheduleMock = @{
    Records = @{ $jobName = $jobSchedule }
    ForeignTags = $false
    Incomplete = $false
    EmptyListing = ""
    GroupMissing = $false
    DeniedOperation = ""
    ForbiddenCalls = 0
}

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"
    $mock = $script:CleanupScheduleMock

    if ($operation -cnotin @(
        "scheduler get-schedule-group"
        "scheduler list-tags-for-resource"
        "scheduler list-schedules"
        "scheduler get-schedule"
    )) {
        $mock.ForbiddenCalls++
        throw "Forbidden operation in schedule inspection test."
    }

    if ($mock.DeniedOperation -ceq $operation) {
        throw (New-PlatformAwsFailure `
            -Service $CommandArgs[0] -Operation $CommandArgs[1] `
            -Details (
                "An error occurred (AccessDeniedException) " +
                "when calling the operation: local test denial"
            ))
    }

    switch ($operation) {
        "scheduler get-schedule-group" {
            if ($mock.GroupMissing) {
                throw (New-PlatformAwsFailure `
                    -Service "scheduler" -Operation "get-schedule-group" `
                    -Details (
                        "An error occurred (ResourceNotFoundException) " +
                        "when calling the operation: missing"
                    ))
            }

            return [PSCustomObject]@{
                Name = $groupName
                Arn = $groupArn
                State = "ACTIVE"
            }
        }

        "scheduler list-tags-for-resource" {
            $tags = Get-PlatformTagMap -Config $Config

            if ($mock.ForeignTags) {
                $tags.Owner = "another-owner"
            }

            return [PSCustomObject]@{
                Tags = @(
                    foreach ($tagKey in $tags.Keys) {
                        [PSCustomObject]@{
                            Key = $tagKey
                            Value = $tags[$tagKey]
                        }
                    }
                )
            }
        }

        "scheduler list-schedules" {
            if ($mock.EmptyListing -ceq 'Null') { return $null }
            if ($mock.EmptyListing -ceq 'MissingField') { return [PSCustomObject]@{} }
            return [PSCustomObject]@{
                NextToken = if ($mock.Incomplete) { "unfinished" } else { $null }
                Schedules = @(
                    foreach ($schedule in $mock.Records.Values) {
                        [PSCustomObject]@{
                            Name = $schedule.Name
                            Arn = $schedule.Arn
                            Target = [PSCustomObject]@{
                                Arn = $schedule.Target.Arn
                            }
                        }
                    }
                )
            }
        }

        "scheduler get-schedule" {
            $position = [Array]::IndexOf($CommandArgs, "--name")
            $scheduleName = $CommandArgs[$position + 1]

            if (-not $mock.Records.ContainsKey($scheduleName)) {
                throw "Unexpected schedule read."
            }

            return Copy-CleanupFixture -Value $mock.Records[$scheduleName]
        }
    }
}

function Assert-ScheduleInspectionRejected {
    param(
        [string]$ExpectedMessage,
        [string]$Label
    )

    $failure = $null

    try {
        Get-PlatformCleanupScheduleInspection -Config $config -State $state |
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

$result = Get-PlatformCleanupScheduleInspection -Config $config -State $state

Assert-CleanupLocal -Condition (
    $result.GroupExists -eq $true -and
    $result.Schedules.Count -eq 1 -and
    $result.Schedules[0].Kind -ceq "JobSchedule" -and
    $result.Schedules[0].State -ceq "ENABLED"
) -Label "Owned group and enabled project Job schedule accepted."

$script:CleanupScheduleMock.ForeignTags = $true

Assert-ScheduleInspectionRejected `
    -ExpectedMessage "*Project/Owner tags do not match*" `
    -Label "Foreign Scheduler group rejected"

$script:CleanupScheduleMock.ForeignTags = $false

$originalRole = $jobSchedule.Target.RoleArn
$jobSchedule.Target.RoleArn = $roleArn.Replace("LabRole", "OtherRole")

Assert-ScheduleInspectionRejected `
    -ExpectedMessage "*Job schedule target differs*" `
    -Label "Unexpected Job execution role rejected"

$jobSchedule.Target.RoleArn = $originalRole

$script:CleanupScheduleMock.Records["unrelated"] = [PSCustomObject]@{
    Name = "unrelated"
    Arn = "arn:aws:scheduler:${region}:${accountId}:schedule/$groupName/unrelated"
    Target = [PSCustomObject]@{ Arn = $workerArn }
}

Assert-ScheduleInspectionRejected `
    -ExpectedMessage "*Unrecognized schedule name*" `
    -Label "Unknown child schedule prevents cleanup inspection"

$script:CleanupScheduleMock.Records.Remove("unrelated")

$script:CleanupScheduleMock.Incomplete = $true

Assert-ScheduleInspectionRejected `
    -ExpectedMessage "*Incomplete schedule listing*" `
    -Label "Truncated schedule listing rejected"

$script:CleanupScheduleMock.Incomplete = $false
$script:CleanupScheduleMock.DeniedOperation = "scheduler list-schedules"

Assert-ScheduleInspectionRejected `
    -ExpectedMessage "*AccessDeniedException*" `
    -Label "AccessDenied preserved as inspection failure"

$script:CleanupScheduleMock.DeniedOperation = ""
$script:CleanupScheduleMock.GroupMissing = $true

$result = Get-PlatformCleanupScheduleInspection -Config $config -State $state

Assert-CleanupLocal -Condition (
    $result.GroupRecorded -eq $true -and
    $result.GroupExists -eq $false -and
    $result.Schedules.Count -eq 0
) -Label "Confirmed missing group is distinguished from AccessDenied."

$script:CleanupScheduleMock.GroupMissing = $false

$recoveryArn = "arn:aws:lambda:${region}:${accountId}:function:task-scheduling-activation-recovery"
$recoveryName = [string]$config.resources.recoverySchedule
$recoveryScheduleArn = "arn:aws:scheduler:${region}:${accountId}:schedule/$groupName/$recoveryName"

$state.resources | Add-Member -NotePropertyName "Lambda-activation-recovery" `
    -NotePropertyValue ([PSCustomObject]@{
        Name = "task-scheduling-activation-recovery"
        Arn = $recoveryArn
    })

$state.resources | Add-Member -NotePropertyName RecoverySchedule `
    -NotePropertyValue ([PSCustomObject]@{
        Name = $recoveryName
        Arn = $recoveryScheduleArn
        GroupName = $groupName
    })

$recovery = Copy-CleanupFixture -Value (
    New-PlatformRecoveryScheduleRequest -Config $config `
        -FunctionArn $recoveryArn -RoleArn $roleArn -DlqArn $dlqArn
)

$recovery | Add-Member -NotePropertyName Arn `
    -NotePropertyValue $recoveryScheduleArn

$recovery.State = "ENABLED"
$script:CleanupScheduleMock.Records[$recoveryName] = $recovery

$result = Get-PlatformCleanupScheduleInspection -Config $config -State $state

Assert-CleanupLocal -Condition (
    $result.Schedules.Count -eq 2 -and
    @(
        $result.Schedules |
            Where-Object {
                $_.Kind -ceq "RecoverySchedule" -and
                $_.State -ceq "ENABLED"
            }
    ).Count -eq 1 -and
    $script:CleanupScheduleMock.ForbiddenCalls -eq 0
) -Label "Recorded enabled recovery schedule is inspected without changing it."

foreach ($emptyListingKind in @("Null", "MissingField")) {
    $script:CleanupScheduleMock.EmptyListing = $emptyListingKind
    Assert-ScheduleInspectionRejected `
        -ExpectedMessage "*Missing schedule listing response*" `
        -Label "Ambiguous schedule listing is not treated as an empty group: $emptyListingKind"
}
$script:CleanupScheduleMock.EmptyListing = ""
Write-Host "Schedule cleanup inspection tests passed. AWS was mocked; no resources changed."
