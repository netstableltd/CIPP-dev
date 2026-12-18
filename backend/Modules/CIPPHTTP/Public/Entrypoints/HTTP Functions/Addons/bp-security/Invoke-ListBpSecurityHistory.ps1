function Invoke-ListBpSecurityHistory {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.Read
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): the questionnaire's history for the tenant in tenantFilter. Rounds lists each sign-off (newest first) with the questionnaire version it answered, who signed off and how. Changes says which questions were added, changed or removed since the last round, and NeedsNewRound whether the customer should answer again. Current is where the answers are now (draft or signed off) and whether the customer portal has the questionnaire open. Reads only.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    try {
        $Config = Get-CIPPBpSecurityConfig
        $Body = [ordered]@{ QuestionsVersion = [string]$Config.Questions.version; Rounds = @(); Changes = $null; NeedsNewRound = $false; Current = $null }
        if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') { return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body }) }

        $Domain = [string](Get-Tenants -TenantFilter $TenantFilter | Select-Object -First 1).defaultDomainName
        $Saved = Get-CIPPBpSecurityAnswers -TenantFilter $Domain
        $Link = Get-CIPPBpSecurityPortalLink -Domain $Domain
        $Rounds = @(Get-CIPPBpSecurityRounds -Domain $Domain)
        $Kept = $Rounds.Count -gt 0

        # Answers signed off before rounds were kept: show them as the first round, without the questions they answered.
        if (-not $Rounds.Count -and $Saved.status -eq 'signedOff') {
            $At = if ($Saved.signOff.at -is [datetime]) { $Saved.signOff.at.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { [string]$Saved.signOff.at }
            $Rounds = @([pscustomobject]@{
                    round = 1; signedOffAt = $At; questionsVersion = $Saved.questionsVersion; savedBy = $Saved.savedBy; snapshotTakenAt = $Saved.snapshotTakenAt
                    approver = $Saved.signOff.approver; recordedBy = [string]$Saved.signOff.recordedBy; how = [string]$Saved.signOff.how; fingerprint = $null
                })
        }

        $Last = $Rounds | Select-Object -Last 1
        if ($Last) {
            if ($Last.fingerprint) {
                $Body.Changes = Compare-CIPPBpSecurityQuestions -Previous $Last.fingerprint -Questions $Config.Questions
                $Body.NeedsNewRound = $Body.Changes.Count -gt 0
            } else {
                # No fingerprint kept: go by the version number.
                $Body.NeedsNewRound = [string]$Last.questionsVersion -ne [string]$Config.Questions.version
            }
        }
        # A round from before rounds were kept has no answers of its own to load.
        $Body.Rounds = @($Rounds | Sort-Object round -Descending | Select-Object round, signedOffAt, questionsVersion, savedBy, approver, recordedBy, how, @{ Name = 'canLoad'; Expression = { $Kept } })
        $Body.Current = [ordered]@{
            status           = $(if ($Saved) { $Saved.status } else { 'new' })
            savedAt          = $Saved.savedAt
            questionsVersion = $Saved.questionsVersion
            portal           = $(if ($Link) { [string]$Link.status } else { $null })
        }
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "The history couldn't be read: $($ErrorMessage.NormalizedError)" } })
    }
}
