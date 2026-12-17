function Get-CIPPBpSecurityRounds {
    <#
    .SYNOPSIS
        The signed-off rounds of the questionnaire for one tenant, oldest first and numbered from 1.

    .DESCRIPTION
        Read from table BpSecurityRounds (Add-CIPPBpSecurityRound). Answers are left out unless -IncludeAnswers.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Domain,
        [switch]$IncludeAnswers
    )

    $Table = Get-CIPPTable -TableName 'BpSecurityRounds'
    $Safe = $Domain -replace "'", "''"
    $Rows = @(Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$Safe'" | Where-Object { $_ } | Sort-Object { [string]$_.SignedOffAt })
    $Number = 0
    foreach ($Row in $Rows) {
        $Number++
        $SignOff = if ($Row.SignOff) { $Row.SignOff | ConvertFrom-Json -Depth 10 } else { $null }
        $Round = [ordered]@{
            round            = $Number
            signedOffAt      = [string]$Row.SignedOffAt
            questionsVersion = [string]$Row.QuestionsVersion
            savedBy          = [string]$Row.SavedBy
            snapshotTakenAt  = [string]$Row.SnapshotTakenAt
            approver         = $SignOff.approver
            recordedBy       = [string]$SignOff.recordedBy
            how              = [string]$SignOff.how
            fingerprint      = $(if ($Row.Fingerprint) { $Row.Fingerprint | ConvertFrom-Json -AsHashtable -Depth 5 } else { $null })
        }
        if ($IncludeAnswers) { $Round.answers = $(if ($Row.Answers) { $Row.Answers | ConvertFrom-Json -AsHashtable -Depth 10 } else { @{} }) }
        [pscustomobject]$Round
    }
}
