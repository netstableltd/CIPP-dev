function Invoke-ExecBpSecuritySetup {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        CIPP.AppSettings.ReadWrite
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): set-up. Action InstallTemplates loads the add-on's group, Conditional Access and Intune templates into CIPP's template library (new and changed ones only; templates the add-on didn't write are never touched, and no tenant changes). InstallTemplates needs the CIPP Custom Variables %BP_BusinessName% and %BP_ShortName% set for all tenants first, as they go in every template (they are saved through CIPP's own ExecCippReplacemap). Action SaveSettings saves Settings (support mailbox, technicians) in table AddonSettings. Action PortalInfo reads the app IDs the customer portal at Url publishes (Url/api/portal/about) and returns them for the page to fill in; nothing is saved.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    try {
        switch ($Request.Body.Action) {
            'InstallTemplates' {
                $Config = Get-CIPPBpSecurityConfig
                if (-not $Config.Ready) {
                    return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "Set the add-on's CIPP variables first: they go in every template name. $($Config.Problems -join ' ')" } })
                }
                $Results = @(Install-CIPPBpSecurityTemplate -Install -Config $Config)
                $Created = @($Results | Where-Object Action -EQ 'Created').Count
                $Updated = @($Results | Where-Object Action -EQ 'Updated').Count
                $Skipped = @($Results | Where-Object Action -EQ 'Skipped')
                $Message = "$($Config.Prefix) templates: $Created added, $Updated updated, $(@($Results | Where-Object Status -EQ 'UpToDate').Count) already up to date."
                if ($Skipped) { $Message += " Not loaded: $(($Skipped | ForEach-Object { "$($_.Name) ($($_.Status))" }) -join ', ')." }
                Write-LogMessage -headers $Request.Headers -API $APIName -tenant 'Global' -message $Message -Sev $(if ($Skipped) { 'Warning' } else { 'Info' })
                return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Results = $Message; Templates = $Results } })
            }
            'SaveSettings' {
                try { $Clean = Test-CIPPBpSecuritySettings -Settings $Request.Body.Settings } catch {
                    return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $_.Exception.Message } })
                }
                $Table = Get-CIPPTable -TableName 'AddonSettings'
                Add-CIPPAzDataTableEntity @Table -Entity @{ PartitionKey = 'bp-security'; RowKey = 'settings'; Settings = [string]($Clean | ConvertTo-Json -Compress) } -Force
                Write-LogMessage -headers $Request.Headers -API $APIName -tenant 'Global' -message 'Saved the Business Premium security settings.' -Sev 'Info'
                return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Results = 'Settings saved.' } })
            }
            'PortalInfo' {
                $Url = ([string]$Request.Body.Url).Trim().TrimEnd('/')
                if ($Url -notmatch '^https://[A-Za-z0-9.-]+(:\d+)?$') {
                    return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Type the portal address first, like https://questions.example.com.' } })
                }
                try {
                    $About = Invoke-RestMethod -Uri "$Url/api/portal/about" -Method GET -TimeoutSec 20 -Headers @{ Accept = 'application/json' }
                } catch {
                    return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadGateway; Body = @{ Results = "Couldn't read $Url/api/portal/about: $($_.Exception.Message). Check the address, or fill in the IDs by hand." } })
                }
                $Guid = '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$'
                $SignIn = if ([string]$About.signInAppId -match $Guid) { [string]$About.signInAppId }
                $Api = if ([string]$About.apiAppId -match $Guid) { [string]$About.apiAppId }
                $Missing = @(if (-not $SignIn) { 'the sign-in app ID' }; if (-not $Api) { 'the API app ID' })
                $Message = if ($Missing.Count) { "The portal didn't give $($Missing -join ' or '): fill it in by hand." } else { 'Filled in the app IDs from the portal. Save the settings to keep them.' }
                return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Results = $Message; portalSignInAppId = $SignIn; portalApiAppId = $Api } })
            }
            default {
                return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Action must be InstallTemplates, SaveSettings or PortalInfo.' } })
            }
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant 'Global' -message "Business Premium security set-up failed: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "That didn't work: $($ErrorMessage.NormalizedError)" } })
    }
}
