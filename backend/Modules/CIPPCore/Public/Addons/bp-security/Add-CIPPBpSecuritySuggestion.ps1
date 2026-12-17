function Add-CIPPBpSecuritySuggestion {
    <#
    .SYNOPSIS
        Fills in the people the questionnaire suggests from the add-on's settings.

    .DESCRIPTION
        A person question's 'suggest' names a setting (an email, for example supportMailbox) and a display name.
        When that setting has a value, the question gets suggestPerson {displayName, userPrincipalName}: the page
        and the portal offer it as a choice, and ConvertTo-CIPPBpSecurityPrefill starts the answer with it.
        Changes the questions given; returns nothing.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Questions,
        $Settings
    )

    foreach ($Q in @($Questions.sections | ForEach-Object { $_.questions } | Where-Object { $_.suggest })) {
        $Email = if ($Settings) { [string]$Settings.([string]$Q.suggest.setting) } else { '' }
        $Person = if ($Email) { [pscustomobject]@{ displayName = [string]$Q.suggest.displayName; userPrincipalName = $Email.ToLowerInvariant() } }
        $Q | Add-Member -NotePropertyName suggestPerson -NotePropertyValue $Person -Force
    }
}
