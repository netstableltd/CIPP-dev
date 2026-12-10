function Test-CIPPBpSecurityQuestionShown {
    <#
    .SYNOPSIS
        Whether a questionnaire question is asked, given the answers so far.

    .DESCRIPTION
        A question with showIf is asked only when the question it depends on is asked and its answer matches:
        'includes' (a value picked in a multiple-choice answer, or given to any row of a list answer) or 'in' (a
        single-choice answer, or an office-connections choice, that is one of the values listed).

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Question,
        [Parameter(Mandatory = $true)]$Questions,
        $Answers
    )

    if (-not $Question.showIf) { return $true }
    $DependsOn = @($Questions.sections | ForEach-Object { $_.questions }) | Where-Object id -EQ $Question.showIf.question | Select-Object -First 1
    if (-not $DependsOn) { return $false }
    if (-not (Test-CIPPBpSecurityQuestionShown -Question $DependsOn -Questions $Questions -Answers $Answers)) { return $false }
    $Value = if ($Answers) { $Answers[[string]$DependsOn.id] } else { $null }
    if ($null -eq $Value) { return $false }
    $Picked = if ($Value -is [System.Collections.IDictionary]) {
        if ($Value.Contains('choice')) { @($Value['choice']) } else { @($Value.Values) }
    } else { @($Value) }
    if ($Question.showIf.includes) { return [string]$Question.showIf.includes -in @($Picked | ForEach-Object { [string]$_ }) }
    if ($Question.showIf.in) { return [bool]@($Picked | Where-Object { [string]$_ -in @($Question.showIf.in) }).Count }
    $false
}
