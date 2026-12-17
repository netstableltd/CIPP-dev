function Save-CIPPBpSecurityAnswers {
    <#
    .SYNOPSIS
        Saves a tenant's questionnaire answers, replacing the last ones.

    .DESCRIPTION
        Writes table BpSecurityAnswers (PartitionKey: the tenant's default domain, RowKey: current). Only CIPP's own
        storage changes: nothing in the tenant.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Domain,
        [Parameter(Mandatory = $true)][hashtable]$Answers,
        [ValidateSet('draft', 'signedOff')][string]$Status = 'draft',
        [string]$SavedBy,
        [string]$QuestionsVersion,
        [string]$SnapshotTakenAt,
        $SignOff,
        # Signed off: the questions answered, kept with the round (Add-CIPPBpSecurityRound).
        $Questions
    )

    $Table = Get-CIPPTable -TableName 'BpSecurityAnswers'
    $Entity = @{
        PartitionKey     = $Domain
        RowKey           = 'current'
        Answers          = [string](ConvertTo-Json -InputObject $Answers -Depth 10 -Compress)
        Status           = $Status
        SavedAt          = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        SavedBy          = [string]$SavedBy
        QuestionsVersion = [string]$QuestionsVersion
        SnapshotTakenAt  = [string]$SnapshotTakenAt
        SignOff          = $(if ($SignOff) { [string](ConvertTo-Json -InputObject $SignOff -Depth 10 -Compress) } else { '' })
    }
    Add-CIPPAzDataTableEntity @Table -Entity $Entity -Force
    # Each sign-off is kept as a round, so the History tab can show which version was answered when.
    if ($Status -eq 'signedOff') {
        $null = Add-CIPPBpSecurityRound -Domain $Domain -Answers $Answers -QuestionsVersion $QuestionsVersion -SavedBy $SavedBy -SnapshotTakenAt $SnapshotTakenAt -SignOff $SignOff -Questions $Questions
    }
    $Entity
}
