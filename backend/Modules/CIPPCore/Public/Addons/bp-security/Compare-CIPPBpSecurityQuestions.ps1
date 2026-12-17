function Compare-CIPPBpSecurityQuestions {
    <#
    .SYNOPSIS
        Which questions were added, changed or removed since a round was signed off.

    .DESCRIPTION
        Pure: no calls out. Previous is the fingerprint kept with the round (Get-CIPPBpSecurityQuestionFingerprint,
        possibly read back from JSON); Questions are today's questions.

    .OUTPUTS
        PSCustomObject: added, changed, removed (each a list of @{ id; text }) and Count (all three together).

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Previous,
        [Parameter(Mandatory = $true)]$Questions
    )

    $Before = @{}
    if ($Previous -is [System.Collections.IDictionary]) {
        foreach ($Key in $Previous.Keys) { $Before[[string]$Key] = $Previous[$Key] }
    } else {
        foreach ($P in $Previous.PSObject.Properties) { $Before[[string]$P.Name] = $P.Value }
    }
    $Now = Get-CIPPBpSecurityQuestionFingerprint -Questions $Questions

    $Added = [System.Collections.Generic.List[object]]::new()
    $Changed = [System.Collections.Generic.List[object]]::new()
    $Removed = [System.Collections.Generic.List[object]]::new()
    foreach ($Id in $Now.Keys) {
        if (-not $Before.ContainsKey($Id)) { $Added.Add(@{ id = $Id; text = $Now[$Id].text }) }
        elseif ([string]$Before[$Id].hash -ne [string]$Now[$Id].hash) { $Changed.Add(@{ id = $Id; text = $Now[$Id].text }) }
    }
    foreach ($Id in $Before.Keys) {
        if (-not $Now.Contains($Id)) { $Removed.Add(@{ id = $Id; text = [string]$Before[$Id].text }) }
    }
    [pscustomobject]@{
        added   = @($Added)
        changed = @($Changed)
        removed = @($Removed)
        Count   = $Added.Count + $Changed.Count + $Removed.Count
    }
}
