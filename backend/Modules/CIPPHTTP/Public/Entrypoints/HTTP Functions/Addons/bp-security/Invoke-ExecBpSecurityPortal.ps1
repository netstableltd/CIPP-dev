function Invoke-ExecBpSecurityPortal {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.ReadWrite
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): the customer portal for the tenant in tenantFilter. Action Invite gives the portal's sign-in app admin consent in the tenant (sign-in only: name and email) and opens an engagement on the portal with the questions, the discovery snapshot, the answers so far and Contacts (email, displayName, role approver or contributor; the approver picked becomes the answer to the questionnaire's approver question, in CIPP's draft and on the portal). Contacts replaces the contacts. Fetch copies the portal's answers into CIPP: as signed off once the approver signed off there, else as a draft. Refresh sends the latest discovery snapshot and questions (not once signed off). Reopen lets the customer change signed-off answers (they need signing off again). Close ends the engagement: the customer can no longer open it. Only Invite changes the tenant.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $TenantFilter = $Request.Body.tenantFilter ?? $Request.Query.tenantFilter
    $Action = [string]$Request.Body.Action
    $Reply = { param($Status, $Body) [HttpResponseContext]@{ StatusCode = $Status; Body = $Body } }
    $Log = { param($Message, $Sev = 'Info') Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Domain -message "Business Premium security portal: $Message" -Sev $Sev }
    $Stamp = { (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
    # ConvertFrom-Json reads times as dates: compare and store them as text.
    $Iso = { param($V) if ($V -is [datetime]) { $V.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { [string]$V } }
    $PortalSays ={ param($R) "The portal said: $($R.Body.message) ($($R.Status))" }
    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Pick one customer tenant first.' }) }
    if ($Action -notin 'Invite', 'Contacts', 'Fetch', 'Refresh', 'Reopen', 'Close') { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Action must be Invite, Contacts, Fetch, Refresh, Reopen or Close.' }) }
    try {
        $User = ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Request.Headers.'x-ms-client-principal')) | ConvertFrom-Json -ErrorAction SilentlyContinue).userDetails
    } catch { $User = $null }

    try {
        $Tenant = Get-Tenants -TenantFilter $TenantFilter | Select-Object -First 1
        if (-not $Tenant) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "Tenant '$TenantFilter' isn't one CIPP manages." }) }
        $Domain = [string]$Tenant.defaultDomainName
        $Settings = Get-CIPPBpSecuritySettings
        if (-not ($Settings.portalUrl -and $Settings.portalSignInAppId -and $Settings.portalApiAppId)) {
            return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Set up the customer portal first: its address and the two app IDs, in the Set-up tab.' })
        }
        $Config = Get-CIPPBpSecurityConfig
        $Questions = $Config.Questions
        Add-CIPPBpSecuritySuggestion -Questions $Questions -Settings $Settings
        $Saved = Get-CIPPBpSecurityAnswers -TenantFilter $Domain
        $Snapshot = Get-CIPPBpSecuritySnapshot -TenantFilter $Domain
        $Link = Get-CIPPBpSecurityPortalLink -Domain $Domain
        $Open = $Link -and $Link.status -ne 'closed'

        # Contacts from the page: email, displayName, role.
        $ReadContacts = {
            $List = @($Request.Body.Contacts | Where-Object { $_ } | ForEach-Object {
                    [ordered]@{ email = ([string]$_.email).Trim().ToLowerInvariant(); displayName = ([string]$_.displayName).Trim(); role = [string]$_.role }
                })
            if (-not $List.Count) { throw [System.ArgumentException]'Add at least the approver.' }
            foreach ($C in $List) {
                if ($C.email -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { throw [System.ArgumentException]"'$($C.email)' isn't an email address." }
                if ($C.role -notin 'approver', 'contributor') { throw [System.ArgumentException]"$($C.email) must be the approver or a contributor." }
            }
            $Approvers = @($List | Where-Object role -EQ 'approver')
            if ($Approvers.Count -ne 1) { throw [System.ArgumentException]'Pick exactly one approver.' }
            , $List
        }
        # Staff pick the approver here: the answers then name them too ("Who can approve these changes?").
        $ApproverOf = { param($List) $A = @($List | Where-Object role -EQ 'approver')[0]; [ordered]@{ displayName = $(if ($A.displayName) { $A.displayName } else { $A.email }); userPrincipalName = $A.email } }

        switch ($Action) {
            'Invite' {
                if ($Open) { return (& $Reply ([HttpStatusCode]::Conflict) @{ Results = 'This customer is already invited. Close that engagement first to start again.' }) }
                if (-not $Config.Ready) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Set your business name and short name first: the questions use them.' }) }
                if (-not $Snapshot) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Run discovery for this tenant first: the questions are about what it finds.' }) }
                if ($Saved.status -eq 'signedOff') { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'These answers are already signed off. Reopen them first if the customer should change them.' }) }
                $Answers = if ($Saved) { $Saved.answers } else { ConvertTo-CIPPBpSecurityPrefill -Questions $Questions -Snapshot $Snapshot }
                # A draft that left a suggested question unanswered (for example the staff contact) starts with the suggestion.
                if ($Answers -isnot [hashtable]) { $Answers = if ($Answers) { $Answers | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable } else { @{} } }
                foreach ($Q in @($Questions.sections | ForEach-Object { $_.questions } | Where-Object { $_.suggestPerson.userPrincipalName })) {
                    $Suggested = @{ displayName = [string]$Q.suggestPerson.displayName; userPrincipalName = [string]$Q.suggestPerson.userPrincipalName }
                    if (-not $Answers[[string]$Q.id]) { $Answers[[string]$Q.id] = if ($Q.type -eq 'people') { , @($Suggested) } else { $Suggested } }
                }
                try { $Contacts = & $ReadContacts } catch [System.ArgumentException] { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = $_.Exception.Message }) }
                $Answers[[string]$Questions.signOff.by] = & $ApproverOf $Contacts

                $Consent = Set-CIPPBpSecurityPortalConsent -TenantFilter $Domain -AppId $Settings.portalSignInAppId
                & $Log $Consent.Message
                $PortalSnapshot = ConvertTo-CIPPBpSecurityPortalSnapshot -Snapshot $Snapshot
                $Create = Invoke-CIPPBpSecurityPortalApi -Settings $Settings -Method POST -Body ([ordered]@{
                        tenantId     = [string]$Tenant.customerId
                        customerName = [string]$Tenant.displayName
                        reference    = $Domain
                        questions    = $Questions
                        snapshot     = $PortalSnapshot
                        answers      = $Answers
                        contacts     = $Contacts
                    })
                $Id = if ($Create.Status -eq 201) { $Create.Body.id } elseif ($Create.Status -eq 409 -and $Create.Body.id) { $Create.Body.id }
                if (-not $Id) { return (& $Reply ([HttpStatusCode]::BadGateway) @{ Results = "$($Consent.Message) $(& $PortalSays $Create)" }) }
                $null = Get-CIPPBpSecurityPortalLink -Domain $Domain -Set @{
                    engagementId = $Id; tenantId = $Tenant.customerId; invitedAt = (& $Stamp); invitedBy = $User; snapshotTakenAt = $PortalSnapshot.takenAt; status = 'open'
                }
                $Message = if ($Create.Status -eq 409) {
                    "The portal already had an open engagement for this customer: CIPP is linked to it now. Check its contacts."
                } else {
                    "Invited $(@($Contacts | ForEach-Object { $_.email }) -join ', '). Send them $($Settings.portalUrl)/ : they sign in with their Microsoft 365 account."
                }
                & $Log $Message
                return (& $Reply ([HttpStatusCode]::OK) @{ Results = "$($Consent.Message) $Message"; Link = "$($Settings.portalUrl)/" })
            }
        }

        if (-not $Link) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "This customer hasn't been invited to the portal." }) }
        $Id = $Link.engagementId

        switch ($Action) {
            'Contacts' {
                try { $Contacts = & $ReadContacts } catch [System.ArgumentException] { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = $_.Exception.Message }) }
                $Approver = & $ApproverOf $Contacts
                $R = Invoke-CIPPBpSecurityPortalApi -Settings $Settings -Method PATCH -Id $Id -Body @{ contacts = $Contacts; approver = $Approver }
                if ($R.Status -ne 200) { return (& $Reply ([HttpStatusCode]::BadGateway) @{ Results = (& $PortalSays $R) }) }
                $Message = "Contacts are now $(@($Contacts | ForEach-Object { "$($_.email) ($($_.role))" }) -join ', ')."
                # A draft in CIPP names the same approver, so copying answers back doesn't undo the change.
                $By = [string]$Questions.signOff.by
                if ($Saved -and $Saved.status -ne 'signedOff' -and [string]$Saved.answers[$By].userPrincipalName -ne $Approver.userPrincipalName) {
                    $Saved.answers[$By] = $Approver
                    $null = Save-CIPPBpSecurityAnswers -Domain $Domain -Answers $Saved.answers -Status 'draft' -SavedBy $User -QuestionsVersion $Saved.questionsVersion -SnapshotTakenAt $Saved.snapshotTakenAt
                }
                & $Log $Message
                return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
            }
            'Fetch' {
                $R = Invoke-CIPPBpSecurityPortalApi -Settings $Settings -Method GET -Id $Id
                if ($R.Status -ne 200) { return (& $Reply ([HttpStatusCode]::BadGateway) @{ Results = (& $PortalSays $R) }) }
                $E = $R.Body
                if ($E.answersStatus -eq 'new') { return (& $Reply ([HttpStatusCode]::OK) @{ Results = "The customer hasn't saved any answers yet." }) }
                $Raw = if ($E.answers) { ConvertTo-Json -InputObject $E.answers -Depth 10 | ConvertFrom-Json -AsHashtable -Depth 10 } else { @{} }
                $Signed = $E.answersStatus -eq 'signedOff'
                if ($Saved.status -eq 'signedOff') {
                    if ($Signed -and (& $Iso $Saved.signOff.at) -eq (& $Iso $E.signOff.at)) { return (& $Reply ([HttpStatusCode]::OK) @{ Results = 'CIPP already has these signed-off answers.' }) }
                    return (& $Reply ([HttpStatusCode]::Conflict) @{ Results = 'The answers in CIPP are signed off. Reopen them in CIPP before copying the portal''s answers.' })
                }
                $Answers = ConvertTo-CIPPBpSecurityAnswers -Questions $Questions -Answers $Raw -Snapshot $Snapshot -DropHidden:$Signed
                # Remember these came from the portal, and which questions the customer saw, so the Questionnaire
                # tab can show what they answered and flag anything asked differently now.
                $Basis = [ordered]@{
                    source           = 'portal'
                    label            = 'the customer portal'
                    at               = $(if ($Signed) { & $Iso $E.signOff.at } else { & $Iso $E.savedAt })
                    by               = $(if ($Signed) { [string]$E.signOff.signedInAs.email } else { [string]$E.savedBy })
                    signedOff        = $Signed
                    questionsVersion = [string]$E.questionsVersion
                    fingerprint      = $(if ($E.questions) { Get-CIPPBpSecurityQuestionFingerprint -Questions $E.questions } else { $null })
                }
                if ($Signed) {
                    $SignOff = [ordered]@{
                        approver    = $Answers[[string]$Questions.signOff.by]
                        recordedBy  = 'Customer portal'
                        at          = & $Iso $E.signOff.at
                        how         = [string]$E.signOff.how
                        declaration = [string]$E.signOff.declaration
                        signedInAs  = $E.signOff.signedInAs
                    }
                    $null = Save-CIPPBpSecurityAnswers -Domain $Domain -Answers $Answers -Status 'signedOff' -SavedBy "Customer portal ($($E.signOff.signedInAs.email))" -QuestionsVersion $E.questionsVersion -SnapshotTakenAt $Link.snapshotTakenAt -SignOff $SignOff -Questions $(if ($E.questions) { $E.questions } else { $Questions }) -Basis $Basis
                    $Message = "Copied the answers $($SignOff.approver.displayName) signed off in the portal on $($SignOff.at)."
                } else {
                    $null = Save-CIPPBpSecurityAnswers -Domain $Domain -Answers $Answers -Status 'draft' -SavedBy "Customer portal ($($E.savedBy))" -QuestionsVersion $E.questionsVersion -SnapshotTakenAt $Link.snapshotTakenAt -Basis $Basis
                    $Left = @($E.problems | Where-Object { $_ }).Count
                    $Message = "Copied the customer's draft answers (last saved by $($E.savedBy)). $(if ($Left) { "$Left $(if ($Left -eq 1) { 'thing still needs' } else { 'things still need' }) answering." } else { 'They are ready for the approver to sign off.' })"
                }
                & $Log $Message
                return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
            }
            'Refresh' {
                if (-not $Snapshot) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Run discovery for this tenant first.' }) }
                $PortalSnapshot = ConvertTo-CIPPBpSecurityPortalSnapshot -Snapshot $Snapshot
                $R = Invoke-CIPPBpSecurityPortalApi -Settings $Settings -Method PATCH -Id $Id -Body @{ questions = $Questions; snapshot = $PortalSnapshot }
                if ($R.Status -ne 200) { return (& $Reply ([HttpStatusCode]::BadGateway) @{ Results = (& $PortalSays $R) }) }
                $null = Get-CIPPBpSecurityPortalLink -Domain $Domain -Set @{
                    engagementId = $Id; tenantId = $Link.tenantId; invitedAt = $Link.invitedAt; invitedBy = $Link.invitedBy; snapshotTakenAt = $PortalSnapshot.takenAt; status = $Link.status
                }
                $Message = "The portal now has the latest discovery ($($PortalSnapshot.takenAt)) and questions."
                & $Log $Message
                return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
            }
            'Reopen' {
                $R = Invoke-CIPPBpSecurityPortalApi -Settings $Settings -Method PATCH -Id $Id -Body @{ reopen = $true; status = 'open' }
                if ($R.Status -ne 200) { return (& $Reply ([HttpStatusCode]::BadGateway) @{ Results = (& $PortalSays $R) }) }
                if ($Saved.status -eq 'signedOff' -and $Saved.signOff.recordedBy -eq 'Customer portal') {
                    $null = Save-CIPPBpSecurityAnswers -Domain $Domain -Answers $Saved.answers -Status 'draft' -SavedBy $User -QuestionsVersion $Saved.questionsVersion -SnapshotTakenAt $Saved.snapshotTakenAt
                }
                if ($Link.status -eq 'closed') {
                    $null = Get-CIPPBpSecurityPortalLink -Domain $Domain -Set @{
                        engagementId = $Id; tenantId = $Link.tenantId; invitedAt = $Link.invitedAt; invitedBy = $Link.invitedBy; snapshotTakenAt = $Link.snapshotTakenAt; status = 'open'
                    }
                }
                $Message = 'Reopened: the customer can change the answers, and the approver needs to sign off again.'
                & $Log $Message
                return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
            }
            'Close' {
                $R = Invoke-CIPPBpSecurityPortalApi -Settings $Settings -Method PATCH -Id $Id -Body @{ status = 'closed' }
                if ($R.Status -notin 200, 404) { return (& $Reply ([HttpStatusCode]::BadGateway) @{ Results = (& $PortalSays $R) }) }
                $null = Get-CIPPBpSecurityPortalLink -Domain $Domain -Set @{
                    engagementId = $Id; tenantId = $Link.tenantId; invitedAt = $Link.invitedAt; invitedBy = $Link.invitedBy; snapshotTakenAt = $Link.snapshotTakenAt; status = 'closed'
                }
                $Message = 'Closed: the customer can no longer open the questionnaire in the portal.'
                & $Log $Message
                return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
            }
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message "Business Premium security portal: $Action failed: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        return (& $Reply ([HttpStatusCode]::InternalServerError) @{ Results = "That didn't work: $($ErrorMessage.NormalizedError)" })
    }
}
