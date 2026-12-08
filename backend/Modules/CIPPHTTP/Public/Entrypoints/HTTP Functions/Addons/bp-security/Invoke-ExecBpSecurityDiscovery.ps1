function Invoke-ExecBpSecurityDiscovery {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.ReadWrite
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): discovery. Takes a read-only snapshot of the tenant in tenantFilter (users, MFA, admins, sign-in locations, older sign-ins, devices, forwarding, licences, security defaults and Conditional Access) from CIPP's cached tenant data plus the live sign-in log and managers, saves it as the tenant's latest snapshot and returns it. Nothing in the tenant changes.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $TenantFilter = $Request.Body.tenantFilter ?? $Request.Query.tenantFilter
    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Pick one customer tenant first.' } })
    }
    try {
        $User = ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Request.Headers.'x-ms-client-principal')) | ConvertFrom-Json -ErrorAction SilentlyContinue).userDetails
    } catch { $User = $null }
    try {
        $Snapshot = Invoke-CIPPBpSecurityDiscovery -TenantFilter $TenantFilter -TakenBy $User
        $Warnings = @($Snapshot.flags | Where-Object level -EQ 'warning').Count
        $Errors = @($Snapshot.flags | Where-Object level -EQ 'error')
        $Message = "Discovery done: $(@($Snapshot.users).Count) accounts, $Warnings things to raise with the customer."
        if ($Errors) { $Message += " Some of it couldn't be read: $(($Errors.text) -join ' ')" }
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Message -Sev $(if ($Errors) { 'Warning' } else { 'Info' })
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Results = $Message; Snapshot = $Snapshot } })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message "Business Premium security discovery failed: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "Discovery didn't work: $($ErrorMessage.NormalizedError)" } })
    }
}
