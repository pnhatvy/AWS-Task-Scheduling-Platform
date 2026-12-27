$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "test-platform-cleanup-compute-local.ps1") 6>$null

$script:CleanupAuthBaseAws = ${function:Invoke-PlatformAwsJson}

function Reset-CleanupAuthMock {
    $script:CleanupAuthMock = @{
        Phase = "SETUP"
        Deletes = [System.Collections.Generic.List[string]]::new()
        DenyKind = ""
        LoseReply = $false
        KeepVisible = $false
        EmptyDomainReply = $false
        WrongDomainPool = $false
        Protection = "INACTIVE"
        KeepPoolAssociation = $false
        ForeignPoolTags = $false
        DomainReadsBeforeMissing = -1
        Waits = 0
        ForbiddenCalls = 0
    }

    Reset-CleanupComputeMock

    $script:CleanupAuthRun = Invoke-PlatformCleanupRemoveCompute `
        -Config $config -State $state `
        -Run $script:CleanupComputeRun -WaitStep $computeWait

    $script:CleanupAuthMock.Phase = "AUTH"
}

function Get-AuthMockResource {
    param([string]$Kind)

    $matches = @(
        $script:CleanupPauseMock.Inspection.Resources |
            Where-Object { $_.Kind -ceq $Kind }
    )

    if ($matches.Count -ne 1) {
        throw "Unexpected Auth fixture scope."
    }

    return $matches[0]
}

function Assert-AuthDeleteJournal {
    param([object]$Resource)

    $saved = $script:CleanupPauseMock.Saved
    $latest = $saved[$saved.Count - 1]
    $key = "Auth:$($Resource.Candidate.StateKey)"

    $rows = @(
        $latest.AuthActions | Where-Object { $_.Key -ceq $key }
    )

    if (
        $latest.Status -cne "AUTH_REMOVING" -or
        $rows.Count -ne 1 -or
        $rows[0].Phase -cne "DELETE_REQUESTED"
    ) {
        throw "Auth deletion intent was not journaled."
    }
}

