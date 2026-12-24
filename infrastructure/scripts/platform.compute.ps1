function New-PlatformLambdaPackage {
    param(
        [ValidateSet(
            "demo-api", "worker", "job-api",
            "execution-api", "activation-recovery"
        )]
        [string]$Source
    )

    $backend = Join-Path (Get-PlatformRoot) "backend"
    $entryPath = Join-Path $backend "dist/$Source/index.mjs"
    $zipPath = Join-Path $backend "dist/$Source.zip"

    if (-not (Test-Path -LiteralPath $entryPath -PathType Leaf)) {
        throw "Missing Lambda build: $entryPath"
    }

    Compress-Archive -LiteralPath $entryPath `
        -DestinationPath $zipPath -Force -ErrorAction Stop

    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $archive = [System.IO.Compression.ZipFile]::OpenRead($zipPath)

    try {
        if (
            $archive.Entries.Count -ne 1 -or
            $archive.Entries[0].FullName -cne "index.mjs"
        ) {
            throw "Lambda ZIP must contain only index.mjs at its root."
        }
    }
    finally {
        $archive.Dispose()
    }

    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = [System.IO.File]::OpenRead($zipPath)

    try {
        $digest = [Convert]::ToBase64String($sha.ComputeHash($stream))
    }
    finally {
        $stream.Dispose()
        $sha.Dispose()
    }

    return [PSCustomObject]@{
        Path = $zipPath
        CodeSha256 = $digest
    }
}

function Get-PlatformComputeEnvironment {
    param(
        [object]$Config,
        [object]$State,
        [object]$Definition,
        [string]$RoleArn
    )

    $variables = [ordered]@{}

    if ($Definition.source -ceq "demo-api") {
        return ,$variables
    }

    $variables.JOBS_TABLE = [string]$Config.resources.jobsTable
    $variables.EXECUTIONS_TABLE = [string]$Config.resources.executionsTable

    if ($Definition.source -ceq "execution-api") {
        return ,$variables
    }

    $demoUrl = ""
    $demoRecord = $State.resources.PSObject.Properties["DemoApi"]

    if ($null -ne $demoRecord) {
        $demoUrl = [string]$demoRecord.Value.Endpoint
        $pattern = "^https://[a-z0-9]+\.execute-api\." +
            [regex]::Escape($Config.region) +
            "\.amazonaws\.com$"

        if ($demoUrl -cnotmatch $pattern) {
            throw "Recorded Demo API endpoint is invalid."
        }
    }

    $variables.DEMO_API_URL = $demoUrl
    $variables.DLQ_NAME = [string]$Config.resources.queueName

    if ($Definition.source -ceq "worker") {
        return ,$variables
    }

    $variables.SCHEDULE_GROUP = [string]$Config.resources.scheduleGroup
    $variables.WORKER_ARN = "arn:aws:lambda:$($Config.region):$($Config.expectedAccountId):function:task-scheduling-worker"
    $variables.SCHEDULER_ROLE_ARN = $RoleArn
    $variables.DLQ_ARN = [string]$State.resources.Queue.Arn
    $variables.ACTIVATION_RECOVERY_INDEX = [string]$Config.resources.recoveryIndex

    if ($Definition.source -ceq "job-api") {
        $variables.ENABLE_JOB_ACTIVATION = "false"
        return ,$variables
    }

    $variables.ENABLE_ACTIVATION_RECOVERY = "false"
    $variables.ACTIVATION_RECOVERY_STALE_AFTER_MS = [string]$Config.recovery.staleAfterMs
    $variables.ACTIVATION_RECOVERY_LEASE_MS = [string]$Config.recovery.leaseMs
    $variables.ACTIVATION_RECOVERY_MIN_REMAINING_MS = [string]$Config.recovery.minimumRemainingMs
    $variables.ACTIVATION_RECOVERY_RUN_BUDGET_MS = [string]$Config.recovery.runBudgetMs
    $variables.ACTIVATION_RECOVERY_MAX_JOBS = [string]$Config.recovery.maxJobs
    $variables.ACTIVATION_RECOVERY_MAX_EVALUATED_ITEMS = [string]$Config.recovery.maxEvaluatedItems
    $variables.ACTIVATION_RECOVERY_PAGE_SIZE = [string]$Config.recovery.pageSize
    $variables.ACTIVATION_RECOVERY_MAX_PAGES = [string]$Config.recovery.maxPages

    return ,$variables
}

function Get-PlatformComputeMetadata {
    param(
        [object]$Config,
        [string]$Name,
        [string[]]$VariableNames = @()
    )

    $fields = @(
        "Name:FunctionName"
        "Arn:FunctionArn"
        "Runtime:Runtime"
        "Role:Role"
        "Handler:Handler"
        "Memory:MemorySize"
        "Timeout:Timeout"
        "Architecture:Architectures[0]"
        "State:State"
        "Update:LastUpdateStatus"
        "Revision:RevisionId"
        "CodeSha256:CodeSha256"
        'EnvironmentKeys:keys(Environment.Variables || `{}`)'
        "ActivationFlag:Environment.Variables.ENABLE_JOB_ACTIVATION"
        "RecoveryFlag:Environment.Variables.ENABLE_ACTIVATION_RECOVERY"
    )

    if ($VariableNames.Count -gt 0) {
        $selected = @(
            foreach ($variableName in $VariableNames) {
                if ($variableName -notmatch '^[A-Z][A-Z0-9_]*$') {
                    throw "Invalid managed environment variable name."
                }

                "{0}:Environment.Variables.{0}" -f $variableName
            }
        )

        $fields += "EnvironmentValues:{" + ($selected -join ",") + "}"
    }

    $query = "{" + ($fields -join ",") + "}"

    return Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "lambda", "get-function-configuration",
        "--function-name", $Name,
        "--query", $query
    )
}

function Assert-PlatformComputeMetadata {
    param(
        [object]$Config,
        [object]$Definition,
        [object]$Metadata,
        [object]$Variables,
        [string]$RoleArn,
        [switch]$CheckEnvironmentValues
    )

    $expectedArn = "arn:aws:lambda:$($Config.region):$($Config.expectedAccountId):function:$($Definition.name)"

    if (
        $Metadata.Name -cne $Definition.name -or
        $Metadata.Arn -cne $expectedArn -or
        $Metadata.Runtime -cne "nodejs22.x" -or
        $Metadata.Role -cne $RoleArn -or
        $Metadata.Handler -cne "index.handler" -or
        $Metadata.Architecture -cne "x86_64"
    ) {
        throw "Lambda identity/runtime/role differs: $($Definition.name)"
    }

    if (
        $Metadata.ActivationFlag -ceq "true" -or
        $Metadata.RecoveryFlag -ceq "true"
    ) {
        throw "Lambda is enabled for application use. Review before bootstrap redeployment."
    }

    $unknownKeys = @(
        $Metadata.EnvironmentKeys | Where-Object {
            $null -ne $_ -and @($Variables.Keys) -cnotcontains $_
        }
    )

    if ($unknownKeys.Count -gt 0) {
        throw "Unmanaged environment keys exist on $($Definition.name); refusing to overwrite."
    }

    if ($CheckEnvironmentValues) {
        foreach ($key in $Variables.Keys) {
            if ($Metadata.EnvironmentValues.$key -cne [string]$Variables[$key]) {
                throw "Managed environment differs: $($Definition.name)/$key"
            }
        }
    }
}

function Invoke-PlatformComputeDeployment {
    param([object]$Config)

    Assert-PlatformConfig -Config $Config
    $state = Get-PlatformDeploymentState -Config $Config

    if (@($state.completedPhases) -cnotcontains "Data") {
        throw "Complete and verify the Data phase before Compute."
    }

    foreach ($key in @("JobsTable", "ExecutionsTable", "Queue", "ScheduleGroup")) {
        if ($null -eq $state.resources.PSObject.Properties[$key]) {
            throw "Missing Data resource in deployment state: $key"
        }
    }

    Assert-PlatformAccount -Config $Config | Out-Null

    $expectedRoleArn = "arn:aws:iam::$($Config.expectedAccountId):role/$($Config.labRoleName)"

    $roleArn = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "iam", "get-role",
        "--role-name", $Config.labRoleName,
        "--query", "Role.Arn"
    )

    if ($roleArn -cne $expectedRoleArn) {
        throw "Existing LabRole ARN differs."
    }

    $backend = Join-Path (Get-PlatformRoot) "backend"

    Push-Location -LiteralPath $backend

    try {
        npm run build

        if ($LASTEXITCODE -ne 0) {
            throw "Lambda build failed."
        }
    }
    finally {
        Pop-Location
    }

    $listed = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "lambda", "list-functions"
    )

    $existingNames = @($listed.Functions | ForEach-Object { $_.FunctionName })
    $packages = @{}
    $environments = @{}

    # Validate every existing function before changing any of them.
    foreach ($definition in $Config.functions) {
        $source = $definition.source
        $stateKey = "Lambda-$source"
        $record = $state.resources.PSObject.Properties[$stateKey]

        $packages[$source] = New-PlatformLambdaPackage -Source $source
        $variables = Get-PlatformComputeEnvironment `
            -Config $Config -State $state `
            -Definition $definition -RoleArn $roleArn

        $environments[$source] = $variables

        if ($null -ne $record -and $record.Value.Name -cne $definition.name) {
            throw "Recorded Lambda name differs: $source"
        }

        if ($existingNames -ccontains $definition.name) {
            if ($null -eq $record) {
                throw "Lambda already exists without deployment state: $($definition.name)"
            }

            $metadata = Get-PlatformComputeMetadata `
                -Config $Config -Name $definition.name `
                -VariableNames @($variables.Keys)

            Assert-PlatformComputeMetadata `
                -Config $Config -Definition $definition `
                -Metadata $metadata -Variables $variables -RoleArn $roleArn

            $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "lambda", "list-tags",
                "--resource", $metadata.Arn
            )

            Assert-PlatformTagMap -Config $Config `
                -TagMap $tags.Tags -Resource $definition.name
        }
    }

    $tagsPath = Write-PlatformJson `
        -RelativePath "requests/lambda-tags.json" `
        -Value (Get-PlatformTagMap -Config $Config)

    foreach ($definition in $Config.functions) {
        $source = $definition.source
        $name = $definition.name
        $stateKey = "Lambda-$source"
        $package = $packages[$source]
        $variables = $environments[$source]
        $expectedArn = "arn:aws:lambda:$($Config.region):$($Config.expectedAccountId):function:$name"

        $environmentPath = Write-PlatformJson `
            -RelativePath "requests/environment-$source.json" `
            -Value @{ Variables = $variables }

        if ($existingNames -cnotcontains $name) {
            $created = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "lambda", "create-function",
                "--function-name", $name,
                "--runtime", "nodejs22.x",
                "--role", $roleArn,
                "--handler", "index.handler",
                "--zip-file", "fileb://$($package.Path)",
                "--architectures", "x86_64",
                "--memory-size", [string]$definition.memoryMB,
                "--timeout", [string]$definition.timeoutSeconds,
                "--environment", "file://$environmentPath",
                "--tags", "file://$tagsPath"
            )

            if ($created.FunctionArn -cne $expectedArn) {
                throw "Unexpected Lambda creation response: $name"
            }

            Set-PlatformDeploymentResource -State $state -Key $stateKey -Value (
                [PSCustomObject]@{
                    Name = $name
                    Arn = $expectedArn
                    Source = $source
                    PhaseState = "BOOTSTRAP_PENDING"
                }
            )
        }

        Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "lambda", "wait", "function-active-v2",
            "--function-name", $name
        ) | Out-Null

        $metadata = Get-PlatformComputeMetadata `
            -Config $Config -Name $name `
            -VariableNames @($variables.Keys)

        Assert-PlatformComputeMetadata `
            -Config $Config -Definition $definition `
            -Metadata $metadata -Variables $variables -RoleArn $roleArn

        if ($existingNames -ccontains $name) {
            Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "lambda", "update-function-configuration",
                "--function-name", $name,
                "--revision-id", $metadata.Revision,
                "--memory-size", [string]$definition.memoryMB,
                "--timeout", [string]$definition.timeoutSeconds,
                "--environment", "file://$environmentPath"
            ) | Out-Null

            Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "lambda", "wait", "function-updated-v2",
                "--function-name", $name
            ) | Out-Null

            $metadata = Get-PlatformComputeMetadata `
                -Config $Config -Name $name `
                -VariableNames @($variables.Keys)
        }

        if ($metadata.CodeSha256 -cne $package.CodeSha256) {
            Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "lambda", "update-function-code",
                "--function-name", $name,
                "--revision-id", $metadata.Revision,
                "--zip-file", "fileb://$($package.Path)"
            ) | Out-Null

            Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
                "lambda", "wait", "function-updated-v2",
                "--function-name", $name
            ) | Out-Null
        }

        $final = Get-PlatformComputeMetadata `
            -Config $Config -Name $name `
            -VariableNames @($variables.Keys)

        Assert-PlatformComputeMetadata `
            -Config $Config -Definition $definition `
            -Metadata $final -Variables $variables `
            -RoleArn $roleArn -CheckEnvironmentValues

        if (
            $final.State -cne "Active" -or
            $final.Update -cne "Successful" -or
            $final.Memory -ne $definition.memoryMB -or
            $final.Timeout -ne $definition.timeoutSeconds -or
            $final.CodeSha256 -cne $package.CodeSha256
        ) {
            throw "Lambda configuration or uploaded package differs: $name"
        }

        $tags = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "lambda", "list-tags",
            "--resource", $expectedArn
        )

        Assert-PlatformTagMap -Config $Config `
            -TagMap $tags.Tags -Resource $name

        Set-PlatformDeploymentResource -State $state -Key $stateKey -Value (
            [PSCustomObject]@{
                Name = $name
                Arn = $expectedArn
                Source = $source
                CodeSha256 = $final.CodeSha256
                MemoryMB = $final.Memory
                TimeoutSeconds = $final.Timeout
                PhaseState = "BOOTSTRAP"
            }
        )

        Write-Host "[PASS] Lambda bootstrap: $name"
    }

    Complete-PlatformDeploymentPhase -State $state -Phase "ComputeBootstrap"

    Write-Host "Compute bootstrap completed."
    Write-Host "Application readiness is pending API wiring and full verification."
    Write-Host "Activation and recovery remain disabled."
}