Describe 'Business Premium security: suggested people' {
    BeforeAll {
        $Root = Join-Path $PSScriptRoot '../../../Modules/CIPPCore/Public/Addons/bp-security'
        . (Join-Path $Root 'Add-CIPPBpSecuritySuggestion.ps1')
        . (Join-Path $Root 'ConvertTo-CIPPBpSecurityPrefill.ps1')
        . (Join-Path $Root 'Get-CIPPBpSecurityQuestionRows.ps1')
        $QuestionsFile = Join-Path $PSScriptRoot '../../../Config/Addons/bp-security/questions.json'
        $Snapshot = [pscustomobject]@{ users = @(); primaryContact = [pscustomobject]@{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' } }
    }

    It 'suggests the support mailbox as the staff contact and starts the answer with it' {
        $Questions = Get-Content $QuestionsFile -Raw | ConvertFrom-Json
        Add-CIPPBpSecuritySuggestion -Questions $Questions -Settings @{ supportMailbox = 'Support@Partner.example' }
        $Q = $Questions.sections.questions | Where-Object id -EQ 'contacts.staffContact'
        $Q.suggestPerson.userPrincipalName | Should -Be 'support@partner.example'
        $Q.suggestPerson.displayName | Should -Be '%BP_BusinessName% support'
        $Answers = ConvertTo-CIPPBpSecurityPrefill -Questions $Questions -Snapshot $Snapshot
        $Answers['contacts.staffContact'].Count | Should -Be 1
        $Answers['contacts.staffContact'][0].userPrincipalName | Should -Be 'support@partner.example'
        $Answers['contacts.approver'].userPrincipalName | Should -Be 'alice@contoso.example'
    }

    It 'suggests nobody when the support mailbox is not set' {
        $Questions = Get-Content $QuestionsFile -Raw | ConvertFrom-Json
        Add-CIPPBpSecuritySuggestion -Questions $Questions -Settings @{ supportMailbox = '' }
        ($Questions.sections.questions | Where-Object id -EQ 'contacts.staffContact').suggestPerson | Should -BeNullOrEmpty
        (ConvertTo-CIPPBpSecurityPrefill -Questions $Questions -Snapshot $Snapshot).ContainsKey('contacts.staffContact') | Should -BeFalse
    }
}
