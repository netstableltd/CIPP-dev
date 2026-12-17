# Pester tests for the Business Premium security add-on's rollout (bp-security 0.8.0): the tenant's own policy
# copies and staged baseline (pure), the report-only impact count (pure), and the rollout endpoints with Graph,
# Atera and CIPP Baselines replaced by stand-ins. All data is synthetic.

Describe 'Business Premium security rollout' {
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
            @($script:Rows | Where-Object {
                    $_.Table -eq $Context -and (-not $Filter -or (
                            ($Filter -notmatch "PartitionKey eq '([^']*)'" -or $_.PartitionKey -eq $Matches[1]) -and
                            ($Filter -notmatch "RowKey eq '([^']*)'" -or $_.RowKey -eq $Matches[1])))
                })
        }
        function Add-CIPPAzDataTableEntity {
            param($Context, $Entity, [switch]$Force)
            $Existing = @($script:Rows | Where-Object { $_.Table -eq $Context -and $_.PartitionKey -eq $Entity.PartitionKey -and $_.RowKey -eq $Entity.RowKey })
            foreach ($Row in $Existing) { $null = $script:Rows.Remove($Row) }
            $script:Rows.Add([pscustomobject](@{ Table = $Context } + $Entity))
        }
        function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) if ($TenantFilter -in 'contoso.example', 'contoso-id') { [pscustomobject]@{ defaultDomainName = 'contoso.example'; displayName = 'Contoso'; customerId = '11111111-2222-3333-4444-555555555555' } } }

        # CIPP Baselines, Graph and Atera stand-ins.
        function New-CIPPBaseline { param($Baseline, $User) $script:Baselines[($Baseline.GUID ?? 'b-1')] = $Baseline; @{ GUID = ($Baseline.GUID ?? 'b-1'); DeltaCount = 1 } }
        function Get-CIPPBaseline { param($ID) $B = $script:Baselines[$ID]; if ($B) { [pscustomobject]@{ stages = $B.stages; templateName = $B.templateName } } }
        function Start-CIPPBaselineOrchestrator { param($TenantFilter, $TemplateId, $Mode, $TriggeredBy, [switch]$Force) $script:Runs.Add("$TemplateId|$TenantFilter|$Mode") }
        function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail) }
        function New-GraphGetRequest {
            param($uri, $tenantid, $noPagination, [switch]$SkipValueExtraction)
            $script:Graph.Add("GET $uri")
            if ($uri -match '/groups\?') { return @() }
            if ($uri -match '/users/') { return [pscustomobject]@{ id = 'user-' + ($uri -replace '.*/users/([^?]+).*', '$1') } }
            if ($uri -match 'auditLogs/signIns') { return [pscustomobject]@{ value = $script:SignIns } }
            @()
        }
        function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) $script:Graph.Add("POST $uri"); if ($uri -match '/groups$') { [pscustomobject]@{ id = 'group-' + $script:Graph.Count } } }
        function Get-ExtensionMapping { param($Extension) @([pscustomobject]@{ RowKey = '11111111-2222-3333-4444-555555555555'; IntegrationId = '42'; IntegrationName = 'Contoso Ltd' }) }
        function Invoke-AteraRequest { param($Path, [switch]$All) @([pscustomobject]@{ EndUserID = 7; Email = 'alice@contoso.example' }) }
        function Invoke-CIPPBpSecurityAteraPost { param($Path, $Body) $script:Tickets.Add($Body); [pscustomobject]@{ ActionID = 1000 + $script:Tickets.Count } }

        foreach ($Name in 'Get-CIPPBpSecurityConfig', 'Get-CIPPBpSecurityVariables', 'Read-CIPPBpSecurityFile', 'Get-CIPPBpSecuritySnapshot',
            'Get-CIPPBpSecurityQuestionRows', 'ConvertTo-CIPPBpSecurityAnswers', 'Test-CIPPBpSecurityQuestionShown', 'Test-CIPPBpSecurityAnswers',
            'Get-CIPPBpSecurityAnswers', 'ConvertTo-CIPPBpSecurityPlan', 'Get-CIPPBpSecuritySettings', 'Get-CIPPBpSecurityTemplateEntity',
            'Install-CIPPBpSecurityTemplate', 'Get-CIPPBaselineDefinition', 'ConvertTo-CIPPBpSecurityBuild', 'Get-CIPPBpSecurityBuildInput',
            'Get-CIPPBpSecurityRollout', 'Set-CIPPBpSecurityGroups', 'Get-CIPPBpSecurityImpact', 'ConvertTo-CIPPBpSecurityImpact',
            'Get-CIPPBpSecurityAteraCustomer', 'New-CIPPBpSecurityTicket', 'Invoke-ListBpSecurityRollout', 'Invoke-ExecBpSecurityRollout') {
            . (& $Find "$Name.ps1")
        }
        function Test-CIPPIntuneTemplate { param($Template) $true }

        $script:Variables = [pscustomobject]@{ Ready = $true; Values = @{ BP_BusinessName = 'Example IT'; BP_ShortName = 'EX' }; Problems = @() }
        $script:Config = Get-CIPPBpSecurityConfig -Variables $script:Variables
        $script:Tenant = [pscustomobject]@{ defaultDomainName = 'contoso.example'; displayName = 'Contoso'; customerId = '11111111-2222-3333-4444-555555555555' }
        $script:Snapshot = @{
            takenAt          = '2026-12-08T12:00:00Z'
            users            = @(
                @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example'; suggested = 'person' }
                @{ displayName = 'Bob Staff'; userPrincipalName = 'bob@contoso.example'; suggested = 'person' }
                @{ displayName = 'Dan Leaver'; userPrincipalName = 'dan@contoso.example'; suggested = 'leaver' }
                @{ displayName = 'Scanner'; userPrincipalName = 'scanner@contoso.example'; suggested = 'device' }
            )
            mfaMethods       = @{ users = 2; withAuthenticator = 2; textOrCallOnly = @(); none = @(); suggested = @('yes') }
            admins           = @(@{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example'; roles = @('Global Administrator') })
            signInIps        = @(@{ ip = '203.0.113.10'; users = 3; suggested = $true })
            signInCountries  = @(@{ country = 'GB'; users = 3; signIns = 40 })
            legacySignIns    = @(@{ userPrincipalName = 'scanner@contoso.example'; clientApp = 'Authenticated SMTP'; count = 9 })
            devices          = @{ suggested = 'mixed' }
            externalForwards = @()
        } | ConvertTo-Json -Depth 10 | ConvertFrom-Json
        $script:Complete = {
            @{
                'contacts.approver'       = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' }
                'contacts.staffContact'   = @(@{ displayName = 'Example IT support' })
                'people.accounts'         = @{ 'alice@contoso.example' = 'person'; 'bob@contoso.example' = 'person'; 'dan@contoso.example' = 'leaver'; 'scanner@contoso.example' = 'device' }
                'people.authenticator'    = @('yes')
                'people.pilot'            = @(@{ displayName = 'Bob Staff'; userPrincipalName = 'bob@contoso.example' })
                'admins.list'             = @{ 'alice@contoso.example' = 'keep' }
                'admins.method'           = 'phishingResistant'
                'locations.officeIps'     = @{ choice = 'has'; ips = @('203.0.113.10') }
                'locations.countries'     = @('GB', 'IE')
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
        $script:PlanFor = {
            param($Answers)
            $Tidy = ConvertTo-CIPPBpSecurityAnswers -Questions $script:Config.Questions -Answers $Answers -Snapshot $script:Snapshot -DropHidden
            ConvertTo-CIPPBpSecurityPlan -Config $script:Config -Answers $Tidy -Snapshot $script:Snapshot -Settings @{ supportMailbox = 'support@partner.example'; leadTechnician = 'lead@partner.example' } -TenantName 'Contoso'
        }
        $script:CaTemplates = @{}
        foreach ($T in @(Get-CIPPBpSecurityTemplateEntity -Config $script:Config | Where-Object Kind -EQ 'ConditionalAccess')) { $script:CaTemplates[[string]$T.TemplateId] = [string]$T.Entity.JSON }
        $script:Catalogue = @{}
        foreach ($D in @(Get-CIPPBaselineDefinition | Where-Object { $_.name })) { $script:Catalogue[[string]$D.name] = $D.variables }
        $script:BuildFor = {
            param($Answers, $Tenant = $script:Tenant)
            ConvertTo-CIPPBpSecurityBuild -Plan (& $script:PlanFor $Answers) -CaTemplates $script:CaTemplates -Catalogue $script:Catalogue -Definitions $script:Config.Baseline.conditionalAccess -Tenant $Tenant
        }
        $script:Policy = { param($Build, $Like) @($Build.templates | Where-Object { $_.name -like $Like }) | Select-Object -First 1 }
        $script:StandardsIn = { param($Build, [int]$Stage) @($Build.baseline.stages[$Stage - 1].standards) }
    }

    Context 'the standards match CIPP Baselines' {
        It 'names only standards and settings the Baselines catalogue has' {
            foreach ($S in @($script:Config.Baseline.standards)) {
                $script:Catalogue.ContainsKey($S.name) | Should -BeTrue -Because "$($S.name) is in baseline.json"
                foreach ($P in @($S.settings.PSObject.Properties | Where-Object { $_ })) {
                    [bool]$script:Catalogue[$S.name].PSObject.Properties[$P.Name] | Should -BeTrue -Because "$($S.name).$($P.Name) is in baseline.json"
                }
            }
            $Effects = @($script:Config.Questions.sections.questions.options.effects | Where-Object { $_.standard })
            foreach ($E in $Effects) {
                $script:Catalogue.ContainsKey($E.standard) | Should -BeTrue -Because "questions.json names $($E.standard)"
                foreach ($P in @($E.settings.PSObject.Properties | Where-Object { $_ })) {
                    [bool]$script:Catalogue[$E.standard].PSObject.Properties[$P.Name] | Should -BeTrue -Because "questions.json sets $($E.standard).$($P.Name)"
                }
            }
        }
    }

    Context 'the build (pure)' {
        It 'makes one stage to build in report-only, then one per wave, with early adopters before everyone' {
            $B = & $script:BuildFor (& $script:Complete)
            @($B.baseline.stages.name) | Should -Be @('Build: everything in report-only', 'Wave 1', 'Wave 2: early adopters', 'Wave 2: everyone', 'Wave 3')
            $B.baseline.templateName | Should -Be 'EX-BP Contoso'
            $B.baseline.assignedTenants | Should -Be @('contoso.example')
            @($B.warnings) | Should -BeNullOrEmpty
            $Build = & $script:StandardsIn $B 1
            $Ca = @($Build | Where-Object standard -EQ 'ConditionalAccessTemplate')
            $Ca.Count | Should -Be @($B.templates).Count
            @($Ca.variables.state | Sort-Object -Unique) | Should -Be @('enabledForReportingButNotEnforced')
            @($Build | Where-Object standard -EQ 'SpoofWarn').variables.externalWarningEnabled | Should -BeTrue
            @($Build | Where-Object standard -EQ 'sharingCapability').variables.sharingCapability | Should -Be 1
        }
        It 'switches each wave''s policies on in its stage, and the early adopters'' copies off for everyone' {
            $B = & $script:BuildFor (& $script:Complete)
            $Wave1 = & $script:StandardsIn $B 2
            @($Wave1.variables.state | Sort-Object -Unique) | Should -Be @('enabled')
            @($Wave1.variables.disableSD | Sort-Object -Unique) | Should -Be @($true)
            $Mfa = & $script:Policy $B '*CA01*'
            $Pilot = & $script:Policy $B '*CA01*(early adopters)'
            $Pilot.pilot | Should -BeTrue
            (($Pilot.entity.JSON | ConvertFrom-Json).conditions.users.includeGroups) | Should -Be @('EX-BP Pilot')
            ((& $script:StandardsIn $B 3) | Where-Object { $_.variables.caTemplate -eq $Pilot.entity.GUID }).variables.state | Should -Be 'enabled'
            $Everyone = & $script:StandardsIn $B 4
            ($Everyone | Where-Object { $_.variables.caTemplate -eq $Mfa.entity.GUID }).variables.state | Should -Be 'enabled'
            ($Everyone | Where-Object { $_.variables.caTemplate -eq $Pilot.entity.GUID }).variables.state | Should -Be 'disabled'
            $B.stages[2].on | Should -Contain $Pilot.name
            $B.stages[3].off | Should -Contain $Pilot.name
        }
        It 'fills in the customer''s countries and office address, and picks the variant' {
            $B = & $script:BuildFor (& $script:Complete)
            $Countries = (& $script:Policy $B '*CA04*').entity.JSON | ConvertFrom-Json
            $Countries.LocationInfo[0].countriesAndRegions | Should -Be @('GB', 'IE')
            $Office = (& $script:Policy $B '*CA08*').entity.JSON | ConvertFrom-Json
            @($Office.LocationInfo | Where-Object { $_.'@odata.type' -match 'ip' }).ipRanges.cidrAddress | Should -Be @('203.0.113.10/32')
            $A = & $script:Complete
            $A['admins.method'] = 'authenticator'
            $A['locations.officeIps'] = @{ choice = 'none' }
            $B2 = & $script:BuildFor $A
            ((& $script:Policy $B2 '*CA02*').entity.JSON | ConvertFrom-Json).grantControls.authenticationStrength.displayName | Should -Be 'Multifactor authentication'
            $NoOffice = (& $script:Policy $B2 '*CA08*').entity.JSON | ConvertFrom-Json
            $NoOffice.conditions.locations | Should -BeNullOrEmpty
            @($NoOffice.LocationInfo | Where-Object { $_.'@odata.type' -match 'ip' }).Count | Should -Be 0
        }
        It 'gives each tenant''s copies fixed IDs of their own' {
            $A = & $script:BuildFor (& $script:Complete)
            $B = & $script:BuildFor (& $script:Complete)
            @($A.templates.entity.GUID) | Should -Be @($B.templates.entity.GUID)
            $Other = [pscustomobject]@{ defaultDomainName = 'fabrikam.example'; displayName = 'Fabrikam'; customerId = '99999999-2222-3333-4444-555555555555' }
            $C = & $script:BuildFor (& $script:Complete) $Other
            @($C.templates.entity.GUID | Where-Object { $_ -in $A.templates.entity.GUID }).Count | Should -Be 0
            @($A.templates.entity.Source | Sort-Object -Unique) | Should -Be @('addon:bp-security:11111111-2222-3333-4444-555555555555')
        }
        It 'skips the early adopters stage when nobody is named' {
            $A = & $script:Complete
            $A['people.pilot'] = @()
            $B = & $script:BuildFor $A
            @($B.baseline.stages.name) | Should -Not -Contain 'Wave 2: early adopters'
            @($B.templates | Where-Object pilot).Count | Should -Be 0
            @($B.stages | Where-Object name -EQ 'Wave 2: everyone').off.Count | Should -Be 0
        }
    }

    Context 'impact (pure)' {
        It 'counts who would have been blocked or asked for more, per policy' {
            $SignIns = @(
                [pscustomobject]@{ userPrincipalName = 'bob@contoso.example'; userDisplayName = 'Bob'; appDisplayName = 'Outlook'; createdDateTime = '2026-12-10T10:00:00Z'; appliedConditionalAccessPolicies = @([pscustomobject]@{ displayName = 'EX-BP CA03'; result = 'reportOnlyFailure' }) }
                [pscustomobject]@{ userPrincipalName = 'bob@contoso.example'; userDisplayName = 'Bob'; appDisplayName = 'Outlook'; createdDateTime = '2026-12-11T10:00:00Z'; appliedConditionalAccessPolicies = @([pscustomobject]@{ displayName = 'EX-BP CA03'; result = 'reportOnlyFailure' }) }
                [pscustomobject]@{ userPrincipalName = 'alice@contoso.example'; userDisplayName = 'Alice'; appDisplayName = 'Teams'; createdDateTime = '2026-12-11T10:00:00Z'; appliedConditionalAccessPolicies = @([pscustomobject]@{ displayName = 'EX-BP CA03'; result = 'reportOnlyInterrupted' }, [pscustomobject]@{ displayName = 'EX-BP CA09'; result = 'reportOnlySuccess' }) }
            )
            $R = ConvertTo-CIPPBpSecurityImpact -SignIns $SignIns -PolicyNames 'EX-BP CA03', 'EX-BP CA09'
            $R.wouldBlock | Should -Be 1
            $R.policies[0].blocked | Should -Be 2
            $R.policies[0].interrupted | Should -Be 1
            $R.policies[0].people[0].userPrincipalName | Should -Be 'bob@contoso.example'
            $R.policies[0].people[0].last | Should -Be '2026-12-11T10:00:00Z'
            $R.policies[1].people.Count | Should -Be 0
        }
    }

    Context 'the endpoints' {
        BeforeAll {
            $script:Request = {
                param($Body)
                $Principal = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"userDetails":"tech@partner.example"}'))
                [pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecBpSecurityRollout' }; Headers = @{ 'x-ms-client-principal' = $Principal }; Body = $Body; Query = @{ tenantFilter = 'contoso.example' } }
            }
            $script:Exec = { param($Body) Invoke-ExecBpSecurityRollout -Request (& $script:Request (@{ tenantFilter = 'contoso.example' } + $Body)) }
            $script:StageNow = { [int](@($script:Rows | Where-Object Table -EQ 'BaselineRolloutState') | Select-Object -First 1).currentStage }
        }
        BeforeEach {
            $script:Logs = [System.Collections.Generic.List[string]]::new()
            $script:Rows = [System.Collections.Generic.List[object]]::new()
            $script:Graph = [System.Collections.Generic.List[string]]::new()
            $script:Runs = [System.Collections.Generic.List[string]]::new()
            $script:Tickets = [System.Collections.Generic.List[object]]::new()
            $script:Baselines = @{}
            $script:SignIns = @()
            $script:Rows.Add([pscustomobject]@{ Table = 'CippReplacemap'; PartitionKey = 'AllTenants'; RowKey = 'BP_BusinessName'; Value = 'Example IT' })
            $script:Rows.Add([pscustomobject]@{ Table = 'CippReplacemap'; PartitionKey = 'AllTenants'; RowKey = 'BP_ShortName'; Value = 'EX' })
            $script:Rows.Add([pscustomobject]@{ Table = 'BpSecuritySnapshots'; PartitionKey = 'contoso.example'; RowKey = 'latest'; Snapshot = ($script:Snapshot | ConvertTo-Json -Depth 10 -Compress) })
            $Answers = ConvertTo-CIPPBpSecurityAnswers -Questions $script:Config.Questions -Answers (& $script:Complete) -Snapshot $script:Snapshot -DropHidden
            $script:Rows.Add([pscustomobject]@{ Table = 'BpSecurityAnswers'; PartitionKey = 'contoso.example'; RowKey = 'current'; Status = 'signedOff'; Answers = ($Answers | ConvertTo-Json -Depth 10 -Compress); SavedAt = '2026-12-12T10:00:00Z'; QuestionsVersion = $script:Config.Questions.version; SignOff = (@{ at = '2026-12-12T10:00:00Z'; approver = @{ displayName = 'Alice Admin'; userPrincipalName = 'alice@contoso.example' } } | ConvertTo-Json -Compress) })
            $null = Install-CIPPBpSecurityTemplate -Install -Config $script:Config
        }

        It 'won''t change the tenant without Confirm, or before the answers are signed off' {
            (& $script:Exec @{ Action = 'Apply' }).StatusCode | Should -Be 400
            ($script:Rows | Where-Object Table -EQ 'BpSecurityAnswers').Status = 'draft'
            $R = & $script:Exec @{ Action = 'Apply'; Confirm = $true }
            $R.StatusCode | Should -Be 400
            $R.Body.Results | Should -Match 'signing off'
            $script:Graph.Count | Should -Be 0
            $script:Runs.Count | Should -Be 0
        }
        It 'applies: policy copies, variables, groups with members, the baseline at stage 1, then runs it' {
            $R = & $script:Exec @{ Action = 'Apply'; Confirm = $true }
            $R.StatusCode | Should -Be 200
            $R.Body.Results | Should -Match 'report-only'
            @($script:Rows | Where-Object { $_.Table -eq 'templates' -and $_.Source -like 'addon:bp-security:*' }).Count | Should -BeGreaterThan 5
            ($script:Rows | Where-Object { $_.Table -eq 'CippReplacemap' -and $_.PartitionKey -eq '11111111-2222-3333-4444-555555555555' -and $_.RowKey -eq 'BP_OfficeIP' }).Value | Should -Be '203.0.113.10'
            @($script:Graph | Where-Object { $_ -like 'POST */groups' }).Count | Should -Be @($script:Config.Baseline.groups).Count
            @($script:Graph | Where-Object { $_ -match '^POST .*/groups/group-\d+/members/\$ref$' }).Count | Should -BeGreaterThan 0
            $script:Graph | Should -Contain 'GET https://graph.microsoft.com/v1.0/users/bob%40contoso.example?$select=id'
            $script:Baselines['b-1'].stages.Count | Should -Be 5
            & $script:StageNow | Should -Be 1
            $script:Runs | Should -Be @('b-1|contoso.example|run')
            $L = (Invoke-ListBpSecurityRollout -Request (& $script:Request $null)).Body
            $L.Stage | Should -Be 1
            $L.StageCount | Should -Be 5
            $L.Changed | Should -BeFalse
            $L.Atera.name | Should -Be 'Contoso Ltd'
        }
        It 'applies again in place and keeps the stage' {
            $null = & $script:Exec @{ Action = 'Apply'; Confirm = $true }
            $null = & $script:Exec @{ Action = 'Next'; Confirm = $true }
            $R = & $script:Exec @{ Action = 'Apply'; Confirm = $true }
            $R.Body.Results | Should -Match 'again'
            $script:Baselines.Keys.Count | Should -Be 1
            & $script:StageNow | Should -Be 2
        }
        It 'moves one stage at a time and runs the baseline each time' {
            $null = & $script:Exec @{ Action = 'Apply'; Confirm = $true }
            (& $script:Exec @{ Action = 'Next' }).StatusCode | Should -Be 400
            (& $script:Exec @{ Action = 'Next'; Confirm = $true }).Body.Results | Should -Match '^Moved to stage 2 \(Wave 1\)'
            & $script:StageNow | Should -Be 2
            (& $script:Exec @{ Action = 'Back'; Confirm = $true }).Body.Results | Should -Match '^Moved back to stage 1'
            (& $script:Exec @{ Action = 'Back'; Confirm = $true }).StatusCode | Should -Be 400
            $script:Runs.Count | Should -Be 3
        }
        It 'checks who the next stage would block' {
            $null = & $script:Exec @{ Action = 'Apply'; Confirm = $true }
            $script:SignIns = @([pscustomobject]@{ userPrincipalName = 'scanner@contoso.example'; appDisplayName = 'SMTP'; createdDateTime = '2026-12-16T10:00:00Z'; appliedConditionalAccessPolicies = @([pscustomobject]@{ displayName = 'EX-BP CA03 Block legacy authentication'; result = 'reportOnlyFailure' }) })
            $R = & $script:Exec @{ Action = 'Impact' }
            $R.Body.Stage.name | Should -Be 'Wave 1'
            $R.Body.Impact.wouldBlock | Should -Be 1 -Because ($R.Body.Stage.on -join ', ')
        }
        It 'raises a stage''s tickets once each, on the mapped Atera customer' {
            (& $script:Exec @{ Action = 'Tickets'; Stage = 'build' }).Body.Results | Should -Match 'Apply the plan first'
            $null = & $script:Exec @{ Action = 'Apply'; Confirm = $true }
            $R = & $script:Exec @{ Action = 'Tickets'; Stage = 'build' }
            $R.StatusCode | Should -Be 200
            $script:Tickets.Count | Should -BeGreaterThan 2
            $script:Tickets[0].EndUserID | Should -Be 7
            $script:Tickets[0].TicketTitle | Should -Match '^M365 security: '
            $Count = $script:Tickets.Count
            (& $script:Exec @{ Action = 'Tickets'; Stage = 'build' }).Body.Results | Should -Match 'No tickets left'
            $script:Tickets.Count | Should -Be $Count
            (& $script:Exec @{ Action = 'Tickets'; Stage = 'nonsense' }).StatusCode | Should -Be 400
        }
    }
}
