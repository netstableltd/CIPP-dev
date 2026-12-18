function Invoke-ListBpSecurityQuestionnaire {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.Read
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): the questionnaire for the tenant in tenantFilter. Returns the questions (with your business name filled in), the saved answers or, before any are saved, answers suggested from the last discovery snapshot (Prefilled), the status (new, draft or signedOff) with who saved or signed it off and when, what still stops sign-off (Problems), and where the answers came from (Basis: the customer portal or an earlier round, with the questions added or changed since). Reads only.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    try {
        $Config = Get-CIPPBpSecurityConfig
        Add-CIPPBpSecuritySuggestion -Questions $Config.Questions -Settings (Get-CIPPBpSecuritySettings)
        $Body = @{ Questions = $Config.Questions; Ready = $Config.Ready; Status = 'new'; Answers = $null; Problems = @() }
        if ($TenantFilter -and $TenantFilter -ne 'AllTenants') {
            $Snapshot = Get-CIPPBpSecuritySnapshot -TenantFilter $TenantFilter
            # ConvertFrom-Json reads the time as a date: compare it as the text discovery saved.
            $TakenAt = if ($Snapshot.takenAt -is [datetime]) { $Snapshot.takenAt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { [string]$Snapshot.takenAt }
            $Saved = Get-CIPPBpSecurityAnswers -TenantFilter $TenantFilter
            $Answers = if ($Saved) {
                ConvertTo-CIPPBpSecurityAnswers -Questions $Config.Questions -Answers $Saved.answers -Snapshot $(if ($Saved.status -ne 'signedOff') { $Snapshot })
            } else {
                ConvertTo-CIPPBpSecurityPrefill -Questions $Config.Questions -Snapshot $Snapshot
            }
            $Body.Answers = $Answers
            $Body.Prefilled = -not $Saved
            $Body.SnapshotTakenAt = $TakenAt
            if ($Saved) {
                $Body.Status = $Saved.status
                $Body.SavedAt = $Saved.savedAt
                $Body.SavedBy = $Saved.savedBy
                $Body.SignOff = $Saved.signOff
                # Discovery run again since: new accounts or sign-ins may need answers.
                $Body.SnapshotChanged = [bool]($TakenAt -and $Saved.snapshotTakenAt -and $TakenAt -ne $Saved.snapshotTakenAt)
                # Where the answers came from (the customer portal or an earlier round), and which questions were
                # added or changed since they were answered, so they can be checked.
                if ($Saved.basis) {
                    $B = $Saved.basis
                    $Body.Basis = [ordered]@{
                        source           = [string]$B.source
                        label            = [string]$B.label
                        round            = $B.round
                        at               = [string]$B.at
                        by               = [string]$B.by
                        signedOff        = [bool]$B.signedOff
                        questionsVersion = [string]$B.questionsVersion
                        changes          = $(if ($B.fingerprint) { Compare-CIPPBpSecurityQuestions -Previous $B.fingerprint -Questions $Config.Questions } else { $null })
                    }
                }
            }
            if ($Snapshot) { $Body.Problems = @(Test-CIPPBpSecurityAnswers -Questions $Config.Questions -Answers $Answers -Snapshot $Snapshot) }
        }
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "The questionnaire couldn't be read: $($ErrorMessage.NormalizedError)" } })
    }
}
