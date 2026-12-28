$script:PlatformRepositoryRoot = [System.IO.Path]::GetFullPath(
    (Join-Path $PSScriptRoot "../..")
)

function Get-PlatformRoot {
    return $script:PlatformRepositoryRoot
}

function Assert-PlatformInteger {
    param(
        [object]$Value,
        [string]$Name,
        [long]$Minimum,
        [long]$Maximum
    )

    if (
        ($Value -isnot [int] -and $Value -isnot [long]) -or
        $Value -lt $Minimum -or
        $Value -gt $Maximum
    ) {
        throw "Invalid integer configuration: $Name"
    }
}

function Assert-PlatformConfig {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    if ($Config.schemaVersion -ne 1) {
        throw "Unsupported platform configuration schema."
    }

    if (
        $Config.expectedAccountId -isnot [string] -or
        $Config.expectedAccountId -notmatch '^\d{12}$'
    ) {
        throw "Invalid expectedAccountId."
    }

    if (@("us-east-1", "us-west-2") -cnotcontains $Config.region) {
        throw "Only us-east-1 and us-west-2 are allowed."
    }

    if (
        $Config.project -cne "AWS-Task-Scheduling-Platform" -or
        $Config.labRoleName -cne "LabRole"
    ) {
        throw "Unexpected project or execution role."
    }

    if (
        $Config.owner -isnot [string] -or
        $Config.owner -notmatch '^\d{1,20}$' -or
        $Config.environment -cne "Development" -or
        $Config.week -cne "4"
    ) {
        throw "Invalid project tagging configuration."
    }

    $originUri = $null
    $validOrigin = [Uri]::TryCreate(
        [string]$Config.frontendOrigin,
        [UriKind]::Absolute,
        [ref]$originUri
    )

    if (-not $validOrigin) {
        throw "Invalid frontendOrigin."
    }

    $allowedScheme = (
        $originUri.Scheme -ceq "https" -or
        (
            $originUri.Scheme -ceq "http" -and
            $originUri.Host -ceq "localhost"
        )
    )

    if (
        -not $allowedScheme -or
        $originUri.UserInfo -or
        $originUri.Query -or
        $originUri.Fragment -or
        $Config.frontendOrigin -cne $originUri.GetLeftPart(
            [UriPartial]::Authority
        )
    ) {
        throw "frontendOrigin must be an HTTPS origin or localhost HTTP origin without a path."
    }

    if ($Config.logRetentionDays -ne 30) {
        throw "This deployment plan requires 30-day log retention."
    }

    $resourceKeys = @(
        "jobsTable", "executionsTable", "recoveryIndex",
        "queueName", "scheduleGroup", "recoverySchedule",
        "demoApiName", "managementApiName",
        "userPoolName", "userPoolClientName", "cognitoDomainPrefix",
        "workerErrorAlarm", "dlqVisibleAlarm"
    )

    foreach ($key in $resourceKeys) {
        $value = $Config.resources.$key

        if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value)) {
            throw "Missing resource name: $key"
        }

        if ($key -in @("jobsTable", "executionsTable", "recoveryIndex")) {
            if ($value -notmatch '^[A-Za-z0-9_.-]{3,255}$') {
                throw "Invalid resource name: $key"
            }
        }
        elseif ($key -eq "cognitoDomainPrefix") {
            if ($value -notmatch '^task-scheduling-[a-z0-9-]{1,24}$') {
                throw "Invalid Cognito domain prefix."
            }
        }
        elseif (
            $value.Length -gt 64 -or
            $value -notmatch '^task-scheduling-[A-Za-z0-9_-]+$'
        ) {
            throw "Invalid project resource name: $key"
        }
    }

    if (
        $Config.resources.jobsTable -ceq $Config.resources.executionsTable -or
        $Config.resources.demoApiName -ceq $Config.resources.managementApiName
    ) {
        throw "Distinct resources must not share the same name."
    }

    $requiredSources = @(
        "demo-api", "worker", "job-api",
        "execution-api", "activation-recovery"
    )
    $seenSources = @{}

    if (@($Config.functions).Count -ne $requiredSources.Count) {
        throw "Exactly five Lambda definitions are required."
    }

    foreach ($function in $Config.functions) {
        if (
            $requiredSources -cnotcontains $function.source -or
            $seenSources.ContainsKey($function.source) -or
            $function.name -cne "task-scheduling-$($function.source)"
        ) {
            throw "Invalid or duplicate Lambda definition."
        }

        $seenSources[$function.source] = $true

        Assert-PlatformInteger $function.memoryMB "Lambda memoryMB" 128 512
        Assert-PlatformInteger $function.timeoutSeconds "Lambda timeoutSeconds" 1 60

        if (
            $function.source -in @("worker", "activation-recovery") -and
            $function.timeoutSeconds -ne 60
        ) {
            throw "Worker and recovery must use the agreed 60-second timeout."
        }
    }

    if (
        $Config.recovery.enabled -isnot [bool] -or
        $Config.recovery.enabled
    ) {
        throw "Initial deployment must keep recovery disabled."
    }

    if ($Config.recovery.scheduleExpression -cne "rate(1 minute)") {
        throw "Unexpected recovery schedule expression."
    }

    $ranges = @{
        staleAfterMs        = @(60000, 86400000)
        leaseMs             = @(60001, 900000)
        minimumRemainingMs  = @(1000, 30000)
        runBudgetMs         = @(1000, 59000)
        maxJobs             = @(1, 100)
        maxEvaluatedItems   = @(1, 10000)
        pageSize            = @(1, 100)
        maxPages            = @(1, 1000)
    }

    foreach ($key in $ranges.Keys) {
        Assert-PlatformInteger `
            $Config.recovery.$key `
            "recovery.$key" `
            $ranges[$key][0] `
            $ranges[$key][1]
    }

    if (
        $Config.recovery.staleAfterMs -lt $Config.recovery.leaseMs -or
        $Config.recovery.runBudgetMs -le $Config.recovery.minimumRemainingMs -or
        (
            $Config.recovery.runBudgetMs +
            $Config.recovery.minimumRemainingMs
        ) -gt 60000
    ) {
        throw "Inconsistent activation recovery timing."
    }
}

