function Get-CIPPBpSecurityImpact {
    <#
    .SYNOPSIS
        Who the policies a wave switches on would have affected, from the sign-in log while they were report-only.

    .DESCRIPTION
        Reads the tenant's sign-ins for the last few days (read only) and, for each named policy, counts the
        sign-ins where the report-only result was:
        - reportOnlyFailure: the policy would have blocked the sign-in;
        - reportOnlyInterrupted: it would have asked for something more (MFA, a compliant device).
        Grouped by person and app, so you can fix or exclude them before switching the wave on.
        Read with ConvertTo-CIPPBpSecurityImpact (pure), which does the counting.

    .PARAMETER TenantFilter
        The customer's default domain.

    .PARAMETER PolicyNames
        The display names of the policies the wave switches on.

    .PARAMETER Days
        How far back to read (default 7).

    .PARAMETER MaxSignIns
        Stop reading after this many sign-ins (default 20000), so a big tenant doesn't take forever.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [Parameter(Mandatory = $true)][string[]]$PolicyNames,
        [int]$Days = 7,
        [int]$MaxSignIns = 20000
    )

    $Since = (Get-Date).ToUniversalTime().AddDays(-$Days).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $Uri = "https://graph.microsoft.com/v1.0/auditLogs/signIns?`$filter=createdDateTime ge $Since&`$select=userPrincipalName,userDisplayName,appDisplayName,createdDateTime,appliedConditionalAccessPolicies&`$top=999"
    $SignIns = [System.Collections.Generic.List[object]]::new()
    $Truncated = $false
    do {
        $Body = New-GraphGetRequest -uri $Uri -tenantid $TenantFilter -noPagination $true -SkipValueExtraction
        foreach ($S in @($Body.value)) { $SignIns.Add($S) }
        $Uri = $Body.'@odata.nextLink'
        if ($SignIns.Count -ge $MaxSignIns -and $Uri) { $Truncated = $true; break }
    } while ($Uri)

    $Result = ConvertTo-CIPPBpSecurityImpact -SignIns $SignIns -PolicyNames $PolicyNames
    $Result | Add-Member -NotePropertyName days -NotePropertyValue $Days
    $Result | Add-Member -NotePropertyName signIns -NotePropertyValue $SignIns.Count
    $Result | Add-Member -NotePropertyName truncated -NotePropertyValue $Truncated
    $Result
}
