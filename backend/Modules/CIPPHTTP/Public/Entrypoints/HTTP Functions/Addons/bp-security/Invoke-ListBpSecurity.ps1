function Invoke-ListBpSecurity {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        CIPP.AppSettings.Read
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): the add-on's set-up state. Returns the baseline and questionnaire versions, the settings (Settings, with Definitions from baseline.json) and each NS-BP template's state in CIPP's template library (Templates: Kind, Name, TemplateId, Status Missing / UpToDate / Outdated / Conflict / Invalid). Reads only.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    try {
        $Config = Get-CIPPBpSecurityConfig
        $Definitions = [ordered]@{}
        foreach ($Property in $Config.Baseline.settings.PSObject.Properties | Where-Object { $_.Name -ne '_comment' }) {
            $Definitions[$Property.Name] = $Property.Value
        }
        $Body = @{
            Versions    = @{ Baseline = $Config.Baseline.version; Questions = $Config.Questions.version }
            Settings    = Get-CIPPBpSecuritySettings -Config $Config
            Definitions = $Definitions
            Templates   = @(Install-CIPPBpSecurityTemplate -Config $Config)
        }
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "The add-on's state couldn't be read: $($ErrorMessage.NormalizedError)" } })
    }
}
