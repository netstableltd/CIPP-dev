function Invoke-CIPPBpSecurityPortalApi {
    <#
    .SYNOPSIS
        Calls the customer portal's engagement API (<portal address>/api/manage/engagements).

    .DESCRIPTION
        Signs in as this CIPP's managed identity, with a token for the portal API app (setting portalApiAppId),
        which must hold the portal's Engagements.Manage app role. The token goes in X-Portal-Admin-Token, because
        App Service sign-in on the portal keeps the Authorization header for itself. HTTP errors are returned, not
        thrown, so the caller can show the portal's own message.

    .OUTPUTS
        PSCustomObject: Status (HTTP status code) and Body (the portal's JSON reply).

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [ValidateSet('GET', 'POST', 'PATCH', 'DELETE')][string]$Method = 'GET',
        [string]$Id,
        $Body,
        [hashtable]$Query
    )

    if (-not $Settings.portalUrl -or -not $Settings.portalApiAppId) { throw 'Set the customer portal address and API app first (Set-up tab).' }
    $Uri = "$(([string]$Settings.portalUrl).TrimEnd('/'))/api/manage/engagements"
    if ($Id) {
        if ($Id -notmatch '^[0-9a-fA-F-]{36}$') { throw "'$Id' isn't a portal engagement ID." }
        $Uri += "/$Id"
    }
    if ($Query -and $Query.Count) {
        $Uri += '?' + (@($Query.GetEnumerator() | ForEach-Object { "$($_.Key)=$([uri]::EscapeDataString([string]$_.Value))" }) -join '&')
    }
    $Token = Get-CIPPAzIdentityToken -ResourceUrl "api://$($Settings.portalApiAppId)"
    $Params = @{
        Uri                = $Uri
        Method             = $Method
        Headers            = @{ 'X-Portal-Admin-Token' = "Bearer $Token"; Accept = 'application/json' }
        SkipHttpErrorCheck = $true
        TimeoutSec         = 60
    }
    if ($null -ne $Body) {
        $Params.Body = [System.Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Body -Depth 20 -Compress))
        $Params.ContentType = 'application/json; charset=utf-8'
    }
    $Response = Invoke-WebRequest @Params
    $Content = $null
    if ($Response.Content) {
        $Text = if ($Response.Content -is [byte[]]) { [System.Text.Encoding]::UTF8.GetString($Response.Content) } else { [string]$Response.Content }
        try { $Content = $Text | ConvertFrom-Json -Depth 20 } catch { $Content = [pscustomobject]@{ message = $Text.Substring(0, [math]::Min(300, $Text.Length)) } }
    }
    [pscustomobject]@{ Status = [int]$Response.StatusCode; Body = $Content }
}
