function Get-CIPPBpSecurityQuestionRows {
    <#
    .SYNOPSIS
        The rows a list question asks about (accounts, admins, older sign-ins, forwarding), from the snapshot.

    .DESCRIPTION
        A confirmList question names its snapshot field in 'prefill' (for example snapshot.users) and the field or
        fields that identify a row in 'key'. Each row comes back with its key: the key fields' values joined with
        '|'. Answers to the question are stored by that key, so the page, the checks and the plan all agree.

    .OUTPUTS
        PSCustomObject per row: key, row.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Question,
        $Snapshot
    )

    if ($Question.type -ne 'confirmList' -or -not $Snapshot -or "$($Question.prefill)" -notlike 'snapshot.*') { return }
    $Field = ([string]$Question.prefill) -replace '^snapshot\.', ''
    $KeyFields = @($Question.key | Where-Object { $_ })
    foreach ($Row in @($Snapshot.$Field | Where-Object { $_ })) {
        $Key = @($KeyFields | ForEach-Object { [string]$Row.$_ }) -join '|'
        if ($Key -and $Key -ne ('|' * ($KeyFields.Count - 1))) { [pscustomobject]@{ key = $Key; row = $Row } }
    }
}
