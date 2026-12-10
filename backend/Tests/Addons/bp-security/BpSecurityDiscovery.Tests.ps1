# Pester tests for the Business Premium security add-on's discovery (bp-security): turning a tenant's data into the
# snapshot that pre-fills the questionnaire, reading it (CIPP's cache and Graph faked), saving it and the two
# endpoints. All data is synthetic.

Describe 'Business Premium security discovery' {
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
        function Get-CippPartnerTenantInfo { [pscustomobject]@{ orgName = 'Example Partner Ltd' } }
        function Get-Tenants { param($TenantFilter) if ($TenantFilter -in 'contoso.example', 'contoso-id') { [pscustomobject]@{ defaultDomainName = 'contoso.example'; displayName = 'Contoso (synthetic)' } } }
        function Get-CIPPDbItem { param($TenantFilter, [switch]$CountsOnly) foreach ($T in $script:Cache.Keys) { [pscustomobject]@{ RowKey = "$T-Count"; Timestamp = [datetimeoffset]'2026-12-01T02:00:00Z' } } }
        function New-CIPPDbRequest { param($TenantFilter, $Type) if ($script:CacheFails -eq $Type) { throw 'synthetic cache failure' }; $script:Cache[$Type] }
        function New-GraphGetRequest {
            param($uri, $tenantid, $noPagination, [switch]$SkipValueExtraction)
            $script:GraphCalls.Add($uri)
            if ($uri -like '*expand=manager*') { return $script:ManagerRows }
        }
        # Sign-ins: one request per day; the synthetic sign-ins all come back for the first (newest) day.
        function New-GraphBulkRequest {
            param($Requests, $tenantid, $Version)
            $script:BulkRequests = @($Requests)
            foreach ($R in $Requests) {
                if ($script:SignInsFail) {
                    [pscustomobject]@{ id = $R.id; status = 403; body = @{ error = @{ message = 'Tenant does not have premium license' } } }
                } else {
                    [pscustomobject]@{ id = $R.id; status = 200; body = @{ value = @(if ($R.id -eq '0') { $script:SignInRows }) }; PagingIncomplete = ($script:Partial -and $R.id -eq '1') }
                }
            }
        }

        foreach ($Name in 'Get-CIPPBpSecurityConfig', 'Get-CIPPBpSecurityVariables', 'Read-CIPPBpSecurityFile', 'Get-CIPPBpSecurityDiscoveryData', 'ConvertTo-CIPPBpSecuritySnapshot', 'Get-CIPPBpSecuritySettings',
            'Invoke-CIPPBpSecurityDiscovery', 'Get-CIPPBpSecuritySnapshot', 'Invoke-ExecBpSecurityDiscovery', 'Invoke-ListBpSecurityDiscovery') {
            . (& $Find "$Name.ps1")
        }
        $script:Rules = (Get-CIPPBpSecurityConfig -Raw).Baseline.discovery
        $script:Now = [datetime]'2026-12-08T12:00:00Z'

        $BP = 'cbdc14ab-d96c-4c30-b9f4-6ada7cdc1d46'
        # Business Premium's Entra ID P1 and Intune service plans, as Graph lists them on a user.
        $BPPlans = @(@{ servicePlanId = '41781fb2-bc02-4b7c-bd55-b576c07bb09d'; capabilityStatus = 'Enabled' }, @{ servicePlanId = 'c1ec4a95-1f05-45b3-a911-aa3fa01094f5'; capabilityStatus = 'Enabled' })
        $Std = 'f245ecc8-75af-4f8e-b61f-27d8114de5f3'   # Business Standard
        $User = {
            param($Upn, $Name, $Sku, $LastDays, $Extra = @{})
            $U = @{
                id = "id-$Upn"; displayName = $Name; userPrincipalName = "$Upn@contoso.example"; jobTitle = 'Staff'; accountEnabled = $true; userType = 'Member'
                createdDateTime = '2024-01-01T00:00:00Z'; assignedLicenses = @(if ($Sku) { @{ skuId = $Sku } }); assignedPlans = @(if ($Sku -eq $BP) { $BPPlans })
                signInActivity = @{ lastSuccessfulSignInDateTime = $(if ($null -ne $LastDays) { $script:Now.AddDays(-$LastDays).ToString('o') }) }
            }
            foreach ($K in $Extra.Keys) { $U[$K] = $Extra[$K] }
            [pscustomobject]$U
        }
        $SignIn = { param($Upn, $Ip, $Country, $App = 'Browser', $DaysAgo = 1) [pscustomobject]@{ createdDateTime = $script:Now.AddDays(-$DaysAgo).ToString('o'); userPrincipalName = "$Upn@contoso.example"; ipAddress = $Ip; clientAppUsed = $App; location = @{ city = 'Town'; countryOrRegion = $Country } } }

        $script:NewTenant = {
            $script:Cache = @{
                Users                     = @(
                    (& $User 'alice' 'Alice Admin' $BP 1)
                    (& $User 'bob' 'Bob Staff' $BP 2)
                    (& $User 'carol' 'Carol Standard' $Std 3)
                    (& $User 'dan' 'Dan Leaver' $BP 200)
                    (& $User 'scanner' 'Scanner' $null $null)
                    (& $User 'info' 'Info Shared' $null $null)
                    (& $User 'room' 'Meeting Room' $null $null)
                    (& $User 'gone' 'Disabled Person' $BP 400 @{ accountEnabled = $false })
                    (& $User 'guest' 'A Guest' $null 5 @{ userType = 'Guest' })
                )
                MFAState                  = @(
                    [pscustomobject]@{ UPN = 'alice@contoso.example'; MFARegistration = $true; MFAMethods = @('microsoftAuthenticatorPush', 'mobilePhone') }
                    [pscustomobject]@{ UPN = 'bob@contoso.example'; MFARegistration = $true; MFAMethods = @('mobilePhone') }
                    [pscustomobject]@{ UPN = 'carol@contoso.example'; MFARegistration = $false; MFAMethods = @() }
                    [pscustomobject]@{ UPN = 'dan@contoso.example'; MFARegistration = $true; MFAMethods = @('microsoftAuthenticatorPush') }
                )
                Roles                     = @(
                    [pscustomobject]@{ displayName = 'Global Administrator'; members = @(@{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' }, @{ displayName = 'Carol Standard'; userPrincipalName = 'carol@contoso.example' }) }
                    [pscustomobject]@{ displayName = 'Exchange Administrator'; members = @(@{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' }, @{ displayName = 'An App'; appId = 'app-1' }) }
                )
                Mailboxes                 = @(
                    [pscustomobject]@{ UserPrincipalName = 'bob@contoso.example'; RecipientTypeDetails = 'UserMailbox'; ForwardingSmtpAddress = 'smtp:bob.home@mail.example'; DeliverToMailboxAndForward = $true }
                    [pscustomobject]@{ UserPrincipalName = 'carol@contoso.example'; RecipientTypeDetails = 'UserMailbox'; ForwardingSmtpAddress = 'smtp:alice@contoso.example' }
                    [pscustomobject]@{ UserPrincipalName = 'info@contoso.example'; RecipientTypeDetails = 'SharedMailbox' }
                    [pscustomobject]@{ UserPrincipalName = 'room@contoso.example'; RecipientTypeDetails = 'RoomMailbox' }
                )
                ManagedDevices            = @(
                    [pscustomobject]@{ operatingSystem = 'Windows'; managedDeviceOwnerType = 'company'; complianceState = 'compliant' }
                    [pscustomobject]@{ operatingSystem = 'Windows'; managedDeviceOwnerType = 'company'; complianceState = 'noncompliant' }
                    [pscustomobject]@{ operatingSystem = 'iOS'; managedDeviceOwnerType = 'personal'; complianceState = 'compliant' }
                )
                Devices                   = @([pscustomobject]@{ trustType = 'Workplace'; operatingSystem = 'Windows' }, [pscustomobject]@{ trustType = 'AzureAd'; operatingSystem = 'Windows' })
                Domains                   = @([pscustomobject]@{ id = 'contoso.example' }, [pscustomobject]@{ id = 'contoso.onmicrosoft.example' })
                SecurityDefaults          = @([pscustomobject]@{ isEnabled = $true })
                ConditionalAccessPolicies = @([pscustomobject]@{ displayName = 'Old MFA policy'; state = 'enabled' }, [pscustomobject]@{ displayName = 'EX-BP CA01 Require MFA for all users'; state = 'enabledForReportingButNotEnforced' }, [pscustomobject]@{ displayName = 'Switched off'; state = 'disabled' })
                Organization              = @([pscustomobject]@{ technicalNotificationMails = @('owner@elsewhere.example') })
            }
            $script:SignInRows = @(
                    (& $SignIn 'alice' '203.0.113.10' 'GB')
                    (& $SignIn 'bob' '203.0.113.10' 'GB')
                    (& $SignIn 'bob' '203.0.113.10' 'GB' 'Browser' 3)
                    (& $SignIn 'carol' '198.51.100.7' 'GB')
                    (& $SignIn 'alice' '192.0.2.44' 'ES' 'Mobile Apps and Desktop clients')
                    (& $SignIn 'scanner' '203.0.113.10' 'GB' 'Authenticated SMTP')
                    (& $SignIn 'scanner' '203.0.113.10' 'GB' 'Authenticated SMTP' 4)
                    (& $SignIn 'carol' '198.51.100.7' 'GB' 'IMAP4')
            )
            $script:Partial = $false
            $script:ManagerRows = @([pscustomobject]@{ id = 'id-bob'; manager = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' } })
            $script:CacheFails = $null
            $script:SignInsFail = $false
        }
        $script:Snap = {
            $Data = Get-CIPPBpSecurityDiscoveryData -TenantFilter 'contoso.example' -Rules $script:Rules
            ConvertTo-CIPPBpSecuritySnapshot -Data $Data -Rules $script:Rules -Now $script:Now -Prefix 'EX-BP'
        }
    }

    BeforeEach {
        $script:Rows = [System.Collections.Generic.List[object]]::new()
        $script:Logs = [System.Collections.Generic.List[string]]::new()
        $script:GraphCalls = [System.Collections.Generic.List[string]]::new()
        & $script:NewTenant
    }

    Context 'the snapshot' {
        BeforeEach { $script:S = & $script:Snap }

        It 'has a field for every questionnaire prefill' {
            $Questions = (Get-CIPPBpSecurityConfig -Raw).Questions
            $Prefills = @($Questions.sections.questions.prefill | Where-Object { $_ } | ForEach-Object { ($_ -split '\.')[1] } | Sort-Object -Unique)
            foreach ($P in $Prefills) { $script:S.PSObject.Properties.Name | Should -Contain $P }
        }
        It 'lists enabled members only: no guests, disabled accounts or rooms' {
            $script:S.users.userPrincipalName | Should -Not -Contain 'guest@contoso.example'
            $script:S.users.userPrincipalName | Should -Not -Contain 'gone@contoso.example'
            $script:S.users.userPrincipalName | Should -Not -Contain 'room@contoso.example'
            $script:S.users.Count | Should -Be 6
        }
        It 'suggests what each account is' {
            ($script:S.users | Where-Object userPrincipalName -EQ 'bob@contoso.example').suggested | Should -Be 'person'
            $Dan = $script:S.users | Where-Object userPrincipalName -EQ 'dan@contoso.example'
            $Dan.suggested | Should -Be 'leaver'
            $Dan.note | Should -Be 'No sign-in for 200 days'
            ($script:S.users | Where-Object userPrincipalName -EQ 'info@contoso.example').suggested | Should -Be 'shared'
            ($script:S.users | Where-Object userPrincipalName -EQ 'scanner@contoso.example').suggested | Should -Be 'device'
        }
        It 'judges licences by the Entra ID P1 and Intune plans, whatever the product is called' {
            $NoTeams = & $User 'erin' 'Erin NoTeams' 'a0000000-0000-0000-0000-000000000001' 1
            $NoTeams.assignedPlans = $BPPlans
            $script:Cache.Users += $NoTeams
            $S = & $script:Snap
            ($S.users | Where-Object userPrincipalName -EQ 'erin@contoso.example').qualifyingLicence | Should -BeTrue
            ($S.users | Where-Object userPrincipalName -EQ 'carol@contoso.example').missingPlans | Should -Be @('Entra ID P1', 'Intune')
        }
        It 'raises nothing about licences or MFA when everyone is covered' {
            foreach ($U in $script:Cache.Users) { $U.assignedPlans = $BPPlans }
            foreach ($M in $script:Cache.MFAState) { $M.MFARegistration = $true; $M.MFAMethods = @('microsoftAuthenticatorPush') }
            $S = & $script:Snap
            @($S.ready.withoutQualifyingLicence).Count | Should -Be 0
            @($S.mfaMethods.none).Count | Should -Be 0
            @($S.mfaMethods.textOrCallOnly).Count | Should -Be 0
            $S.flags.area | Should -Not -Contain 'Licences'
            ($S.flags | Where-Object area -EQ 'People').text | Should -Not -Match 'sign-in approval|text or phone'
        }
        It 'treats a Teams room account as a device' {
            $Room = & $User 'teamsroom' 'Board Room' '6af4b3d6-14bb-4a2a-960c-6c902aad34f3' 1
            $script:Cache.Users += $Room
            $S = & $script:Snap
            ($S.users | Where-Object userPrincipalName -EQ 'teamsroom@contoso.example').suggested | Should -Be 'device'
        }
        It 'marks setup, service and report accounts by name' {
            $script:Cache.Users += & $User 'ex-admin' 'Example Setup' $null 1 @{ userPrincipalName = 'ex-admin@contoso.onmicrosoft.example' }
            $script:Cache.Users += & $User 'appserviceaccount' 'App Service' $BP 1
            $script:Cache.Users += & $User 'dmarcreports' 'DMARC Reports' $Std 1
            $Data = Get-CIPPBpSecurityDiscoveryData -TenantFilter 'contoso.example' -Rules $script:Rules
            $S = ConvertTo-CIPPBpSecuritySnapshot -Data $Data -Rules $script:Rules -Now $script:Now -Prefix 'EX-BP' -SetupAccounts 'ex-admin@*.onmicrosoft.example'
            $Setup = $S.users | Where-Object userPrincipalName -EQ 'ex-admin@contoso.onmicrosoft.example'
            $Setup.suggested | Should -Be 'provider'
            $Setup.note | Should -Be 'Matches your setup account names'
            ($S.users | Where-Object userPrincipalName -EQ 'appserviceaccount@contoso.example').suggested | Should -Be 'service'
            ($S.users | Where-Object userPrincipalName -EQ 'dmarcreports@contoso.example').suggested | Should -Be 'reports'
            # Without the setting, the setup account is just another account.
            ($script:S.users | Where-Object suggested -EQ 'provider') | Should -BeNullOrEmpty
        }
        It 'names licences and marks who has Business Premium' {
            $Bob = $script:S.users | Where-Object userPrincipalName -EQ 'bob@contoso.example'
            $Bob.licence | Should -Be 'Microsoft 365 Business Premium'
            $Bob.qualifyingLicence | Should -BeTrue
            ($script:S.users | Where-Object userPrincipalName -EQ 'scanner@contoso.example').licence | Should -Be 'No licence'
            $script:S.ready.withoutQualifyingLicence | Should -Be @('carol@contoso.example')
        }
        It 'adds managers read live' {
            ($script:S.users | Where-Object userPrincipalName -EQ 'bob@contoso.example').manager.userPrincipalName | Should -Be 'alice@contoso.example'
        }
        It 'picks a Global Administrator as approver when the technical contact is not a user' {
            $script:S.primaryContact.userPrincipalName | Should -Be 'alice@contoso.example'
            $script:S.primaryContact.reason | Should -Be 'A Global Administrator'
        }
        It 'summarises how people approve sign-ins' {
            $script:S.mfaMethods.withAuthenticator | Should -Be 1   # alice; dan is a likely leaver, so not counted
            $script:S.mfaMethods.textOrCallOnly | Should -Be @('bob@contoso.example')
            $script:S.mfaMethods.none | Should -Be @('carol@contoso.example')
            $script:S.mfaMethods.suggested | Should -BeNullOrEmpty
        }
        It 'lists people with admin roles, not apps' {
            $script:S.admins.userPrincipalName | Should -Be @('alice@contoso.example', 'carol@contoso.example')
            ($script:S.admins | Where-Object userPrincipalName -EQ 'alice@contoso.example').roles | Should -Be @('Exchange Administrator', 'Global Administrator')
        }
        It 'suggests an IP several people use as an office' {
            $Office = $script:S.signInIps | Where-Object ip -EQ '203.0.113.10'
            $Office.users | Should -Be 3
            $Office.suggested | Should -BeTrue
            ($script:S.signInIps | Where-Object ip -EQ '198.51.100.7').suggested | Should -BeFalse
            $script:S.signInIps[0].ip | Should -Be '203.0.113.10'
        }
        It 'counts countries' {
            ($script:S.signInCountries | Where-Object country -EQ 'ES').users | Should -Be 1
            $script:S.flags.text | Should -Contain 'Sign-ins from countries other than GB: ES (1 user).'
        }
        It 'groups older sign-ins by account and app' {
            $script:S.legacySignIns.Count | Should -Be 2
            ($script:S.legacySignIns | Where-Object userPrincipalName -EQ 'scanner@contoso.example').count | Should -Be 2
            ($script:S.legacySignIns | Where-Object userPrincipalName -EQ 'carol@contoso.example').clientApp | Should -Be 'IMAP4'
        }
        It 'counts devices and suggests mostly company computers' {
            $script:S.devices.windows | Should -Be 2
            $script:S.devices.windowsCompliant | Should -Be 1
            $script:S.devices.iPhone | Should -Be 1
            $script:S.devices.personalComputers | Should -Be 1
            $script:S.devices.suggested | Should -Be 'mixed'
        }
        It 'lists only forwarding outside the business' {
            $script:S.externalForwards.Count | Should -Be 1
            $script:S.externalForwards[0].mailbox | Should -Be 'bob@contoso.example'
            $script:S.externalForwards[0].forwardsTo | Should -Be 'bob.home@mail.example'
        }
        It 'notes security defaults and Conditional Access already there, telling ours apart' {
            $script:S.ready.securityDefaults | Should -BeTrue
            ($script:S.ready.conditionalAccess | Where-Object ours).displayName | Should -Be 'EX-BP CA01 Require MFA for all users'
            $script:S.flags.text | Should -Contain '1 Conditional Access policy is already on or in report-only. Review them before the baseline goes in.'
        }
        It 'raises the things to talk about' {
            $Text = $script:S.flags.text -join "`n"
            $Text | Should -Match "1 user hasn't set up sign-in approval"
            $Text | Should -Match "1 account hasn't signed in for 90 days"
            $Text | Should -Match '1 mailbox forwards email outside'
            $Text | Should -Match '2 accounts sign in the old way'
        }
        It 'records where the data came from and when' {
            ($script:S.sources | Where-Object type -EQ 'Users').count | Should -Be 9
            ($script:S.sources | Where-Object type -EQ 'Users').updatedAt | Should -Be '2026-12-01T02:00:00Z'
            $script:S.takenAt | Should -Be '2026-12-08T12:00:00Z'
        }
        It 'only reads: no Graph call writes' {
            $script:GraphCalls | ForEach-Object { $_ | Should -Match '^https://graph.microsoft.com/v1.0/users\?' }
            $script:BulkRequests.method | Sort-Object -Unique | Should -Be 'GET'
        }
        It 'reads the sign-in log a day at a time' {
            $script:BulkRequests.Count | Should -Be $script:Rules.signInDays
            $script:BulkRequests[0].url | Should -Match '^/auditLogs/signIns\?\$top=999&\$select=.*&\$filter=createdDateTime%20ge%20'
        }
    }

    Context 'when data is missing' {
        It "doesn't suggest leavers without sign-in activity" {
            foreach ($U in $script:Cache.Users) { $U.signInActivity = $null }
            $S = & $script:Snap
            @($S.users | Where-Object suggested -EQ 'leaver').Count | Should -Be 0
        }
        It 'carries on when the sign-in log needs a licence the tenant lacks' {
            $script:SignInsFail = $true
            $S = & $script:Snap
            $S.signInIps | Should -BeNullOrEmpty
            $S.users.Count | Should -Be 6
            ($S.flags | Where-Object level -EQ 'error').text | Should -Match 'sign-in log'
        }
        It 'carries on when a cache type cannot be read' {
            $script:CacheFails = 'Mailboxes'
            $S = & $script:Snap
            $S.externalForwards | Should -BeNullOrEmpty
            ($S.flags | Where-Object level -EQ 'error').text | Should -Match 'Mailboxes'
        }
        It 'says so when the sign-in log came back incomplete' {
            $script:Partial = $true
            $S = & $script:Snap
            $S.flags.text | Should -Contain "The sign-in log was cut short: only the most recent 8 sign-ins were read."
        }
        It 'only mentions Entra ID P1 when that is the problem' {
            $script:SignInsFail = $true
            $S = & $script:Snap
            ($S.flags | Where-Object level -EQ 'error').text | Should -Match 'It needs Entra ID P1'
        }
    }

    Context 'saving and the endpoints' {
        It 'marks the setup accounts named in the add-on''s settings' {
            $script:Rows.Add([pscustomobject]@{ Table = 'AddonSettings'; PartitionKey = 'bp-security'; RowKey = 'settings'; Settings = (@{ setupAccounts = ' nobody@*, alice@* ' } | ConvertTo-Json) })
            $S = Invoke-CIPPBpSecurityDiscovery -TenantFilter 'contoso-id'
            ($S.users | Where-Object userPrincipalName -EQ 'alice@contoso.example').suggested | Should -Be 'provider'
            ($S.users | Where-Object userPrincipalName -EQ 'bob@contoso.example').suggested | Should -Be 'person'
        }
        It 'saves the snapshot for the tenant and reads it back' {
            $null = Invoke-CIPPBpSecurityDiscovery -TenantFilter 'contoso-id' -TakenBy 'tech@partner.example'
            $Row = $script:Rows | Where-Object Table -EQ 'BpSecuritySnapshots'
            $Row.PartitionKey | Should -Be 'contoso.example'
            $Row.RowKey | Should -Be 'latest'
            $Back = Get-CIPPBpSecuritySnapshot -TenantFilter 'contoso.example'
            $Back.tenantName | Should -Be 'Contoso (synthetic)'
            $Back.takenBy | Should -Be 'tech@partner.example'
            $Back.users.Count | Should -Be 6
        }
        It 'replaces the last snapshot' {
            $null = Invoke-CIPPBpSecurityDiscovery -TenantFilter 'contoso.example'
            $null = Invoke-CIPPBpSecurityDiscovery -TenantFilter 'contoso.example'
            @($script:Rows | Where-Object Table -EQ 'BpSecuritySnapshots').Count | Should -Be 1
        }
        It 'ExecBpSecurityDiscovery runs it and says what it found' {
            $R = Invoke-ExecBpSecurityDiscovery -Request @{ Params = @{ CIPPEndpoint = 'ExecBpSecurityDiscovery' }; Body = @{ tenantFilter = 'contoso.example' }; Headers = @{} }
            $R.StatusCode | Should -Be 200
            $R.Body.Results | Should -Match '^Discovery done: 6 accounts'
            $R.Body.Snapshot.users.Count | Should -Be 6
        }
        It 'ExecBpSecurityDiscovery needs one tenant' {
            $R = Invoke-ExecBpSecurityDiscovery -Request @{ Params = @{}; Body = @{ tenantFilter = 'AllTenants' }; Headers = @{} }
            $R.StatusCode | Should -Be 400
        }
        It 'ExecBpSecurityDiscovery reports a tenant CIPP does not manage' {
            $R = Invoke-ExecBpSecurityDiscovery -Request @{ Params = @{}; Body = @{ tenantFilter = 'unknown.example' }; Headers = @{} }
            $R.StatusCode | Should -Be 500
            $R.Body.Results | Should -Match "isn't one CIPP manages"
        }
        It 'ListBpSecurityDiscovery returns the saved snapshot, or none' {
            (Invoke-ListBpSecurityDiscovery -Request @{ Query = @{ tenantFilter = 'contoso.example' } }).Body.Snapshot | Should -BeNullOrEmpty
            $null = Invoke-CIPPBpSecurityDiscovery -TenantFilter 'contoso.example'
            (Invoke-ListBpSecurityDiscovery -Request @{ Query = @{ tenantFilter = 'contoso.example' } }).Body.Snapshot.tenant | Should -Be 'contoso.example'
        }
    }
}
