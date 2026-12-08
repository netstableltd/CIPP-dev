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
            @($script:Rows | Where-Object { $_.Table -eq $Context -and $Filter -match "PartitionKey eq '$($_.PartitionKey)'" -and $Filter -match "RowKey eq '$($_.RowKey)'" })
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

        foreach ($Name in 'Get-CIPPBpSecurityConfig', 'Get-CIPPBpSecurityTemplateEntity', 'Install-CIPPBpSecurityTemplate',
            'Get-CIPPBpSecuritySettings', 'Test-CIPPBpSecuritySettings', 'Invoke-ListBpSecurity', 'Invoke-ExecBpSecuritySetup') {
            . (& $Find "$Name.ps1")
        }
        $script:Config = Get-CIPPBpSecurityConfig
    }

    BeforeEach {
        $script:Rows = [System.Collections.Generic.List[object]]::new()
        $script:Logs = [System.Collections.Generic.List[string]]::new()
        $script:Writes = 0
        $script:BadIntune = $null
    }

    Context 'template rows' {
        BeforeAll { $script:Entities = @(Get-CIPPBpSecurityTemplateEntity -Config $script:Config) }

        It 'has one row per NS-BP group, CA template and Intune template' {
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
            $Ca = $script:Entities | Where-Object Kind -EQ 'ConditionalAccess' | Where-Object Name -Like 'NS-BP CA04*'
            $Ca.Entity.PartitionKey | Should -Be 'CATemplate'
            $Json = $Ca.Entity.JSON | ConvertFrom-Json
            $Json.state | Should -Be 'enabledForReportingButNotEnforced'
            $Json.LocationInfo.displayName | Should -Contain 'NS-BP Allowed countries'
        }
        It 'stores Intune templates with their GUID inside the JSON' {
            $I = $script:Entities | Where-Object Kind -EQ 'Intune' | Select-Object -First 1
            $I.Entity.PartitionKey | Should -Be 'IntuneTemplate'
            ($I.Entity.JSON | ConvertFrom-Json).GUID | Should -Be $I.TemplateId
        }
        It 'stores groups as security groups with a usable mail nickname' {
            $G = $script:Entities | Where-Object Name -EQ 'NS-BP Exclude Break-glass'
            $G.Entity.PartitionKey | Should -Be 'GroupTemplate'
            $Json = $G.Entity.JSON | ConvertFrom-Json
            $Json.groupType | Should -Be 'generic'
            $Json.username | Should -Be 'NSBPExcludeBreakglass'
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
            $script:BadIntune = 'NS-BP Windows compliance'
            $Result = @(Install-CIPPBpSecurityTemplate -Install -Config $script:Config) | Where-Object Name -EQ 'NS-BP Windows compliance'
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
            { Test-CIPPBpSecuritySettings -Settings @{ supportMailbox = 'support@example.com'; ateraLead = 'nope' } -Config $script:Config } | Should -Throw '*email address*'
        }
        It 'keeps only the settings the baseline defines' {
            $Clean = Test-CIPPBpSecuritySettings -Settings @{ supportMailbox = ' support@example.com '; other = 'x' } -Config $script:Config
            $Clean.supportMailbox | Should -Be 'support@example.com'
            $Clean.Keys | Should -Not -Contain 'other'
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
            $R = Invoke-ExecBpSecuritySetup -Request @{ Params = @{ CIPPEndpoint = 'ExecBpSecuritySetup' }; Body = @{ Action = 'InstallTemplates' } }
            $R.StatusCode | Should -Be 200
            $R.Body.Results | Should -Match '^NS-BP templates: \d+ added, 0 updated, 0 already up to date\.$'
        }
        It 'ExecBpSecuritySetup saves good settings and refuses bad ones' {
            $Bad = Invoke-ExecBpSecuritySetup -Request @{ Params = @{}; Body = @{ Action = 'SaveSettings'; Settings = @{ supportMailbox = 'x' } } }
            $Bad.StatusCode | Should -Be 400
            $Good = Invoke-ExecBpSecuritySetup -Request @{ Params = @{}; Body = @{ Action = 'SaveSettings'; Settings = @{ supportMailbox = 'support@example.com' } } }
            $Good.StatusCode | Should -Be 200
            (Get-CIPPBpSecuritySettings -Config $script:Config).supportMailbox | Should -Be 'support@example.com'
        }
        It 'ExecBpSecuritySetup refuses an unknown action' {
            (Invoke-ExecBpSecuritySetup -Request @{ Params = @{}; Body = @{ Action = 'Nope' } }).StatusCode | Should -Be 400
        }
    }
}
