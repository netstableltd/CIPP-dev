function Invoke-ListBpSecurityDiscovery {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.Read
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): the last discovery snapshot saved for the tenant in tenantFilter (Snapshot is null if discovery hasn't been run there).
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Snapshot = $null } })
    }
    try {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Snapshot = Get-CIPPBpSecuritySnapshot -TenantFilter $TenantFilter } })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "The snapshot couldn't be read: $($ErrorMessage.NormalizedError)" } })
    }
}
