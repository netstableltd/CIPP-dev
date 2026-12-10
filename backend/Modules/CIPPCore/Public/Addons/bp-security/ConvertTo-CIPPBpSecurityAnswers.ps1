function ConvertTo-CIPPBpSecurityAnswers {
    <#
    .SYNOPSIS
        Tidies questionnaire answers sent from the page before they are checked or saved.

    .DESCRIPTION
        Pure: no calls out. Keeps only questions in questions.json, puts each answer in the shape questions.json
        describes, trims text, drops empty answers and, for list questions, rows that are no longer in the snapshot
        (discovery was run again). With DropHidden, answers to questions that aren't asked are dropped too (used
        at sign-off, so the plan only ever sees answers the customer agreed to).

    .PARAMETER Answers
        Question id to answer, as a hashtable (ConvertFrom-Json -AsHashtable) or an object.

    .OUTPUTS
        Hashtable: question id to answer.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Questions,
        $Answers,
        $Snapshot,
        [switch]$DropHidden
    )

    # Objects from the page arrive as hashtables or PSCustomObjects: read both the same way.
    $Get = { param($From, $Name) if ($null -eq $From) { $null } elseif ($From -is [System.Collections.IDictionary]) { $From[$Name] } else { $From.$Name } }
    $Text = { param($Value) if ($null -eq $Value -or $Value -is [System.Collections.IDictionary] -or $Value -is [array]) { '' } else { ([string]$Value).Trim() } }
    $Person = {
        param($Value)
        if ($Value -is [string]) { $Value = @{ displayName = $Value } }
        $Upn = & $Text (& $Get $Value 'userPrincipalName')
        $Name = & $Text (& $Get $Value 'displayName')
        if (-not $Upn -and -not $Name) { return $null }
        @{ displayName = $(if ($Name) { $Name } else { $Upn }); userPrincipalName = $Upn }
    }

    $Clean = @{}
    foreach ($Q in @($Questions.sections | ForEach-Object { $_.questions })) {
        $Id = [string]$Q.id
        $Raw = & $Get $Answers $Id
        if ($null -eq $Raw) { continue }
        $Value = switch ([string]$Q.type) {
            { $_ -in 'single', 'text', 'email' } {
                $T = & $Text $Raw
                if ($T) { $T }
            }
            'multi' {
                $List = @(@($Raw) | ForEach-Object { & $Text $_ } | Where-Object { $_ } | Select-Object -Unique)
                if ($List.Count) { , $List }
            }
            'countryList' {
                $List = @(@($Raw) | ForEach-Object { (& $Text $_).ToUpperInvariant() } | Where-Object { $_ } | Select-Object -Unique)
                if ($List.Count) { , $List }
            }
            'person' { & $Person $Raw }
            'people' {
                $Seen = @{}
                $List = @(foreach ($Item in @($Raw)) {
                        $P = & $Person $Item
                        $Key = if ($P) { "$($P.userPrincipalName)|$($P.displayName)".ToLowerInvariant() }
                        if ($P -and -not $Seen[$Key]) { $Seen[$Key] = $true; $P }
                    })
                if ($List.Count) { , $List }
            }
            'peopleWithManager' {
                $List = @(foreach ($Item in @($Raw)) {
                        $P = & $Person (& $Get $Item 'person')
                        if ($P) { @{ person = $P; manager = (& $Person (& $Get $Item 'manager')) } }
                    })
                if ($List.Count) { , $List }
            }
            'confirmList' {
                $Keys = if ($Snapshot) { @(Get-CIPPBpSecurityQuestionRows -Question $Q -Snapshot $Snapshot | ForEach-Object key) } else { $null }
                $Rows = @{}
                $Pairs = if ($Raw -is [System.Collections.IDictionary]) { @($Raw.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Name = [string]$_.Key; Value = $_.Value } }) } else { @($Raw.PSObject.Properties) }
                foreach ($Pair in $Pairs) {
                    $V = & $Text $Pair.Value
                    if ($V -and ($null -eq $Keys -or $Pair.Name -in $Keys)) { $Rows[[string]$Pair.Name] = $V }
                }
                if ($Rows.Count) { $Rows }
            }
            'ipList' {
                $Choice = & $Text (& $Get $Raw 'choice')
                $Ips = @(@(& $Get $Raw 'ips') | ForEach-Object { & $Text $_ } | Where-Object { $_ } | Select-Object -Unique)
                if ($Choice -or $Ips.Count) { @{ choice = $Choice; ips = $Ips } }
            }
        }
        if ($null -ne $Value) { $Clean[$Id] = $Value }
    }
    if ($DropHidden) {
        foreach ($Q in @($Questions.sections | ForEach-Object { $_.questions })) {
            if ($Clean.ContainsKey([string]$Q.id) -and -not (Test-CIPPBpSecurityQuestionShown -Question $Q -Questions $Questions -Answers $Clean)) {
                $Clean.Remove([string]$Q.id)
            }
        }
    }
    $Clean
}