function Invoke-PlatformAwsJson {
    param(
        [object]$Config,
        [string[]]$CommandArgs
    )

    $operation = "$($CommandArgs[0]) $($CommandArgs[1])"
    $mock = $script:CleanupAuthMock

    if ($CommandArgs[0] -ceq "cognito-idp") {
        $poolResource = Get-AuthMockResource -Kind UserPool
        $domainResource = Get-AuthMockResource -Kind CognitoDomain

        switch ($operation) {
            "cognito-idp describe-user-pool" {
                $target = Get-QuiesceArgument `
                    -CommandArgs $CommandArgs -Flag "--user-pool-id"

                if ($target -cne $poolResource.Candidate.Identifier) {
                    throw "Unexpected Auth pool target."
                }

                if (-not $poolResource.Exists) {
                    throw (New-PlatformAwsFailure `
                        -Service "cognito-idp" -Operation "describe-user-pool" `
                        -Details (
                            "An error occurred (ResourceNotFoundException) " +
                            "when calling the operation: missing"
                        ))
                }

                $tags = Get-PlatformTagMap -Config $Config

                if ($mock.ForeignPoolTags) {
                    $tags.Owner = "another-owner"
                }

                $association = if (
                    $domainResource.Exists -or $mock.KeepPoolAssociation
                ) {
                    $domainResource.Name
                }
                else {
                    ""
                }

                return [PSCustomObject]@{
                    Name = $poolResource.Name
                    Id = $poolResource.Candidate.Identifier
                    Arn = $poolResource.Candidate.Arn
                    Protection = $mock.Protection
                    Tags = $tags
                    Domain = $association
                    CustomDomain = ""
                }
            }

            "cognito-idp describe-user-pool-domain" {
                $target = Get-QuiesceArgument `
                    -CommandArgs $CommandArgs -Flag "--domain"

                if ($target -cne $domainResource.Candidate.Identifier) {
                    throw "Unexpected Auth domain target."
                }

                if ($mock.EmptyDomainReply) {
                    return $null
                }

                if (
                    $domainResource.Exists -and
                    $mock.DomainReadsBeforeMissing -ge 0
                ) {
                    if ($mock.DomainReadsBeforeMissing -eq 0) {
                        $domainResource.Exists = $false
                        $domainResource.Status = "MISSING"
                    }
                    else {
                        $mock.DomainReadsBeforeMissing--
                    }
                }

                if (-not $domainResource.Exists) {
                    return [PSCustomObject]@{
                        DomainDescription = [PSCustomObject]@{}
                    }
                }

                return [PSCustomObject]@{
                    DomainDescription = [PSCustomObject]@{
                        Domain = $domainResource.Name
                        UserPoolId = if ($mock.WrongDomainPool) {
                            "$($Config.region)_OtherPool"
                        }
                        else {
                            $poolResource.Candidate.Identifier
                        }
                        AWSAccountId = $Config.expectedAccountId
                        Status = $domainResource.Status
                    }
                }
            }

            { $_ -cin @(
                "cognito-idp delete-user-pool-domain",
                "cognito-idp delete-user-pool"
            ) } {
                $kind = if ($CommandArgs[1] -ceq "delete-user-pool-domain") {
                    "CognitoDomain"
                }
                else {
                    "UserPool"
                }

                $resource = Get-AuthMockResource -Kind $kind

                $targetPool = Get-QuiesceArgument `
                    -CommandArgs $CommandArgs -Flag "--user-pool-id"

                if ($targetPool -cne $poolResource.Candidate.Identifier) {
                    throw "Unexpected pool ID in Auth deletion."
                }

                if ($kind -ceq "CognitoDomain") {
                    $targetDomain = Get-QuiesceArgument `
                        -CommandArgs $CommandArgs -Flag "--domain"

                    if ($targetDomain -cne $domainResource.Candidate.Identifier) {
                        throw "Unexpected domain in Auth deletion."
                    }
                }
                elseif ($domainResource.Exists) {
                    throw "Pool deletion occurred before domain removal."
                }

                Assert-AuthDeleteJournal -Resource $resource

                if (-not $resource.Exists) {
                    throw "Unexpected repeated deletion of missing Auth resource."
                }

                if ($mock.DenyKind -ceq $kind) {
                    throw (New-PlatformAwsFailure `
                        -Service "cognito-idp" -Operation $CommandArgs[1] `
                        -Details (
                            "An error occurred (AccessDeniedException) " +
                            "when calling the operation: denied"
                        ))
                }

                $mock.Deletes.Add($kind)

                if (-not $mock.KeepVisible) {
                    $resource.Exists = $false
                    $resource.Status = "MISSING"
                }

                if ($mock.LoseReply) {
                    throw "Simulated lost Auth delete response."
                }

                return
            }

            default {
                $mock.ForbiddenCalls++
                throw "Unexpected Cognito operation in Auth cleanup test."
            }
        }
    }

    if (
        $mock.Phase -ceq "AUTH" -and
        $CommandArgs[1] -match '^(create|delete|put|update|set|tag|untag)-'
    ) {
        $mock.ForbiddenCalls++
        throw "Forbidden mutation during Auth cleanup."
    }

    return & $script:CleanupAuthBaseAws `
        -Config $Config -CommandArgs $CommandArgs
}

$authWait = {
    param($Seconds)
    $script:CleanupAuthMock.Waits++
}

function Assert-AuthRejected {
    param(
        [string]$ExpectedMessage,
        [int]$ExpectedDeletes,
        [string]$Label
    )

    $failure = $null

    try {
        Invoke-PlatformCleanupRemoveAuth `
            -Config $config -State $state `
            -Run $script:CleanupAuthRun `
            -WaitStep $authWait 3>$null 6>$null |
            Out-Null
    }
    catch {
        $failure = $_
    }

    Assert-CleanupLocal -Condition (
        $null -ne $failure -and
        $failure.Exception.Message -like $ExpectedMessage -and
        $script:CleanupAuthMock.Deletes.Count -eq $ExpectedDeletes -and
        $script:CleanupAuthMock.ForbiddenCalls -eq 0
    ) -Label $Label
}

