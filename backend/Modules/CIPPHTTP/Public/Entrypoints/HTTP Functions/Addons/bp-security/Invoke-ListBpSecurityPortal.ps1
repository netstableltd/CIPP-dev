function Invoke-ListBpSecurityPortal {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.Read
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): the customer portal for the tenant in tenantFilter. Says whether the portal is set up (Configured), who the questionnaire suggests inviting (Suggested: the approver and the people named to help), and, once the customer is invited, the engagement as the portal has it: its contacts and whether they have signed in, whether the answers are a draft or signed off, what still needs answering and the change log, the answers as the customer last saved them (answers) and who they name as approver (namedApprover). People lists everyone discovery found, to pick the approver from. Reads only; the portal is read with this CIPP's managed identity.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    try {
        $Config = Get-CIPPBpSecurityConfig
        $Settings = Get-CIPPBpSecuritySettings
        $Configured = [bool]($Settings.portalUrl -and $Settings.portalSignInAppId -and $Settings.portalApiAppId)
        $Body = [ordered]@{ Configured = $Configured; PortalUrl = [string]$Settings.portalUrl; Engagement = $null; Invite = $null; Suggested = $null }
        if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') { return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body }) }

        $Domain = [string](Get-Tenants -TenantFilter $TenantFilter | Select-Object -First 1).defaultDomainName
        $Saved = Get-CIPPBpSecurityAnswers -TenantFilter $TenantFilter
        $Snapshot = Get-CIPPBpSecuritySnapshot -TenantFilter $TenantFilter
        $Answers = if ($Saved) { $Saved.answers } else { ConvertTo-CIPPBpSecurityPrefill -Questions $Config.Questions -Snapshot $Snapshot }
        $Body.CippStatus = if ($Saved) { $Saved.status } else { 'new' }
        $Body.Suggested = [ordered]@{
            approver = $Answers[[string]$Config.Questions.signOff.by]
            helpers  = @($Answers['contacts.helpers'] | Where-Object { $_.userPrincipalName })
        }
        # Everyone discovery found, to pick the approver from.
        $Body.People = @($Snapshot.users | Where-Object { $_.userPrincipalName } | ForEach-Object { [ordered]@{ displayName = [string]$_.displayName; userPrincipalName = [string]$_.userPrincipalName } } | Sort-Object { $_.displayName })

        $Link = if ($Domain) { Get-CIPPBpSecurityPortalLink -Domain $Domain }
        $Body.Invite = $Link
        if ($Link -and $Configured) {
            $Reply = Invoke-CIPPBpSecurityPortalApi -Settings $Settings -Method GET -Id $Link.engagementId
            if ($Reply.Status -eq 200) {
                $E = $Reply.Body
                $Body.Engagement = [ordered]@{
                    id            = $E.id
                    status        = $E.status
                    answersStatus = $E.answersStatus
                    revision      = $E.revision
                    createdAt     = $E.createdAt
                    savedAt       = $E.savedAt
                    savedBy       = $E.savedBy
                    signOff       = $E.signOff
                    purgeAfter    = $E.purgeAfter
                    snapshotKept  = $E.snapshotKept
                    contacts      = @($E.contacts)
                    problems      = @($E.problems | Where-Object { $_ })
                    log           = @($E.log | Where-Object { $_ } | Select-Object -First 15)
                    link          = "$($Settings.portalUrl)/"
                    # Who the customer's answers name as approver: only they can sign off on the portal.
                    namedApprover = $(if ($E.answers) { $E.answers.([string]$Config.Questions.signOff.by) })
                    # The customer's answers as last saved, for following along on the Questionnaire tab.
                    answers       = $E.answers
                }
            } elseif ($Reply.Status -eq 404) {
                $Body.PortalError = 'The portal no longer has this engagement (it was deleted there). Invite the customer again.'
            } else {
                $Body.PortalError = "The portal said: $($Reply.Body.message) ($($Reply.Status))"
            }
        }
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "The customer portal couldn't be read: $($ErrorMessage.NormalizedError)" } })
    }
}
