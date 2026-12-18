# Pester tests for the Business Premium security add-on's set-up (bp-security): the template rows it keeps in
# CIPP's template library, loading them (new, changed, someone else's, invalid), the settings and the two
# endpoints. The tables and CIPP's Intune check are faked in memory; the data is synthetic.

Describe 'Business Premium security set-up' {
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
            @($script:Rows | Where-Object { $_.Table -eq $Context -and $Filter -match "PartitionKey eq '$($_.PartitionKey)'" -and ($Filter -notmatch 'RowKey' -or $Filter -match "RowKey eq '$($_.RowKey)'") })
        }
        function Add-CIPPAzDataTableEntity {
            param($Context, $Entity, [switch]$Force)
            $Existing = @($script:Rows | Where-Object { $_.Table -eq $Context -and $_.PartitionKey -eq $Entity.PartitionKey -and $_.RowKey -eq $Entity.RowKey })
            foreach ($Row in $Existing) { $null = $script:Rows.Remove($Row) }
            $script:Rows.Add([pscustomobject](@{ Table = $Context } + $Entity))
            $script:Writes++
        }
        function Test-CIPPIntuneTemplate {
            param($RawJSON, $TemplateType, $DisplayName)
            if ($DisplayName -eq $script:BadIntune) { return [pscustomobject]@{ IsValid = $false; Errors = @('Synthetic problem.') } }
            [pscustomobject]@{ IsValid = $true; Errors = @() }
        }

        function Get-CippPartnerTenantInfo { [pscustomobject]@{ orgName = 'Example Partner Ltd' } }
        foreach ($Name in 'Get-CIPPBpSecurityConfig', 'Get-CIPPBpSecurityVariables', 'Read-CIPPBpSecurityFile', 'Get-CIPPBpSecurityTemplateEntity', 'Install-CIPPBpSecurityTemplate',
            'Get-CIPPBpSecuritySettings', 'Test-CIPPBpSecuritySettings', 'Invoke-ListBpSecurity', 'Invoke-ExecBpSecuritySetup') {
            . (& $Find "$Name.ps1")
        }
        # The CIPP custom variables, as Get-CIPPBpSecurityVariables returns them once set.
        $script:Vars = { param($Business, $Short) [pscustomobject]@{ Values = @{ BP_BusinessName = $Business; BP_ShortName = $Short }; Problems = @(); Ready = $true } }
        $script:Config = Get-CIPPBpSecurityConfig -Variables (& $script:Vars 'Example IT' 'EX')
        # Sets them the way CIPP's Custom Variables page does: rows in CippReplacemap for all tenants.
        $script:SetVariables = {
            param($Business = 'Example IT', $Short = 'EX')
            Add-CIPPAzDataTableEntity -Context 'CippReplacemap' -Entity @{ PartitionKey = 'AllTenants'; RowKey = 'BP_BusinessName'; Value = $Business }
            Add-CIPPAzDataTableEntity -Context 'CippReplacemap' -Entity @{ PartitionKey = 'AllTenants'; RowKey = 'BP_ShortName'; Value = $Short }
        }
    }

    BeforeEach {
        $script:Rows = [System.Collections.Generic.List[object]]::new()
        $script:Logs = [System.Collections.Generic.List[string]]::new()
        $script:Writes = 0
        $script:BadIntune = $null
    }

    Context 'template rows' {
        BeforeAll { $script:Entities = @(Get-CIPPBpSecurityTemplateEntity -Config $script:Config) }

        It 'has one row per group, CA template and Intune template' {
            $script:Entities.Count | Should -Be (@($script:Config.Baseline.groups).Count + @($script:Config.Baseline.conditionalAccess).Count + @($script:Config.Baseline.intune | Where-Object id).Count)
        }
        It 'keys every row by a fixed, unique template ID' {
            foreach ($E in $script:Entities) {
                $E.TemplateId | Should -Match '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                $E.Entity.RowKey | Should -Be $E.TemplateId
                $E.Entity.GUID | Should -Be $E.TemplateId
            }
            $script:Entities.TemplateId | Group-Object | Where-Object Count -GT 1 | Should -BeNullOrEmpty
        }
        It 'gives the same rows every time' {
            $Again = @(Get-CIPPBpSecurityTemplateEntity -Config $script:Config)
            $Again.Entity.SHA | Should -Be $script:Entities.Entity.SHA
        }
        It 'stores CA templates as CIPP does: the policy JSON with its named locations' {
            $Ca = $script:Entities | Where-Object Kind -EQ 'ConditionalAccess' | Where-Object Name -Like 'EX-BP CA04*'
            $Ca.Entity.PartitionKey | Should -Be 'CATemplate'
            $Json = $Ca.Entity.JSON | ConvertFrom-Json
            $Json.state | Should -Be 'enabledForReportingButNotEnforced'
            $Json.LocationInfo.displayName | Should -Contain 'EX-BP Allowed countries'
        }
        It 'stores Intune templates with their GUID inside the JSON' {
            $I = $script:Entities | Where-Object Kind -EQ 'Intune' | Select-Object -First 1
            $I.Entity.PartitionKey | Should -Be 'IntuneTemplate'
            ($I.Entity.JSON | ConvertFrom-Json).GUID | Should -Be $I.TemplateId
        }
        It 'stores groups as security groups with a usable mail nickname' {
            $G = $script:Entities | Where-Object Name -EQ 'EX-BP Exclude Break-glass'
            $G.Entity.PartitionKey | Should -Be 'GroupTemplate'
            $Json = $G.Entity.JSON | ConvertFrom-Json
            $Json.groupType | Should -Be 'generic'
            $Json.username | Should -Be 'EXBPExcludeBreakglass'
        }
        It 'marks every row as the add-on''s' {
            $script:Entities.Entity.Source | Select-Object -Unique | Should -Be 'addon:bp-security'
        }
    }

    Context 'loading the templates' {
        It 'reports everything missing at first and writes nothing without -Install' {
            $Result = @(Install-CIPPBpSecurityTemplate -Config $script:Config)
            $Result.Status | Select-Object -Unique | Should -Be 'Missing'
            $script:Writes | Should -Be 0
        }
        It 'loads them, and a second run finds them up to date and writes nothing' {
            $First = @(Install-CIPPBpSecurityTemplate -Install -Config $script:Config)
            $First.Action | Select-Object -Unique | Should -Be 'Created'
            $Count = $script:Writes
            $Second = @(Install-CIPPBpSecurityTemplate -Install -Config $script:Config)
            $Second.Status | Select-Object -Unique | Should -Be 'UpToDate'
            $script:Writes | Should -Be $Count
        }
        It 'updates a row the add-on wrote when its file changed, keeping a package tag' {
            $null = Install-CIPPBpSecurityTemplate -Install -Config $script:Config
            $Row = $script:Rows | Where-Object PartitionKey -EQ 'CATemplate' | Select-Object -First 1
            $Row.SHA = 'old'
            $Row | Add-Member -NotePropertyName Package -NotePropertyValue 'My package'
            $Result = @(Install-CIPPBpSecurityTemplate -Install -Config $script:Config) | Where-Object TemplateId -EQ $Row.RowKey
            $Result.Status | Should -Be 'Outdated'
            $Result.Action | Should -Be 'Updated'
            ($script:Rows | Where-Object RowKey -EQ $Row.RowKey).Package | Should -Be 'My package'
        }
        It 'never overwrites a template it didn''t write' {
            $Id = ($script:Config.Baseline.conditionalAccess | Select-Object -First 1).templateId
            $script:Rows.Add([pscustomobject]@{ Table = 'templates'; PartitionKey = 'CATemplate'; RowKey = $Id; JSON = '{}'; Source = 'someone' })
            $Result = @(Install-CIPPBpSecurityTemplate -Install -Config $script:Config) | Where-Object TemplateId -EQ $Id
            $Result.Status | Should -Be 'Conflict'
            $Result.Action | Should -Be 'Skipped'
            ($script:Rows | Where-Object RowKey -EQ $Id).Source | Should -Be 'someone'
        }
        It 'skips an Intune template CIPP says can''t deploy' {
            $script:BadIntune = 'EX-BP Windows compliance'
            $Result = @(Install-CIPPBpSecurityTemplate -Install -Config $script:Config) | Where-Object Name -EQ 'EX-BP Windows compliance'
            $Result.Status | Should -Be 'Invalid'
            $Result.Action | Should -Be 'Skipped'
            $Result.Problem | Should -Be 'Synthetic problem.'
        }
    }

    Context 'settings' {
        It 'lists the support mailbox as missing until it is saved' {
            $S = Get-CIPPBpSecuritySettings -Config $script:Config
            $S.Saved | Should -BeFalse
            $S.Missing | Should -Contain 'supportMailbox'
        }
        It 'refuses a blank support mailbox and an address that isn''t one' {
            { Test-CIPPBpSecuritySettings -Settings @{ supportMailbox = '' } -Config $script:Config } | Should -Throw '*is needed*'
            { Test-CIPPBpSecuritySettings -Settings @{ supportMailbox = 'support@example.com'; leadTechnician = 'nope' } -Config $script:Config } | Should -Throw '*email address*'
        }
        It 'keeps only the settings the baseline defines' {
            $Clean = Test-CIPPBpSecuritySettings -Settings @{ supportMailbox = ' support@example.com '; other = 'x' } -Config $script:Config
            $Clean.supportMailbox | Should -Be 'support@example.com'
            $Clean.Keys | Should -Not -Contain 'other'
        }
    }

    Context 'CIPP custom variables' {
        It 'fills them into every file, leaving only per-tenant variables for CIPP' {
            foreach ($File in Get-ChildItem $script:Config.Path -Filter '*.json') {
                $Text = Read-CIPPBpSecurityFile -Path $File.FullName -Variables $script:Config.Variables
                $Text | Should -Not -Match '%BP_(BusinessName|ShortName)%' -Because $File.Name
                { $Text | ConvertFrom-Json } | Should -Not -Throw -Because $File.Name
            }
            $script:Config.Prefix | Should -Be 'EX-BP'
            $script:Config.Questions | ConvertTo-Json -Depth 20 | Should -Match 'Example IT'
            $script:Config.Baseline | ConvertTo-Json -Depth 20 | Should -Match '%BP_OfficeIP%'
        }
        It 'keeps the files valid when the business name has quotes, backslashes or $' {
            $Odd = Get-CIPPBpSecurityConfig -Variables (& $script:Vars 'A "quoted" \ $1 name' 'EX')
            $Odd.Questions | ConvertTo-Json -Depth 20 | Should -Match ([regex]::Escape('A \"quoted\" \\ $1 name'))
            @(Get-CIPPBpSecurityTemplateEntity -Config $Odd).Count | Should -Be @(Get-CIPPBpSecurityTemplateEntity -Config $script:Config).Count
        }
        It 'reads them from CIPP''s variables for all tenants, ignoring a tenant''s own value' {
            & $script:SetVariables
            Add-CIPPAzDataTableEntity -Context 'CippReplacemap' -Entity @{ PartitionKey = 'some-tenant-id'; RowKey = 'BP_ShortName'; Value = 'ZZ' }
            $V = Get-CIPPBpSecurityVariables
            $V.Ready | Should -BeTrue
            $V.Values.BP_ShortName | Should -Be 'EX'
            (Get-CIPPBpSecurityConfig).Prefix | Should -Be 'EX-BP'
        }
        It 'is not ready, shows the variable names and loads nothing until both are set' {
            $V = Get-CIPPBpSecurityVariables
            $V.Ready | Should -BeFalse
            $V.Problems.Count | Should -Be 2
            $Blank = Get-CIPPBpSecurityConfig
            $Blank.Prefix | Should -Be '%BP_ShortName%-BP'
            { Install-CIPPBpSecurityTemplate -Install -Config $Blank } | Should -Throw '*%BP_ShortName%*'
            (Invoke-ExecBpSecuritySetup -Request @{ Params = @{}; Body = @{ Action = 'InstallTemplates' } }).StatusCode | Should -Be 400
            $script:Writes | Should -Be 0
        }
        It 'is not ready when the short name is not 2 to 6 letters or numbers' {
            foreach ($Bad in 'N', 'NS-1', 'TOOLONGX') {
                $script:Rows.Clear()
                & $script:SetVariables 'Example IT' $Bad
                $V = Get-CIPPBpSecurityVariables
                $V.Ready | Should -BeFalse -Because $Bad
                $V.Problems | Should -BeLike '*2 to 6*'
            }
        }
        It 'marks loaded templates out of date when the short name changes' {
            $null = Install-CIPPBpSecurityTemplate -Install -Config $script:Config
            $Other = Get-CIPPBpSecurityConfig -Variables (& $script:Vars 'Example IT' 'XY')
            @(Install-CIPPBpSecurityTemplate -Config $Other).Status | Select-Object -Unique | Should -Be 'Outdated'
        }
        It 'lists the variables, suggesting the partner tenant''s name until a business name is set' {
            $Before = (Invoke-ListBpSecurity -Request @{ Params = @{} }).Body
            ($Before.Variables | Where-Object Name -EQ 'BP_BusinessName').Suggested | Should -Be 'Example Partner Ltd'
            $Before.Ready | Should -BeFalse
            & $script:SetVariables
            $R = (Invoke-ListBpSecurity -Request @{ Params = @{} }).Body
            ($R.Variables | Where-Object Name -EQ 'BP_BusinessName').Suggested | Should -BeNullOrEmpty
            ($R.Variables | Where-Object Name -EQ 'BP_ShortName').Value | Should -Be 'EX'
            $R.Ready | Should -BeTrue
            $R.Prefix | Should -Be 'EX-BP'
            $script:Writes | Should -Be 2
        }
    }
    Context 'endpoints' {
        It 'ListBpSecurity returns versions, settings and template states' {
            $R = Invoke-ListBpSecurity -Request @{ Params = @{ CIPPEndpoint = 'ListBpSecurity' } }
            $R.StatusCode | Should -Be 200
            $R.Body.Versions.Baseline | Should -Be $script:Config.Baseline.version
            $R.Body.Definitions.Keys | Should -Contain 'supportMailbox'
            $R.Body.Templates.Count | Should -BeGreaterThan 0
            $script:Writes | Should -Be 0
        }
        It 'ExecBpSecuritySetup loads the templates and says what it did' {
            & $script:SetVariables
            $R = Invoke-ExecBpSecuritySetup -Request @{ Params = @{ CIPPEndpoint = 'ExecBpSecuritySetup' }; Body = @{ Action = 'InstallTemplates' } }
            $R.StatusCode | Should -Be 200
            $R.Body.Results | Should -Match '^EX-BP templates: \d+ added, 0 updated, 0 already up to date\.$'
        }
        It 'ExecBpSecuritySetup saves good settings and refuses bad ones' {
            $Bad = Invoke-ExecBpSecuritySetup -Request @{ Params = @{}; Body = @{ Action = 'SaveSettings'; Settings = @{ supportMailbox = 'x' } } }
            $Bad.StatusCode | Should -Be 400
            $Good = Invoke-ExecBpSecuritySetup -Request @{ Params = @{}; Body = @{ Action = 'SaveSettings'; Settings = @{ supportMailbox = 'support@example.com' } } }
            $Good.StatusCode | Should -Be 200
            (Get-CIPPBpSecuritySettings -Config $script:Config).supportMailbox | Should -Be 'support@example.com'
        }
        It 'ExecBpSecuritySetup reads the app IDs the portal publishes, saving nothing' {
            Mock Invoke-RestMethod { [pscustomobject]@{ url = 'https://portal.example'; signInAppId = 'aaaaaaaa-0000-0000-0000-000000000001'; apiAppId = 'not-an-id' } }
            $R = Invoke-ExecBpSecuritySetup -Request @{ Params = @{}; Body = @{ Action = 'PortalInfo'; Url = 'https://portal.example/' } }
            $R.StatusCode | Should -Be 200
            $R.Body.portalSignInAppId | Should -Be 'aaaaaaaa-0000-0000-0000-000000000001'
            $R.Body.portalApiAppId | Should -BeNullOrEmpty
            $R.Body.Results | Should -Match 'the API app ID'
            Should -Invoke Invoke-RestMethod -Times 1 -ParameterFilter { $Uri -eq 'https://portal.example/api/portal/about' }
            (Invoke-ExecBpSecuritySetup -Request @{ Params = @{}; Body = @{ Action = 'PortalInfo'; Url = 'http://portal.example/x' } }).StatusCode | Should -Be 400
        }
        It 'ExecBpSecuritySetup refuses an unknown action' {
            (Invoke-ExecBpSecuritySetup -Request @{ Params = @{}; Body = @{ Action = 'Nope' } }).StatusCode | Should -Be 400
        }
    }
}