Reset-CleanupAuthMock

$run = Invoke-PlatformCleanupRemoveAuth `
    -Config $config -State $state `
    -Run $script:CleanupAuthRun -WaitStep $authWait

Assert-CleanupLocal -Condition (
    $run.Status -ceq "AUTH_REMOVED" -and
    $script:CleanupAuthMock.Deletes.Count -eq 2 -and
    $script:CleanupAuthMock.Deletes[0] -ceq "CognitoDomain" -and
    $script:CleanupAuthMock.Deletes[1] -ceq "UserPool" -and
    @($run.AuthActions | Where-Object { $_.Phase -cne "REMOVED" }).Count -eq 0
) -Label "Domain is journaled and confirmed missing before pool deletion."

Assert-CleanupLocal -Condition (
    @(
        $script:CleanupPauseMock.Inspection.Resources |
            Where-Object {
                $_.Kind -cin @(
                    "Table", "Queue", "ScheduleGroup", "LogGroup"
                ) -and -not $_.Exists
            }
    ).Count -eq 0
) -Label "Auth cleanup preserves data, group and logs."

$beforeRerun = $script:CleanupAuthMock.Deletes.Count

$run = Invoke-PlatformCleanupRemoveAuth `
    -Config $config -State $state -Run $run -WaitStep $authWait

Assert-CleanupLocal -Condition (
    $run.Status -ceq "AUTH_REMOVED" -and
    $script:CleanupAuthMock.Deletes.Count -eq $beforeRerun
) -Label "Repeated Auth cleanup does not repeat deletions."

Reset-CleanupAuthMock
$script:CleanupAuthRun.ComputeRemovedAt = $null

Assert-AuthRejected `
    -ExpectedMessage "*Compute cleanup has not completed*" `
    -ExpectedDeletes 0 `
    -Label "Missing compute completion prevents Auth deletion"

Reset-CleanupAuthMock
$script:CleanupAuthMock.Protection = "ACTIVE"

Assert-AuthRejected `
    -ExpectedMessage "*Cognito parent ownership or protection changed*" `
    -ExpectedDeletes 0 `
    -Label "Protection changed after inspection blocks deletion"

Reset-CleanupAuthMock
$script:CleanupAuthMock.ForeignPoolTags = $true

Assert-AuthRejected `
    -ExpectedMessage "*Project/Owner tags do not match*" `
    -ExpectedDeletes 0 `
    -Label "Changed parent ownership blocks domain deletion"

Reset-CleanupAuthMock
$script:CleanupPauseMock.FailJournal = $true

Assert-AuthRejected `
    -ExpectedMessage "*Simulated report storage failure*" `
    -ExpectedDeletes 0 `
    -Label "Journal failure prevents Auth deletion"

Reset-CleanupAuthMock
$script:CleanupAuthMock.EmptyDomainReply = $true

Assert-AuthRejected `
    -ExpectedMessage "*Missing domain cleanup readback response*" `
    -ExpectedDeletes 0 `
    -Label "Empty domain response is not treated as confirmed absence"

Reset-CleanupAuthMock
$script:CleanupAuthMock.WrongDomainPool = $true

Assert-AuthRejected `
    -ExpectedMessage "*Domain cleanup readback identity differs*" `
    -ExpectedDeletes 0 `
    -Label "Domain belonging to another pool is rejected"

Reset-CleanupAuthMock
$script:CleanupAuthMock.DenyKind = "CognitoDomain"

Assert-AuthRejected `
    -ExpectedMessage "*AccessDeniedException*" `
    -ExpectedDeletes 0 `
    -Label "Domain deletion denial stops Auth cleanup"

