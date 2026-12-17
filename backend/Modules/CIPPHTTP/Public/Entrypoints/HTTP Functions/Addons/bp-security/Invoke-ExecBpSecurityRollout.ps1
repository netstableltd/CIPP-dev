function Invoke-ExecBpSecurityRollout {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Administration.ReadWrite
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): rolls the plan out to the tenant in tenantFilter. Action Apply (Confirm must be true) builds what the plan says: the tenant's own copies of the Conditional Access templates, its custom variables, the groups and who is in them, and one CIPP baseline with a stage per wave; then runs it, so every policy is created in report-only. Applying again updates all of these and keeps the tenant's stage. Impact reads the sign-in log (read only) for who the next stage's policies would have blocked. Next and Back move the tenant one stage (Confirm must be true) and run the baseline, which switches the stage's policies on or back. Run runs the baseline now. Tickets raises the plan's tasks for one Stage (invite, review, build, impact, enforce or handover) as Atera tickets on the customer mapped to the tenant, once each. Changes the customer's tenant (Apply, Next, Back, Run), CIPP's template library, custom variables and baselines, and Atera (Tickets).
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $TenantFilter = $Request.Body.tenantFilter ?? $Request.Query.tenantFilter
    $Action = [string]$Request.Body.Action
    $Confirm = $Request.Body.Confirm -eq $true -or [string]$Request.Body.Confirm -eq 'true'
    $Reply = { param($Status, $Body) [HttpResponseContext]@{ StatusCode = $Status; Body = $Body } }
    $Stamp = { (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Pick one customer tenant first.' }) }
    if ($Action -notin 'Apply', 'Impact', 'Next', 'Back', 'Run', 'Tickets') { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Action must be Apply, Impact, Next, Back, Run or Tickets.' }) }
    if ($Action -in 'Apply', 'Next', 'Back' -and -not $Confirm) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "$Action changes the customer's tenant: send Confirm to go ahead." }) }
    try {
        $User = ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Request.Headers.'x-ms-client-principal')) | ConvertFrom-Json -ErrorAction SilentlyContinue).userDetails
    } catch { $User = $null }

    try {
        $In = Get-CIPPBpSecurityBuildInput -TenantFilter $TenantFilter
        $Domain = $In.Domain
        $TenantId = [string]$In.Tenant.customerId
        $Log = { param($Message, $Sev = 'Info') Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Domain -message "Business Premium security rollout: $Message" -Sev $Sev }
        $Rollout = Get-CIPPBpSecurityRollout -Domain $Domain
        $StateTable = Get-CIPPTable -TableName 'BaselineRolloutState'
        $GetStage = {
            if (-not $Rollout) { return $null }
            $S = Get-CIPPAzDataTableEntity @StateTable -Filter "PartitionKey eq '$($Rollout.baselineId)' and RowKey eq '$TenantId'" | Select-Object -First 1
            if ($S) { [int]$S.currentStage } else { 1 }
        }
        $SetStage = {
            param([int]$Stage)
            $S = Get-CIPPAzDataTableEntity @StateTable -Filter "PartitionKey eq '$($Rollout.baselineId)' and RowKey eq '$TenantId'" | Select-Object -First 1
            $Now = [int64]([datetimeoffset]::UtcNow.ToUnixTimeSeconds())
            Add-CIPPAzDataTableEntity @StateTable -Entity @{ PartitionKey = [string]$Rollout.baselineId; RowKey = $TenantId; currentStage = $Stage; enteredStageAt = $Now; firstDeployedAt = $S.firstDeployedAt ?? $Now } -Force
        }
        $RunNow = {
            $null = Start-CIPPBaselineOrchestrator -TemplateId $Rollout.baselineId -TenantFilter $Domain -Mode 'run' -TriggeredBy $(if ($User) { $User } else { 'bp-security' }) -Force
            Get-CIPPBpSecurityRollout -Domain $Domain -Set @{ lastRunAt = (& $Stamp) }
        }
        $NeedApplied = { if (-not $Rollout -or -not (Get-CIPPBaseline -ID $Rollout.baselineId)) { & $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Apply the plan first.' } } }

        switch ($Action) {
            'Apply' {
                if ($In.Blockers.Count) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "Not applied: $($In.Blockers -join ' ')" }) }
                $Build = $In.Build
                # 1. The tenant's own policy templates.
                $Templates = Get-CIPPTable -TableName 'templates'
                foreach ($T in $Build.templates) { Add-CIPPAzDataTableEntity @Templates -Entity $T.entity -Force }
                # 2. The tenant's custom variables.
                $Vars = Get-CIPPTable -TableName 'CippReplacemap'
                foreach ($V in @($In.Plan.variables | Where-Object { $_.name })) {
                    Add-CIPPAzDataTableEntity @Vars -Entity @{ PartitionKey = $TenantId; RowKey = [string]$V.name; Value = [string]$V.value; VariableType = 'string'; Description = 'Set by the Business Premium security add-on from the customer''s answers.' } -Force
                }
                # 3. Groups and who is in them.
                $Groups = @(Set-CIPPBpSecurityGroups -TenantFilter $Domain -Groups $In.Plan.groups)
                # 4. The baseline (updated in place when it exists).
                $Payload = $Build.baseline | ConvertTo-Json -Depth 20 | ConvertFrom-Json -Depth 20
                $Existing = if ($Rollout) { Get-CIPPBaseline -ID $Rollout.baselineId }
                if ($Existing) { $Payload | Add-Member -NotePropertyName GUID -NotePropertyValue ([string]$Rollout.baselineId) -Force }
                $Saved = New-CIPPBaseline -Baseline $Payload -User $(if ($User) { $User } else { 'bp-security' })
                $BaselineId = [string]$Saved.GUID
                $SignedOffAt = if ($In.Saved.signOff.at -is [datetime]) { $In.Saved.signOff.at.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { [string]$In.Saved.signOff.at }
                $Rollout = Get-CIPPBpSecurityRollout -Domain $Domain -Set @{
                    baselineId  = $BaselineId
                    appliedAt   = (& $Stamp)
                    appliedBy   = $User
                    signedOffAt = $SignedOffAt
                    stages      = $Build.stages
                    templates   = @($Build.templates | ForEach-Object { @{ id = $_.id; name = $_.name; GUID = $_.entity.GUID; wave = $_.wave; pilot = $_.pilot } })
                    groups      = $Groups
                    tickets     = $(if ($Rollout.tickets) { $Rollout.tickets } else { @{} })
                }
                # 5. Stage: a new rollout starts at stage 1; applying again keeps the stage (within the new stage count).
                $Stage = & $GetStage
                $Count = @($Build.baseline.stages).Count
                $State = Get-CIPPAzDataTableEntity @StateTable -Filter "PartitionKey eq '$BaselineId' and RowKey eq '$TenantId'" | Select-Object -First 1
                if (-not $State -or $Stage -gt $Count) { & $SetStage ([Math]::Min([Math]::Max($Stage, 1), $Count)) }
                $Rollout = & $RunNow
                $Added = @($Groups | ForEach-Object { $_.added }).Count
                $Missing = @($Groups | ForEach-Object { $_.notFound } | Where-Object { $_ })
                $Message = "Applied to $Domain$(if ($Existing) { ' again' }): $(@($Build.templates).Count) sign-in policies, $(@($Groups | Where-Object created).Count) new groups and $Added people added to groups. The baseline is running now; policies start in report-only, so nobody is blocked yet."
                if ($Missing.Count) { $Message += " Not added to groups: $($Missing -join '; ')." }
                & $Log $Message
                return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message; Groups = $Groups })
            }
            'Impact' {
                $Stop = & $NeedApplied; if ($Stop) { return $Stop }
                $Stage = & $GetStage
                $Next = @($Rollout.stages | Where-Object { [int]$_.stage -eq $Stage + 1 }) | Select-Object -First 1
                if (-not $Next) { return (& $Reply ([HttpStatusCode]::OK) @{ Results = 'This is the last stage: nothing more to switch on.'; Impact = $null }) }
                $Names = @($Next.on | Where-Object { $_ })
                if (-not $Names.Count) { return (& $Reply ([HttpStatusCode]::OK) @{ Results = "$($Next.name) switches no policies on."; Impact = $null }) }
                $Impact = Get-CIPPBpSecurityImpact -TenantFilter $Domain -PolicyNames $Names
                $Message = if ($Impact.wouldBlock) { "$($Next.name): $($Impact.wouldBlock) $(if ($Impact.wouldBlock -eq 1) { 'person was' } else { 'people were' }) blocked by these policies in report-only in the last $($Impact.days) days. Check them before switching it on." } else { "$($Next.name): nobody would have been blocked in the last $($Impact.days) days ($($Impact.signIns) sign-ins read)." }
                return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message; Impact = $Impact; Stage = $Next })
            }
            { $_ -in 'Next', 'Back' } {
                $Stop = & $NeedApplied; if ($Stop) { return $Stop }
                $Stage = & $GetStage
                $Count = @($Rollout.stages).Count
                $New = if ($Action -eq 'Next') { $Stage + 1 } else { $Stage - 1 }
                if ($New -lt 1) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Already at the first stage.' }) }
                if ($New -gt $Count) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Already at the last stage.' }) }
                & $SetStage $New
                $Name = (@($Rollout.stages | Where-Object { [int]$_.stage -eq $New }) | Select-Object -First 1).name
                $null = Add-CIPPBaselineHistoryEvent -TenantFilter $Domain -Standard ([string]$In.Plan.baseline.name) -Mode 'stage' -TriggeredBy $User -Outcome $(if ($Action -eq 'Back') { 'Stage Moved Back' } else { 'Stage Advanced' }) -Detail "$(if ($Action -eq 'Back') { 'Moved back' } else { 'Moved' }) to stage $New ($Name) by the Business Premium security add-on"
                $Rollout = & $RunNow
                $Message = if ($Action -eq 'Next') { "Moved to stage $New ($Name). The baseline is running now and switches its policies on." } else { "Moved back to stage $New ($Name). The baseline is running now and puts the later policies back to report-only." }
                & $Log $Message
                return (& $Reply ([HttpStatusCode]::OK) @{ Results = $Message })
            }
            'Run' {
                $Stop = & $NeedApplied; if ($Stop) { return $Stop }
                $Rollout = & $RunNow
                return (& $Reply ([HttpStatusCode]::OK) @{ Results = 'The baseline is running now for this tenant. Results show on CIPP''s Baselines page in a few minutes.' })
            }
            'Tickets' {
                $Which = [string]$Request.Body.Stage
                if ($Which -notin @($In.Config.Baseline.stages)) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "Stage must be one of: $(@($In.Config.Baseline.stages) -join ', ')." }) }
                if (-not $In.Plan) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = "There's no plan yet: $($In.Blockers -join ' ')" }) }
                if (-not $Rollout) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'Apply the plan first, so the tickets match what was built.' }) }
                $Customer = Get-CIPPBpSecurityAteraCustomer -Tenant $In.Tenant
                if (-not $Customer) { return (& $Reply ([HttpStatusCode]::BadRequest) @{ Results = 'This tenant isn''t mapped to an Atera customer. Map it under Integrations > Atera > Tenant Mapping.' }) }
                $Done = @{}
                if ($Rollout.tickets) { foreach ($P in $Rollout.tickets.PSObject.Properties) { $Done[$P.Name] = $P.Value } }
                $Todo = @($In.Plan.tasks | Where-Object { $_.stage -eq $Which -and -not $Done[[string]$_.id] })
                if (-not $Todo.Count) { return (& $Reply ([HttpStatusCode]::OK) @{ Results = "No tickets left to raise for the $Which stage." }) }
                $Contacts = @(Invoke-AteraRequest -Path "customers/$($Customer.id)/contacts" -All)
                $Raised = [System.Collections.Generic.List[string]]::new(); $Failed = [System.Collections.Generic.List[string]]::new()
                foreach ($T in $Todo) {
                    try {
                        $R = New-CIPPBpSecurityTicket -Task $T -CustomerId $Customer.id -EndUser $In.Plan.tickets.endUser -Tickets $In.Config.Baseline.tickets -Contacts $Contacts
                        $Done[[string]$T.id] = $(if ($R.ticketId) { $R.ticketId } else { 'raised' })
                        $Raised.Add($T.title)
                    } catch { $Failed.Add("$($T.title): $($_.Exception.Message)") }
                }
                $Rollout = Get-CIPPBpSecurityRollout -Domain $Domain -Set @{ tickets = $Done }
                $Message = "Raised $($Raised.Count) Atera $(if ($Raised.Count -eq 1) { 'ticket' } else { 'tickets' }) on $($Customer.name) for the $Which stage."
                if ($Failed.Count) { $Message += " Not raised: $($Failed -join '; ')" }
                & $Log $Message $(if ($Failed.Count) { 'Warning' } else { 'Info' })
                return (& $Reply $(if ($Raised.Count) { [HttpStatusCode]::OK } else { [HttpStatusCode]::BadGateway }) @{ Results = $Message })
            }
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message "Business Premium security rollout ($Action) failed: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        return (& $Reply ([HttpStatusCode]::InternalServerError) @{ Results = "That didn't work: $($ErrorMessage.NormalizedError)" })
    }
}
