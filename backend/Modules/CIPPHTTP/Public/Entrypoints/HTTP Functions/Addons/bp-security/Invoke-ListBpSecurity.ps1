function Invoke-ListBpSecurity {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        CIPP.AppSettings.Read
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): the add-on's set-up state. Returns the baseline and questionnaire versions; the CIPP Custom Variables it uses (Variables: name, label, help, pattern, value for all tenants, and a suggested business name from CIPP's partner tenant while none is set), whether they are ready and what they give (Ready, Problems, Prefix); its own settings (Settings, with Definitions from baseline.json); and each template's state in CIPP's template library (Templates: Kind, Name, TemplateId, Status Missing / UpToDate / Outdated / Conflict / Invalid). Reads only.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    try {
        $Raw = Get-CIPPBpSecurityConfig -Raw
        $Found = Get-CIPPBpSecurityVariables -Config $Raw
        $Config = Get-CIPPBpSecurityConfig -Variables $Found

        $Variables = foreach ($Property in $Raw.Baseline.variables.PSObject.Properties | Where-Object { $_.Name -ne '_comment' }) {
            $Suggested = ''
            if ($Property.Value.suggest -eq 'partnerTenantName' -and -not $Found.Values[$Property.Name]) {
                try { $Suggested = "$((Get-CippPartnerTenantInfo).orgName)" } catch {
                    Write-Information "The partner tenant's name couldn't be read: $($_.Exception.Message)"
                }
            }
            [pscustomobject]@{
                Name           = $Property.Name
                Label          = $Property.Value.label
                Help           = $Property.Value.help
                Description    = $Property.Value.description
                Required       = [bool]$Property.Value.required
                Pattern        = $Property.Value.pattern
                PatternMessage = $Property.Value.patternMessage
                Value          = $Found.Values[$Property.Name]
                Suggested      = $Suggested
            }
        }
        $Definitions = [ordered]@{}
        foreach ($Property in $Raw.Baseline.settings.PSObject.Properties | Where-Object { $_.Name -ne '_comment' }) {
            $Definitions[$Property.Name] = $Property.Value
        }
        $Body = @{
            Versions    = @{ Baseline = $Config.Baseline.version; Questions = $Config.Questions.version }
            Variables   = @($Variables)
            Ready       = $Config.Ready
            Problems    = @($Config.Problems)
            Prefix      = $Config.Prefix
            Settings    = Get-CIPPBpSecuritySettings -Config $Raw
            Definitions = $Definitions
            Templates   = @(Install-CIPPBpSecurityTemplate -Config $Config)
        }
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "The add-on's state couldn't be read: $($ErrorMessage.NormalizedError)" } })
    }
}