Reset-CleanupAuthMock
$script:CleanupAuthMock.DenyKind = "UserPool"

Assert-AuthRejected `
    -ExpectedMessage "*AccessDeniedException*" `
    -ExpectedDeletes 1 `
    -Label "Pool denial preserves the confirmed domain result"

Reset-CleanupAuthMock
$script:CleanupAuthMock.KeepPoolAssociation = $true

Assert-AuthRejected `
    -ExpectedMessage "*Pool still has an associated domain*" `
    -ExpectedDeletes 1 `
    -Label "Stale domain association prevents premature pool deletion"

$script:CleanupAuthMock.KeepPoolAssociation = $false

$run = Invoke-PlatformCleanupRemoveAuth `
    -Config $config -State $state `
    -Run $script:CleanupAuthRun -WaitStep $authWait

Assert-CleanupLocal -Condition (
    $run.Status -ceq "AUTH_REMOVED" -and
    $script:CleanupAuthMock.Deletes.Count -eq 2
) -Label "Retry proceeds after domain association clears."

Reset-CleanupAuthMock
$script:CleanupAuthMock.LoseReply = $true

Assert-AuthRejected `
    -ExpectedMessage "*Simulated lost Auth delete response*" `
    -ExpectedDeletes 1 `
    -Label "Lost Auth response stops subsequent deletion"

$last = $script:CleanupPauseMock.Saved[
    $script:CleanupPauseMock.Saved.Count - 1
]

Assert-CleanupLocal -Condition (
    $last.Status -ceq "AUTH_FAILED" -and
    @(
        $last.AuthActions |
            Where-Object { $_.Phase -ceq "DELETE_UNCONFIRMED" }
    ).Count -eq 1
) -Label "Uncertain Auth deletion remains explicit in the journal."

$script:CleanupAuthMock.LoseReply = $false

$run = Invoke-PlatformCleanupRemoveAuth `
    -Config $config -State $state `
    -Run $script:CleanupAuthRun -WaitStep $authWait

Assert-CleanupLocal -Condition (
    $run.Status -ceq "AUTH_REMOVED" -and
    $script:CleanupAuthMock.Deletes.Count -eq 2
) -Label "Retry resolves an already-applied domain deletion."

Reset-CleanupAuthMock
$domainResource = Get-AuthMockResource -Kind CognitoDomain
$domainResource.Status = "DELETING"
$script:CleanupAuthMock.DomainReadsBeforeMissing = 2

$run = Invoke-PlatformCleanupRemoveAuth `
    -Config $config -State $state `
    -Run $script:CleanupAuthRun -WaitStep $authWait

$observedIntent = @(
    $script:CleanupPauseMock.Saved | Where-Object {
        @(
            $_.AuthActions | Where-Object {
                $_.Kind -ceq "CognitoDomain" -and
                $_.Phase -ceq "DELETE_OBSERVED"
            }
        ).Count -gt 0
    }
)

Assert-CleanupLocal -Condition (
    $run.Status -ceq "AUTH_REMOVED" -and
    $script:CleanupAuthMock.Deletes.Count -eq 1 -and
    $script:CleanupAuthMock.Deletes[0] -ceq "UserPool" -and
    $observedIntent.Count -gt 0
) -Label "Already-deleting domain is observed and awaited without another delete."

Reset-CleanupAuthMock
$script:CleanupAuthMock.KeepVisible = $true

Assert-AuthRejected `
    -ExpectedMessage "*Auth removal could not be confirmed*" `
    -ExpectedDeletes 1 `
    -Label "Persistent domain visibility prevents a success result"

Assert-CleanupLocal -Condition (
    $script:CleanupAuthMock.Waits -eq 11
) -Label "Auth polling uses bounded injected waits."

Write-Host "Auth cleanup tests passed. AWS, journal writes and waits were mocked."