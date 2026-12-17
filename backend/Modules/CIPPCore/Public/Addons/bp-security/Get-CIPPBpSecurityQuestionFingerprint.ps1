function Get-CIPPBpSecurityQuestionFingerprint {
    <#
    .SYNOPSIS
        A short fingerprint of each question, to tell later which questions were added or changed.

    .DESCRIPTION
        Pure: no calls out. For each question: its text and a hash of what decides the answer (type, text, the
        options' values and labels, when it's asked, where its rows or people come from, whether it's required).
        Help text and suggestions are left out: changing them doesn't mean the customer must answer again.
        Kept with each signed-off round (Add-CIPPBpSecurityRound) and compared with Compare-CIPPBpSecurityQuestions.

    .OUTPUTS
        Ordered hashtable: question id to @{ text; hash }.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Questions)

    $Sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $Result = [ordered]@{}
        foreach ($Section in @($Questions.sections | Where-Object { $_ })) {
            foreach ($Q in @($Section.questions | Where-Object { $_ })) {
                $Parts = [ordered]@{
                    type     = [string]$Q.type
                    text     = [string]$Q.text
                    options  = @($Q.options | Where-Object { $_ } | ForEach-Object { "$($_.value)=$($_.label)" })
                    showIf   = $Q.showIf
                    source   = [string]$Q.source
                    prefill  = [string]$Q.prefill
                    rows     = $Q.rows
                    required = [bool]$Q.required
                }
                $Json = ConvertTo-Json -InputObject $Parts -Depth 10 -Compress
                $Hash = [System.BitConverter]::ToString($Sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Json))).Replace('-', '').Substring(0, 16).ToLowerInvariant()
                $Result[[string]$Q.id] = @{ text = [string]$Q.text; hash = $Hash }
            }
        }
        $Result
    } finally {
        $Sha.Dispose()
    }
}
