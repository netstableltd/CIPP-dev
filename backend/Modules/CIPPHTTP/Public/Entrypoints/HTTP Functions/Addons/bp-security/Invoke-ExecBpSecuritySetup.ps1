function Invoke-ExecBpSecuritySetup {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        CIPP.AppSettings.ReadWrite
    .DESCRIPTION
        Community Additions > Business Premium security (add-on bp-security): set-up. Action InstallTemplates loads the NS-BP group, Conditional Access and Intune templates into CIPP's template library (new and changed ones only; templates the add-on didn't write are never touched, and no tenant changes). Action SaveSettings saves Settings (support mailbox, Atera technicians) in table AddonSettings.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    try {
        switch ($Request.Body.Action) {
            'InstallTemplates' {
                $Results = @(Install-CIPPBpSecurityTemplate -Install)
                $Created = @($Results | Where-Object Action -EQ 'Created').Count
                $Updated = @($Results | Where-Object Action -EQ 'Updated').Count
                $Skipped = @($Results | Where-Object Action -EQ 'Skipped')
                $Message = "NS-BP templates: $Created added, $Updated updated, $(@($Results | Where-Object Status -EQ 'UpToDate').Count) already up to date."
                if ($Skipped) { $Message += " Not loaded: $(($Skipped | ForEach-Object { "$($_.Name) ($($_.Status))" }) -join ', ')." }
                Write-LogMessage -headers $Request.Headers -API $APIName -tenant 'Global' -message $Message -Sev $(if ($Skipped) { 'Warning' } else { 'Info' })
                return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Results = $Message; Templates = $Results } })
            }
            'SaveSettings' {
                try { $Clean = Test-CIPPBpSecuritySettings -Settings $Request.Body.Settings } catch {
                    return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $_.Exception.Message } })
                }
                $Table = Get-CIPPTable -TableName 'AddonSettings'
                Add-CIPPAzDataTableEntity @Table -Entity @{ PartitionKey = 'bp-security'; RowKey = 'settings'; Settings = [string]($Clean | ConvertTo-Json -Compress) } -Force
                Write-LogMessage -headers $Request.Headers -API $APIName -tenant 'Global' -message 'Saved the Business Premium security settings.' -Sev 'Info'
                return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Results = 'Settings saved.' } })
            }
            default {
                return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Action must be InstallTemplates or SaveSettings.' } })
            }
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant 'Global' -message "Business Premium security set-up failed: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "That didn't work: $($ErrorMessage.NormalizedError)" } })
    }
}
