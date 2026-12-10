# Pester tests for the Business Premium security add-on's questionnaire (bp-security): rows of list questions,
# answers suggested from discovery, tidying and checking answers, which questions are asked, saving and signing off
# through the two endpoints. All data is synthetic.

Describe 'Business Premium security questionnaire' {
    BeforeAll {
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))   # backend
        $Find = { param($Name) Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter $Name -File | Select-Object -First 1 -ExpandProperty FullName }

        class HttpResponseContext {
            [int]$StatusCode
            [object]$Body
            [string]$ContentType
            [hashtable]$Headers
        }
        $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
        if (-not ('HttpStatusCode' -as [type])) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

        $env:CIPPRootPath = $RepoRoot
        function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) $script:Logs.Add("$Sev $message") }
        function Get-CippException { param($Exception) @{ NormalizedError = "$($Exception.Exception.Message ?? $Exception)" } }
        function Get-CIPPTable { param($TableName) @{ Context = $TableName } }
        function Get-CIPPAzDataTableEntity {
            param($Context, $Filter)
            @($script:Rows | Where-Object { $_.Table -eq $Context -and $Filter -match "PartitionKey eq '$([regex]::Escape($_.PartitionKey))'" -and ($Filter -notmatch 'RowKey' -or $Filter -match "RowKey eq '$($_.RowKey)'") })
        }
        function Add-CIPPAzDataTableEntity {
            param($Context, $Entity, [switch]$Force)
            $Existing = @($script:Rows | Where-Object { $_.Table -eq $Context -and $_.PartitionKey -eq $Entity.PartitionKey -and $_.RowKey -eq $Entity.RowKey })
            foreach ($Row in $Existing) { $null = $script:Rows.Remove($Row) }
            $script:Rows.Add([pscustomobject](@{ Table = $Context } + $Entity))
        }
        function Get-Tenants { param($TenantFilter) if ($TenantFilter -in 'contoso.example', 'contoso-id') { [pscustomobject]@{ defaultDomainName = 'contoso.example'; displayName = 'Contoso (synthetic)' } } }

        foreach ($Name in 'Get-CIPPBpSecurityConfig', 'Get-CIPPBpSecurityVariables', 'Read-CIPPBpSecurityFile', 'Get-CIPPBpSecuritySnapshot',
            'Get-CIPPBpSecurityQuestionRows', 'ConvertTo-CIPPBpSecurityPrefill', 'ConvertTo-CIPPBpSecurityAnswers', 'Test-CIPPBpSecurityQuestionShown',
            'Test-CIPPBpSecurityAnswers', 'Get-CIPPBpSecurityAnswers', 'Save-CIPPBpSecurityAnswers', 'Invoke-ListBpSecurityQuestionnaire', 'Invoke-ExecBpSecurityQuestionnaire') {
            . (& $Find "$Name.ps1")
        }
        $script:Questions = (Get-CIPPBpSecurityConfig -Raw).Questions
        $script:Q = { param($Id) @($script:Questions.sections | ForEach-Object { $_.questions }) | Where-Object id -EQ $Id }

        # A synthetic snapshot, as discovery saves it (read back from JSON).
        $script:Snapshot = @{
            takenAt          = '2026-12-08T12:00:00Z'
            primaryContact   = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example'; reason = 'A Global Administrator' }
            users            = @(
                @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example'; suggested = 'person'; manager = $null }
                @{ displayName = 'Bob Staff'; userPrincipalName = 'bob@contoso.example'; suggested = 'person'; manager = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' } }
                @{ displayName = 'Dan Leaver'; userPrincipalName = 'dan@contoso.example'; suggested = 'leaver' }
                @{ displayName = 'Scanner'; userPrincipalName = 'scanner@contoso.example'; suggested = 'device' }
            )
            mfaMethods       = @{ users = 2; withAuthenticator = 2; textOrCallOnly = @(); none = @(); suggested = @('yes') }
            admins           = @(@{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example'; roles = @('Global Administrator') })
            signInIps        = @(@{ ip = '203.0.113.10'; users = 3; suggested = $true }, @{ ip = '198.51.100.7'; users = 1; suggested = $false })
            signInCountries  = @(@{ country = 'GB'; users = 3; signIns = 40 })
            legacySignIns    = @(@{ userPrincipalName = 'scanner@contoso.example'; clientApp = 'Authenticated SMTP'; count = 9 })
            devices          = @{ suggested = 'mixed' }
            externalForwards = @()
        } | ConvertTo-Json -Depth 10 | ConvertFrom-Json

        # Answers that can be signed off.
        $script:Complete = {
            @{
                'contacts.approver'       = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' }
                'contacts.staffContact'   = @{ displayName = 'Example IT support' }
                'people.accounts'         = @{ 'alice@contoso.example' = 'person'; 'bob@contoso.example' = 'person'; 'dan@contoso.example' = 'leaver'; 'scanner@contoso.example' = 'device' }
                'people.authenticator'    = @('yes')
                'people.pilot'            = @(@{ displayName = 'Bob Staff'; userPrincipalName = 'bob@contoso.example' })
                'admins.list'             = @{ 'alice@contoso.example' = 'keep' }
                'admins.method'           = 'phishingResistant'
                'locations.officeIps'     = @{ choice = 'has'; ips = @('203.0.113.10') }
                'locations.countries'     = @('GB')
                'locations.travel'        = 'ask'
                'devices.laptops'         = 'mixed'
                'devices.phones'          = 'personal'
                'apps.deviceCode'         = 'no'
                'email.forwardingDefault' = 'named'
                'email.reportPhish'       = 'provider'
                'sharing.external'        = 'invited'
                'sharing.teamsGuests'     = 'no'
                'timing.day'              = 'tue'
                'timing.comms'            = 'provider'
            }
        }
        $script:Check = { param($Answers) @(Test-CIPPBpSecurityAnswers -Questions $script:Questions -Answers (ConvertTo-CIPPBpSecurityAnswers -Questions $script:Questions -Answers $Answers -Snapshot $script:Snapshot) -Snapshot $script:Snapshot) }

        $script:Request = {
            param($Body, $Query = @{})
            $Principal = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"userDetails":"tech@partner.example"}'))
            [pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecBpSecurityQuestionnaire' }; Headers = @{ 'x-ms-client-principal' = $Principal }; Body = $Body; Query = $Query }
        }
        # The page sends JSON: the body arrives as objects, not hashtables.
        $script:AsSent = { param($Answers) $Answers | ConvertTo-Json -Depth 10 | ConvertFrom-Json }
    }

    BeforeEach {
        $script:Logs = [System.Collections.Generic.List[string]]::new()
        $script:Rows = [System.Collections.Generic.List[object]]::new()
        $script:Rows.Add([pscustomobject]@{ Table = 'BpSecuritySnapshots'; PartitionKey = 'contoso.example'; RowKey = 'latest'; Snapshot = ($script:Snapshot | ConvertTo-Json -Depth 10 -Compress) })
        $script:Rows.Add([pscustomobject]@{ Table = 'CippReplacemap'; PartitionKey = 'AllTenants'; RowKey = 'BP_BusinessName'; Value = 'Example IT' })
        $script:Rows.Add([pscustomobject]@{ Table = 'CippReplacemap'; PartitionKey = 'AllTenants'; RowKey = 'BP_ShortName'; Value = 'EX' })
    }

    Context 'questions.json' {
        It 'gives every list question a key, and every key field is in the snapshot rows' {
            $Lists = @($script:Questions.sections.questions | Where-Object type -EQ 'confirmList')
            $Lists.Count | Should -BeGreaterThan 3
            foreach ($L in $Lists) {
                @($L.key).Count | Should -BeGreaterThan 0 -Because $L.id
                foreach ($Field in @($L.key) + @($L.columns)) {
                    $Field | Should -BeIn @('displayName', 'userPrincipalName', 'jobTitle', 'licence', 'lastSignIn', 'roles', 'clientApp', 'lastSeen', 'mailbox', 'forwardsTo') -Because "$($L.id) shows $Field"
                }
            }
        }
        It 'uses only answer types the page knows' {
            foreach ($Q in $script:Questions.sections.questions) {
                $Q.type | Should -BeIn 'single', 'multi', 'person', 'people', 'peopleWithManager', 'confirmList', 'ipList', 'countryList', 'text', 'email' -Because $Q.id
            }
        }
    }

    Context 'rows and pre-filling' {
        It 'keys rows by the fields the question names' {
            $Rows = @(Get-CIPPBpSecurityQuestionRows -Question (& $script:Q 'apps.scanners') -Snapshot $script:Snapshot)
            $Rows.key | Should -Be 'scanner@contoso.example|Authenticated SMTP'
            @(Get-CIPPBpSecurityQuestionRows -Question (& $script:Q 'people.accounts') -Snapshot $script:Snapshot).Count | Should -Be 4
            @(Get-CIPPBpSecurityQuestionRows -Question (& $script:Q 'email.forwarding') -Snapshot $script:Snapshot).Count | Should -Be 0
        }
        It 'suggests what discovery can tell' {
            $P = ConvertTo-CIPPBpSecurityPrefill -Questions $script:Questions -Snapshot $script:Snapshot
            $P['contacts.approver'].userPrincipalName | Should -Be 'alice@contoso.example'
            $P['people.accounts']['dan@contoso.example'] | Should -Be 'leaver'
            $P['people.accounts']['scanner@contoso.example'] | Should -Be 'device'
            $P['people.authenticator'] | Should -Be @('yes')
            $P['locations.officeIps'].choice | Should -Be 'has'
            $P['locations.officeIps'].ips | Should -Be @('203.0.113.10')
            $P['locations.countries'] | Should -Be @('GB')
            $P['devices.laptops'] | Should -Be 'mixed'
        }
        It 'keeps admin rights for the provider''s setup accounts only' {
            $Snap = $script:Snapshot | ConvertTo-Json -Depth 10 | ConvertFrom-Json
            $Snap.users += [pscustomobject]@{ displayName = 'Example Setup'; userPrincipalName = 'setup@contoso.example'; suggested = 'provider' }
            $Snap.admins += [pscustomobject]@{ displayName = 'Example Setup'; userPrincipalName = 'setup@contoso.example'; roles = @('Global Administrator') }
            $P = ConvertTo-CIPPBpSecurityPrefill -Questions $script:Questions -Snapshot $Snap
            $P['people.accounts']['setup@contoso.example'] | Should -Be 'provider'
            $P['admins.list']['setup@contoso.example'] | Should -Be 'keep'
            $P['admins.list'].ContainsKey('alice@contoso.example') | Should -BeFalse
        }
        It 'leaves the customer''s decisions to them' {
            $P = ConvertTo-CIPPBpSecurityPrefill -Questions $script:Questions -Snapshot $script:Snapshot
            foreach ($Id in 'admins.list', 'admins.method', 'apps.scanners', 'people.pilot', 'locations.travel') { $P.ContainsKey($Id) | Should -BeFalse -Because $Id }
        }
        It 'suggests no office when nobody shares a connection, and only defaults without a snapshot' {
            $Lone = $script:Snapshot | ConvertTo-Json -Depth 10 | ConvertFrom-Json
            $Lone.signInIps = @($Lone.signInIps | ForEach-Object { $_.suggested = $false; $_ })
            (ConvertTo-CIPPBpSecurityPrefill -Questions $script:Questions -Snapshot $Lone).ContainsKey('locations.officeIps') | Should -BeFalse
            @((ConvertTo-CIPPBpSecurityPrefill -Questions $script:Questions -Snapshot $null).Keys) | Should -Be @('locations.countries')
        }
    }

    Context 'which questions are asked' {
        It 'asks follow-ups only for the answers that need them' {
            $A = & $script:Complete
            Test-CIPPBpSecurityQuestionShown -Question (& $script:Q 'people.noPhone') -Questions $script:Questions -Answers $A | Should -BeFalse
            $A['people.authenticator'] = @('some', 'manager')
            Test-CIPPBpSecurityQuestionShown -Question (& $script:Q 'people.noPhone') -Questions $script:Questions -Answers $A | Should -BeTrue
            Test-CIPPBpSecurityQuestionShown -Question (& $script:Q 'people.managerApproves') -Questions $script:Questions -Answers $A | Should -BeTrue
            Test-CIPPBpSecurityQuestionShown -Question (& $script:Q 'people.serviceAccounts') -Questions $script:Questions -Answers $A | Should -BeTrue
            Test-CIPPBpSecurityQuestionShown -Question (& $script:Q 'devices.unmanagedAllowed') -Questions $script:Questions -Answers $A | Should -BeTrue
            Test-CIPPBpSecurityQuestionShown -Question (& $script:Q 'email.reportPhishAddress') -Questions $script:Questions -Answers $A | Should -BeFalse
        }
    }

    Context 'tidying answers' {
        It 'keeps known questions and current rows, and trims' {
            $A = & $script:Complete
            $A['nonsense'] = 'x'
            $A['people.accounts']['gone@contoso.example'] = 'person'
            $A['timing.avoid'] = '  month end  '
            $A['people.pilot'] = @($A['people.pilot'][0], $A['people.pilot'][0])
            $C = ConvertTo-CIPPBpSecurityAnswers -Questions $script:Questions -Answers (& $script:AsSent $A) -Snapshot $script:Snapshot
            $C.ContainsKey('nonsense') | Should -BeFalse
            $C['people.accounts'].ContainsKey('gone@contoso.example') | Should -BeFalse
            $C['people.accounts'].Count | Should -Be 4
            $C['timing.avoid'] | Should -Be 'month end'
            @($C['people.pilot']).Count | Should -Be 1
        }
        It 'drops answers to questions no longer asked, at sign-off' {
            $A = & $script:Complete
            $A['people.noPhone'] = @(@{ displayName = 'Bob Staff'; userPrincipalName = 'bob@contoso.example' })
            (ConvertTo-CIPPBpSecurityAnswers -Questions $script:Questions -Answers $A).ContainsKey('people.noPhone') | Should -BeTrue
            (ConvertTo-CIPPBpSecurityAnswers -Questions $script:Questions -Answers $A -DropHidden).ContainsKey('people.noPhone') | Should -BeFalse
        }
    }

    Context 'checking answers' {
        It 'passes a complete set of answers' {
            & $script:Check (& $script:Complete) | Should -BeNullOrEmpty
        }
        It 'lists what is missing in the pre-filled answers' {
            $Problems = & $script:Check (ConvertTo-CIPPBpSecurityPrefill -Questions $script:Questions -Snapshot $script:Snapshot)
            $Problems.question | Should -Contain 'people.pilot'
            $Problems.question | Should -Contain 'admins.list'
            $Problems.question | Should -Not -Contain 'contacts.approver'
            $Problems.question | Should -Not -Contain 'email.forwarding'   # nothing forwards, so nothing to ask
        }
        It 'counts the rows still to answer' {
            $A = & $script:Complete
            $A['people.accounts'].Remove('dan@contoso.example')
            $A['people.accounts'].Remove('bob@contoso.example')
            (& $script:Check $A).text | Should -Be '2 of 4 still need an answer.'
        }
        It 'refuses <Name>' -ForEach @(
            @{ Name = 'an answer that is not an option'; Id = 'timing.day'; Value = 'sun'; Text = "'sun' isn't one of the answers." }
            @{ Name = '"Yes, everyone" with another answer'; Id = 'people.authenticator'; Value = @('yes', 'some'); Text = "'Yes, everyone' can't be picked with other answers." }
            @{ Name = 'an office address that is not an IP'; Id = 'locations.officeIps'; Value = @{ choice = 'has'; ips = @('203.0.113.10/24', 'office') }; Text = "'office' isn't an IP address." }
            @{ Name = 'an office with no addresses'; Id = 'locations.officeIps'; Value = @{ choice = 'has'; ips = @() }; Text = "List at least one office internet address, or say there's no fixed one." }
            @{ Name = 'a country that is not a code'; Id = 'locations.countries'; Value = @('GB', 'France'); Text = "'FRANCE' isn't a two-letter country code." }
            @{ Name = 'a pilot who is not an account'; Id = 'people.pilot'; Value = @(@{ displayName = 'Someone' }); Text = 'Someone must be picked from the tenant''s accounts.' }
            @{ Name = 'an approver who is not an account'; Id = 'contacts.approver'; Value = @{ displayName = 'A Director' }; Text = 'A Director must be picked from the tenant''s accounts.' }
        ) {
            $A = & $script:Complete
            $A[$Id] = $Value
            $Problems = & $script:Check $A
            $Problems.text | Should -Be $Text
            $Problems.question | Should -Be $Id
        }
        It 'checks follow-up answers: <Name>' -ForEach @(
            @{ Name = 'an internal phishing address'; Set = @{ 'email.reportPhish' = 'internal'; 'email.reportPhishAddress' = 'not-an-address' }; Text = "'not-an-address' isn't an email address." }
            @{ Name = 'a missing phishing address'; Set = @{ 'email.reportPhish' = 'internal' }; Text = 'Needs an answer.' }
            @{ Name = 'a manager approving their own sign-ins'; Set = @{ 'people.authenticator' = @('manager'); 'people.managerApproves' = @(@{ person = @{ displayName = 'Bob Staff'; userPrincipalName = 'bob@contoso.example' }; manager = @{ displayName = 'Bob Staff'; userPrincipalName = 'bob@contoso.example' } }) }; Text = "Bob Staff can't approve their own sign-ins." }
        ) {
            $A = & $script:Complete
            foreach ($K in $Set.Keys) { $A[$K] = $Set[$K] }
            (& $script:Check $A).text | Should -Be $Text
        }
    }

    Context 'endpoints' {
        It 'offers the suggested answers before any are saved' {
            $R = Invoke-ListBpSecurityQuestionnaire -Request (& $script:Request $null @{ tenantFilter = 'contoso-id' })
            $R.StatusCode | Should -Be 200
            $R.Body.Status | Should -Be 'new'
            $R.Body.Prefilled | Should -BeTrue
            $R.Body.Answers['devices.laptops'] | Should -Be 'mixed'
            $R.Body.Problems.question | Should -Contain 'people.pilot'
            $R.Body.Questions.signOff.declaration | Should -Match 'Example IT making these changes'
        }
        It 'saves a draft with what is still missing' {
            $A = & $script:Complete
            $A.Remove('people.pilot')
            $R = Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request @{ tenantFilter = 'contoso.example'; Action = 'Save'; Answers = (& $script:AsSent $A) })
            $R.StatusCode | Should -Be 200
            $R.Body.Results | Should -Be 'Answers saved. 1 thing still needs sorting before sign-off.'
            $Saved = Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example'
            $Saved.status | Should -Be 'draft'
            $Saved.savedBy | Should -Be 'tech@partner.example'
            $Saved.snapshotTakenAt | Should -Be '2026-12-08T12:00:00Z'
            $Saved.answers['people.accounts']['dan@contoso.example'] | Should -Be 'leaver'
            $L = Invoke-ListBpSecurityQuestionnaire -Request (& $script:Request $null @{ tenantFilter = 'contoso.example' })
            $L.Body.Status | Should -Be 'draft'
            $L.Body.Prefilled | Should -BeFalse
            $L.Body.SnapshotChanged | Should -BeFalse
            $L.Body.Problems.question | Should -Be 'people.pilot'
        }
        It 'signs off only when the approver agreed and nothing is missing' {
            $A = & $script:AsSent (& $script:Complete)
            $R = Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request @{ tenantFilter = 'contoso.example'; Action = 'SignOff'; Answers = $A })
            $R.StatusCode | Should -Be 400
            $Partial = & $script:Complete
            $Partial.Remove('timing.day')
            $R = Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request @{ tenantFilter = 'contoso.example'; Action = 'SignOff'; Approved = $true; Answers = (& $script:AsSent $Partial) })
            $R.StatusCode | Should -Be 400
            (Invoke-ListBpSecurityQuestionnaire -Request (& $script:Request $null @{ tenantFilter = 'contoso.example' })).Body.Problems.question | Should -Be 'timing.day'
            (Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example').status | Should -Be 'draft'

            $R = Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request @{ tenantFilter = 'contoso.example'; Action = 'SignOff'; Approved = $true; Answers = $A })
            $R.StatusCode | Should -Be 200
            $R.Body.Results | Should -Be 'Signed off by Alice Admin, recorded by tech@partner.example.'
            $Saved = Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example'
            $Saved.status | Should -Be 'signedOff'
            $Saved.signOff.approver.userPrincipalName | Should -Be 'alice@contoso.example'
            $Saved.signOff.declaration | Should -Match '^I confirm .* Example IT '
        }
        It 'locks signed-off answers until they are reopened' {
            $A = & $script:AsSent (& $script:Complete)
            $null = Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request @{ tenantFilter = 'contoso.example'; Action = 'SignOff'; Approved = $true; Answers = $A })
            (Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request @{ tenantFilter = 'contoso.example'; Action = 'Save'; Answers = $A })).StatusCode | Should -Be 409
            $R = Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request @{ tenantFilter = 'contoso.example'; Action = 'Reopen' })
            $R.StatusCode | Should -Be 200
            (Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example').status | Should -Be 'draft'
            (Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request @{ tenantFilter = 'contoso.example'; Action = 'Save'; Answers = $A })).StatusCode | Should -Be 200
        }
        It 'notices discovery was run again after the answers were saved' {
            $null = Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request @{ tenantFilter = 'contoso.example'; Action = 'Save'; Answers = (& $script:AsSent (& $script:Complete)) })
            $Newer = $script:Snapshot | ConvertTo-Json -Depth 10 | ConvertFrom-Json
            $Newer.takenAt = '2026-12-09T12:00:00Z'
            ($script:Rows | Where-Object Table -EQ 'BpSecuritySnapshots').Snapshot = $Newer | ConvertTo-Json -Depth 10 -Compress
            (Invoke-ListBpSecurityQuestionnaire -Request (& $script:Request $null @{ tenantFilter = 'contoso.example' })).Body.SnapshotChanged | Should -BeTrue
        }
        It 'refuses <Name>' -ForEach @(
            @{ Name = 'all tenants'; Body = @{ tenantFilter = 'AllTenants'; Action = 'Save' }; Status = 400 }
            @{ Name = 'an unknown action'; Body = @{ tenantFilter = 'contoso.example'; Action = 'Delete' }; Status = 400 }
            @{ Name = 'a tenant CIPP does not manage'; Body = @{ tenantFilter = 'other.example'; Action = 'Save' }; Status = 400 }
            @{ Name = 'reopening nothing'; Body = @{ tenantFilter = 'contoso.example'; Action = 'Reopen' }; Status = 400 }
        ) {
            (Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request $Body)).StatusCode | Should -Be $Status
        }
        It 'needs discovery first' {
            $script:Rows.Remove(($script:Rows | Where-Object Table -EQ 'BpSecuritySnapshots'))
            $R = Invoke-ExecBpSecurityQuestionnaire -Request (& $script:Request @{ tenantFilter = 'contoso.example'; Action = 'Save'; Answers = @{} })
            $R.StatusCode | Should -Be 400
            $R.Body.Results | Should -Match 'Run discovery'
        }
    }
}
