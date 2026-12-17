function Set-CIPPBpSecurityGroups {
    <#
    .SYNOPSIS
        Makes the plan's groups in the customer's tenant and adds the people the answers name.

    .DESCRIPTION
        CIPP Baselines can make groups but not fill them, so the add-on does that. For each group in the plan:
        finds it by name, makes it if it's missing (a security group), then adds each named person who isn't in it
        yet. Nobody is ever removed: people already in a group stay, and are listed so you can check them.
        People named only by display name (no sign-in name) can't be added and are listed instead.

    .PARAMETER TenantFilter
        The customer's default domain.

    .PARAMETER Groups
        The plan's groups (ConvertTo-CIPPBpSecurityPlan .groups): name, purpose, members.

    .OUTPUTS
        One PSCustomObject per group: name, id, created, added, notFound, others (members the plan doesn't name).

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [Parameter(Mandatory = $true)]$Groups
    )

    $Graph = 'https://graph.microsoft.com/v1.0'
    foreach ($G in @($Groups | Where-Object { $_.name })) {
        $Name = [string]$G.name
        $Safe = $Name -replace "'", "''"
        $Existing = @(New-GraphGetRequest -uri "$Graph/groups?`$filter=displayName eq '$Safe'&`$select=id,displayName" -tenantid $TenantFilter) | Where-Object { $_.id } | Select-Object -First 1
        $Created = $false
        if (-not $Existing) {
            $Body = @{
                displayName     = $Name
                description     = [string]$G.purpose
                mailEnabled     = $false
                securityEnabled = $true
                mailNickname    = (($Name -replace '[^A-Za-z0-9]', '') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 6)))
            } | ConvertTo-Json -Compress
            $Existing = New-GraphPOSTRequest -uri "$Graph/groups" -tenantid $TenantFilter -type POST -body $Body
            $Created = $true
        }
        $Id = [string]$Existing.id
        $Current = if ($Created) { @() } else { @(New-GraphGetRequest -uri "$Graph/groups/$Id/members?`$select=id,userPrincipalName,displayName" -tenantid $TenantFilter) | Where-Object { $_.id } }
        $Added = [System.Collections.Generic.List[string]]::new()
        $NotFound = [System.Collections.Generic.List[string]]::new()
        $Wanted = @($G.members | Where-Object { $_ })
        foreach ($M in $Wanted) {
            $Upn = [string]$M.userPrincipalName
            if (-not $Upn) { $NotFound.Add([string]$M.displayName); continue }
            if ($Current | Where-Object { [string]$_.userPrincipalName -eq $Upn }) { continue }
            try {
                $User = New-GraphGetRequest -uri "$Graph/users/$([uri]::EscapeDataString($Upn))?`$select=id" -tenantid $TenantFilter -noPagination $true
                $Ref = @{ '@odata.id' = "$Graph/directoryObjects/$($User.id)" } | ConvertTo-Json -Compress
                $null = New-GraphPOSTRequest -uri "$Graph/groups/$Id/members/`$ref" -tenantid $TenantFilter -type POST -body $Ref
                $Added.Add($Upn)
            } catch {
                $NotFound.Add("$Upn ($($_.Exception.Message))")
            }
        }
        $WantedUpns = @($Wanted | ForEach-Object { [string]$_.userPrincipalName })
        [pscustomobject]@{
            name     = $Name
            id       = $Id
            created  = $Created
            added    = @($Added)
            notFound = @($NotFound)
            others   = @($Current | Where-Object { [string]$_.userPrincipalName -notin $WantedUpns } | ForEach-Object { if ($_.userPrincipalName) { [string]$_.userPrincipalName } else { [string]$_.displayName } })
        }
    }
}
