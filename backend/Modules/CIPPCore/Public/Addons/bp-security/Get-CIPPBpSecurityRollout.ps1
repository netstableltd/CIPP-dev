function Get-CIPPBpSecurityRollout {
    <#
    .SYNOPSIS
        What Apply did for one tenant, and with -Set, records it. Table BpSecurityRollout, row <domain> / current.

    .DESCRIPTION
        Fields: baselineId, appliedAt, appliedBy, signedOffAt (of the answers applied), stages (what each stage
        changes), templates (the tenant's policy copies: id, name, GUID), groups (last result), tickets (task id
        to Atera ticket), lastRunAt. Lists are stored as JSON.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Domain,
        [hashtable]$Set
    )

    $Table = Get-CIPPTable -TableName 'BpSecurityRollout'
    $Safe = $Domain -replace "'", "''"
    $Lists = 'stages', 'templates', 'groups', 'tickets'
    $Fields = @('baselineId', 'appliedAt', 'appliedBy', 'signedOffAt', 'lastRunAt') + $Lists
    $Row = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$Safe' and RowKey eq 'current'" | Select-Object -First 1
    if ($Set) {
        $Entity = @{ PartitionKey = $Domain; RowKey = 'current' }
        foreach ($Name in $Fields) { if ($null -ne $Row.$Name) { $Entity[$Name] = $Row.$Name } }
        foreach ($Key in $Set.Keys) {
            $Entity[$Key] = if ($Key -in $Lists) { [string](ConvertTo-Json -InputObject $Set[$Key] -Depth 10 -Compress) } else { [string]$Set[$Key] }
        }
        Add-CIPPAzDataTableEntity @Table -Entity $Entity -Force
        $Row = [pscustomobject]$Entity
    }
    if (-not $Row -or -not $Row.baselineId) { return $null }
    $Out = [ordered]@{}
    foreach ($Name in 'baselineId', 'appliedAt', 'appliedBy', 'signedOffAt', 'lastRunAt') { $Out[$Name] = [string]$Row.$Name }
    foreach ($Name in $Lists) { $Out[$Name] = $(if ($Row.$Name) { $Row.$Name | ConvertFrom-Json -Depth 10 } else { $null }) }
    if (-not $Out.tickets) { $Out.tickets = [pscustomobject]@{} }
    [pscustomobject]$Out
}
