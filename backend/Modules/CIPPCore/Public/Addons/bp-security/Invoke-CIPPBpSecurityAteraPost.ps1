function Invoke-CIPPBpSecurityAteraPost {
    <#
    .SYNOPSIS
        Sends one POST to the Atera API with the key from CIPP's Atera integration.

    .DESCRIPTION
        Invoke-AteraRequest only reads; this creates. Same key handling: older keys go in X-API-KEY, newer ones
        (JWTs starting eyJ) as a Bearer token. Retries a 429 (rate limit) up to three times.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Body,
        [string]$APIKey
    )

    if (-not $APIKey) { $APIKey = Get-ExtensionAPIKey -Extension 'Atera' }
    if ([string]::IsNullOrWhiteSpace($APIKey)) { throw 'No Atera API key is set. Add it under Integrations > Atera.' }
    $APIKey = $APIKey.Trim()
    $Headers = @{ Accept = 'application/json'; 'User-Agent' = 'CIPP' }
    if ($APIKey.StartsWith('eyJ')) { $Headers.Authorization = "Bearer $APIKey" } else { $Headers['X-API-KEY'] = $APIKey }
    $Json = ConvertTo-Json -InputObject $Body -Depth 10 -Compress
    $Uri = 'https://app.atera.com/api/v3/' + $Path.TrimStart('/')

    for ($Attempt = 1; ; $Attempt++) {
        try {
            return Invoke-RestMethod -Uri $Uri -Method POST -Headers $Headers -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($Json)) -ErrorAction Stop
        } catch {
            $Status = $_.Exception.Response.StatusCode.value__
            if ($Status -eq 429 -and $Attempt -le 3) { Start-Sleep -Seconds (5 * $Attempt); continue }
            $Detail = if ($_.ErrorDetails.Message) { $_.ErrorDetails.Message } else { $_.Exception.Message }
            if ($Status -eq 401) { $Detail = 'Atera rejected the API key. Check it under Integrations > Atera.' }
            throw "Atera said no to '$Path' ($Status): $Detail"
        }
    }
}
