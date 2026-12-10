function Invoke-CIPPBpSecurityDiscovery {
    <#
    .SYNOPSIS
        Takes a discovery snapshot of a customer's tenant and saves it. Read-only in the tenant.

    .DESCRIPTION
        Reads the tenant (Get-CIPPBpSecurityDiscoveryData), builds the snapshot (ConvertTo-CIPPBpSecuritySnapshot)
        and saves it in table BpSecuritySnapshots (PartitionKey: the tenant's default domain, RowKey: latest),
        replacing the last one. Nothing in the tenant changes.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [string]$TakenBy,
        $Config
    )

    if (-not $Config) { $Config = Get-CIPPBpSecurityConfig }
    $Tenant = Get-Tenants -TenantFilter $TenantFilter | Select-Object -First 1
    if (-not $Tenant) { throw "Tenant '$TenantFilter' isn't one CIPP manages." }
    $Domain = [string]$Tenant.defaultDomainName

    $Data = Get-CIPPBpSecurityDiscoveryData -TenantFilter $Domain -Rules $Config.Baseline.discovery
    $Prefix = if ($Config.Ready) { [string]$Config.Prefix } else { '' }
    $SetupAccounts = @(([string](Get-CIPPBpSecuritySettings -Config $Config).setupAccounts) -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $Snapshot = ConvertTo-CIPPBpSecuritySnapshot -Data $Data -Rules $Config.Baseline.discovery -Prefix $Prefix -SetupAccounts $SetupAccounts
    $Snapshot | Add-Member -NotePropertyName tenant -NotePropertyValue $Domain -Force
    $Snapshot | Add-Member -NotePropertyName tenantName -NotePropertyValue ([string]$Tenant.displayName) -Force
    $Snapshot | Add-Member -NotePropertyName takenBy -NotePropertyValue $TakenBy -Force

    $Table = Get-CIPPTable -TableName 'BpSecuritySnapshots'
    Add-CIPPAzDataTableEntity @Table -Entity @{
        PartitionKey = $Domain
        RowKey       = 'latest'
        TakenAt      = $Snapshot.takenAt
        Snapshot     = [string]($Snapshot | ConvertTo-Json -Depth 10 -Compress)
    } -Force
    $Snapshot
}
