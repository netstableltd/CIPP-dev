function ConvertTo-CIPPBpSecurityPlan {
    <#
    .SYNOPSIS
        What the Business Premium security add-on would build for one customer, worked out from their answers.

    .DESCRIPTION
        Pure: no calls out and nothing written. Starts from baseline.json's defaults and applies the effects of
        every answer that is asked (questions.json: ca, intune, standard, task, variable) and every 'fills'
        (group, location, variable, engagement). Gives the Conditional Access policies (with variant and the wave
        they're switched on in), Intune templates, standards (with settings), groups and who goes in them, named
        locations, the tenant's custom variables, the tickets to raise, the engagement details and the existing
        policies it takes over from. Each choice says which answers led to it ('because'). Apply (step 5) builds
        from this same plan.

    .PARAMETER Config
        Get-CIPPBpSecurityConfig's output (Baseline, Questions, Prefix).

    .PARAMETER Answers
        Tidied answers (ConvertTo-CIPPBpSecurityAnswers), as a hashtable of question id to answer.

    .PARAMETER Snapshot
        The tenant's discovery snapshot.

    .PARAMETER Settings
        The add-on's settings (Get-CIPPBpSecuritySettings): support mailbox and technicians.

    .PARAMETER Templates
        Template names (Get-CIPPBpSecurityTemplateEntity: Kind, Name, TemplateId); ids are shown without them.

    .PARAMETER TenantName
        The customer's name, for the baseline's name.

    .OUTPUTS
        PSCustomObject: baseline, conditionalAccess, intune, standards, groups, namedLocations, variables, tasks,
        engagement, takesOver and warnings.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Config,
        $Answers,
        $Snapshot,
        $Settings,
        $Templates,
        [string]$TenantName
    )

    if (-not $Answers) { $Answers = @{} }
    if (-not $Settings) { $Settings = @{} }
    $Baseline = $Config.Baseline
    $Questions = $Config.Questions
    $AllQuestions = @($Questions.sections | ForEach-Object { $_.questions })
    $Warnings = [System.Collections.Generic.List[string]]::new()
    $Get = { param($From, $Name) if ($null -eq $From) { $null } elseif ($From -is [System.Collections.IDictionary]) { $From[$Name] } else { $From.$Name } }
    $TemplateName = {
        param($Id, $Fallback)
        $T = @($Templates | Where-Object { $_.TemplateId -eq $Id }) | Select-Object -First 1
        if ($T.Name) { [string]$T.Name } elseif ($Fallback) { [string]$Fallback } else { [string]$Id }
    }
    $Person = {
        param($P)
        $Upn = [string](& $Get $P 'userPrincipalName')
        $Name = [string](& $Get $P 'displayName')
        [pscustomobject]@{ displayName = $(if ($Name) { $Name } else { $Upn }); userPrincipalName = $Upn }
    }
    $UserByUpn = @{}
    foreach ($U in @($Snapshot.users | Where-Object { $_ })) { $UserByUpn[[string]$U.userPrincipalName] = $U }

    # The answers that are asked, and the options picked in each.
    $Asked = @($AllQuestions | Where-Object { Test-CIPPBpSecurityQuestionShown -Question $_ -Questions $Questions -Answers $Answers })
    $Picked = foreach ($Q in $Asked) {
        $A = $Answers[[string]$Q.id]
        if ($null -eq $A) { continue }
        $Values = switch ($Q.type) {
            'single' { @([string]$A) }
            'multi' { @($A | ForEach-Object { [string]$_ }) }
            'confirmList' { @(@($A.Values) | ForEach-Object { [string]$_ } | Sort-Object -Unique) }
            'ipList' { @([string](& $Get $A 'choice')) }
            default { @() }
        }
        foreach ($V in $Values) {
            $Option = @($Q.options | Where-Object value -EQ $V) | Select-Object -First 1
            if (-not $Option) { continue }
            $Label = [string]$Option.label
            $Rows = @()
            if ($Q.type -eq 'confirmList') {
                $Rows = @(Get-CIPPBpSecurityQuestionRows -Question $Q -Snapshot $Snapshot | Where-Object { [string]$A[$_.key] -eq $V })
                $Label = "$Label ($($Rows.Count))"
            }
            [pscustomobject]@{ question = $Q; option = $Option; because = "$($Q.text) $Label"; rows = $Rows }
        }
    }
    $Picked = @($Picked)
    $Effects = @(foreach ($P in $Picked) { foreach ($E in @($P.option.effects | Where-Object { $_ })) { [pscustomobject]@{ effect = $E; picked = $P } } })
    $DeployOf = { param($E, $Default) if ($null -ne $E.deploy) { [bool]$E.deploy } else { $Default } }

    # Conditional Access.
    $ConditionalAccess = foreach ($Ca in @($Baseline.conditionalAccess)) {
        $Deploy = [bool]$Ca.default; $Variant = $null; $Because = [System.Collections.Generic.List[string]]::new()
        foreach ($X in @($Effects | Where-Object { $_.effect.ca -eq $Ca.id })) {
            $Deploy = & $DeployOf $X.effect $true
            if ($X.effect.variant) { $Variant = [string]$X.effect.variant }
            $Because.Add($X.picked.because)
        }
        [pscustomobject]@{
            id          = [string]$Ca.id
            templateId  = [string]$Ca.templateId
            name        = & $TemplateName $Ca.templateId $Ca.id
            deploy      = $Deploy
            variant     = $Variant
            enforceWave = $Ca.enforceWave
            because     = @($Because)
        }
    }

    # Intune.
    $Intune = foreach ($I in @($Baseline.intune)) {
        $Id = if ($I.id) { [string]$I.id } else { [string]$I.cippTemplate }
        $TemplateId = if ($I.templateId) { [string]$I.templateId } else { [string]$I.cippTemplate }
        $Deploy = [bool]$I.default; $Because = [System.Collections.Generic.List[string]]::new()
        foreach ($X in @($Effects | Where-Object { $_.effect.intune -eq $Id })) {
            $Deploy = & $DeployOf $X.effect $true
            $Because.Add($X.picked.because)
        }
        [pscustomobject]@{
            id         = $Id
            templateId = $TemplateId
            name       = & $TemplateName $TemplateId $(if ($I.name) { $I.name } else { $Id })
            cipp       = [bool]$I.cippTemplate
            deploy     = $Deploy
            assign     = [string]$I.assign
            because    = @($Because)
        }
    }

    # Custom variables for this tenant.
    $Variables = [ordered]@{}
    $VariableBecause = @{}
    $SetVariable = {
        param($Name, $Value, $Because)
        $Variables[$Name] = [string]$Value
        $VariableBecause[$Name] = $Because
    }
    foreach ($X in @($Effects | Where-Object { $_.effect.variable })) {
        $Value = [string]$X.effect.value
        if ($Value -like 'setting:*') {
            $Setting = $Value -replace '^setting:', ''
            $Value = [string]$Settings[$Setting]
            if (-not $Value) { $Warnings.Add("$($Baseline.settings.$Setting.label) isn't set in the add-on's settings, so %$($X.effect.variable)% would be blank.") }
        }
        & $SetVariable ([string]$X.effect.variable) $Value $X.picked.because
    }
    foreach ($Q in @($Asked | Where-Object { "$($_.fills)" -like 'variable:*' })) {
        $A = $Answers[[string]$Q.id]
        if ($A -is [string] -and $A) { & $SetVariable ($Q.fills -replace '^variable:', '') $A "$($Q.text) $A" }
    }

    # Named locations.
    $NamedLocations = foreach ($L in @($Baseline.namedLocations)) {
        $Id = ([string]$L.fill) -replace '^answer:', ''
        $Q = $Asked | Where-Object id -EQ $Id | Select-Object -First 1
        $A = if ($Q) { $Answers[$Id] } else { $null }
        $Values = @(); $Note = $null; $Create = $true
        if ($L.type -eq 'country') {
            $Values = @($A | Where-Object { $_ } | ForEach-Object { ([string]$_).ToUpper() })
            if (-not $Values.Count) { $Values = @($L.default); $Note = 'No answer, so the default is used.' }
        } else {
            if ((& $Get $A 'choice') -eq 'has') {
                $Values = @(& $Get $A 'ips' | Where-Object { $_ } | ForEach-Object { [string]$_ })
            } else {
                $Create = $false; $Note = 'No office internet address, so this location isn''t made.'
            }
        }
        if ($L.token -and $Create) { & $SetVariable ($L.token -replace '%', '') ($Values -join ',') "$($Q.text) $($Values -join ', ')" }
        [pscustomobject]@{ name = [string]$L.name; templateId = [string]$L.templateId; type = [string]$L.type; trusted = [bool]$L.trusted; create = $Create; values = $Values; note = $Note }
    }
    # Countries must come before any CA policy that uses them is switched on.
    $Countries = $NamedLocations | Where-Object type -EQ 'country' | Select-Object -First 1
    if ($Countries -and ($ConditionalAccess | Where-Object { $_.id -eq 'ca04-block-countries' -and $_.deploy }) -and @($Snapshot.signInCountries).Count) {
        $Missing = @($Snapshot.signInCountries | Where-Object { $_.country -and $_.country -notin $Countries.values } | ForEach-Object { "$($_.country) ($($_.users))" })
        if ($Missing.Count) { $Warnings.Add("Sign-ins in the last 30 days came from countries that would be blocked: $($Missing -join ', '). Check these are expected before wave 3.") }
    }

    # Standards.
    $Standards = foreach ($S in @($Baseline.standards)) {
        $Deploy = [bool]$S.default; $Because = [System.Collections.Generic.List[string]]::new()
        $StandardSettings = [ordered]@{}
        foreach ($P in @($S.settings.PSObject.Properties | Where-Object { $_ })) { $StandardSettings[$P.Name] = $P.Value }
        foreach ($X in @($Effects | Where-Object { $_.effect.standard -eq $S.name })) {
            $Deploy = & $DeployOf $X.effect $true
            foreach ($P in @($X.effect.settings.PSObject.Properties | Where-Object { $_ })) { $StandardSettings[$P.Name] = $P.Value }
            $Because.Add($X.picked.because)
        }
        # Show the tenant's own values where a setting names a variable.
        foreach ($K in @($StandardSettings.Keys)) {
            if ($StandardSettings[$K] -is [string] -and $StandardSettings[$K] -match '^%([A-Za-z0-9_]+)%$' -and $Variables.Contains($Matches[1])) {
                $StandardSettings[$K] = $Variables[$Matches[1]]
            }
        }
        [pscustomobject]@{ name = [string]$S.name; deploy = $Deploy; settings = [pscustomobject]$StandardSettings; note = [string]$S.note; because = @($Because) }
    }

    # People in each answer (person, people, people with a manager, or list rows with given answers).
    $PeopleFrom = {
        param([string]$Source)
        $Id, $Values = $Source -split '=', 2
        $Q = $Asked | Where-Object id -EQ $Id | Select-Object -First 1
        if (-not $Q) { return }
        $A = $Answers[$Id]
        if ($Values) {
            $Wanted = $Values -split ','
            foreach ($R in @(Get-CIPPBpSecurityQuestionRows -Question $Q -Snapshot $Snapshot)) {
                if ([string]$A[$R.key] -in $Wanted) { & $Person ($UserByUpn[[string]$R.row.userPrincipalName] ?? $R.row) }
            }
            return
        }
        switch ($Q.type) {
            'person' { if ($A) { & $Person $A } }
            'people' { foreach ($P in @($A | Where-Object { $_ })) { & $Person $P } }
            'peopleWithManager' { foreach ($P in @($A | Where-Object { $_ })) { & $Person (& $Get $P 'person') } }
        }
    }

    # Groups.
    $Groups = foreach ($G in @($Baseline.groups)) {
        $Members = [System.Collections.Generic.List[object]]::new(); $Notes = [System.Collections.Generic.List[string]]::new()
        foreach ($M in @($G.members | Where-Object { $_ })) {
            switch -Wildcard ([string]$M) {
                'breakGlass' { $Notes.Add('The two break-glass accounts, made in the build stage.') }
                'none' { $Notes.Add('Empty unless agreed later.') }
                'answer:*' {
                    $Source = $M -replace '^answer:', ''
                    $Q = $AllQuestions | Where-Object id -EQ ($Source -split '=')[0] | Select-Object -First 1
                    if ($Source -notmatch '=' -and $Q.type -notin 'person', 'people', 'peopleWithManager') {
                        if ($Q -in $Asked -and $Answers[[string]$Q.id]) { $Notes.Add("Added by the technician (ticket), because of: $($Q.text)") }
                    } else {
                        foreach ($P in @(& $PeopleFrom $Source)) {
                            if (-not ($Members | Where-Object { ($_.userPrincipalName -and $_.userPrincipalName -eq $P.userPrincipalName) -or (-not $_.userPrincipalName -and $_.displayName -eq $P.displayName) })) { $Members.Add($P) }
                        }
                    }
                }
            }
        }
        [pscustomobject]@{ name = [string]$G.name; templateId = [string]$G.templateId; purpose = [string]$G.purpose; members = @($Members); notes = @($Notes) }
    }
    $PilotId = (@($Baseline.groups | Where-Object { 'answer:people.pilot' -in @($_.members) }) | Select-Object -First 1).templateId
    $Pilot = $Groups | Where-Object { $PilotId -and $_.templateId -eq $PilotId }
    if ($Pilot -and -not @($Pilot.members).Count) { $Warnings.Add('Nobody is named as an early adopter, so wave 2 goes straight to everyone.') }

    # Tickets: tasks every engagement gets, then the ones answers add, in stage order.
    $StageOrder = @($Baseline.stages)
    $TaskBecause = @{}; $TaskItems = @{}
    foreach ($X in @($Effects | Where-Object { $_.effect.task })) {
        $Id = [string]$X.effect.task
        if (-not $TaskBecause[$Id]) { $TaskBecause[$Id] = [System.Collections.Generic.List[string]]::new(); $TaskItems[$Id] = [System.Collections.Generic.List[string]]::new() }
        if ($X.picked.because -notin $TaskBecause[$Id]) { $TaskBecause[$Id].Add($X.picked.because) }
        # What the ticket is about: the list rows with this answer, and people named in its follow-up questions.
        $Items = @(foreach ($R in $X.picked.rows) {
                $Row = $R.row
                $Name = @('displayName', 'mailbox', 'userPrincipalName' | ForEach-Object { [string]$Row.$_ } | Where-Object { $_ }) | Select-Object -First 1
                $Extra = @('userPrincipalName', 'clientApp', 'forwardsTo' | Where-Object { $Row.$_ -and [string]$Row.$_ -ne $Name } | ForEach-Object { [string]$Row.$_ })
                if ($Extra.Count) { "$Name ($($Extra -join ', '))" } else { $Name }
            })
        $FollowUps = @($Asked | Where-Object { $_.showIf.question -eq $X.picked.question.id -and (([string]$_.showIf.includes -eq $X.picked.option.value) -or ($X.picked.option.value -in @($_.showIf.in))) })
        foreach ($F in $FollowUps) {
            $Items += @(& $PeopleFrom ([string]$F.id) | ForEach-Object { if ($_.userPrincipalName) { "$($_.displayName) ($($_.userPrincipalName))" } else { $_.displayName } })
        }
        foreach ($I in $Items) { if ($I -and $I -notin $TaskItems[$Id]) { $TaskItems[$Id].Add($I) } }
    }
    $Assignee = @{ lead = [string]$Settings['leadTechnician']; technician = [string]$Settings['technician'] }
    $Tasks = @(foreach ($T in @($Baseline.tasks)) {
            if (-not $T.always -and -not $TaskBecause[[string]$T.id]) { continue }
            [pscustomobject]@{
                id              = [string]$T.id
                stage           = [string]$T.stage
                title           = "$($Baseline.tickets.titlePrefix)$($T.title)"
                text            = [string]$T.text
                doneWhen        = [string]$T.doneWhen
                priority        = [string]$T.priority
                estimateMinutes = [int]$T.estimateMinutes
                assign          = [string]$T.assign
                assignee        = $Assignee[[string]$T.assign]
                items           = @($TaskItems[[string]$T.id] | Where-Object { $_ })
                because         = @($TaskBecause[[string]$T.id] | Where-Object { $_ })
                always          = [bool]$T.always
            }
        }) | Sort-Object { [array]::IndexOf($StageOrder, $_.stage) }, { $_.always -eq $false }
    $Tasks = @($Tasks)

    # Engagement details (who to contact, change day, notes).
    $Engagement = [ordered]@{}
    foreach ($Q in @($Asked | Where-Object { "$($_.fills)" -like 'engagement:*' })) {
        $A = $Answers[[string]$Q.id]
        if ($null -eq $A -or ($A -is [string] -and -not $A)) { continue }
        $Text = switch ($Q.type) {
            'person' { (& $Person $A).displayName }
            'people' { @($A | ForEach-Object { (& $Person $_).displayName }) -join ', ' }
            'peopleWithManager' { @($A | ForEach-Object { "$((& $Person (& $Get $_ 'person')).displayName) (approved by $((& $Person (& $Get $_ 'manager')).displayName))" }) -join ', ' }
            'single' { [string](@($Q.options | Where-Object value -EQ $A) | Select-Object -First 1).label }
            default { [string]$A }
        }
        if ($Text) { $Engagement[$Q.fills -replace '^engagement:', ''] = [pscustomobject]@{ asked = [string]$Q.text; answer = $Text } }
    }
    $Approver = $Answers[[string]$Questions.signOff.by]

    # What's in the tenant already.
    $Existing = @($Snapshot.ready.conditionalAccess | Where-Object { $_ -and -not $_.ours -and $_.state -ne 'disabled' })
    $TakesOver = [pscustomobject]@{
        securityDefaults  = [bool]$Snapshot.ready.securityDefaults
        conditionalAccess = @($Existing | ForEach-Object { [pscustomobject]@{ displayName = [string]$_.displayName; state = [string]$_.state } })
    }
    if ($Existing.Count) { $Warnings.Add("The tenant already has $($Existing.Count) Conditional Access $(if ($Existing.Count -eq 1) { 'policy' } else { 'policies' }) of its own. Decide whether each stays, before wave 1.") }
    $Unlicensed = @($Snapshot.ready.withoutQualifyingLicence | Where-Object { $_ })
    if ($Unlicensed.Count) { $Warnings.Add("$($Unlicensed.Count) member$(if ($Unlicensed.Count -ne 1) { 's' }) of staff don't have the licences Conditional Access and Intune need: $($Unlicensed -join ', ').") }

    $Name = if ($TenantName) { "$($Config.Prefix) $TenantName" } else { [string]$Config.Prefix }
    [pscustomobject]@{
        baseline          = [pscustomobject]@{ name = $Name; version = [string]$Baseline.version; questionsVersion = [string]$Questions.version; waves = @($Baseline.enforceWaves) }
        conditionalAccess = @($ConditionalAccess)
        intune            = @($Intune)
        standards         = @($Standards)
        groups            = @($Groups)
        namedLocations    = @($NamedLocations)
        variables         = @($Variables.Keys | ForEach-Object { [pscustomobject]@{ name = $_; value = $Variables[$_]; because = $VariableBecause[$_] } })
        tasks             = $Tasks
        tickets           = [pscustomobject]@{ endUser = $(if ($Approver) { & $Person $Approver }); type = [string]$Baseline.tickets.ticketType; count = $Tasks.Count; minutes = [int](($Tasks | Measure-Object estimateMinutes -Sum).Sum) }
        engagement        = [pscustomobject]$Engagement
        takesOver         = $TakesOver
        warnings          = @($Warnings)
    }
}
