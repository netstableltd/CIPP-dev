function ConvertTo-CIPPBpSecurityImpact {
    <#
    .SYNOPSIS
        Pure: counts report-only results per policy, person and app.

    .OUTPUTS
        PSCustomObject: policies (name, blocked, interrupted, people: [userPrincipalName, displayName, app,
        blocked, interrupted, last]) and wouldBlock (how many people at least one policy would have blocked).

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($SignIns, [string[]]$PolicyNames)

    $Policies = foreach ($Name in @($PolicyNames | Where-Object { $_ })) {
        $People = @{}
        $Blocked = 0; $Interrupted = 0
        foreach ($S in @($SignIns | Where-Object { $_ })) {
            $Applied = @($S.appliedConditionalAccessPolicies | Where-Object { [string]$_.displayName -eq $Name }) | Select-Object -First 1
            if (-not $Applied) { continue }
            $R = [string]$Applied.result
            if ($R -notin 'reportOnlyFailure', 'reportOnlyInterrupted') { continue }
            $Key = "$($S.userPrincipalName)|$($S.appDisplayName)"
            if (-not $People[$Key]) { $People[$Key] = [ordered]@{ userPrincipalName = [string]$S.userPrincipalName; displayName = [string]$S.userDisplayName; app = [string]$S.appDisplayName; blocked = 0; interrupted = 0; last = '' } }
            $P = $People[$Key]
            if ($R -eq 'reportOnlyFailure') { $P.blocked++; $Blocked++ } else { $P.interrupted++; $Interrupted++ }
            $At = if ($S.createdDateTime -is [datetime]) { $S.createdDateTime.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { [string]$S.createdDateTime }
            if ($At -gt $P.last) { $P.last = $At }
        }
        [pscustomobject]@{
            name        = $Name
            blocked     = $Blocked
            interrupted = $Interrupted
            people      = @($People.Values | ForEach-Object { [pscustomobject]$_ } | Sort-Object @{ Expression = 'blocked'; Descending = $true }, userPrincipalName)
        }
    }
    $Policies = @($Policies)
    [pscustomobject]@{
        policies   = $Policies
        wouldBlock = @($Policies.people | Where-Object { $_.blocked -gt 0 } | ForEach-Object userPrincipalName | Sort-Object -Unique).Count
    }
}
