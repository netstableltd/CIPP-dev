function Get-CIPPBpSecurityDiscoveryData {
    <#
    .SYNOPSIS
        Reads what discovery needs from a customer's tenant. Read-only.

    .DESCRIPTION
        Most of it is CIPP's own cached tenant data (the reporting database CIPP fills on its schedule): users,
        MFA state, admin roles, mailboxes, devices, domains, security defaults, Conditional Access policies and
        the organisation. Two things CIPP doesn't cache are read live from Microsoft Graph: successful sign-ins
        from the sign-in log (Entra ID P1) and each user's manager. Anything that can't be read is listed in
        Problems; the rest still comes back.

    .OUTPUTS
        Hashtable: one key per cache type (arrays), Sources (per cache type: Count, UpdatedAt), SignIns,
        SignInsTruncated, Managers (user id -> manager), SkuNames (SKU id -> product name), Problems.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        $Rules
    )

    if (-not $Rules) { $Rules = (Get-CIPPBpSecurityConfig -Raw).Baseline.discovery }
    $Problems = [System.Collections.Generic.List[string]]::new()
    $Data = @{ Problems = $Problems; Sources = @{} }

    $Counts = @{}
    try {
        foreach ($Row in @(Get-CIPPDbItem -TenantFilter $TenantFilter -CountsOnly)) {
            if ($Row.RowKey) { $Counts[($Row.RowKey -replace '-Count$', '')] = $Row }
        }
    } catch {
        Write-Information "Discovery: CIPP's cache counts couldn't be read: $($_.Exception.Message)"
    }

    $CacheTypes = 'Users', 'MFAState', 'Roles', 'Mailboxes', 'ManagedDevices', 'Devices', 'Domains', 'SecurityDefaults', 'ConditionalAccessPolicies', 'Organization'
    foreach ($Type in $CacheTypes) {
        try {
            $Data[$Type] = @(New-CIPPDbRequest -TenantFilter $TenantFilter -Type $Type | Where-Object { $_ })
        } catch {
            $Data[$Type] = @()
            $Problems.Add("CIPP's cached $Type couldn't be read: $($_.Exception.Message)")
        }
        $Data.Sources[$Type] = @{ Count = $Data[$Type].Count; UpdatedAt = $Counts[$Type].Timestamp }
    }

    # Product names for licences, from CIPP's own conversion table.
    $Data.SkuNames = @{}
    try {
        $Csv = Join-Path $env:CIPPRootPath 'Config/ConversionTable.csv'
        foreach ($Row in [System.IO.File]::ReadAllText($Csv) | ConvertFrom-Csv) { $Data.SkuNames[[string]$Row.GUID] = $Row.Product_Display_Name }
    } catch {
        Write-Information "Discovery: licence names couldn't be read: $($_.Exception.Message)"
    }

    # Live: successful sign-ins over the last signInDays days, a page at a time so a busy tenant can't run on.
    $SignIns = [System.Collections.Generic.List[object]]::new()
    $Data.SignInsTruncated = $false
    try {
        $Since = (Get-Date).ToUniversalTime().AddDays(-[int]$Rules.signInDays).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $Uri = "https://graph.microsoft.com/v1.0/auditLogs/signIns?`$filter=createdDateTime ge $Since and status/errorCode eq 0&`$top=999"
        $Pages = 0
        while ($Uri) {
            $Page = New-GraphGetRequest -uri $Uri -tenantid $TenantFilter -noPagination $true -SkipValueExtraction
            foreach ($S in @($Page.value)) {
                $SignIns.Add([pscustomobject]@{
                        createdDateTime   = $S.createdDateTime
                        userPrincipalName = $S.userPrincipalName
                        ipAddress         = $S.ipAddress
                        clientAppUsed     = $S.clientAppUsed
                        city              = $S.location.city
                        country           = $S.location.countryOrRegion
                    })
            }
            $Uri = $Page.'@odata.nextLink'
            $Pages++
            if ($Uri -and $Pages -ge [int]$Rules.maxSignInPages) { $Data.SignInsTruncated = $true; $Uri = $null }
        }
    } catch {
        $Problems.Add("The sign-in log couldn't be read (it needs Entra ID P1): $($_.Exception.Message)")
    }
    $Data.SignIns = $SignIns.ToArray()

    # Live: managers.
    $Data.Managers = @{}
    try {
        $Uri = 'https://graph.microsoft.com/v1.0/users?$select=id&$expand=manager($select=id,displayName,userPrincipalName)&$top=999'
        foreach ($U in @(New-GraphGetRequest -uri $Uri -tenantid $TenantFilter)) {
            if ($U.manager.userPrincipalName) { $Data.Managers[[string]$U.id] = @{ displayName = $U.manager.displayName; userPrincipalName = $U.manager.userPrincipalName } }
        }
    } catch {
        $Problems.Add("Managers couldn't be read: $($_.Exception.Message)")
    }

    $Data
}
