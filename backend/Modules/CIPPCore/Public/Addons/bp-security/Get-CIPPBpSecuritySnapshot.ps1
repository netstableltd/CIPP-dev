function Get-CIPPBpSecuritySnapshot {
    <#
    .SYNOPSIS
        The last discovery snapshot saved for a tenant, or nothing if discovery hasn't been run.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$TenantFilter)

    $Domain = [string](Get-Tenants -TenantFilter $TenantFilter | Select-Object -First 1).defaultDomainName
    if (-not $Domain) { return $null }
    $Table = Get-CIPPTable -TableName 'BpSecuritySnapshots'
    $Safe = $Domain -replace "'", "''"
    $Row = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$Safe' and RowKey eq 'latest'" | Select-Object -First 1
    if ($Row.Snapshot) { $Row.Snapshot | ConvertFrom-Json -Depth 10 } else { $null }
}
