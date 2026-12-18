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
        $Questions,
        # Where these answers came from (the customer portal, or an earlier round): source, label, at, by,
        # questionsVersion and the fingerprint of the questions they answered. Left out, the last one is kept.
        $Basis
    )

    $Table = Get-CIPPTable -TableName 'BpSecurityAnswers'
    if ($null -eq $Basis) {
        $Safe = $Domain -replace "'", "''"
        $Basis = (Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$Safe' and RowKey eq 'current'" | Select-Object -First 1).Basis
    } elseif ($Basis -isnot [string]) {
        $Basis = [string](ConvertTo-Json -InputObject $Basis -Depth 10 -Compress)
    }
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
        Basis            = [string]$Basis
    }
    Add-CIPPAzDataTableEntity @Table -Entity $Entity -Force
    # Each sign-off is kept as a round, so the History tab can show which version was answered when.
    if ($Status -eq 'signedOff') {
        $null = Add-CIPPBpSecurityRound -Domain $Domain -Answers $Answers -QuestionsVersion $QuestionsVersion -SavedBy $SavedBy -SnapshotTakenAt $SnapshotTakenAt -SignOff $SignOff -Questions $Questions
    }
    $Entity
}
