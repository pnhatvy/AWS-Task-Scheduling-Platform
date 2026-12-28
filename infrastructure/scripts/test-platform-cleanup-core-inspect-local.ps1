$ErrorActionPreference = "Stop"

# Reuse the partial-state fixture. This setup does not call AWS.
. (Join-Path $PSScriptRoot "test-platform-cleanup-local.ps1") 6>$null
. (Join-Path $PSScriptRoot "platform.cleanup-inspect.ps1")

$script:CleanupCoreMock = @{
    TableMissing = $false
    QueueMissing = $false
    Protected = $false
    ForeignTags = $false
    WrongTableArn = $false
    TableFailure = ""
    QueueAttributeFailure = ""
    QueueEmptyResponse = $false
    QueueTagReads = 0
    ForbiddenCalls = 0
    MetadataQueryChecked = $false
}

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"
    $mock = $script:CleanupCoreMock
    $tags = Get-PlatformTagMap -Config $Config

    if ($mock.ForeignTags) {
        $tags.Owner = "another-owner"
    }

    switch ($operation) {
        "sts get-caller-identity" {
            return [PSCustomObject]@{
                Account = $Config.expectedAccountId
            }
        }

        "dynamodb describe-table" {
            if ($mock.TableFailure) {
                throw (New-PlatformAwsFailure `
                    -Service "dynamodb" -Operation "describe-table" `
                    -Details $mock.TableFailure)
            }

            if ($mock.TableMissing) {
                throw (New-PlatformAwsFailure `
                    -Service "dynamodb" -Operation "describe-table" `
                    -Details (
                        "An error occurred (ResourceNotFoundException) " +
                        "when calling the DescribeTable operation: missing"
                    ))
            }

            $tableArn = [string]$state.resources.JobsTable.Arn

            if ($mock.WrongTableArn) {
                $tableArn = $tableArn.Replace(
                    $Config.expectedAccountId, "000000000000"
                )
            }

            return [PSCustomObject]@{
                Name = $Config.resources.jobsTable
                Arn = $tableArn
                Status = "ACTIVE"
                Protected = $mock.Protected
            }
        }

        "dynamodb list-tags-of-resource" {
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

        "lambda get-function-configuration" {
            $position = [Array]::IndexOf($CommandArgs, "--query")

            if ($position -lt 0) {
                throw "Lambda metadata projection is required."
            }

            $query = $CommandArgs[$position + 1]

            if ($query.Contains("Environment")) {
                throw "Cleanup inspection must not read Lambda environment."
            }

            $mock.MetadataQueryChecked = $true

            return [PSCustomObject]@{
                Name = "task-scheduling-worker"
                Arn = $state.resources.'Lambda-worker'.Arn
                Status = "Active"
                TimeoutSeconds = 60
            }
        }

        "lambda list-tags" {
            return [PSCustomObject]@{ Tags = $tags }
        }

        "sqs list-queues" {
            $urls = @()

            if (-not $mock.QueueMissing) {
                $urls = @($state.resources.Queue.Url)
            }

            return [PSCustomObject]@{
                QueueUrls = $urls
            }
        }

        "sqs get-queue-attributes" {
            if ($mock.QueueEmptyResponse) { return $null }
            if ($mock.QueueAttributeFailure) {
                throw (New-PlatformAwsFailure `
                    -Service "sqs" -Operation "get-queue-attributes" `
                    -Details $mock.QueueAttributeFailure)
            }

            return [PSCustomObject]@{
                Attributes = [PSCustomObject]@{
                    QueueArn = $state.resources.Queue.Arn
                }
            }
        }

        "sqs list-queue-tags" {
            $mock.QueueTagReads++
            return [PSCustomObject]@{ Tags = $tags }
        }

        default {
            $mock.ForbiddenCalls++
            throw "Unexpected AWS operation in core inspection test."
        }
    }
}

