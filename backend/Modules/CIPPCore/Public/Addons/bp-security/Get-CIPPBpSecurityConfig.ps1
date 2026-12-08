function Get-CIPPBpSecurityConfig {
    <#
    .SYNOPSIS
        The Business Premium security add-on's files: the baseline and the questionnaire.

    .DESCRIPTION
        Reads Config/Addons/bp-security/baseline.json and questions.json. Template files named in the
        baseline (ca01-*.json, intune-*.json) sit in the same folder; Path is that folder.

    .OUTPUTS
        PSCustomObject: Baseline, Questions, Path.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()

    $Root = if ($env:CIPPRootPath) { $env:CIPPRootPath } else { Join-Path $PSScriptRoot '../../../../..' }
    $Dir = Join-Path $Root 'Config/Addons/bp-security'
    [pscustomobject]@{
        Baseline  = Get-Content -Path (Join-Path $Dir 'baseline.json') -Raw | ConvertFrom-Json
        Questions = Get-Content -Path (Join-Path $Dir 'questions.json') -Raw | ConvertFrom-Json
        Path      = $Dir
    }
}
