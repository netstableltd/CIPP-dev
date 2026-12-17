function Get-CIPPBpSecurityAteraCustomer {
    <#
    .SYNOPSIS
        The Atera customer a tenant is mapped to in CIPP (Integrations > Atera > Tenant Mapping), or $null.

    .OUTPUTS
        PSCustomObject: id, name. $null when the tenant isn't mapped.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Tenant)

    $Mapping = @(Get-ExtensionMapping -Extension 'Atera' | Where-Object { $_.RowKey -eq [string]$Tenant.customerId }) | Select-Object -First 1
    if (-not $Mapping -or -not $Mapping.IntegrationId -or [string]$Mapping.IntegrationId -eq '-1') { return $null }
    [pscustomobject]@{ id = [string]$Mapping.IntegrationId; name = [string]$Mapping.IntegrationName }
}
