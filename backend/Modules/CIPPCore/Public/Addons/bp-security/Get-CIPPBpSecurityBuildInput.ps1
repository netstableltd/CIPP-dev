function Get-CIPPBpSecurityBuildInput {
    <#
    .SYNOPSIS
        Reads everything Apply needs for one tenant and works out the plan and the build.

    .DESCRIPTION
        Reads only. Gives the tenant, the saved answers, the plan (ConvertTo-CIPPBpSecurityPlan, from signed-off
        answers as they were signed off) and the build (ConvertTo-CIPPBpSecurityBuild), and Blockers: what stops
        Apply (answers not signed off, no discovery, the add-on's templates not loaded or out of date).

    .OUTPUTS
        PSCustomObject: Tenant, Domain, Config, Saved, Plan, Build, Blockers.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$TenantFilter)

    $Tenant = Get-Tenants -TenantFilter $TenantFilter | Select-Object -First 1
    if (-not $Tenant) { throw "Tenant '$TenantFilter' isn't one CIPP manages." }
    $Domain = [string]$Tenant.defaultDomainName
    $Config = Get-CIPPBpSecurityConfig
    $Saved = Get-CIPPBpSecurityAnswers -TenantFilter $Domain
    $Snapshot = Get-CIPPBpSecuritySnapshot -TenantFilter $Domain
    $Blockers = [System.Collections.Generic.List[string]]::new()
    if (-not $Config.Ready) { $Blockers.Add("Set the add-on's CIPP variables on the Set-up tab first.") }
    if (-not $Snapshot) { $Blockers.Add('Run discovery for this tenant first.') }
    if ($Saved.status -ne 'signedOff') { $Blockers.Add('The answers need signing off first (Questionnaire tab, or copy them in from the Customer portal tab).') }

    $Plan = $null; $Build = $null
    if ($Config.Ready -and $Snapshot -and $Saved) {
        $Answers = ConvertTo-CIPPBpSecurityAnswers -Questions $Config.Questions -Answers $Saved.answers -Snapshot $(if ($Saved.status -ne 'signedOff') { $Snapshot }) -DropHidden:($Saved.status -eq 'signedOff')
        $Templates = @(Get-CIPPBpSecurityTemplateEntity -Config $Config)
        $Plan = ConvertTo-CIPPBpSecurityPlan -Config $Config -Answers $Answers -Snapshot $Snapshot -Settings (Get-CIPPBpSecuritySettings -Config $Config) -Templates $Templates -TenantName ([string]$Tenant.displayName)

        $NotLoaded = @(Install-CIPPBpSecurityTemplate -Config $Config | Where-Object { $_.Status -ne 'UpToDate' })
        if ($NotLoaded.Count) { $Blockers.Add("$($NotLoaded.Count) of the add-on's templates aren't loaded or are out of date. Load them on the Set-up tab first.") }

        $CaTemplates = @{}
        foreach ($T in @($Templates | Where-Object Kind -EQ 'ConditionalAccess')) { $CaTemplates[[string]$T.TemplateId] = [string]$T.Entity.JSON }
        $Catalogue = @{}
        foreach ($D in @(Get-CIPPBaselineDefinition | Where-Object { $_.name })) { $Catalogue[[string]$D.name] = $D.variables }
        $Build = ConvertTo-CIPPBpSecurityBuild -Plan $Plan -CaTemplates $CaTemplates -Catalogue $Catalogue -Definitions $Config.Baseline.conditionalAccess -Tenant $Tenant
    }
    [pscustomobject]@{
        Tenant   = $Tenant
        Domain   = $Domain
        Config   = $Config
        Saved    = $Saved
        Plan     = $Plan
        Build    = $Build
        Blockers = @($Blockers)
    }
}
