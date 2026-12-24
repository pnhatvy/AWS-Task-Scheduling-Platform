function Get-PlatformCognitoClient {
    param(
        [object]$Config,
        [string]$PoolId,
        [string]$ClientId
    )

    # Return only managed settings and a boolean secret-presence check.
    # Never return or save the client secret.
    $query = 'UserPoolClient.{Id:ClientId,Name:ClientName,PoolId:UserPoolId,HasSecret:ClientSecret != `null`,OAuthEnabled:AllowedOAuthFlowsUserPoolClient,Flows:AllowedOAuthFlows,Scopes:AllowedOAuthScopes,Providers:SupportedIdentityProviders,Callbacks:CallbackURLs,Logout:LogoutURLs,AccessMinutes:AccessTokenValidity,IdMinutes:IdTokenValidity,RefreshDays:RefreshTokenValidity,Units:TokenValidityUnits,ExistenceErrors:PreventUserExistenceErrors,Revocation:EnableTokenRevocation}'

    return Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "cognito-idp", "describe-user-pool-client",
        "--user-pool-id", $PoolId,
        "--client-id", $ClientId,
        "--query", $query
    )
}

function Assert-PlatformCognitoClient {
    param(
        [object]$Config,
        [string]$PoolId,
        [object]$Actual
    )

    if (
        $Actual.PoolId -cne $PoolId -or
        $Actual.Name -cne $Config.resources.userPoolClientName -or
        [string]::IsNullOrWhiteSpace($Actual.Id) -or
        $Actual.HasSecret -ne $false -or
        $Actual.OAuthEnabled -ne $true -or
        $Actual.AccessMinutes -ne 15 -or
        $Actual.IdMinutes -ne 15 -or
        $Actual.RefreshDays -ne 1 -or
        $Actual.Units.AccessToken -cne "minutes" -or
        $Actual.Units.IdToken -cne "minutes" -or
        $Actual.Units.RefreshToken -cne "days" -or
        $Actual.ExistenceErrors -cne "ENABLED" -or
        $Actual.Revocation -ne $true
    ) {
        throw "Cognito public client configuration differs."
    }

    Assert-PlatformStringSet -Actual @($Actual.Flows) `
        -Expected @("code") -Label "OAuth flows"

    Assert-PlatformStringSet -Actual @($Actual.Scopes) `
        -Expected @("openid") -Label "OAuth scopes"

    Assert-PlatformStringSet -Actual @($Actual.Providers) `
        -Expected @("COGNITO") -Label "Identity providers"

    Assert-PlatformStringSet -Actual @($Actual.Callbacks) `
        -Expected @("$($Config.frontendOrigin)/auth/callback") `
        -Label "Callback URLs"

    Assert-PlatformStringSet -Actual @($Actual.Logout) `
        -Expected @("$($Config.frontendOrigin)/") `
        -Label "Logout URLs"
}

function Invoke-PlatformAuthDeployment {
    param([object]$Config)

    Assert-PlatformConfig -Config $Config
    $state = Get-PlatformDeploymentState -Config $Config

    if (@($state.completedPhases) -cnotcontains "ComputeBootstrap") {
        throw "Complete Compute bootstrap before Auth."
    }

    Assert-PlatformAccount -Config $Config | Out-Null

    $poolName = $Config.resources.userPoolName

    $listedPools = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "cognito-idp", "list-user-pools",
        "--max-results", "60"
    )

    $matchingPools = @(
        $listedPools.UserPools | Where-Object { $_.Name -ceq $poolName }
    )

    if ($matchingPools.Count -gt 1) {
        throw "Multiple Cognito pools have the configured name."
    }

    $poolRecord = $state.resources.PSObject.Properties["UserPool"]

    if ($matchingPools.Count -eq 1) {
        if (
            $null -eq $poolRecord -or
            $poolRecord.Value.Id -cne $matchingPools[0].Id -or
            $poolRecord.Value.Name -cne $poolName
        ) {
            throw "Cognito pool exists without matching deployment state."
        }

        $poolId = $matchingPools[0].Id
    }
    else {
        $request = @{
            PoolName = $poolName
            UserPoolTier = "LITE"
            MfaConfiguration = "OFF"
            DeletionProtection = "INACTIVE"
            AdminCreateUserConfig = @{
                AllowAdminCreateUserOnly = $true
            }
            UserPoolTags = Get-PlatformTagMap -Config $Config
        }

        $requestPath = Write-PlatformJson `
            -RelativePath "requests/create-user-pool.json" `
            -Value $request

        $created = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "cognito-idp", "create-user-pool",
            "--cli-input-json", "file://$requestPath"
        )

        $poolId = $created.UserPool.Id

        if (
            [string]::IsNullOrWhiteSpace($poolId) -or
            -not $poolId.StartsWith("$($Config.region)_")
        ) {
            throw "Unexpected Cognito pool creation response."
        }

        Set-PlatformDeploymentResource -State $state -Key "UserPool" -Value (
            [PSCustomObject]@{
                Name = $poolName
                Id = $poolId
                Arn = $created.UserPool.Arn
                Issuer = "https://cognito-idp.$($Config.region).amazonaws.com/$poolId"
            }
        )
    }

    $expectedPoolArn = "arn:aws:cognito-idp:$($Config.region):$($Config.expectedAccountId):userpool/$poolId"

    $description = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "cognito-idp", "describe-user-pool",
        "--user-pool-id", $poolId
    )
    $pool = $description.UserPool

    if (
        $pool.Id -cne $poolId -or
        $pool.Arn -cne $expectedPoolArn -or
        $pool.Name -cne $poolName -or
        $pool.UserPoolTier -cne "LITE" -or
        $pool.MfaConfiguration -cne "OFF" -or
        $pool.DeletionProtection -cne "INACTIVE" -or
        $pool.AdminCreateUserConfig.AllowAdminCreateUserOnly -ne $true -or
        $pool.CustomDomain
    ) {
        throw "Cognito pool identity or configuration differs."
    }

    Assert-PlatformTagMap -Config $Config `
        -TagMap $pool.UserPoolTags -Resource $poolName

    Write-Host "[PASS] Cognito user pool."

    $clientName = $Config.resources.userPoolClientName
    $listedClients = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "cognito-idp", "list-user-pool-clients",
        "--user-pool-id", $poolId,
        "--max-results", "60"
    )

    $matchingClients = @(
        $listedClients.UserPoolClients | Where-Object {
            $_.ClientName -ceq $clientName
        }
    )

    if ($matchingClients.Count -gt 1) {
        throw "Multiple app clients have the configured name."
    }

    $clientRecord = $state.resources.PSObject.Properties["UserPoolClient"]

    if ($matchingClients.Count -eq 1) {
        if (
            $null -eq $clientRecord -or
            $clientRecord.Value.Id -cne $matchingClients[0].ClientId -or
            $clientRecord.Value.PoolId -cne $poolId -or
            $clientRecord.Value.Name -cne $clientName
        ) {
            throw "Cognito client exists without matching deployment state."
        }

        $clientId = $matchingClients[0].ClientId
    }
    else {
        $request = @{
            UserPoolId = $poolId
            ClientName = $clientName
            GenerateSecret = $false
            AllowedOAuthFlowsUserPoolClient = $true
            AllowedOAuthFlows = @("code")
            AllowedOAuthScopes = @("openid")
            SupportedIdentityProviders = @("COGNITO")
            CallbackURLs = @("$($Config.frontendOrigin)/auth/callback")
            LogoutURLs = @("$($Config.frontendOrigin)/")
            AccessTokenValidity = 15
            IdTokenValidity = 15
            RefreshTokenValidity = 1
            TokenValidityUnits = @{
                AccessToken = "minutes"
                IdToken = "minutes"
                RefreshToken = "days"
            }
            PreventUserExistenceErrors = "ENABLED"
            EnableTokenRevocation = $true
        }

        $requestPath = Write-PlatformJson `
            -RelativePath "requests/create-user-pool-client.json" `
            -Value $request

        $createdClient = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "cognito-idp", "create-user-pool-client",
            "--cli-input-json", "file://$requestPath",
            "--query", "UserPoolClient.{Id:ClientId,PoolId:UserPoolId}"
        )

        $clientId = $createdClient.Id

        if (
            [string]::IsNullOrWhiteSpace($clientId) -or
            $createdClient.PoolId -cne $poolId
        ) {
            throw "Unexpected app client creation response."
        }

        Set-PlatformDeploymentResource -State $state -Key "UserPoolClient" -Value (
            [PSCustomObject]@{
                Name = $clientName
                Id = $clientId
                PoolId = $poolId
                UiInitialized = $false
            }
        )
    }

    $client = Get-PlatformCognitoClient `
        -Config $Config -PoolId $poolId -ClientId $clientId

    Assert-PlatformCognitoClient -Config $Config `
        -PoolId $poolId -Actual $client

    Write-Host "[PASS] Cognito public OAuth client."

    $suffix = ($poolId -split "_")[-1].ToLowerInvariant()
    $domainName = "$($Config.resources.cognitoDomainPrefix)-$suffix"

    if ($domainName.Length -gt 63) {
        throw "Cognito domain prefix is too long."
    }

    if ($pool.Domain -and $pool.Domain -cne $domainName) {
        throw "Pool already uses a different domain."
    }

    $domainResponse = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
        "cognito-idp", "describe-user-pool-domain",
        "--domain", $domainName
    )
    $domain = $domainResponse.DomainDescription

    if ($domain.UserPoolId -and $domain.UserPoolId -cne $poolId) {
        throw "Cognito domain belongs to another pool."
    }

    if (-not $domain.UserPoolId) {
        Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "cognito-idp", "create-user-pool-domain",
            "--user-pool-id", $poolId,
            "--domain", $domainName,
            "--managed-login-version", "1"
        ) | Out-Null
    }

    Set-PlatformDeploymentResource -State $state -Key "CognitoDomain" -Value (
        [PSCustomObject]@{
            Name = $domainName
            PoolId = $poolId
            Url = "https://$domainName.auth.$($Config.region).amazoncognito.com"
        }
    )

    $domainReady = $false

    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        $domainResponse = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "cognito-idp", "describe-user-pool-domain",
            "--domain", $domainName
        )
        $domain = $domainResponse.DomainDescription

        if ($domain.UserPoolId -and $domain.UserPoolId -cne $poolId) {
            throw "Cognito domain association changed."
        }

        if ($domain.Status -ceq "FAILED") {
            throw "Cognito domain creation failed."
        }

        if (
            $domain.UserPoolId -ceq $poolId -and
            $domain.AWSAccountId -ceq $Config.expectedAccountId -and
            $domain.Status -ceq "ACTIVE" -and
            $domain.ManagedLoginVersion -eq 1
        ) {
            $domainReady = $true
            break
        }

        Start-Sleep -Seconds 3
    }

    if (-not $domainReady) {
        throw "Cognito domain readiness could not be confirmed."
    }

    # Initialize classic Hosted UI defaults for the public app client.
    # Do not reset customization on subsequent runs.
    $clientState = $state.resources.UserPoolClient

    if ($clientState.UiInitialized -ne $true) {
        $ui = Invoke-PlatformAwsJson -Config $Config -CommandArgs @(
            "cognito-idp", "set-ui-customization",
            "--user-pool-id", $poolId,
            "--client-id", $clientId
        )

        if (
            $ui.UICustomization.UserPoolId -cne $poolId -or
            $ui.UICustomization.ClientId -cne $clientId
        ) {
            throw "Hosted UI initialization could not be confirmed."
        }

        $clientState | Add-Member `
            -NotePropertyName "UiInitialized" `
            -NotePropertyValue $true -Force

        Set-PlatformDeploymentResource -State $state `
            -Key "UserPoolClient" -Value $clientState
    }

    Complete-PlatformDeploymentPhase -State $state -Phase "Auth"

    Write-Host "[PASS] Cognito classic Hosted UI domain."
    Write-Host "Auth infrastructure completed."
    Write-Host "Demo user creation, sign-in testing and Management API integration remain pending."
}