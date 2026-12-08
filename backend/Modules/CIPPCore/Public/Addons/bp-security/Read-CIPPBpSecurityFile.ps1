function Read-CIPPBpSecurityFile {
    <#
    .SYNOPSIS
        Reads one of the Business Premium security add-on's JSON files with its variables filled in.

    .DESCRIPTION
        Replaces %Name% for each variable in Variables, ignoring case as CIPP does. Values are escaped for a
        JSON string, so a business name with quotes or backslashes can't break the file. Only these variables
        are filled: other %variables% in the files (per-tenant ones such as %BP_OfficeIP%, and CIPP's own such as
        %tenantname%) are left for CIPP to fill when it deploys to each tenant, which is why this doesn't use
        Get-CIPPTextReplacement. With no Variables the text is returned as it is.

    .OUTPUTS
        String: the file's JSON text.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [hashtable]$Variables
    )

    $Text = Get-Content -Path $Path -Raw
    if ($Variables) {
        foreach ($Name in $Variables.Keys) {
            $Escaped = (ConvertTo-Json -InputObject ([string]$Variables[$Name]) -Compress) -replace '^"|"$', ''
            # A MatchEvaluator writes the value as it is: a '$' in it is not read as a substitution.
            $Text = [regex]::Replace($Text, [regex]::Escape("%$Name%"), { param($m) $Escaped }.GetNewClosure(), 'IgnoreCase')
        }
    }
    $Text
}
