# Pester tests for the Business Premium security add-on's customer portal link (bp-security): what is sent to the
# portal, admin consent for its sign-in app, calling its API, and the two endpoints. The portal and Microsoft Graph
# are stand-ins; all data is synthetic.

Describe 'Business Premium security customer portal' {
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
            @($script:Rows | Where-Object { $_.Table -eq $Context -and ($Filter -notmatch 'PartitionKey' -or $Filter -match "PartitionKey eq '$([regex]::Escape($_.PartitionKey))'") -and ($Filter -notmatch 'RowKey' -or $Filter -match "RowKey eq '$($_.RowKey)'") })
        }
        function Add-CIPPAzDataTableEntity {
            param($Context, $Entity, [switch]$Force)
            $Existing = @($script:Rows | Where-Object { $_.Table -eq $Context -and $_.PartitionKey -eq $Entity.PartitionKey -and $_.RowKey -eq $Entity.RowKey })
            foreach ($Row in $Existing) { $null = $script:Rows.Remove($Row) }
            $script:Rows.Add([pscustomobject](@{ Table = $Context } + $Entity))
        }
        function Get-Tenants { param($TenantFilter) if ($TenantFilter -in 'contoso.example') { [pscustomobject]@{ defaultDomainName = 'contoso.example'; displayName = 'Contoso (synthetic)'; customerId = '11111111-2222-3333-4444-555555555555' } } }

        # Microsoft Graph in the customer tenant.
        function New-GraphGetRequest {
            param($uri, $tenantid)
            $script:Graph.Add("GET $uri")
            if ($uri -match "appId eq '00000003") { return @([pscustomobject]@{ id = 'graph-sp' }) }
            if ($uri -match 'servicePrincipals\?') { return @($script:PortalSp | Where-Object { $_ }) }
            if ($uri -match 'oauth2PermissionGrants') { return @($script:Grants) }
        }
        function New-GraphPOSTRequest {
            param($uri, $tenantid, $type, $body, $contentType)
            $script:Graph.Add("$type $uri $body")
            if ($uri -match 'servicePrincipals$') { $script:PortalSp = [pscustomobject]@{ id = 'portal-sp' }; return $script:PortalSp }
            [pscustomobject]@{ id = 'grant-1' }
        }

        # The portal, as Invoke-WebRequest sees it.
        function Get-CIPPAzIdentityToken { param($ResourceUrl) $script:TokenFor = $ResourceUrl; 'managed-identity-token' }
        function Invoke-WebRequest {
            param($Uri, $Method, $Headers, $Body, $ContentType, [switch]$SkipHttpErrorCheck, $TimeoutSec)
            $Sent = if ($Body) { [System.Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json -Depth 20 }
            $script:Calls.Add([pscustomobject]@{ Uri = $Uri; Method = $Method; Headers = $Headers; Body = $Sent })
            $Reply = & $script:Portal $Method $Uri $Sent
            [pscustomobject]@{ StatusCode = $Reply.Status; Content = ($Reply.Body | ConvertTo-Json -Depth 20) }
        }

        foreach ($Name in 'Get-CIPPBpSecurityConfig', 'Get-CIPPBpSecurityVariables', 'Read-CIPPBpSecurityFile', 'Get-CIPPBpSecuritySnapshot', 'Get-CIPPBpSecuritySettings',
            'Test-CIPPBpSecuritySettings', 'Get-CIPPBpSecurityQuestionRows', 'ConvertTo-CIPPBpSecurityPrefill', 'Add-CIPPBpSecuritySuggestion', 'ConvertTo-CIPPBpSecurityAnswers', 'Test-CIPPBpSecurityQuestionShown',
            'Test-CIPPBpSecurityAnswers', 'Get-CIPPBpSecurityAnswers', 'Save-CIPPBpSecurityAnswers', 'Add-CIPPBpSecurityRound', 'Get-CIPPBpSecurityQuestionFingerprint', 'ConvertTo-CIPPBpSecurityPortalSnapshot', 'Invoke-CIPPBpSecurityPortalApi',
            'Set-CIPPBpSecurityPortalConsent', 'Get-CIPPBpSecurityPortalLink', 'Invoke-ListBpSecurityPortal', 'Invoke-ExecBpSecurityPortal') {
            . (& $Find "$Name.ps1")
        }

        $script:Snapshot = @{
            schema           = 1
            takenAt          = '2026-12-08T12:00:00Z'
            sources          = @(@{ type = 'Users'; count = 4 })
            primaryContact   = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' }
            users            = @(
                @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example'; suggested = 'person' }
                @{ displayName = 'Bob Staff'; userPrincipalName = 'bob@contoso.example'; suggested = 'person' }
            )
            admins           = @(@{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example'; roles = @('Global Administrator') })
            signInIps        = @(@{ ip = '203.0.113.10'; users = 2; suggested = $true })
            signInCountries  = @(@{ country = 'GB'; users = 2 })
            legacySignIns    = @()
            devices          = @{ suggested = 'company' }
            externalForwards = @()
            ready            = @{ licences = $true }
            flags            = @(@{ level = 'warning'; area = 'Email'; text = 'For us only' })
        }
        $script:Settings = @{ supportMailbox = 'support@partner.example'; portalUrl = 'https://portal.partner.example'; portalSignInAppId = 'aaaaaaaa-0000-0000-0000-000000000001'; portalApiAppId = 'aaaaaaaa-0000-0000-0000-000000000002' }

        $script:Request = {
            param($Body, $Query = @{})
            $Principal = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"userDetails":"tech@partner.example"}'))
            [pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecBpSecurityPortal' }; Headers = @{ 'x-ms-client-principal' = $Principal }; Body = $Body; Query = $Query }
        }
        $script:Exec = { param($Body) Invoke-ExecBpSecurityPortal -Request (& $script:Request ([pscustomobject]$Body)) }
        $script:Alice = @{ email = 'alice@contoso.example'; displayName = 'Alice Admin'; role = 'approver' }
        $script:Bob = @{ email = 'bob@contoso.example'; displayName = 'Bob Staff'; role = 'contributor' }
        $script:EngagementId = '99999999-8888-7777-6666-555555555555'
        # A portal that answers create with 201 and get with the engagement in $script:Remote.
        $script:DefaultPortal = {
            param($Method, $Uri, $Sent)
            switch ($Method) {
                'POST' { @{ Status = 201; Body = @{ id = $script:EngagementId; status = 'open'; answersStatus = 'new' } } }
                'GET' { if ($script:Remote) { @{ Status = 200; Body = $script:Remote } } else { @{ Status = 404; Body = @{ message = 'No such engagement.' } } } }
                'PATCH' { @{ Status = 200; Body = @{ id = $script:EngagementId } } }
            }
        }
        $script:Invited = {
            $null = Get-CIPPBpSecurityPortalLink -Domain 'contoso.example' -Set @{ engagementId = $script:EngagementId; tenantId = '11111111-2222-3333-4444-555555555555'; invitedAt = '2026-12-10T09:00:00Z'; invitedBy = 'tech@partner.example'; snapshotTakenAt = '2026-12-08T12:00:00Z'; status = 'open' }
        }
    }

    BeforeEach {
        $script:Logs = [System.Collections.Generic.List[string]]::new()
        $script:Graph = [System.Collections.Generic.List[string]]::new()
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        $script:PortalSp = $null
        $script:Grants = @()
        $script:Remote = $null
        $script:Portal = $script:DefaultPortal
        $script:Rows = [System.Collections.Generic.List[object]]::new()
        $script:Rows.Add([pscustomobject]@{ Table = 'BpSecuritySnapshots'; PartitionKey = 'contoso.example'; RowKey = 'latest'; Snapshot = ($script:Snapshot | ConvertTo-Json -Depth 10 -Compress) })
        $script:Rows.Add([pscustomobject]@{ Table = 'CippReplacemap'; PartitionKey = 'AllTenants'; RowKey = 'BP_BusinessName'; Value = 'Example IT' })
        $script:Rows.Add([pscustomobject]@{ Table = 'CippReplacemap'; PartitionKey = 'AllTenants'; RowKey = 'BP_ShortName'; Value = 'EX' })
        $script:Rows.Add([pscustomobject]@{ Table = 'AddonSettings'; PartitionKey = 'bp-security'; RowKey = 'settings'; Settings = ($script:Settings | ConvertTo-Json -Compress) })
    }

    Context 'settings' {
        It 'takes a portal address and app IDs, tidied' {
            $Clean = Test-CIPPBpSecuritySettings -Settings @{ supportMailbox = 'support@partner.example'; portalUrl = 'https://Portal.Partner.Example/'; portalSignInAppId = 'AAAAAAAA-0000-0000-0000-000000000001' }
            $Clean.portalUrl | Should -Be 'https://portal.partner.example'
            $Clean.portalSignInAppId | Should -Be 'aaaaaaaa-0000-0000-0000-000000000001'
            $Clean.portalApiAppId | Should -Be ''
        }
        It 'refuses <Name>' -ForEach @(
            @{ Name = 'a plain http address'; Set = @{ portalUrl = 'http://portal.partner.example' }; Text = '*https://*' }
            @{ Name = 'an address with a path'; Set = @{ portalUrl = 'https://portal.partner.example/api' }; Text = '*no path*' }
            @{ Name = 'an app ID that is not an ID'; Set = @{ portalApiAppId = 'my-app' }; Text = '*must be an ID*' }
        ) {
            { Test-CIPPBpSecuritySettings -Settings (@{ supportMailbox = 'support@partner.example' } + $Set) } | Should -Throw -ExpectedMessage $Text
        }
    }

    Context 'what the portal gets' {
        It 'sends the snapshot without what is only for us' {
            $Sent = ConvertTo-CIPPBpSecurityPortalSnapshot -Snapshot ($script:Snapshot | ConvertTo-Json -Depth 10 | ConvertFrom-Json)
            $Sent.users.Count | Should -Be 2
            $Sent.takenAt | Should -Be '2026-12-08T12:00:00Z'
            $Sent.PSObject.Properties.Name | Should -Not -Contain 'flags'
            $Sent.PSObject.Properties.Name | Should -Not -Contain 'ready'
            $Sent.PSObject.Properties.Name | Should -Not -Contain 'sources'
        }
        It 'calls the API with the managed identity token in its own header' {
            $script:Remote = @{ id = $script:EngagementId }
            $R = Invoke-CIPPBpSecurityPortalApi -Settings $script:Settings -Method GET -Id $script:EngagementId
            $R.Status | Should -Be 200
            $script:TokenFor | Should -Be 'api://aaaaaaaa-0000-0000-0000-000000000002'
            $script:Calls[0].Uri | Should -Be "https://portal.partner.example/api/manage/engagements/$($script:EngagementId)"
            $script:Calls[0].Headers['X-Portal-Admin-Token'] | Should -Be 'Bearer managed-identity-token'
            $script:Calls[0].Headers.Keys | Should -Not -Contain 'Authorization'
        }
        It 'returns the portal''s refusals instead of throwing, and refuses odd IDs' {
            $R = Invoke-CIPPBpSecurityPortalApi -Settings $script:Settings -Method GET -Id $script:EngagementId
            $R.Status | Should -Be 404
            $R.Body.message | Should -Be 'No such engagement.'
            { Invoke-CIPPBpSecurityPortalApi -Settings $script:Settings -Id '../other' } | Should -Throw "*isn't a portal engagement ID*"
        }
    }

    Context 'admin consent for the portal sign-in app' {
        It 'adds the app and consents for sign-in only' {
            $R = Set-CIPPBpSecurityPortalConsent -TenantFilter 'contoso.example' -AppId $script:Settings.portalSignInAppId
            $R.Changed | Should -BeTrue
            $Posts = @($script:Graph | Where-Object { $_ -like 'POST*' })
            $Posts[0] | Should -Match 'servicePrincipals .*"appId":"aaaaaaaa-0000-0000-0000-000000000001"'
            $Posts[1] | Should -Match 'oauth2PermissionGrants .*"scope":"openid profile email"'
            $Posts[1] | Should -Match '"consentType":"AllPrincipals"'
        }
        It 'only adds missing scopes to an existing grant, keeping the others' {
            $script:PortalSp = [pscustomobject]@{ id = 'portal-sp' }
            $script:Grants = @([pscustomobject]@{ id = 'g1'; resourceId = 'graph-sp'; consentType = 'AllPrincipals'; scope = 'openid User.Read' })
            $R = Set-CIPPBpSecurityPortalConsent -TenantFilter 'contoso.example' -AppId $script:Settings.portalSignInAppId
            $R.Message | Should -Match 'added profile, email'
            $Patch = @($script:Graph | Where-Object { $_ -like 'PATCH*' })
            $Patch.Count | Should -Be 1
            $Patch[0] | Should -Match 'oauth2PermissionGrants/g1 .*"scope":"openid User.Read profile email"'
        }
        It 'changes nothing when consent is already there' {
            $script:PortalSp = [pscustomobject]@{ id = 'portal-sp' }
            $script:Grants = @([pscustomobject]@{ id = 'g1'; resourceId = 'graph-sp'; consentType = 'AllPrincipals'; scope = 'openid profile email' })
            (Set-CIPPBpSecurityPortalConsent -TenantFilter 'contoso.example' -AppId $script:Settings.portalSignInAppId).Changed | Should -BeFalse
            @($script:Graph | Where-Object { $_ -notlike 'GET*' }).Count | Should -Be 0
        }
    }

    Context 'inviting' {
        It 'needs the portal set up' {
            $script:Rows.Remove(($script:Rows | Where-Object Table -EQ 'AddonSettings'))
            $R = & $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Invite'; Contacts = @($script:Alice) }
            $R.StatusCode | Should -Be 400
            $R.Body.Results | Should -Match 'Set up the customer portal'
            $script:Calls.Count | Should -Be 0
        }
        It 'makes the approver picked the one the answers name' {
            $R = & $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Invite'; Contacts = @(@{ email = 'Bob@contoso.example'; displayName = 'Bob Staff'; role = 'approver' }) }
            $R.StatusCode | Should -Be 200
            $Sent = ($script:Calls | Where-Object Method -EQ 'POST' | Select-Object -Last 1).Body
            $Sent.answers.'contacts.approver'.userPrincipalName | Should -Be 'bob@contoso.example'
            $Sent.answers.'contacts.approver'.displayName | Should -Be 'Bob Staff'
            $Sent.contacts[0].role | Should -Be 'approver'
        }
        It 'gives consent, opens the engagement and remembers it' {
            $R = & $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Invite'; Contacts = @($script:Alice, $script:Bob) }
            $R.StatusCode | Should -Be 200
            $R.Body.Link | Should -Be 'https://portal.partner.example/'
            $R.Body.Results | Should -Match 'gave admin consent'
            $Sent = $script:Calls[0].Body
            $script:Calls[0].Method | Should -Be 'POST'
            $Sent.tenantId | Should -Be '11111111-2222-3333-4444-555555555555'
            $Sent.customerName | Should -Be 'Contoso (synthetic)'
            $Sent.contacts.email | Should -Be @('alice@contoso.example', 'bob@contoso.example')
            $Sent.questions.signOff.declaration | Should -Match 'Example IT'
            $Sent.snapshot.PSObject.Properties.Name | Should -Not -Contain 'flags'
            $Sent.answers.'contacts.approver'.userPrincipalName | Should -Be 'alice@contoso.example'
            @($Sent.answers.'contacts.staffContact').Count | Should -Be 1
            $Sent.answers.'contacts.staffContact'[0].userPrincipalName | Should -Be 'support@partner.example'
            $Sent.answers.'contacts.staffContact'.displayName | Should -Be 'Example IT support'
            $Sent.questions.sections[0].questions[2].suggestPerson.userPrincipalName | Should -Be 'support@partner.example'
            (Get-CIPPBpSecurityPortalLink -Domain 'contoso.example').engagementId | Should -Be $script:EngagementId
        }
        It 'does not invite twice, but can again once closed' {
            & $script:Invited
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Invite'; Contacts = @($script:Alice) }).StatusCode | Should -Be 409
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Close' }).StatusCode | Should -Be 200
            (Get-CIPPBpSecurityPortalLink -Domain 'contoso.example').status | Should -Be 'closed'
            $script:Calls[-1].Body.status | Should -Be 'closed'
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Invite'; Contacts = @($script:Alice) }).StatusCode | Should -Be 200
        }
        It 'links to an engagement the portal already has open' {
            $script:Portal = { param($Method) @{ Status = 409; Body = @{ message = 'This customer already has an open engagement.'; id = '12121212-1212-1212-1212-121212121212' } } }
            $R = & $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Invite'; Contacts = @($script:Alice) }
            $R.StatusCode | Should -Be 200
            $R.Body.Results | Should -Match 'already had an open engagement'
            (Get-CIPPBpSecurityPortalLink -Domain 'contoso.example').engagementId | Should -Be '12121212-1212-1212-1212-121212121212'
        }
        It 'shows the portal''s message when it refuses' {
            $script:Portal = { param($Method) @{ Status = 401; Body = @{ message = 'Not allowed: Wrong audience.' } } }
            $R = & $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Invite'; Contacts = @($script:Alice) }
            $R.StatusCode | Should -Be 502
            $R.Body.Results | Should -Match 'The portal said: Not allowed: Wrong audience. \(401\)'
            Get-CIPPBpSecurityPortalLink -Domain 'contoso.example' | Should -BeNullOrEmpty
        }
    }

    Context 'bringing the answers back' {
        BeforeEach {
            & $script:Invited
            $script:Remote = @{
                id = $script:EngagementId; status = 'open'; answersStatus = 'draft'; revision = 3; savedAt = '2026-12-11T10:00:00Z'; savedBy = 'bob@contoso.example'
                questionsVersion = '1'; problems = @(@{ question = 'people.pilot'; text = 'Needs an answer.' })
                answers = @{ 'contacts.approver' = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' }; 'timing.day' = 'wed' }
                contacts = @(@{ email = 'alice@contoso.example'; displayName = 'Alice Admin'; role = 'approver'; signedIn = $true })
                log = @(@{ at = '2026-12-11T10:00:00Z'; action = 'saved'; by = 'bob@contoso.example'; detail = 'timing.day' })
            }
        }
        It 'copies a draft into CIPP as a draft' {
            $R = & $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Fetch' }
            $R.StatusCode | Should -Be 200
            $R.Body.Results | Should -Match "draft answers .*1 thing still needs answering"
            $Saved = Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example'
            $Saved.status | Should -Be 'draft'
            $Saved.answers['timing.day'] | Should -Be 'wed'
            $Saved.basis.source | Should -Be 'portal'
            $Saved.basis.by | Should -Be 'bob@contoso.example'
            $Saved.basis.at | Should -Be '2026-12-11T10:00:00Z'
            $Saved.basis.fingerprint | Should -BeNullOrEmpty
        }
        It 'remembers which questions the customer saw, to compare with today''s' {
            $script:Remote.questions = (Get-CIPPBpSecurityConfig).Questions
            $null = & $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Fetch' }
            (Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example').basis.fingerprint.Keys | Should -Contain 'timing.day'
        }
        It 'copies signed-off answers with who signed them off, once' {
            $script:Remote.answersStatus = 'signedOff'
            $script:Remote.signOff = @{ approver = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' }; at = '2026-12-12T15:30:00Z'; how = 'Signed off in the portal'; declaration = 'I agree.'; signedInAs = @{ email = 'alice@contoso.example'; objectId = 'o1'; tenantId = '11111111-2222-3333-4444-555555555555' } }
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Fetch' }).Body.Results | Should -Match 'Alice Admin signed off in the portal on 2026-12-12T15:30:00Z'
            $Saved = Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example'
            $Saved.status | Should -Be 'signedOff'
            $Saved.signOff.recordedBy | Should -Be 'Customer portal'
            $Saved.signOff.signedInAs.email | Should -Be 'alice@contoso.example'
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Fetch' }).Body.Results | Should -Be 'CIPP already has these signed-off answers.'
        }
        It 'does not overwrite answers signed off in CIPP' {
            $null = Save-CIPPBpSecurityAnswers -Domain 'contoso.example' -Answers @{ 'timing.day' = 'tue' } -Status 'signedOff' -SignOff @{ at = '2026-12-01T10:00:00Z'; recordedBy = 'tech@partner.example' }
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Fetch' }).StatusCode | Should -Be 409
            (Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example').answers['timing.day'] | Should -Be 'tue'
        }
        It 'reopens on the portal and in CIPP when the portal signed off' {
            $null = Save-CIPPBpSecurityAnswers -Domain 'contoso.example' -Answers @{ 'timing.day' = 'wed' } -Status 'signedOff' -SignOff @{ at = '2026-12-12T15:30:00Z'; recordedBy = 'Customer portal' }
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Reopen' }).StatusCode | Should -Be 200
            $script:Calls[-1].Body.reopen | Should -BeTrue
            (Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example').status | Should -Be 'draft'
        }
        It 'sends the latest discovery' {
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Refresh' }).StatusCode | Should -Be 200
            $script:Calls[-1].Method | Should -Be 'PATCH'
            $script:Calls[-1].Body.snapshot.users.Count | Should -Be 2
            $script:Calls[-1].Body.questions.sections.Count | Should -BeGreaterThan 3
        }
        It 'changes the contacts' {
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Contacts'; Contacts = @($script:Alice, $script:Bob) }).StatusCode | Should -Be 200
            $script:Calls[-1].Body.contacts.role | Should -Be @('approver', 'contributor')
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Contacts'; Contacts = @($script:Bob) }).Body.Results | Should -Be 'Pick exactly one approver.'
        }
        It 'changes the approver on the portal and in the draft in CIPP' {
            $null = Save-CIPPBpSecurityAnswers -Domain 'contoso.example' -Answers @{ 'contacts.approver' = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' }; 'timing.day' = 'wed' } -Status 'draft'
            $Contacts = @(@{ email = 'bob@contoso.example'; displayName = 'Bob Staff'; role = 'approver' }, @{ email = 'alice@contoso.example'; displayName = 'Alice Admin'; role = 'contributor' })
            (& $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Contacts'; Contacts = $Contacts }).StatusCode | Should -Be 200
            $script:Calls[-1].Body.approver.userPrincipalName | Should -Be 'bob@contoso.example'
            $Saved = Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example'
            $Saved.answers['contacts.approver'].userPrincipalName | Should -Be 'bob@contoso.example'
            $Saved.answers['timing.day'] | Should -Be 'wed'
            $Saved.status | Should -Be 'draft'
        }
        It 'leaves signed-off answers in CIPP alone when the approver changes' {
            $null = Save-CIPPBpSecurityAnswers -Domain 'contoso.example' -Answers @{ 'contacts.approver' = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' } } -Status 'signedOff' -SignOff @{ at = '2026-12-01T10:00:00Z' }
            $null = & $script:Exec @{ tenantFilter = 'contoso.example'; Action = 'Contacts'; Contacts = @(@{ email = 'bob@contoso.example'; displayName = 'Bob Staff'; role = 'approver' }) }
            (Get-CIPPBpSecurityAnswers -TenantFilter 'contoso.example').answers['contacts.approver'].userPrincipalName | Should -Be 'alice@contoso.example'
        }
    }

    Context 'the page' {
        It 'says when the portal is not set up' {
            $script:Rows.Remove(($script:Rows | Where-Object Table -EQ 'AddonSettings'))
            $R = Invoke-ListBpSecurityPortal -Request (& $script:Request $null @{ tenantFilter = 'contoso.example' })
            $R.Body.Configured | Should -BeFalse
            $R.Body.Suggested.approver.userPrincipalName | Should -Be 'alice@contoso.example'
        }
        It 'shows the engagement from the portal' {
            & $script:Invited
            $script:Remote = @{ id = $script:EngagementId; status = 'open'; answersStatus = 'draft'; contacts = @(@{ email = 'alice@contoso.example'; role = 'approver'; signedIn = $false }); problems = @(); log = @() }
            $R = Invoke-ListBpSecurityPortal -Request (& $script:Request $null @{ tenantFilter = 'contoso.example' })
            $R.Body.Engagement.answersStatus | Should -Be 'draft'
            $R.Body.Engagement.link | Should -Be 'https://portal.partner.example/'
            $R.Body.Invite.invitedBy | Should -Be 'tech@partner.example'
        }
        It 'says when the portal no longer has it' {
            & $script:Invited
            $R = Invoke-ListBpSecurityPortal -Request (& $script:Request $null @{ tenantFilter = 'contoso.example' })
            $R.Body.PortalError | Should -Match 'no longer has this engagement'
        }
    }
}
