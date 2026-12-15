function Get-CIPPBpSecurityPortalLink {
    <#
    .SYNOPSIS
        A tenant's customer portal engagement as CIPP recorded it, or nothing if the customer wasn't invited.

    .DESCRIPTION
        Reads table BpSecurityPortal (PartitionKey: the tenant's default domain, RowKey: current). Save one with
        -Set: the engagement ID, when and by whom the customer was invited, and the snapshot time the portal has.

    .OUTPUTS
        PSCustomObject: engagementId, tenantId, invitedAt, invitedBy, snapshotTakenAt, status (open or closed).

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Domain,
        [hashtable]$Set
    )

    $Table = Get-CIPPTable -TableName 'BpSecurityPortal'
    if ($Set) {
        $Entity = @{ PartitionKey = $Domain; RowKey = 'current' }
        foreach ($Key in 'engagementId', 'tenantId', 'invitedAt', 'invitedBy', 'snapshotTakenAt', 'status') { $Entity[$Key] = [string]$Set[$Key] }
        Add-CIPPAzDataTableEntity @Table -Entity $Entity -Force
    }
    $Safe = $Domain -replace "'", "''"
    $Row = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$Safe' and RowKey eq 'current'" | Select-Object -First 1
    if (-not $Row -or -not $Row.engagementId) { return $null }
    [pscustomobject]@{
        engagementId    = [string]$Row.engagementId
        tenantId        = [string]$Row.tenantId
        invitedAt       = [string]$Row.invitedAt
        invitedBy       = [string]$Row.invitedBy
        snapshotTakenAt = [string]$Row.snapshotTakenAt
        status          = [string]$Row.status
    }
}
