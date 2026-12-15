function Set-CIPPBpSecurityPortalConsent {
    <#
    .SYNOPSIS
        Gives admin consent in a customer tenant for the customer portal's sign-in app, for sign-in only.

    .DESCRIPTION
        Adds the portal's sign-in app to the tenant (its service principal) if it isn't there, and gives
        tenant-wide admin consent for Microsoft Graph openid, profile and email: the portal learns who signed in
        (name, email, tenant), nothing else. An existing grant keeps its other scopes; missing ones are added.
        After this the customer's staff sign in without a consent prompt, even when users can't consent to apps
        themselves. Changes the tenant: run it only when inviting the customer.

    .OUTPUTS
        PSCustomObject: Changed (bool) and Message.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [Parameter(Mandatory = $true)][string]$AppId
    )

    if ($AppId -notmatch '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$') { throw "'$AppId' isn't an app (client) ID." }
    $Graph = 'https://graph.microsoft.com/v1.0'
    $Scopes = @('openid', 'profile', 'email')
    $Done = [System.Collections.Generic.List[string]]::new()

    $Sp = @(New-GraphGetRequest -uri "$Graph/servicePrincipals?`$filter=appId eq '$AppId'&`$select=id,displayName" -tenantid $TenantFilter) | Select-Object -First 1
    if (-not $Sp.id) {
        $Sp = New-GraphPOSTRequest -uri "$Graph/servicePrincipals" -tenantid $TenantFilter -type POST -body (@{ appId = $AppId } | ConvertTo-Json -Compress) -contentType 'application/json'
        $Done.Add('added the portal sign-in app')
    }
    $GraphSp = @(New-GraphGetRequest -uri "$Graph/servicePrincipals?`$filter=appId eq '00000003-0000-0000-c000-000000000000'&`$select=id" -tenantid $TenantFilter) | Select-Object -First 1
    if (-not $GraphSp.id) { throw "Microsoft Graph wasn't found in the tenant." }
    $Grant = @(New-GraphGetRequest -uri "$Graph/oauth2PermissionGrants?`$filter=clientId eq '$($Sp.id)'" -tenantid $TenantFilter |
            Where-Object { $_.resourceId -eq $GraphSp.id -and $_.consentType -eq 'AllPrincipals' }) | Select-Object -First 1
    if (-not $Grant) {
        $Body = @{ clientId = $Sp.id; consentType = 'AllPrincipals'; resourceId = $GraphSp.id; scope = ($Scopes -join ' ') } | ConvertTo-Json -Compress
        $null = New-GraphPOSTRequest -uri "$Graph/oauth2PermissionGrants" -tenantid $TenantFilter -type POST -body $Body -contentType 'application/json'
        $Done.Add('gave admin consent for sign-in (name and email only)')
    } else {
        $Current = @("$($Grant.scope)" -split '\s+' | Where-Object { $_ })
        $Missing = @($Scopes | Where-Object { $_ -notin $Current })
        if ($Missing.Count) {
            $Body = @{ scope = (@($Current) + $Missing) -join ' ' } | ConvertTo-Json -Compress
            $null = New-GraphPOSTRequest -uri "$Graph/oauth2PermissionGrants/$($Grant.id)" -tenantid $TenantFilter -type PATCH -body $Body -contentType 'application/json'
            $Done.Add("added $($Missing -join ', ') to the admin consent")
        }
    }
    [pscustomobject]@{
        Changed = [bool]$Done.Count
        Message = if ($Done.Count) { "Customer portal: $($Done -join ', ')." } else { 'Customer portal: sign-in already had admin consent.' }
    }
}
