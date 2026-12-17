function Invoke-ListBpSecurityRollout {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.Read
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): the rollout for the tenant in tenantFilter. Blockers says what stops Apply; Preview is what Apply would build now (the stages and what each switches on, the policies, groups and warnings); Rollout is what was applied (when, by whom, the CIPP baseline, its stage for this tenant, the tickets raised) and Changed whether the plan differs from what was applied. Atera says whether the tenant is mapped to an Atera customer, for tickets. Reads only.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    try {
        if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') { return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Blockers = @('Pick one customer tenant first.') } }) }
        $In = Get-CIPPBpSecurityBuildInput -TenantFilter $TenantFilter
        $Rollout = Get-CIPPBpSecurityRollout -Domain $In.Domain
        $Stage = $null; $StageCount = $null; $BaselineFound = $false
        if ($Rollout) {
            $Baseline = Get-CIPPBaseline -ID $Rollout.baselineId
            if ($Baseline) {
                $BaselineFound = $true
                $StageCount = @($Baseline.stages).Count
                $StateTable = Get-CIPPTable -TableName 'BaselineRolloutState'
                $State = Get-CIPPAzDataTableEntity @StateTable -Filter "PartitionKey eq '$($Rollout.baselineId)' and RowKey eq '$($In.Tenant.customerId)'" | Select-Object -First 1
                $Stage = if ($State) { [int]$State.currentStage } else { 1 }
            }
        }
        $Tasks = @($In.Plan.tasks | ForEach-Object { $_ | Select-Object id, stage, title, assignee, estimateMinutes, @{ n = 'ticketId'; e = { if ($Rollout.tickets) { [string]$Rollout.tickets.($_.id) } } } })
        $Atera = $null
        try { $Atera = Get-CIPPBpSecurityAteraCustomer -Tenant $In.Tenant } catch { $Atera = $null }
        $Applied = if ($Rollout.stages) { ConvertTo-Json -InputObject $Rollout.stages -Depth 10 -Compress } else { '' }
        $Now = if ($In.Build) { ConvertTo-Json -InputObject $In.Build.stages -Depth 10 -Compress } else { '' }
        $Body = [ordered]@{
            Blockers      = @($In.Blockers)
            Preview       = $(if ($In.Build) { [ordered]@{ stages = $In.Build.stages; policies = @($In.Build.templates | Select-Object id, name, wave, pilot); groups = @($In.Plan.groups | Select-Object name, members); variables = $In.Plan.variables; warnings = @($In.Build.warnings) + @($In.Plan.warnings) } })
            Rollout       = $Rollout
            BaselineFound = $BaselineFound
            Stage         = $Stage
            StageCount    = $StageCount
            Changed       = [bool]($Rollout -and $Applied -ne $Now) -or [bool]($Rollout -and $In.Saved.signOff.at -and [string]$Rollout.signedOffAt -ne $(if ($In.Saved.signOff.at -is [datetime]) { $In.Saved.signOff.at.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { [string]$In.Saved.signOff.at }))
            Tasks         = $Tasks
            Atera         = $Atera
        }
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "The rollout couldn't be read: $($ErrorMessage.NormalizedError)" } })
    }
}
