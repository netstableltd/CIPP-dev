function Invoke-ExecBpSecurityHistory {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.ReadWrite
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): Action StartRound starts a new round of the questionnaire for the tenant in tenantFilter, for example after questions were added. Signed-off answers become a draft again (kept as they are, so the customer only answers what is new or changed; the round they signed off stays in the history), and a questionnaire open in the customer portal is closed so the customer can be invited again. Action Load (with Round and Confirm) puts an earlier round's answers back on the Questionnaire tab as a draft, replacing the answers there, so they can be checked against today's questions: questions added or changed since that round are marked. Only CIPP's own storage and the portal change: nothing in the tenant.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $TenantFilter = $Request.Body.tenantFilter ?? $Request.Query.tenantFilter
    $Action = [string]$Request.Body.Action
    $Reply = { param($Status, $Body) [HttpResponseContext]@{ StatusCode = $Status; Body = $Body } }
    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Pick one customer tenant first.' }) }
    if ($Action -notin 'StartRound', 'Load') { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Action must be StartRound or Load.' }) }
    try {
        $User = ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Request.Headers.'x-ms-client-principal')) | ConvertFrom-Json -ErrorAction SilentlyContinue).userDetails
    } catch { $User = $null }

    try {
        $Tenant = Get-Tenants -TenantFilter $TenantFilter | Select-Object -First 1
        if (-not $Tenant) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "Tenant '$TenantFilter' isn't one CIPP manages." }) }
        $Domain = [string]$Tenant.defaultDomainName
        $Config = Get-CIPPBpSecurityConfig
        $Saved = Get-CIPPBpSecurityAnswers -TenantFilter $Domain
        $Link = Get-CIPPBpSecurityPortalLink -Domain $Domain
        $Done = [System.Collections.Generic.List[string]]::new()

        if ($Action -eq 'Load') {
            if (-not [bool]$Request.Body.Confirm) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Loading a round replaces the answers on the Questionnaire tab: confirm first.' }) }
            $Number = [int]$Request.Body.Round
            $Round = Get-CIPPBpSecurityRounds -Domain $Domain -IncludeAnswers | Where-Object { $_.round -eq $Number } | Select-Object -First 1
            if (-not $Round) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "There's no round $Number for $Domain." }) }
            $Snapshot = Get-CIPPBpSecuritySnapshot -TenantFilter $Domain
            $TakenAt = if ($Snapshot.takenAt -is [datetime]) { $Snapshot.takenAt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } elseif ($Snapshot) { [string]$Snapshot.takenAt } else { $Saved.snapshotTakenAt }
            $Answers = ConvertTo-CIPPBpSecurityAnswers -Questions $Config.Questions -Answers $Round.answers -Snapshot $Snapshot
            $Basis = [ordered]@{
                source           = 'round'
                label            = "round $Number"
                round            = $Number
                at               = $Round.signedOffAt
                by               = [string]$Round.approver.displayName
                signedOff        = $true
                questionsVersion = $Round.questionsVersion
                fingerprint      = $Round.fingerprint
            }
            $null = Save-CIPPBpSecurityAnswers -Domain $Domain -Answers $Answers -Status 'draft' -SavedBy $User -QuestionsVersion $Config.Questions.version -SnapshotTakenAt $TakenAt -Basis $Basis
            $Message = "Loaded the answers from round $Number (signed off $($Round.signedOffAt)) into the Questionnaire tab as a draft. Questions that are new or changed since are marked there."
            Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Domain -message "Business Premium security: $Message" -Sev 'Info'
            return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
        }

        # Close the portal's questionnaire first, so a failure there leaves everything as it was.
        if ($Link -and $Link.status -eq 'open') {
            $Settings = Get-CIPPBpSecuritySettings
            if ($Settings.portalUrl -and $Settings.portalApiAppId) {
                $R = Invoke-CIPPBpSecurityPortalApi -Settings $Settings -Method PATCH -Id $Link.engagementId -Body @{ status = 'closed' }
                if ($R.Status -notin 200, 404) { return (& $Reply ([HttpStatusCode]::BadGateway) @{ Results = "The portal's questionnaire couldn't be closed, so nothing changed. The portal said: $($R.Body.message) ($($R.Status))" }) }
            }
            $null = Get-CIPPBpSecurityPortalLink -Domain $Domain -Set @{
                engagementId = $Link.engagementId; tenantId = $Link.tenantId; invitedAt = $Link.invitedAt; invitedBy = $Link.invitedBy; snapshotTakenAt = $Link.snapshotTakenAt; status = 'closed'
            }
            $Done.Add('closed the questionnaire in the customer portal')
        }
        if ($Saved.status -eq 'signedOff') {
            $null = Save-CIPPBpSecurityAnswers -Domain $Domain -Answers $Saved.answers -Status 'draft' -SavedBy $User -QuestionsVersion $Config.Questions.version -SnapshotTakenAt $Saved.snapshotTakenAt
            $Done.Add('made the signed-off answers a draft again (the round stays in the history)')
        }
        if (-not $Done.Count) {
            return (& $Reply ([HttpStatusCode]::OK) @{ Results = 'Nothing to do: the answers are already a draft and the portal has no questionnaire open. Invite the customer from the Customer portal tab, or go through the questions on a call.' })
        }
        $Message = "New round started for ${Domain}: $($Done -join ' and '). Invite the customer again from the Customer portal tab, or go through the questions on a call. Earlier answers are kept, so they only need to check them and answer what's new."
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Domain -message "Business Premium security: $Message" -Sev 'Info'
        return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        return (& $Reply ([HttpStatusCode]::InternalServerError) @{ Results = "That didn't work: $($ErrorMessage.NormalizedError)" })
    }
}
