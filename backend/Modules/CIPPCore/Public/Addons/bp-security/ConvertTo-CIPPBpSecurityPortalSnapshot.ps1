function ConvertTo-CIPPBpSecurityPortalSnapshot {
    <#
    .SYNOPSIS
        The part of a discovery snapshot the customer portal needs: what the questions show and pre-fill.

    .DESCRIPTION
        Pure. Keeps the people, admins, sign-in locations, older sign-ins, devices and forwarding the questions are
        about, and drops what is only for you (flags, the ready check, where the data came from). The portal deletes
        it 30 days after sign-off.

    .OUTPUTS
        PSCustomObject, or nothing without a snapshot.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Snapshot)

    if (-not $Snapshot) { return }
    $Keep = 'schema', 'takenAt', 'signInDays', 'primaryContact', 'users', 'mfaMethods', 'admins', 'signInIps', 'signInCountries',
    'legacySignIns', 'devices', 'externalForwards'
    $Out = [ordered]@{}
    foreach ($Name in $Keep) {
        $Value = if ($Snapshot -is [System.Collections.IDictionary]) { $Snapshot[$Name] } else { $Snapshot.$Name }
        # ConvertFrom-Json reads the time as a date: send it as the text discovery saved.
        if ($Value -is [datetime]) { $Value = $Value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
        if ($null -ne $Value) { $Out[$Name] = $Value }
    }
    [pscustomobject]$Out
}
