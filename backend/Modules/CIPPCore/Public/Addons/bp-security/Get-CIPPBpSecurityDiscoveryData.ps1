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

    # Live: successful sign-ins over the last signInDays days. One request per day, sent in Graph batches, as
    # CIPP's own policy impact check does: a single request for the whole window times out on a busy tenant.
    $SignIns = [System.Collections.Generic.List[object]]::new()
    $Data.SignInsTruncated = $false
    try {
        $Iso = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        $Select = 'createdDateTime,userPrincipalName,ipAddress,clientAppUsed,location'
        $End = (Get-Date).ToUniversalTime()
        $Start = $End.AddDays(-[int]$Rules.signInDays)
        $Requests = [System.Collections.Generic.List[object]]::new()
        $SliceEnd = $End
        while ($SliceEnd -gt $Start) {
            $SliceStart = $SliceEnd.AddDays(-1)
            if ($SliceStart -lt $Start) { $SliceStart = $Start }
            $Filter = "createdDateTime ge $($SliceStart.ToString($Iso)) and createdDateTime lt $($SliceEnd.ToString($Iso)) and status/errorCode eq 0"
            $Requests.Add(@{ id = [string]$Requests.Count; method = 'GET'; url = ('/auditLogs/signIns?$top=999&$select={0}&$filter={1}' -f $Select, [System.Uri]::EscapeDataString($Filter)) })
            $SliceEnd = $SliceStart
        }
        $Failed = [System.Collections.Generic.List[string]]::new()
        foreach ($Response in @(New-GraphBulkRequest -Requests $Requests.ToArray() -tenantid $TenantFilter -Version 'beta')) {
            if (($Response.status -as [int]) -ge 400) {
                $Failed.Add([string]($Response.body.error.message ?? $Response.body.error.code ?? "status $($Response.status)"))
                continue
            }
            if ($Response.PagingIncomplete) { $Data.SignInsTruncated = $true }
            foreach ($S in @($Response.body.value)) {
                if ($null -eq $S) { continue }
                $SignIns.Add([pscustomobject]@{
                        createdDateTime   = $S.createdDateTime
                        userPrincipalName = $S.userPrincipalName
                        ipAddress         = $S.ipAddress
                        clientAppUsed     = $S.clientAppUsed
                        city              = $S.location.city
                        country           = $S.location.countryOrRegion
                    })
            }
        }
        if ($Failed.Count) {
            if ($Failed.Count -eq $Requests.Count) { throw ($Failed[0]) }
            $Data.SignInsTruncated = $true
            Write-Information "Discovery: $($Failed.Count) of $($Requests.Count) days of sign-ins couldn't be read: $($Failed[0])"
        }
    } catch {
        $Why = "$($_.Exception.Message)"
        $Hint = if ($Why -match 'premium|licen[cs]e') { ' It needs Entra ID P1.' } else { '' }
        $Problems.Add("The sign-in log couldn't be read.$Hint $Why")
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
