function Test-CIPPBpSecurityAnswers {
    <#
    .SYNOPSIS
        What still stops the questionnaire being signed off.

    .DESCRIPTION
        Pure: no calls out. Checks each question that is asked (showIf): a required question has an answer, every
        choice is one of its options, a "Yes, everyone" style option isn't picked with others, every row of a
        required list has an answer, office connections are IP addresses, countries are two-letter codes, email
        addresses look like one, and people who go in a group, or sign off, are accounts in the tenant.

    .PARAMETER Answers
        Tidied answers (ConvertTo-CIPPBpSecurityAnswers).

    .OUTPUTS
        PSCustomObject per problem: question (id), section (title), asked (the question), text (what is wrong). None when it can be signed off.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Questions,
        [hashtable]$Answers = @{},
        $Snapshot
    )

    $IsIp = {
        param($Value)
        $Address, $Bits = ([string]$Value) -split '/', 2
        $Ip = $null
        if (-not [System.Net.IPAddress]::TryParse($Address, [ref]$Ip) -or $Address -notmatch '[.:]') { return $false }
        if ($null -eq $Bits) { return $true }
        $Max = if ($Ip.AddressFamily -eq 'InterNetworkV6') { 128 } else { 32 }
        $Bits -match '^\d{1,3}$' -and [int]$Bits -le $Max
    }

    foreach ($Section in @($Questions.sections)) {
        foreach ($Q in @($Section.questions)) {
            if (-not (Test-CIPPBpSecurityQuestionShown -Question $Q -Questions $Questions -Answers $Answers)) { continue }
            $Id = [string]$Q.id
            $Value = $Answers[$Id]
            $Options = @($Q.options | ForEach-Object { [string]$_.value })
            $Problem = { param($Text) [pscustomobject]@{ question = $Id; section = [string]$Section.title; asked = [string]$Q.text; text = $Text } }
            $NeedsAccount = $Q.fills -like 'group:*' -or $Id -eq [string]$Questions.signOff.by
            $Rows = @(Get-CIPPBpSecurityQuestionRows -Question $Q -Snapshot $Snapshot)

            $Empty = $null -eq $Value -or ($Value -is [array] -and -not $Value.Count) -or ($Value -is [System.Collections.IDictionary] -and -not $Value.Count)
            if ($Empty) {
                if ($Q.required -and -not ($Q.type -eq 'confirmList' -and -not $Rows.Count)) { & $Problem "Needs an answer." }
                continue
            }

            switch ([string]$Q.type) {
                'single' {
                    if ($Value -notin $Options) { & $Problem "'$Value' isn't one of the answers." }
                }
                'multi' {
                    $Unknown = @($Value | Where-Object { $_ -notin $Options })
                    if ($Unknown.Count) { & $Problem "'$($Unknown -join "', '")' isn't one of the answers." }
                    $Exclusive = @($Q.options | Where-Object { $_.exclusive -and [string]$_.value -in @($Value) })
                    if ($Exclusive.Count -and @($Value).Count -gt 1) { & $Problem "'$($Exclusive[0].label)' can't be picked with other answers." }
                }
                'confirmList' {
                    $Unknown = @($Value.Values | Where-Object { $_ -notin $Options } | Select-Object -Unique)
                    if ($Unknown.Count) { & $Problem "'$($Unknown -join "', '")' isn't one of the answers." }
                    $Missing = @($Rows | Where-Object { -not $Value.ContainsKey($_.key) })
                    if ($Q.required -and $Missing.Count) {
                        & $Problem "$($Missing.Count) of $($Rows.Count) still $(if ($Missing.Count -eq 1) { 'needs' } else { 'need' }) an answer."
                    }
                }
                'ipList' {
                    if ($Value.choice -notin $Options) { & $Problem "Needs an answer." }
                    elseif ($Value.choice -eq 'has') {
                        if (-not @($Value.ips).Count) { & $Problem "List at least one office internet address, or say there's no fixed one." }
                        $Bad = @($Value.ips | Where-Object { -not (& $IsIp $_) })
                        if ($Bad.Count) { & $Problem "'$($Bad -join "', '")' isn't an IP address." }
                    }
                }
                'countryList' {
                    $Bad = @($Value | Where-Object { $_ -notmatch '^[A-Z]{2}$' })
                    if ($Bad.Count) { & $Problem "'$($Bad -join "', '")' isn't a two-letter country code." }
                }
                'email' {
                    if ($Value -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { & $Problem "'$Value' isn't an email address." }
                }
                { $_ -in 'person', 'people' } {
                    if ($NeedsAccount) {
                        $NoAccount = @(@($Value) | Where-Object { -not $_.userPrincipalName } | ForEach-Object displayName)
                        if ($NoAccount.Count) { & $Problem "$($NoAccount -join ', ') must be picked from the tenant's accounts." }
                    }
                }
                'peopleWithManager' {
                    foreach ($Item in @($Value)) {
                        if (-not $Item.manager) { & $Problem "$($Item.person.displayName) needs a manager." }
                        elseif ($Item.manager.userPrincipalName -and $Item.manager.userPrincipalName -eq $Item.person.userPrincipalName) { & $Problem "$($Item.person.displayName) can't approve their own sign-ins." }
                    }
                }
            }
        }
    }
}
