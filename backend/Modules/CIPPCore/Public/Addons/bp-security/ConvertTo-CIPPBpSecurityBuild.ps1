function ConvertTo-CIPPBpSecurityBuild {
    <#
    .SYNOPSIS
        Turns one customer's plan into what Apply writes: the tenant's own Conditional Access templates and a
        CIPP baseline with one stage per wave.

    .DESCRIPTION
        Pure: no calls out and nothing written.

        Conditional Access: each policy in the plan gets a copy of the add-on's template for this tenant, because
        what it holds differs per customer: the allowed countries and office IP addresses (named locations inside
        the template), the variant the answers picked, and, for wave 2, a pilot copy for the early adopters. Each
        copy has a fixed GUID made from the tenant and the policy, so applying again updates it.

        Baseline stages (CIPP Baselines: stages add up, and a later stage's settings for the same template replace
        an earlier one's; none moves on by itself):
          1 Build: the standards, Intune templates and every policy in report-only.
          2 Wave 1: wave 1 policies switched on (Security Defaults switched off with them).
          3 Wave 2, early adopters: the pilot copies of the wave 2 policies switched on (only with early adopters).
          4 Wave 2, everyone: the wave 2 policies switched on; the pilot copies switched off.
          5 Wave 3: the rest switched on.

        Standards: each starts from the CIPP Baselines catalogue's defaults, with the plan's settings on top.
        Settings the catalogue doesn't have are dropped and named in warnings.

    .PARAMETER Plan
        ConvertTo-CIPPBpSecurityPlan's output.

    .PARAMETER CaTemplates
        The add-on's Conditional Access templates as stored: hashtable of template ID to the template JSON.

    .PARAMETER Catalogue
        CIPP Baselines standard definitions: hashtable of standard name to its 'variables' object.

    .PARAMETER Definitions
        baseline.json's conditionalAccess list: each policy's variants.

    .PARAMETER Tenant
        customerId, defaultDomainName and displayName.

    .OUTPUTS
        PSCustomObject: templates (table rows for CIPP's templates table), baseline (New-CIPPBaseline's input),
        stages (what each stage changes, for people), warnings.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Plan,
        [Parameter(Mandatory = $true)][hashtable]$CaTemplates,
        [hashtable]$Catalogue = @{},
        # baseline.json's conditionalAccess list, for the variants.
        $Definitions,
        [Parameter(Mandatory = $true)]$Tenant
    )

    $Warnings = [System.Collections.Generic.List[string]]::new()
    $TenantId = [string]$Tenant.customerId
    $Guid = {
        param([string]$Seed)
        $Bytes = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes("bp-security|$TenantId|$Seed"))
        $G = [byte[]]$Bytes[0..15]
        $G[7] = ($G[7] -band 0x0F) -bor 0x50   # version 5 style
        $G[8] = ($G[8] -band 0x3F) -bor 0x80
        ([guid]::new($G)).ToString()
    }
    $SetPath = {
        param($Object, [string]$Path, $Value)
        $Parts = $Path -split '\.'
        $Node = $Object
        foreach ($P in $Parts[0..($Parts.Count - 2)]) {
            if ($null -eq $Node.$P) { $Node | Add-Member -NotePropertyName $P -NotePropertyValue ([pscustomobject]@{}) -Force }
            $Node = $Node.$P
        }
        $Node | Add-Member -NotePropertyName $Parts[-1] -NotePropertyValue $Value -Force
    }
    $Cidr = { param([string]$Ip) if ($Ip -match '/') { $Ip } elseif ($Ip -match ':') { "$Ip/128" } else { "$Ip/32" } }

    $Countries = @($Plan.namedLocations | Where-Object type -EQ 'country' | Select-Object -First 1)
    $Office = @($Plan.namedLocations | Where-Object type -EQ 'ip' | Select-Object -First 1)
    $PilotGroup = @($Plan.groups | Where-Object { $_.name -match ' Pilot$' }) | Select-Object -First 1
    $HasPilot = $PilotGroup -and @($PilotGroup.members).Count -gt 0
    $Baseline = $Plan.baseline
    $VariantsOf = @{}
    foreach ($C in @($Definitions | Where-Object { $_ })) { $VariantsOf[[string]$C.id] = $C.variants }

    # The tenant's own copy of a CA template.
    $Copy = {
        param($Ca, [switch]$Pilot)
        $Json = $CaTemplates[[string]$Ca.templateId]
        if (-not $Json) { $Warnings.Add("The template for $($Ca.name) isn't in CIPP's template library: load the add-on's templates on the Set-up tab."); return $null }
        $T = $Json | ConvertFrom-Json -Depth 100
        # Locations: this customer's countries and office addresses.
        $Locations = @($T.LocationInfo | Where-Object { $_ })
        $Keep = foreach ($L in $Locations) {
            if ($L.'@odata.type' -match 'countryNamedLocation') {
                if ($Countries) { $L.countriesAndRegions = @($Countries[0].values) }
                $L
            } elseif ($L.'@odata.type' -match 'ipNamedLocation') {
                if ($Office -and $Office[0].create -and @($Office[0].values).Count) {
                    $L.ipRanges = @($Office[0].values | ForEach-Object {
                            $R = & $Cidr ([string]$_)
                            [pscustomobject]@{ '@odata.type' = $(if ($R -match ':') { '#microsoft.graph.iPv6CidrRange' } else { '#microsoft.graph.iPv4CidrRange' }); cidrAddress = $R }
                        })
                    $L
                }
            } else { $L }
        }
        if ($Locations.Count) { $T.LocationInfo = @($Keep) }
        # The variant the answers picked.
        $Variant = if ($Ca.variant) { $VariantsOf[[string]$Ca.id].($Ca.variant) }
        if ($Variant) {
            foreach ($P in $Variant.PSObject.Properties) { & $SetPath $T $P.Name $P.Value }
        }
        # Without office addresses, nothing may refer to the office location.
        if (-not ($Office -and $Office[0].create) -and $T.conditions.locations) {
            $Names = @($Locations | Where-Object { $_.'@odata.type' -match 'ipNamedLocation' } | ForEach-Object { $_.displayName })
            if ($Names.Count) {
                $T.conditions.locations.excludeLocations = @($T.conditions.locations.excludeLocations | Where-Object { $_ -notin $Names })
                $T.conditions.locations.includeLocations = @($T.conditions.locations.includeLocations | Where-Object { $_ -notin $Names })
                if (-not @($T.conditions.locations.includeLocations).Count) { $T.conditions.locations = $null }
            }
        }
        $Seed = [string]$Ca.id
        if ($Pilot) {
            $Seed = "$Seed|pilot"
            $T.displayName = "$($T.displayName) (early adopters)"
            $T.conditions.users.includeUsers = @()
            $T.conditions.users.includeGroups = @($PilotGroup.name)
        }
        $T.state = 'enabledForReportingButNotEnforced'
        $Id = & $Guid $Seed
        $T | Add-Member -NotePropertyName GUID -NotePropertyValue $Id -Force
        $Out = $T | ConvertTo-Json -Depth 100 -Compress
        [pscustomobject]@{
            id     = $Seed
            name   = [string]$T.displayName
            wave   = [int]$Ca.enforceWave
            pilot  = [bool]$Pilot
            entity = @{
                PartitionKey = 'CATemplate'
                RowKey       = $Id
                GUID         = $Id
                JSON         = $Out
                Source       = "addon:bp-security:$TenantId"
                SHA          = (([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($Out)) | ForEach-Object { $_.ToString('x2') }) -join '')
            }
        }
    }

    $Policies = [System.Collections.Generic.List[object]]::new()
    foreach ($Ca in @($Plan.conditionalAccess | Where-Object deploy)) {
        $Item = & $Copy $Ca
        if ($Item) { $Policies.Add($Item) }
        if ($HasPilot -and [int]$Ca.enforceWave -eq 2) {
            $P = & $Copy $Ca -Pilot
            if ($P) { $Policies.Add($P) }
        }
    }

    $CaStandard = {
        param($Policy, [string]$State, [bool]$DisableSD = $false)
        [ordered]@{
            standard         = 'ConditionalAccessTemplate'
            instance         = "ConditionalAccessTemplate#$($Policy.entity.GUID)"
            variables        = [ordered]@{ caTemplate = $Policy.entity.GUID; state = $State; createGroups = $true; disableSD = $DisableSD }
            remediateEnabled = $true
            alertEnabled     = $true
        }
    }

    # Standards, with the catalogue's settings.
    $Standards = foreach ($S in @($Plan.standards | Where-Object deploy)) {
        $Definition = $Catalogue[[string]$S.name]
        if ($Catalogue.Count -and -not $Definition) { $Warnings.Add("CIPP Baselines has no standard called $($S.name), so it's left out."); continue }
        $Vars = [ordered]@{}
        foreach ($P in @($Definition.PSObject.Properties | Where-Object { $_ })) {
            if ($null -ne $P.Value.default) { $Vars[$P.Name] = $P.Value.default }
        }
        foreach ($P in @($S.settings.PSObject.Properties | Where-Object { $_ })) {
            if ($Definition -and -not $Definition.PSObject.Properties[$P.Name]) { $Warnings.Add("$($S.name) has no setting called $($P.Name) in CIPP Baselines, so it's left at the default."); continue }
            $Vars[$P.Name] = $P.Value
        }
        [ordered]@{ standard = [string]$S.name; instance = [string]$S.name; variables = $Vars; remediateEnabled = $true; alertEnabled = $true }
    }

    $Intune = foreach ($I in @($Plan.intune | Where-Object deploy)) {
        $Assign = switch ([string]$I.assign) { 'allDevices' { 'AllDevices' } 'allUsers' { 'allLicensedUsers' } default { 'On' } }
        [ordered]@{
            standard         = 'IntuneTemplate'
            instance         = "IntuneTemplate#$($I.templateId)"
            variables        = [ordered]@{ intuneTemplate = [string]$I.templateId; assignTo = $Assign }
            remediateEnabled = $true
            alertEnabled     = $true
        }
    }

    $Stage = { param($Name, $Items) [ordered]@{ name = $Name; logic = 'and'; conditions = @(); standards = @($Items | Where-Object { $_ }) } }
    $Main = @($Policies | Where-Object { -not $_.pilot })
    $Pilots = @($Policies | Where-Object pilot)
    $Stages = [System.Collections.Generic.List[object]]::new()
    $Summary = [System.Collections.Generic.List[object]]::new()

    $Stages.Add((& $Stage 'Build: everything in report-only' (@($Standards) + @($Intune) + @($Policies | ForEach-Object { & $CaStandard $_ 'enabledForReportingButNotEnforced' }))))
    $Summary.Add([pscustomobject]@{ stage = 1; name = $Stages[-1].name; who = 'Nobody is blocked yet.'; on = @(); off = @(); counts = [pscustomobject]@{ standards = @($Standards).Count; intune = @($Intune).Count; policies = $Policies.Count } })

    $Waves = @{}; foreach ($W in @($Baseline.waves)) { $Waves[[int]$W.wave] = [string]$W.who }
    $W1 = @($Main | Where-Object wave -EQ 1)
    $Stages.Add((& $Stage 'Wave 1' @($W1 | ForEach-Object { & $CaStandard $_ 'enabled' $true })))
    $Summary.Add([pscustomobject]@{ stage = 2; name = 'Wave 1'; who = $Waves[1]; on = @($W1 | ForEach-Object name); off = @() })

    $W2 = @($Main | Where-Object wave -EQ 2)
    if ($Pilots.Count) {
        $Stages.Add((& $Stage 'Wave 2: early adopters' @($Pilots | ForEach-Object { & $CaStandard $_ 'enabled' $true })))
        $Summary.Add([pscustomobject]@{ stage = $Stages.Count; name = 'Wave 2: early adopters'; who = "The early adopters: $(@($PilotGroup.members | ForEach-Object { $_.displayName }) -join ', ')."; on = @($Pilots | ForEach-Object name); off = @() })
    }
    $Stages.Add((& $Stage 'Wave 2: everyone' (@($W2 | ForEach-Object { & $CaStandard $_ 'enabled' $true }) + @($Pilots | ForEach-Object { & $CaStandard $_ 'disabled' $true }))))
    $Summary.Add([pscustomobject]@{ stage = $Stages.Count; name = 'Wave 2: everyone'; who = $Waves[2]; on = @($W2 | ForEach-Object name); off = @($Pilots | ForEach-Object name) })

    $W3 = @($Main | Where-Object wave -GE 3)
    $Stages.Add((& $Stage 'Wave 3' @($W3 | ForEach-Object { & $CaStandard $_ 'enabled' $true })))
    $Summary.Add([pscustomobject]@{ stage = $Stages.Count; name = 'Wave 3'; who = $Waves[3]; on = @($W3 | ForEach-Object name); off = @() })

    [pscustomobject]@{
        templates = @($Policies)
        baseline  = [ordered]@{
            templateName    = [string]$Baseline.name
            description     = "Business Premium security for $($Tenant.displayName), from the answers signed off in the questionnaire. Managed by the bp-security add-on: change it there, not here."
            assignedTenants = @([string]$Tenant.defaultDomainName)
            stages          = @($Stages)
        }
        stages    = @($Summary)
        warnings  = @($Warnings)
    }
}
