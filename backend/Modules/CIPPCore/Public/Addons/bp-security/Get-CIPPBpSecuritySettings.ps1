function Get-CIPPBpSecuritySettings {
    <#
    .SYNOPSIS
        The Business Premium security add-on's settings for this CIPP instance.

    .DESCRIPTION
        The settings defined in baseline.json (settings: support mailbox, Atera technicians), with the values
        saved in table AddonSettings (row bp-security / settings). Values live only in the instance, never in
        the add-on's files.

    .OUTPUTS
        Hashtable: one key per setting (blank when not saved), Saved, and Missing (the names of required
        settings that are still blank).

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Config)

    if (-not $Config) { $Config = Get-CIPPBpSecurityConfig }
    $Names = @($Config.Baseline.settings.PSObject.Properties.Name | Where-Object { $_ -ne '_comment' })

    $SavedValues = $null
    try {
        $Table = Get-CIPPTable -TableName 'AddonSettings'
        $Row = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'bp-security' and RowKey eq 'settings'" | Select-Object -First 1
        if ($Row.Settings) { $SavedValues = $Row.Settings | ConvertFrom-Json }
    } catch {
        Write-Information "Business Premium security settings couldn't be read: $($_.Exception.Message)"
    }

    $Settings = @{ Saved = [bool]$SavedValues }
    foreach ($Name in $Names) { $Settings[$Name] = "$($SavedValues.$Name)" }
    $Settings.Missing = @($Names | Where-Object { $Config.Baseline.settings.$_.required -and -not $Settings[$_] })
    $Settings
}
