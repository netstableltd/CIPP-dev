function Invoke-ExecBpSecurityQuestionnaire {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.ReadWrite
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): saves the questionnaire for the tenant in tenantFilter. Action Save keeps the answers as a draft; SignOff records that the customer's approver agreed to them (Approved must be true; every required answer must be there and valid, or the answers are saved as a draft and ListBpSecurityQuestionnaire shows what is missing); Reopen turns signed-off answers back into a draft so they can be changed. Only CIPP's own storage changes: nothing in the tenant.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $TenantFilter = $Request.Body.tenantFilter ?? $Request.Query.tenantFilter
    $Action = [string]$Request.Body.Action
    $Reply = { param($Status, $Body) [HttpResponseContext]@{ StatusCode = $Status; Body = $Body } }
    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Pick one customer tenant first.' }) }
    if ($Action -notin 'Save', 'SignOff', 'Reopen') { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "Action must be Save, SignOff or Reopen." }) }
    try {
        $User = ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Request.Headers.'x-ms-client-principal')) | ConvertFrom-Json -ErrorAction SilentlyContinue).userDetails
    } catch { $User = $null }

    try {
        $Tenant = Get-Tenants -TenantFilter $TenantFilter | Select-Object -First 1
        if (-not $Tenant) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "Tenant '$TenantFilter' isn't one CIPP manages." }) }
        $Domain = [string]$Tenant.defaultDomainName
        $Config = Get-CIPPBpSecurityConfig
        $Questions = $Config.Questions
        $Saved = Get-CIPPBpSecurityAnswers -TenantFilter $Domain
        $Snapshot = Get-CIPPBpSecuritySnapshot -TenantFilter $Domain
        # ConvertFrom-Json reads the time as a date: keep it as the text discovery saved.
        $TakenAt = if ($Snapshot.takenAt -is [datetime]) { $Snapshot.takenAt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { [string]$Snapshot.takenAt }

        if ($Action -eq 'Reopen') {
            if (-not $Saved) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'There are no answers to reopen.' }) }
            if ($Saved.status -ne 'signedOff') { return (& $Reply ([HttpStatusCode]::OK) @{ Results = "The answers aren't signed off: they can already be changed." }) }
            $null = Save-CIPPBpSecurityAnswers -Domain $Domain -Answers $Saved.answers -Status 'draft' -SavedBy $User -QuestionsVersion $Saved.questionsVersion -SnapshotTakenAt $Saved.snapshotTakenAt
            $Message = "Answers for $Domain reopened. They need signing off again."
            Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Domain -message "Business Premium security: $Message Signed off before by $($Saved.signOff.approver.displayName) on $($Saved.signOff.at)." -Sev 'Info'
            return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
        }

        if ($Saved.status -eq 'signedOff') {
            return (& $Reply ([HttpStatusCode]::Conflict) @{ Results = 'These answers are signed off. Reopen them to change anything.' })
        }
        if (-not $Snapshot) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Run discovery for this tenant first: the questions are about what it finds.' }) }

        $Body = $Request.Body.Answers
        $Raw = if ($null -eq $Body) { @{} } elseif ($Body -is [string]) { $Body | ConvertFrom-Json -AsHashtable -Depth 10 } else { ConvertTo-Json -InputObject $Body -Depth 10 | ConvertFrom-Json -AsHashtable -Depth 10 }
        $Answers = ConvertTo-CIPPBpSecurityAnswers -Questions $Questions -Answers $Raw -Snapshot $Snapshot -DropHidden:($Action -eq 'SignOff')
        $Problems = @(Test-CIPPBpSecurityAnswers -Questions $Questions -Answers $Answers -Snapshot $Snapshot)

        if ($Action -eq 'Save') {
            $null = Save-CIPPBpSecurityAnswers -Domain $Domain -Answers $Answers -Status 'draft' -SavedBy $User -QuestionsVersion $Questions.version -SnapshotTakenAt $TakenAt
            $Message = if ($Problems.Count) { "Answers saved. $($Problems.Count) $(if ($Problems.Count -eq 1) { 'thing still needs' } else { 'things still need' }) sorting before sign-off." } else { 'Answers saved. They are ready to sign off.' }
            Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Domain -message "Business Premium security questionnaire: $Message" -Sev 'Info'
            return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
        }

        # SignOff
        if (-not $Config.Ready) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Set your business name and short name first: the sign-off wording uses them.' }) }
        if ($Request.Body.Approved -ne $true) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "Tick that the approver agreed before recording the sign-off." }) }
        if ($Problems.Count) {
            $null = Save-CIPPBpSecurityAnswers -Domain $Domain -Answers $Answers -Status 'draft' -SavedBy $User -QuestionsVersion $Questions.version -SnapshotTakenAt $TakenAt
            return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "Not signed off: $($Problems.Count) $(if ($Problems.Count -eq 1) { 'thing still needs' } else { 'things still need' }) sorting. The answers are saved." })
        }
        $Approver = $Answers[[string]$Questions.signOff.by]
        $SignOff = [ordered]@{
            approver    = $Approver
            recordedBy  = $User
            at          = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
            how         = 'Agreed with us on a call; recorded in CIPP'
            declaration = [string]$Questions.signOff.declaration
        }
        $null = Save-CIPPBpSecurityAnswers -Domain $Domain -Answers $Answers -Status 'signedOff' -SavedBy $User -QuestionsVersion $Questions.version -SnapshotTakenAt $TakenAt -SignOff $SignOff -Questions $Questions
        $Message = "Signed off by $($Approver.displayName), recorded by $(if ($User) { $User } else { 'CIPP' })."
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Domain -message "Business Premium security questionnaire: $Message" -Sev 'Info'
        return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message "Business Premium security questionnaire: saving failed: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        return (& $Reply ([HttpStatusCode]::InternalServerError) @{ Results = "The answers couldn't be saved: $($ErrorMessage.NormalizedError)" })
    }
}
