function Get-CIPPBpSecurityConfig {
    <#
    .SYNOPSIS
        The Business Premium security add-on's files: the baseline and the questionnaire.

    .DESCRIPTION
        Reads Config/Addons/bp-security/baseline.json and questions.json. Template files named in the
        baseline (ca01-*.json, intune-*.json) sit in the same folder; Path is that folder.

        The files name no business. They use CIPP Custom Variables instead (%BP_BusinessName%, and
        %BP_ShortName%-BP at the start of every policy and group name), filled in here from the values set for
        all tenants (Get-CIPPBpSecurityVariables). Read-CIPPBpSecurityFile does the same for the template files.
        Until both variables are set, Ready is false and the files are returned as they are, so the page shows
        the variable names.

    .OUTPUTS
        PSCustomObject: Baseline, Questions, Path, Variables (name to value, or $null when not Ready), Ready,
        Prefix (what every policy and group name starts with) and Problems.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        # From Get-CIPPBpSecurityVariables; read when not given.
        $Variables,
        # Leave the variables as they are (used to read the definitions).
        [switch]$Raw
    )

    $Root = if ($env:CIPPRootPath) { $env:CIPPRootPath } else { Join-Path $PSScriptRoot '../../../../..' }
    $Dir = Join-Path $Root 'Config/Addons/bp-security'
    $Values = $null
    $Ready = $false
    $Problems = @()
    if (-not $Raw) {
        if (-not $Variables) { $Variables = Get-CIPPBpSecurityVariables -Config (Get-CIPPBpSecurityConfig -Raw) }
        $Ready = [bool]$Variables.Ready
        $Problems = @($Variables.Problems)
        if ($Ready) { $Values = $Variables.Values }
    }
    $Read = { param($Name) Read-CIPPBpSecurityFile -Path (Join-Path $Dir $Name) -Variables $Values | ConvertFrom-Json }
    $Baseline = & $Read 'baseline.json'
    [pscustomobject]@{
        Baseline  = $Baseline
        Questions = & $Read 'questions.json'
        Path      = $Dir
        Variables = $Values
        Ready     = $Ready
        Prefix    = $Baseline.prefix
        Problems  = $Problems
    }
}
