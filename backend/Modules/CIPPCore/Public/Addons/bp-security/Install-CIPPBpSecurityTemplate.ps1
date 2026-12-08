function Install-CIPPBpSecurityTemplate {
    <#
    .SYNOPSIS
        Checks, and with -Install loads, the add-on's templates into CIPP's template library.

    .DESCRIPTION
        Compares each template row from Get-CIPPBpSecurityTemplateEntity with the row stored under the same
        RowKey in table templates:
        - Missing: not stored yet.
        - UpToDate: stored by the add-on with the same SHA.
        - Outdated: stored by the add-on, but the add-on's files have changed since.
        - Conflict: something else is stored under that RowKey. Never overwritten.
        - Invalid: an Intune template CIPP's own check (Test-CIPPIntuneTemplate) says can't deploy. Not stored.
        With -Install, Missing and Outdated rows are written; nothing is ever deleted, and templates the add-on
        didn't write are never touched. Only the template library changes: no tenant is touched.
        -Install needs %BP_BusinessName% and %BP_ShortName% set (Config.Ready), as they are in every name.

    .OUTPUTS
        One PSCustomObject per template: Kind, Name, TemplateId, Status (as found) and Action (Created, Updated,
        None or Skipped).

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [switch]$Install,
        $Config
    )

    if (-not $Config) { $Config = Get-CIPPBpSecurityConfig }
    # The names carry %BP_ShortName%: nothing is loaded under the bare variable.
    if ($Install -and -not $Config.Ready) { throw "Set the add-on's CIPP variables first. $($Config.Problems -join ' ')" }
    $Table = Get-CIPPTable -TableName 'templates'
    foreach ($Template in Get-CIPPBpSecurityTemplateEntity -Config $Config) {
        $Entity = $Template.Entity
        $Stored = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$($Entity.PartitionKey)' and RowKey eq '$($Entity.RowKey)'" | Select-Object -First 1
        $Problem = $null
        if ($Template.Kind -eq 'Intune') {
            $Body = $Entity.JSON | ConvertFrom-Json
            $Check = Test-CIPPIntuneTemplate -RawJSON $Body.RAWJson -TemplateType $Body.Type -DisplayName $Body.Displayname
            if (-not $Check.IsValid) { $Problem = $Check.Errors -join ' ' }
        }
        $Status = if ($Problem) { 'Invalid' }
        elseif (-not $Stored) { 'Missing' }
        elseif ($Stored.Source -ne $Entity.Source) { 'Conflict' }
        elseif ($Stored.SHA -eq $Entity.SHA) { 'UpToDate' }
        else { 'Outdated' }

        $Action = 'None'
        if ($Install) {
            switch ($Status) {
                'Missing' { $Action = 'Created' }
                'Outdated' { $Action = 'Updated' }
                { $_ -in 'Conflict', 'Invalid' } { $Action = 'Skipped' }
            }
            if ($Action -in 'Created', 'Updated') {
                # Keep a package tag someone added in CIPP.
                if ($Stored.Package) { $Entity.Package = $Stored.Package }
                Add-CIPPAzDataTableEntity @Table -Entity $Entity -Force
            }
        }
        [pscustomobject]@{
            Kind       = $Template.Kind
            Name       = $Template.Name
            TemplateId = $Template.TemplateId
            Status     = $Status
            Action     = $Action
            Problem    = $Problem
        }
    }
}
