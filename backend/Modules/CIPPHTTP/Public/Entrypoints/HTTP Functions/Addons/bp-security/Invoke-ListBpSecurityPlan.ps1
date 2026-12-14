function Invoke-ListBpSecurityPlan {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.Read
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): the plan for the tenant in tenantFilter, worked out from its saved questionnaire answers and discovery snapshot. Lists the Conditional Access policies, Intune templates, standards, groups and members, named locations, custom variables and tickets the add-on would create, with the answers behind each. Nothing is created or changed: this is a preview. Status says whether the answers are signed off.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    try {
        $Config = Get-CIPPBpSecurityConfig
        $Body = @{ Ready = $Config.Ready; Status = 'new'; Plan = $null; Problems = @() }
        if ($TenantFilter -and $TenantFilter -ne 'AllTenants') {
            $Snapshot = Get-CIPPBpSecuritySnapshot -TenantFilter $TenantFilter
            $Saved = Get-CIPPBpSecurityAnswers -TenantFilter $TenantFilter
            $Body.HasSnapshot = [bool]$Snapshot
            if ($Snapshot -and $Saved) {
                # Signed-off answers are used as they were signed off; a draft is tidied against the latest snapshot.
                $Answers = ConvertTo-CIPPBpSecurityAnswers -Questions $Config.Questions -Answers $Saved.answers -Snapshot $(if ($Saved.status -ne 'signedOff') { $Snapshot }) -DropHidden:($Saved.status -eq 'signedOff')
                $Tenant = Get-Tenants -TenantFilter $TenantFilter | Select-Object -First 1
                $Templates = if ($Config.Ready) { @(Get-CIPPBpSecurityTemplateEntity -Config $Config) } else { @() }
                $Body.Plan = ConvertTo-CIPPBpSecurityPlan -Config $Config -Answers $Answers -Snapshot $Snapshot -Settings (Get-CIPPBpSecuritySettings -Config $Config) -Templates $Templates -TenantName ([string]$Tenant.displayName)
                $Body.Status = $Saved.status
                $Body.SavedAt = $Saved.savedAt
                $Body.SignOff = $Saved.signOff
                $Body.Problems = @(Test-CIPPBpSecurityAnswers -Questions $Config.Questions -Answers $Answers -Snapshot $Snapshot)
            }
        }
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "The plan couldn't be worked out: $($ErrorMessage.NormalizedError)" } })
    }
}
