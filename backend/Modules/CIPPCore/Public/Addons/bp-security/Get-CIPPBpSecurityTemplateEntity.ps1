function Get-CIPPBpSecurityTemplateEntity {
    <#
    .SYNOPSIS
        The rows the Business Premium security add-on keeps in CIPP's template library.

    .DESCRIPTION
        One row per group, Conditional Access template and Intune template in baseline.json, in the
        same shape CIPP's own template pages write (table templates, PartitionKey GroupTemplate, CATemplate
        or IntuneTemplate). RowKey and GUID are the fixed templateId from baseline.json, so a customer's
        CIPP baseline can point at them and they never change between versions. Source marks them as the
        add-on's, and SHA is a hash of the JSON, used to tell whether a stored row is up to date. Names carry this
        instance's %BP_ShortName% (see Get-CIPPBpSecurityConfig), so changing it makes every row out of date.

    .OUTPUTS
        One PSCustomObject per template: Kind (Group, ConditionalAccess, Intune), Name, TemplateId, Entity
        (the hashtable to store).

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        # From Get-CIPPBpSecurityConfig; read fresh when not given.
        $Config
    )

    if (-not $Config) { $Config = Get-CIPPBpSecurityConfig }
    $Source = 'addon:bp-security'
    $Hash = {
        param([string]$Text)
        $Bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
        ([System.Security.Cryptography.SHA256]::HashData($Bytes) | ForEach-Object { $_.ToString('x2') }) -join ''
    }
    $Row = {
        param($Kind, $Name, $Id, $Partition, [string]$Json)
        [pscustomobject]@{
            Kind       = $Kind
            Name       = $Name
            TemplateId = $Id
            Entity     = @{
                PartitionKey = $Partition
                RowKey       = $Id
                GUID         = $Id
                JSON         = $Json
                Source       = $Source
                SHA          = & $Hash $Json
            }
        }
    }

    foreach ($Group in $Config.Baseline.groups | Where-Object { $_.templateId }) {
        $Nickname = ($Group.name -replace '[^A-Za-z0-9]', '')
        $Json = [ordered]@{
            displayName     = $Group.name
            description     = $Group.purpose
            groupType       = 'generic'
            membershipRules = $null
            username        = $Nickname
            GUID            = $Group.templateId
        } | ConvertTo-Json -Depth 10 -Compress
        & $Row 'Group' $Group.name $Group.templateId 'GroupTemplate' $Json
    }

    foreach ($Ca in $Config.Baseline.conditionalAccess | Where-Object { $_.templateId }) {
        $Template = Read-CIPPBpSecurityFile -Path (Join-Path $Config.Path "$($Ca.id).json") -Variables $Config.Variables | ConvertFrom-Json
        $Json = $Template | ConvertTo-Json -Depth 100 -Compress
        & $Row 'ConditionalAccess' $Template.displayName $Ca.templateId 'CATemplate' $Json
    }

    foreach ($Intune in $Config.Baseline.intune | Where-Object { $_.templateId }) {
        $Template = Read-CIPPBpSecurityFile -Path (Join-Path $Config.Path "$($Intune.id).json") -Variables $Config.Variables | ConvertFrom-Json
        $Json = [ordered]@{
            Displayname = $Template.Displayname
            Description = $Template.Description
            RAWJson     = $Template.RAWJson
            Type        = $Template.Type
            GUID        = $Intune.templateId
        } | ConvertTo-Json -Depth 100 -Compress
        & $Row 'Intune' $Template.Displayname $Intune.templateId 'IntuneTemplate' $Json
    }
}
