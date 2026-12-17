function Add-CIPPBpSecurityRound {
    <#
    .SYNOPSIS
        Keeps a copy of signed-off answers as one round of the questionnaire.

    .DESCRIPTION
        Each sign-off (on a call in CIPP, or by the customer in the portal) is a round. A round keeps the answers,
        the questionnaire version, who signed off and how, and a fingerprint of the questions asked, so the History
        tab can show which version each round answered and which questions were added or changed since.
        Table BpSecurityRounds: PartitionKey the tenant's default domain, RowKey the sign-off time, so recording
        the same sign-off twice keeps one round.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Domain,
        [Parameter(Mandatory = $true)][hashtable]$Answers,
        [string]$QuestionsVersion,
        [string]$SavedBy,
        [string]$SnapshotTakenAt,
        $SignOff,
        # The questions the customer answered; their fingerprint is kept with the round.
        $Questions
    )

    $At = if ($SignOff.at -is [datetime]) { $SignOff.at.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } elseif ($SignOff.at) { [string]$SignOff.at } else { (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
    $Fingerprint = if ($Questions) { Get-CIPPBpSecurityQuestionFingerprint -Questions $Questions } else { $null }
    $Table = Get-CIPPTable -TableName 'BpSecurityRounds'
    $Entity = @{
        PartitionKey     = $Domain
        RowKey           = $At
        SignedOffAt      = $At
        QuestionsVersion = [string]$QuestionsVersion
        SavedBy          = [string]$SavedBy
        SnapshotTakenAt  = [string]$SnapshotTakenAt
        SignOff          = $(if ($SignOff) { [string](ConvertTo-Json -InputObject $SignOff -Depth 10 -Compress) } else { '' })
        Answers          = [string](ConvertTo-Json -InputObject $Answers -Depth 10 -Compress)
        Fingerprint      = $(if ($Fingerprint) { [string](ConvertTo-Json -InputObject $Fingerprint -Depth 5 -Compress) } else { '' })
    }
    Add-CIPPAzDataTableEntity @Table -Entity $Entity -Force
    $Entity
}
