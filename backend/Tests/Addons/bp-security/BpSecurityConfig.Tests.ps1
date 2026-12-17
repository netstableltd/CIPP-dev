# Checks the Business Premium security baseline files agree with each other and with CIPP:
# every template, standard, group and task an answer refers to exists, and every CA template is safe to deploy.

Describe 'Business Premium security baseline' {
    BeforeAll {
        $script:Dir = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))) 'Config/Addons/bp-security'
        $script:Baseline = Get-Content (Join-Path $script:Dir 'baseline.json') -Raw | ConvertFrom-Json
        $script:Questions = Get-Content (Join-Path $script:Dir 'questions.json') -Raw | ConvertFrom-Json
        $script:Standards = Get-Content (Join-Path $script:Dir '../../standards.json') -Raw | ConvertFrom-Json
        # Apply deploys through CIPP Baselines: its catalogue of standards, one file per standard.
        $script:Catalogue = @{}
        foreach ($File in Get-ChildItem (Join-Path $script:Dir '../../BaselineStandards') -Recurse -Filter '*.json') { $script:Catalogue[$File.BaseName] = (Get-Content $File.FullName -Raw | ConvertFrom-Json).variables }
        $script:AllQuestions = @($script:Questions.sections | ForEach-Object { $_.questions })
        $script:AllOptions = @($script:AllQuestions | ForEach-Object { $_.options } | Where-Object { $_ })
        $script:AllEffects = @($script:AllOptions | ForEach-Object { $_.effects } | Where-Object { $_ })
        $script:CaIds = @($script:Baseline.conditionalAccess.id)
        $script:IntuneIds = @($script:Baseline.intune | ForEach-Object { if ($_.id) { $_.id } else { $_.cippTemplate } })
        $script:GroupNames = @($script:Baseline.groups.name)
        $script:TaskIds = @($script:Baseline.tasks.id)
    }

    Context 'files' {
        It 'every JSON file parses' {
            foreach ($File in Get-ChildItem $script:Dir -Filter '*.json') {
                { Get-Content $File.FullName -Raw | ConvertFrom-Json } | Should -Not -Throw -Because $File.Name
            }
        }
        It 'the questions were written for this baseline version' {
            $script:Questions.baselineVersion | Should -Be $script:Baseline.version
        }
        It 'every CA and Intune template in the baseline has its file' {
            foreach ($Id in $script:CaIds + @($script:Baseline.intune.id | Where-Object { $_ })) {
                Join-Path $script:Dir "$Id.json" | Should -Exist
            }
        }
        It 'names no business: the name and prefix come from each instance''s settings' {
            $Backend = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
            $Frontend = Join-Path (Split-Path -Parent $Backend) 'frontend/src'
            $Files = @(Get-ChildItem $script:Dir -File) +
                @(Get-ChildItem (Join-Path $Backend 'Modules') -Recurse -File | Where-Object { $_.FullName -match '[\\/]bp-security[\\/]' }) +
                @(Get-ChildItem $Frontend -Recurse -File | Where-Object { $_.FullName -match '[\\/]bp-security[\\/]' })
            $Files.Count | Should -BeGreaterThan 20
            foreach ($File in $Files) {
                $Text = Get-Content $File.FullName -Raw
                # The manifest may credit its author; nothing else may name a business.
                if ($File.Name -eq 'addon.json') { $Text = $Text -replace '"author":\s*"[^"]*"', '' }
                $Text | Should -Not -Match 'Netstable|NS-BP' -Because $File.FullName
            }
        }
        It 'every CIPP Intune template it reuses ships with CIPP' {
            foreach ($Guid in @($script:Baseline.intune.cippTemplate | Where-Object { $_ })) {
                Join-Path $script:Dir "../../$Guid.IntuneTemplate.json" | Should -Exist
            }
        }
    }

    Context 'Conditional Access template <_>' -ForEach @(
        (Get-Content (Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))) 'Config/Addons/bp-security/baseline.json') -Raw | ConvertFrom-Json).conditionalAccess.id
    ) {
        BeforeAll {
            $script:P = Get-Content (Join-Path $script:Dir "$_.json") -Raw | ConvertFrom-Json
        }
        It 'is named with the short name variable' { $script:P.displayName | Should -Match '^%BP_ShortName%-BP CA\d\d ' }
        It 'is created in report-only mode' { $script:P.state | Should -Be 'enabledForReportingButNotEnforced' }
        It 'leaves out the break-glass accounts' { $script:P.conditions.users.excludeGroups | Should -Contain '%BP_ShortName%-BP Exclude Break-glass' }
        It 'only excludes groups the baseline creates' {
            @($script:P.conditions.users.excludeGroups | Where-Object { $_ -notin $script:GroupNames }) | Should -BeNullOrEmpty
        }
        It 'defines every named location it uses' {
            $Used = @($script:P.conditions.locations.includeLocations) + @($script:P.conditions.locations.excludeLocations) | Where-Object { $_ -and $_ -notin 'All', 'AllTrusted' }
            foreach ($Name in $Used) {
                $script:P.LocationInfo.displayName | Should -Contain $Name
                $script:Baseline.namedLocations.name | Should -Contain $Name
            }
        }
        It 'has a grant control' {
            (@($script:P.grantControls.builtInControls) + @($script:P.grantControls.authenticationStrength.id) | Where-Object { $_ }).Count | Should -BeGreaterThan 0
        }
    }

    Context 'questions' {
        It 'has unique question ids' {
            $script:AllQuestions.id | Group-Object | Where-Object Count -GT 1 | ForEach-Object Name | Should -BeNullOrEmpty
        }
        It 'shows a follow-up only after the question it depends on' {
            $Order = @($script:AllQuestions.id)
            foreach ($Q in $script:AllQuestions | Where-Object { $_.showIf }) {
                $Order.IndexOf($Q.showIf.question) | Should -BeLessThan $Order.IndexOf($Q.id) -Because $Q.id
                $Order.IndexOf($Q.showIf.question) | Should -BeGreaterOrEqual 0 -Because $Q.id
            }
        }
        It 'recommends at most one option for a single-choice question' {
            foreach ($Q in $script:AllQuestions | Where-Object { $_.type -eq 'single' }) {
                @($Q.options | Where-Object recommended).Count | Should -BeLessOrEqual 1 -Because $Q.id
            }
        }
        It 'gives every question something to do (an effect on an option, or a place for the answer)' {
            foreach ($Q in $script:AllQuestions) {
                $Does = $Q.fills -or @($Q.options | Where-Object { $_.effects }).Count -gt 0 -or $Q.type -eq 'confirmList'
                $Does | Should -BeTrue -Because "$($Q.id) changes nothing"
            }
        }
        It 'fills only groups and named locations the baseline creates' {
            foreach ($Q in $script:AllQuestions | Where-Object { $_.fills -match '^(group|location):' }) {
                $Kind, $Name = $Q.fills -split ':', 2
                if ($Kind -eq 'group') { $script:GroupNames | Should -Contain $Name -Because $Q.id }
                else { $script:Baseline.namedLocations.name | Should -Contain $Name -Because $Q.id }
            }
        }
        It 'fills every group whose members come from an answer' {
            foreach ($G in $script:Baseline.groups) {
                foreach ($Member in @($G.members | Where-Object { $_ -like 'answer:*' })) {
                    # answer:<question> or answer:<list question>=<option>[,<option>]
                    $Id, $Values = ($Member -replace '^answer:', '') -split '=', 2
                    $Question = $script:AllQuestions | Where-Object id -EQ $Id
                    $Question | Should -Not -BeNullOrEmpty -Because $G.name
                    foreach ($V in @($Values -split ',' | Where-Object { $_ })) { $Question.options.value | Should -Contain $V -Because $G.name }
                }
            }
        }
        It 'takes people for a picker only from options that exist' {
            foreach ($Q in $script:AllQuestions | Where-Object { $_.source -like 'answer:*' }) {
                $Id, $Values = ($Q.source -replace '^answer:', '') -split '=', 2
                $Source = $script:AllQuestions | Where-Object id -EQ $Id
                foreach ($V in $Values -split ',') { $Source.options.value | Should -Contain $V -Because $Q.id }
            }
        }
        It 'the sign-off person is a question' {
            $script:AllQuestions.id | Should -Contain $script:Questions.signOff.by
        }
    }

    Context 'effects' {
        It 'refers only to CA policies in the baseline' {
            @($script:AllEffects.ca | Where-Object { $_ -and $_ -notin $script:CaIds }) | Should -BeNullOrEmpty
        }
        It 'uses only CA variants the baseline defines' {
            foreach ($E in $script:AllEffects | Where-Object { $_.ca -and $_.variant }) {
                $Ca = $script:Baseline.conditionalAccess | Where-Object id -EQ $E.ca
                $Ca.variants.PSObject.Properties.Name | Should -Contain $E.variant -Because $E.ca
            }
        }
        It 'refers only to Intune templates in the baseline' {
            @($script:AllEffects.intune | Where-Object { $_ -and $_ -notin $script:IntuneIds }) | Should -BeNullOrEmpty
        }
        It 'refers only to tasks that are written down' {
            @($script:AllEffects.task | Where-Object { $_ -and $_ -notin $script:TaskIds }) | Should -BeNullOrEmpty
        }
        It 'takes setting values only from settings the baseline defines' {
            foreach ($E in $script:AllEffects | Where-Object { "$($_.value)" -like 'setting:*' }) {
                $script:Baseline.settings.PSObject.Properties.Name | Should -Contain ($E.value -replace '^setting:', '')
            }
        }
        It 'refers only to standards in the baseline' {
            @($script:AllEffects.standard | Where-Object { $_ -and $_ -notin $script:Baseline.standards.name }) | Should -BeNullOrEmpty
        }
    }

    Context 'tasks (tickets)' {
        It 'has unique task ids' {
            $script:Baseline.tasks.id | Group-Object | Where-Object Count -GT 1 | ForEach-Object Name | Should -BeNullOrEmpty
        }
        It 'gives every task what a ticket needs' {
            foreach ($T in $script:Baseline.tasks) {
                $T.stage | Should -BeIn $script:Baseline.stages -Because $T.id
                $T.assign | Should -BeIn $script:Baseline.tickets.assignees.PSObject.Properties.Name -Because $T.id
                $T.priority | Should -BeIn 'Low', 'Medium', 'High' -Because $T.id
                $T.estimateMinutes | Should -BeGreaterOrEqual 15 -Because "$($T.id): 15 minutes is the billing minimum"
                $T.text | Should -Not -BeNullOrEmpty -Because $T.id
                $T.doneWhen | Should -Not -BeNullOrEmpty -Because $T.id
                ($script:Baseline.tickets.titlePrefix + $T.title).Length | Should -BeLessOrEqual 100 -Because $T.id
            }
        }
        It 'raises every task: it is always raised or an answer raises it' {
            $Raised = @($script:AllEffects.task | Where-Object { $_ })
            foreach ($T in $script:Baseline.tasks | Where-Object { -not $_.always }) {
                $Raised | Should -Contain $T.id -Because "$($T.id) would never become a ticket"
            }
        }
        It 'has a ticket for every stage' {
            foreach ($Stage in $script:Baseline.stages) {
                @($script:Baseline.tasks | Where-Object { $_.always -and $_.stage -eq $Stage }).Count | Should -BeGreaterThan 0 -Because $Stage
            }
        }
    }

    Context 'CIPP standards' {
        It 'every standard exists in CIPP Baselines' {
            @($script:Baseline.standards.name | Where-Object { -not $script:Catalogue.ContainsKey($_) }) | Should -BeNullOrEmpty
        }
        It 'every setting is one the standard has, with an allowed value' {
            foreach ($S in $script:Baseline.standards | Where-Object { $_.settings }) {
                foreach ($Prop in $S.settings.PSObject.Properties) {
                    $Field = $script:Catalogue[$S.name].PSObject.Properties[$Prop.Name]
                    $Field | Should -Not -BeNullOrEmpty -Because "$($S.name).$($Prop.Name)"
                    if (@($Field.Value.options | Where-Object { $_ }).Count) { @($Field.Value.options | ForEach-Object { "$($_.value ?? $_)" }) | Should -Contain "$($Prop.Value)" -Because "$($S.name).$($Prop.Name)" }
                }
            }
        }
        It 'every setting an answer picks is one the standard has, with an allowed value' {
            foreach ($E in $script:AllEffects | Where-Object { $_.standard -and $_.settings }) {
                foreach ($Prop in $E.settings.PSObject.Properties) {
                    $Field = $script:Catalogue[$E.standard].PSObject.Properties[$Prop.Name]
                    $Field | Should -Not -BeNullOrEmpty -Because "$($E.standard).$($Prop.Name)"
                    if (@($Field.Value.options | Where-Object { $_ }).Count) { @($Field.Value.options | ForEach-Object { "$($_.value ?? $_)" }) | Should -Contain "$($Prop.Value)" -Because "$($E.standard).$($Prop.Name)" }
                }
            }
        }
    }
}
