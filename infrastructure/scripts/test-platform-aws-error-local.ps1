$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "platform.common.ps1")

$cases = @(
    @{
        Name = "Standard missing queue"
        Details = "An error occurred (AWS.SimpleQueueService.NonExistentQueue) when calling GetQueueAttributes: missing"
        Expected = "AWS.SimpleQueueService.NonExistentQueue"
    },
    @{
        Name = "Wrapped text after error code"
        Details = "An error occurred (AWS.SimpleQueueService.NonExistentQueue) wh`nen calling GetQueueAttributes: missing"
        Expected = "AWS.SimpleQueueService.NonExistentQueue"
    },
    @{
        Name = "Wrapped error prefix"
        Details = "An error`r`noccurred (AWS.SimpleQueueService.NonExistentQueue) when calling GetQueueAttributes: missing"
        Expected = "AWS.SimpleQueueService.NonExistentQueue"
    },
    @{
        Name = "AccessDenied stays AccessDenied"
        Details = "An error occurred (AccessDeniedException) when calling GetQueueAttributes: denied"
        Expected = "AccessDeniedException"
    },
    @{
        Name = "Unknown failure remains unclassified"
        Details = "Connection failed without an AWS error code."
        Expected = $null
    }
)

foreach ($case in $cases) {
    $failure = New-PlatformAwsFailure `
        -Service "sqs" `
        -Operation "get-queue-attributes" `
        -Details $case.Details

    $actual = $failure.Data["AwsErrorCode"]

    if ($actual -cne $case.Expected) {
        throw "Failed: $($case.Name). Expected '$($case.Expected)', got '$actual'."
    }

    Write-Host "[PASS] $($case.Name)"
}

Write-Host "AWS error parser tests passed. No AWS request was sent."