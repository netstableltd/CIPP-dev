function ConvertTo-CIPPBpSecurityPrefill {
    <#
    .SYNOPSIS
        First answers for the questionnaire, taken from the discovery snapshot.

    .DESCRIPTION
        Pure: no calls out. Fills in what discovery can suggest: the approver (the tenant's technical contact or a
        Global Administrator), what each account is, whether everyone already uses Microsoft Authenticator, the
        office internet connections (used by enough people), which computers people use, and each question's
        default. Admin rights are kept for the provider's own setup accounts; the rest of the admin list, older
        sign-ins and forwarding are left for the customer: discovery can't tell what they want. Every answer is checked with the customer before sign-off.

    .OUTPUTS
        Hashtable: question id to answer, in the shapes questions.json describes. Questions with nothing to suggest
        are left out.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Questions,
        $Snapshot
    )

    $Answers = @{}
    foreach ($Q in @($Questions.sections | ForEach-Object { $_.questions })) {
        $Value = $null
        if ($Snapshot) {
            switch ([string]$Q.prefill) {
                'snapshot.primaryContact' {
                    if ($Snapshot.primaryContact.userPrincipalName) {
                        $Value = @{ displayName = [string]$Snapshot.primaryContact.displayName; userPrincipalName = [string]$Snapshot.primaryContact.userPrincipalName }
                    }
                }
                'snapshot.users' {
                    $Options = @($Q.options.value)
                    $Rows = @{}
                    foreach ($R in @(Get-CIPPBpSecurityQuestionRows -Question $Q -Snapshot $Snapshot)) {
                        if ($R.row.suggested -in $Options) { $Rows[$R.key] = [string]$R.row.suggested }
                    }
                    if ($Rows.Count) { $Value = $Rows }
                }
                'snapshot.admins' {
                    # The provider's own setup accounts keep their admin rights; everyone else is the customer's call.
                    $Provider = @($Snapshot.users | Where-Object suggested -EQ 'provider' | ForEach-Object { [string]$_.userPrincipalName })
                    $Rows = @{}
                    if ('keep' -in @($Q.options.value)) {
                        foreach ($R in @(Get-CIPPBpSecurityQuestionRows -Question $Q -Snapshot $Snapshot)) {
                            if ([string]$R.row.userPrincipalName -in $Provider) { $Rows[$R.key] = 'keep' }
                        }
                    }
                    if ($Rows.Count) { $Value = $Rows }
                }
                'snapshot.mfaMethods' {
                    $Suggested = @($Snapshot.mfaMethods.suggested | Where-Object { $_ -in @($Q.options.value) })
                    if ($Suggested.Count) { $Value = $Suggested }
                }
                'snapshot.signInIps' {
                    $Ips = @($Snapshot.signInIps | Where-Object suggested | ForEach-Object { [string]$_.ip })
                    if ($Ips.Count) { $Value = @{ choice = 'has'; ips = $Ips } }
                }
                'snapshot.devices' {
                    if ($Snapshot.devices.suggested -in @($Q.options.value)) { $Value = [string]$Snapshot.devices.suggested }
                }
            }
        }
        # A person from the add-on's settings (Add-CIPPBpSecuritySuggestion), for example your support mailbox.
        if ($null -eq $Value -and $Q.suggestPerson.userPrincipalName) {
            $Person = @{ displayName = [string]$Q.suggestPerson.displayName; userPrincipalName = [string]$Q.suggestPerson.userPrincipalName }
            $Value = if ($Q.type -eq 'people') { , @($Person) } else { $Person }
        }
        if ($null -eq $Value -and $Q.default) { $Value = @($Q.default) }
        if ($null -ne $Value) { $Answers[[string]$Q.id] = $Value }
    }
    $Answers
}