function Read-PlatformConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $text = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop
    $config = ConvertFrom-Json -InputObject $text -ErrorAction Stop

    Assert-PlatformConfig -Config $config

    return $config
}

function Resolve-PlatformStatePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RelativePath
    )

    if (
        [string]::IsNullOrWhiteSpace($RelativePath) -or
        [System.IO.Path]::IsPathRooted($RelativePath)
    ) {
        throw "A relative platform state path is required."
    }

    $stateRoot = [System.IO.Path]::GetFullPath(
        (Join-Path (Get-PlatformRoot) ".local/platform")
    )
    $target = [System.IO.Path]::GetFullPath(
        (Join-Path $stateRoot $RelativePath)
    )
    $prefix = $stateRoot.TrimEnd('\', '/') +
        [System.IO.Path]::DirectorySeparatorChar

    if (-not $target.StartsWith(
        $prefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
        throw "Platform state path escapes the intended directory."
    }

    return $target
}

function Write-PlatformJson {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RelativePath,

        [Parameter(Mandatory = $true)]
        [object]$Value
    )

    $target = Resolve-PlatformStatePath -RelativePath $RelativePath

    if ([System.IO.Directory]::Exists($target)) {
        throw "JSON target must be a file."
    }

    $parent = [System.IO.Path]::GetDirectoryName($target)
    [System.IO.Directory]::CreateDirectory($parent) | Out-Null

    $temporaryPath = "$target.$([Guid]::NewGuid().ToString('N')).tmp"

    try {
        $json = ConvertTo-Json -InputObject $Value -Depth 32
        $encoding = [System.Text.UTF8Encoding]::new($false)

        [System.IO.File]::WriteAllText(
            $temporaryPath,
            $json + [Environment]::NewLine,
            $encoding
        )

        Move-Item -LiteralPath $temporaryPath `
            -Destination $target -Force -ErrorAction Stop
    }
    finally {
        if ([System.IO.File]::Exists($temporaryPath)) {
            [System.IO.File]::Delete($temporaryPath)
        }
    }

    return $target
}

function Invoke-PlatformAwsJson {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [string[]]$CommandArgs
    )

    if ($CommandArgs.Count -lt 2 -or $CommandArgs -contains "--debug") {
        throw "Invalid AWS command arguments."
    }

    $awsPath = (
        Get-Command aws -CommandType Application -ErrorAction Stop
    ).Source

    $stderrPath = [System.IO.Path]::GetTempFileName()

    try {
        $previousPreference = $ErrorActionPreference

        try {
            $ErrorActionPreference = "Continue"

            $raw = & $awsPath @CommandArgs `
                --region $Config.region `
                --output json `
                --no-cli-pager 2> $stderrPath

            $nativeSucceeded = $?
            $nativeExitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousPreference
        }

        if (-not $nativeSucceeded -or $nativeExitCode -ne 0) {
            $details = Get-Content -LiteralPath $stderrPath -Raw -ErrorAction Stop

            throw (New-PlatformAwsFailure `
                -Service $CommandArgs[0] `
                -Operation $CommandArgs[1] `
                -Details $details)
        }

        $text = $raw -join [Environment]::NewLine

        if ([string]::IsNullOrWhiteSpace($text)) {
            return $null
        }

        $parsed = ConvertFrom-Json -InputObject $text -ErrorAction Stop

        # Preserve a JSON array as one pipeline object in Windows PowerShell.
        return ,$parsed
    }
    finally {
        if ([System.IO.File]::Exists($stderrPath)) {
            [System.IO.File]::Delete($stderrPath)
        }
    }
}

function Assert-PlatformAccount {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    $identity = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "sts", "get-caller-identity"
    )

    if ($identity.Account -cne $Config.expectedAccountId) {
        throw "AWS account does not match the deployment configuration."
    }

    return $identity
}

function Get-PlatformTagMap {
    param([object]$Config)

    return [ordered]@{
        Project = [string]$Config.project
        Owner = [string]$Config.owner
        Environment = [string]$Config.environment
        Week = [string]$Config.week
    }
}

function Assert-PlatformTagMap {
    param(
        [object]$Config,
        [object]$TagMap,
        [string]$Resource
    )

    if (
        $TagMap.Project -cne $Config.project -or
        $TagMap.Owner -cne $Config.owner
    ) {
        throw "Project/Owner tags do not match: $Resource"
    }
}

function Get-PlatformDeploymentState {
    param([object]$Config)

    $path = Resolve-PlatformStatePath -RelativePath "deployment.json"

    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $state = Get-Content -LiteralPath $path -Raw -Encoding UTF8 |
            ConvertFrom-Json -ErrorAction Stop

        if (
            $state.schemaVersion -ne 1 -or
            $state.accountId -cne $Config.expectedAccountId -or
            $state.region -cne $Config.region -or
            $state.project -cne $Config.project -or
            $state.owner -cne $Config.owner -or
            $null -eq $state.resources
        ) {
            throw "Deployment state does not match this environment."
        }

        $expected = ConvertTo-Json -InputObject $Config -Depth 32 -Compress
        $recorded = ConvertTo-Json -InputObject $state.configuration -Depth 32 -Compress

        if ($expected -cne $recorded) {
            throw "Configuration differs from deployment state. Review before continuing."
        }

        return $state
    }

    $now = [DateTimeOffset]::UtcNow.ToString("o")

    return [PSCustomObject]@{
        schemaVersion = 1
        accountId = $Config.expectedAccountId
        region = $Config.region
        project = $Config.project
        owner = $Config.owner
        configuration = $Config
        createdAt = $now
        updatedAt = $now
        completedPhases = @()
        resources = [PSCustomObject]@{}
    }
}

function Save-PlatformDeploymentState {
    param([object]$State)

    $State.updatedAt = [DateTimeOffset]::UtcNow.ToString("o")

    Write-PlatformJson `
        -RelativePath "deployment.json" `
        -Value $State | Out-Null
}

function Set-PlatformDeploymentResource {
    param(
        [object]$State,
        [string]$Key,
        [object]$Value
    )

    $State.resources | Add-Member `
        -NotePropertyName $Key `
        -NotePropertyValue $Value `
        -Force

    Save-PlatformDeploymentState -State $State
}

function Complete-PlatformDeploymentPhase {
    param(
        [object]$State,
        [string]$Phase
    )

    if (@($State.completedPhases) -cnotcontains $Phase) {
        $State.completedPhases = @($State.completedPhases) + $Phase
    }

    Save-PlatformDeploymentState -State $State
}

function Assert-PlatformStringSet {
    param(
        [object[]]$Actual,
        [object[]]$Expected,
        [string]$Label
    )

    $actualValues = @(
        $Actual |
            Where-Object { $null -ne $_ } |
            ForEach-Object { [string]$_ } |
            Sort-Object
    )

    $expectedValues = @(
        $Expected |
            Where-Object { $null -ne $_ } |
            ForEach-Object { [string]$_ } |
            Sort-Object
    )

    if ($actualValues.Count -ne $expectedValues.Count) {
        throw "Configuration differs: $Label"
    }

    for ($position = 0; $position -lt $actualValues.Count; $position++) {
        if ($actualValues[$position] -cne $expectedValues[$position]) {
            throw "Configuration differs: $Label"
        }
    }
}

function New-PlatformAwsFailure {
    param(
        [string]$Service,
        [string]$Operation,
        [string]$Details
    )

    $failure = [System.InvalidOperationException]::new(
        "AWS CLI failed: $Service $Operation. $Details"
    )

    $codeMatch = [regex]::Match(
        $Details,
        'An error occurred \((?<Code>[A-Za-z0-9_.-]+)\) when calling'
    )

    if ($codeMatch.Success) {
        $failure.Data["AwsErrorCode"] = $codeMatch.Groups["Code"].Value
    }

    return $failure
}