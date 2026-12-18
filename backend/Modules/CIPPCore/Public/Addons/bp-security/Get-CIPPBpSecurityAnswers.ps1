function Get-CIPPBpSecurityAnswers {
    <#
    .SYNOPSIS
        The questionnaire answers saved for a tenant, or nothing if none have been saved.

    .DESCRIPTION
        Reads table BpSecurityAnswers (PartitionKey: the tenant's default domain, RowKey: current).

    .OUTPUTS
        PSCustomObject: tenant, answers (hashtable: question id to answer), status (draft or signedOff), savedAt,
        savedBy, questionsVersion, snapshotTakenAt, signOff (approver, recordedBy, at, declaration) once signed off, and
        basis: where the answers came from (Save-CIPPBpSecurityAnswers -Basis), if known.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$TenantFilter)

    $Domain = [string](Get-Tenants -TenantFilter $TenantFilter | Select-Object -First 1).defaultDomainName
    if (-not $Domain) { return $null }
    $Table = Get-CIPPTable -TableName 'BpSecurityAnswers'
    $Safe = $Domain -replace "'", "''"
    $Row = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$Safe' and RowKey eq 'current'" | Select-Object -First 1
    if (-not $Row) { return $null }
    $Basis = if ($Row.Basis) { $Row.Basis | ConvertFrom-Json -AsHashtable -Depth 10 } else { $null }
    # ConvertFrom-Json reads the time as a date: keep it as the text that was saved.
    if ($Basis.at -is [datetime]) { $Basis.at = $Basis.at.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
    [pscustomobject]@{
        tenant           = $Domain
        answers          = $(if ($Row.Answers) { $Row.Answers | ConvertFrom-Json -AsHashtable -Depth 10 } else { @{} })
        status           = [string]$Row.Status
        savedAt          = [string]$Row.SavedAt
        savedBy          = [string]$Row.SavedBy
        questionsVersion = [string]$Row.QuestionsVersion
        snapshotTakenAt  = [string]$Row.SnapshotTakenAt
        signOff          = $(if ($Row.SignOff) { $Row.SignOff | ConvertFrom-Json -Depth 10 } else { $null })
        basis            = $Basis
    }
}
