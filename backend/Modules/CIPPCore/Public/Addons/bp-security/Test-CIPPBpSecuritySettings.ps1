function Test-CIPPBpSecuritySettings {
    <#
    .SYNOPSIS
        Checks settings sent from the Business Premium security page and returns the clean values.

    .DESCRIPTION
        Only the settings baseline.json defines are kept. Email settings must look like an email address;
        required ones can't be blank. Throws a message for the page when something is wrong.

    .OUTPUTS
        Ordered hashtable of setting name to trimmed value.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Settings,
        $Config
    )

    if (-not $Config) { $Config = Get-CIPPBpSecurityConfig -Raw }
    $Clean = [ordered]@{}
    foreach ($Property in $Config.Baseline.settings.PSObject.Properties | Where-Object { $_.Name -ne '_comment' }) {
        $Value = "$($Settings.($Property.Name))".Trim()
        $Label = $Property.Value.label
        if (-not $Value -and $Property.Value.required) { throw "$Label is needed." }
        if ($Value -and $Property.Value.type -eq 'email' -and $Value -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') {
            throw "$Label must be an email address."
        }
        $Clean[$Property.Name] = $Value
    }
    $Clean
}
