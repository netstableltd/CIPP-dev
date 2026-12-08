function Get-CIPPBpSecurityVariables {
    <#
    .SYNOPSIS
        The CIPP Custom Variables the Business Premium security add-on names everything with.

    .DESCRIPTION
        Reads the variables baseline.json lists (BP_BusinessName, BP_ShortName) from CIPP's Custom Variables
        for all tenants (table CippReplacemap, PartitionKey AllTenants), and checks each is set and matches
        its pattern. A tenant's own value is not used: the template library holds one set of names.

    .OUTPUTS
        PSCustomObject: Values (hashtable of variable name to value, blank when not set), Problems (one
        message per variable that is missing or wrong) and Ready (no problems).

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        # From Get-CIPPBpSecurityConfig -Raw; read when not given.
        $Config
    )

    if (-not $Config) { $Config = Get-CIPPBpSecurityConfig -Raw }
    $Definitions = $Config.Baseline.variables.PSObject.Properties | Where-Object { $_.Name -ne '_comment' }
    $Rows = @()
    try {
        $Table = Get-CIPPTable -TableName 'CippReplacemap'
        $Rows = @(Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'AllTenants'")
    } catch {
        Write-Information "CIPP's custom variables couldn't be read: $($_.Exception.Message)"
    }

    $Values = @{}
    $Problems = [System.Collections.Generic.List[string]]::new()
    foreach ($Definition in $Definitions) {
        $Row = $Rows | Where-Object { $_.RowKey -eq $Definition.Name } | Select-Object -First 1
        $Value = "$($Row.Value)".Trim()
        $Values[$Definition.Name] = $Value
        if (-not $Value) {
            if ($Definition.Value.required) { $Problems.Add("$($Definition.Value.label) (%$($Definition.Name)%) is not set.") }
        } elseif ($Definition.Value.pattern -and $Value -notmatch $Definition.Value.pattern) {
            $Problems.Add("$($Definition.Value.label) (%$($Definition.Name)%) $($Definition.Value.patternMessage).")
        }
    }
    [pscustomobject]@{
        Values   = $Values
        Problems = @($Problems)
        Ready    = $Problems.Count -eq 0
    }
}