function Assert-CoreInspectionRejected {
    param(
        [string]$ExpectedMessage,
        [string]$Label
    )

    $failure = $null

    try {
        Get-PlatformCleanupCoreInspection -Config $config -State $state |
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

$reports = @(Get-PlatformCleanupCoreInspection -Config $config -State $state)

Assert-CleanupLocal -Condition (
    $reports.Count -eq 3 -and
    @($reports | Where-Object { $_.Exists -eq $false }).Count -eq 0 -and
    $script:CleanupCoreMock.MetadataQueryChecked
) -Label "Recorded table, DLQ and Lambda inspected with metadata-only Lambda query."

$script:CleanupCoreMock.Protected = $true
$reports = @(Get-PlatformCleanupCoreInspection -Config $config -State $state)

Assert-CleanupLocal -Condition (
    @(
        $reports |
            Where-Object { $_.Kind -ceq "Table" -and $_.Protected }
    ).Count -eq 1
) -Label "Deletion protection is reported without changing it."

$script:CleanupCoreMock.Protected = $false
$script:CleanupCoreMock.WrongTableArn = $true

Assert-CoreInspectionRejected `
    -ExpectedMessage "*Live cleanup resource identity differs*" `
    -Label "Unexpected live resource ARN rejected"

$script:CleanupCoreMock.WrongTableArn = $false
$script:CleanupCoreMock.ForeignTags = $true

Assert-CoreInspectionRejected `
    -ExpectedMessage "*Project/Owner tags do not match*" `
    -Label "Foreign ownership tags rejected"

$script:CleanupCoreMock.ForeignTags = $false
$script:CleanupCoreMock.TableMissing = $true
$reports = @(Get-PlatformCleanupCoreInspection -Config $config -State $state)

Assert-CleanupLocal -Condition (
    $reports.Count -eq 3 -and
    @(
        $reports |
            Where-Object {
                $_.Kind -ceq "Table" -and
                $_.Exists -eq $false -and
                $_.Status -ceq "MISSING"
            }
    ).Count -eq 1
) -Label "ResourceNotFound marks only the table as missing."

$script:CleanupCoreMock.TableMissing = $false
$script:CleanupCoreMock.QueueMissing = $true
$reports = @(Get-PlatformCleanupCoreInspection -Config $config -State $state)

Assert-CleanupLocal -Condition (
    @(
        $reports |
            Where-Object { $_.Kind -ceq "Queue" -and $_.Exists -eq $false }
    ).Count -eq 1
) -Label "Absent exact queue URL is reported as missing."

$script:CleanupCoreMock.QueueMissing = $false
$script:CleanupCoreMock.TableFailure = (
    "An error occurred (AccessDeniedException) " +
    "when calling the DescribeTable operation: denied"
)

Assert-CoreInspectionRejected `
    -ExpectedMessage "*AccessDeniedException*" `
    -Label "AccessDenied is not classified as missing"

$script:CleanupCoreMock.TableFailure = "Unexpected CLI failure"

Assert-CoreInspectionRejected `
    -ExpectedMessage "*Unexpected CLI failure*" `
    -Label "Unknown CLI failure remains an error"

$script:CleanupCoreMock.TableFailure = ""

$failure = $null

try {
    Invoke-PlatformCleanupOptionalRead -Config $config `
        -CommandArgs @("lambda", "delete-function") |
        Out-Null
}
catch {
    $failure = $_
}

Assert-CleanupLocal -Condition (
    $null -ne $failure -and
    $failure.Exception.Message -like "*Unsupported cleanup inspection read operation*" -and
    $script:CleanupCoreMock.ForbiddenCalls -eq 0
) -Label "Write operation rejected before reaching the AWS wrapper."

foreach ($missingQueueCode in @(
    "AWS.SimpleQueueService.NonExistentQueue"
    "QueueDoesNotExist"
)) {
    $script:CleanupCoreMock.QueueAttributeFailure = (
        "An error occurred ($missingQueueCode) " +
        "when calling the GetQueueAttributes operation: missing"
    )

    $queueTagReadsBefore = $script:CleanupCoreMock.QueueTagReads
    $reports = @(
        Get-PlatformCleanupCoreInspection -Config $config -State $state
    )

    Assert-CleanupLocal -Condition (
        $reports.Count -eq 3 -and
        @(
            $reports |
                Where-Object {
                    $_.Kind -ceq "Queue" -and
                    $_.Exists -eq $false -and
                    $_.Status -ceq "MISSING"
                }
        ).Count -eq 1 -and
        @(
            $reports |
                Where-Object {
                    $_.Kind -cne "Queue" -and $_.Exists -eq $false
                }
        ).Count -eq 0 -and
        $script:CleanupCoreMock.QueueTagReads -eq $queueTagReadsBefore
    ) -Label "Stale queue listing handled without reading missing queue tags: $missingQueueCode"
}

foreach ($queueFailureCode in @(
    "AccessDenied"
    "AccessDeniedException"
)) {
    $script:CleanupCoreMock.QueueAttributeFailure = (
        "An error occurred ($queueFailureCode) " +
        "when calling the GetQueueAttributes operation: denied"
    )

    Assert-CoreInspectionRejected `
        -ExpectedMessage "*$queueFailureCode*" `
        -Label "Queue permission failure is preserved: $queueFailureCode"
}

$script:CleanupCoreMock.QueueAttributeFailure = "Unexpected SQS CLI failure"

Assert-CoreInspectionRejected `
    -ExpectedMessage "*Unexpected SQS CLI failure*" `
    -Label "Unknown queue failure is not classified as missing"

$script:CleanupCoreMock.QueueAttributeFailure = ""

$script:CleanupCoreMock.QueueEmptyResponse = $true
Assert-CoreInspectionRejected `
    -ExpectedMessage "*Missing cleanup inspection response*" `
    -Label "Empty queue response is not classified as confirmed absence"
$script:CleanupCoreMock.QueueEmptyResponse = $false
Write-Host "Core cleanup inspection tests passed. AWS was mocked; no resources changed."
