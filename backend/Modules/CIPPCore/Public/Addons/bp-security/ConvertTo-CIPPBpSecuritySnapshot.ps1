function ConvertTo-CIPPBpSecuritySnapshot {
    <#
    .SYNOPSIS
        Turns what discovery read from a tenant into the snapshot that pre-fills the questionnaire.

    .DESCRIPTION
        Pure: no calls out. Builds one field per questionnaire 'prefill' (primaryContact, users, mfaMethods, admins,
        signInIps, signInCountries, legacySignIns, devices, externalForwards), a ready check (licences, security
        defaults, Conditional Access policies already there) and flags: the things worth raising with the customer
        before anything changes. Suggestions are only suggestions; the customer confirms every answer.

    .PARAMETER Data
        Get-CIPPBpSecurityDiscoveryData's output.

    .PARAMETER Rules
        The discovery block of baseline.json.

    .PARAMETER Now
        The time the snapshot is taken (for ages); now if left out.

    .PARAMETER SetupAccounts
        Wildcard patterns for the provider's own setup accounts (the add-on's setupAccounts setting, split on
        commas). Matching accounts are suggested as 'provider'.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Data,
        [Parameter(Mandatory = $true)]$Rules,
        [datetime]$Now = (Get-Date).ToUniversalTime(),
        [string]$Prefix = '',
        [string[]]$SetupAccounts = @()
    )
    $SetupAccounts = @($SetupAccounts | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
    # True when the account's sign-in name (or the part before the @) matches one of the patterns.
    $NameMatches = {
        param($Upn, $Patterns, [switch]$LocalPart)
        $Name = if ($LocalPart) { ($Upn -split '@')[0] } else { $Upn }
        [bool]@($Patterns | Where-Object { $_ -and $Name -like $_ }).Count
    }

    $ToDate = {
        param($Value)
        if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
        if ($Value -is [datetimeoffset]) { return $Value.UtcDateTime }
        if ($Value) {
            $Parsed = [datetime]::MinValue
            if ([datetime]::TryParse([string]$Value, [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]'AdjustToUniversal,AssumeUniversal', [ref]$Parsed)) { return $Parsed }
        }
        $null
    }
    $Iso = { param($Date) if ($Date) { $Date.ToString('yyyy-MM-ddTHH:mm:ssZ') } else { $null } }
    $Flags = [System.Collections.Generic.List[object]]::new()
    $Flag = { param($Level, $Area, $Text) $Flags.Add([pscustomobject]@{ level = $Level; area = $Area; text = $Text }) }
    $Plural = { param($N, $One, $Many) if ($N -eq 1) { "1 $One" } else { "$N $Many" } }

    $Modern = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Rules.modernClientApps), [StringComparer]::OrdinalIgnoreCase)
    $AuthenticatorMethods = @($Rules.authenticatorMethods)
    $StrongMethods = @($Rules.strongMethods)
    $RequiredPlans = @{}
    foreach ($P in @($Rules.requiredServicePlans.PSObject.Properties | Where-Object Name -NE '_comment')) { $RequiredPlans[$P.Name] = $P.Value }

    # Domains the business owns, to tell external forwarding from internal.
    $OwnDomains = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Data.Domains | ForEach-Object { [string]$_.id } | Where-Object { $_ }), [StringComparer]::OrdinalIgnoreCase)

    # Sign-ins, split into modern and older (legacy) ones.
    $SignIns = @($Data.SignIns | Where-Object { $_.userPrincipalName })
    $Legacy = @($SignIns | Where-Object { $_.clientAppUsed -and -not $Modern.Contains([string]$_.clientAppUsed) })
    $ModernUsers = [System.Collections.Generic.HashSet[string]]::new([string[]]@($SignIns | Where-Object { $Modern.Contains([string]$_.clientAppUsed) } | ForEach-Object { [string]$_.userPrincipalName }), [StringComparer]::OrdinalIgnoreCase)
    $SmtpOnly = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($G in @($Legacy | Group-Object userPrincipalName)) {
        if (-not $ModernUsers.Contains($G.Name) -and -not @($G.Group | Where-Object clientAppUsed -NE 'Authenticated SMTP')) { $null = $SmtpOnly.Add($G.Name) }
    }

    # Lookups by user.
    $Mfa = @{}
    foreach ($M in @($Data.MFAState)) { if ($M.UPN) { $Mfa[[string]$M.UPN] = $M } }
    $MailboxByUpn = @{}
    foreach ($M in @($Data.Mailboxes)) { if ($M.UserPrincipalName) { $MailboxByUpn[[string]$M.UserPrincipalName] = $M } }
    $RolesByUser = @{}
    foreach ($Role in @($Data.Roles)) {
        foreach ($Member in @($Role.members | Where-Object { $_.userPrincipalName })) {
            $Key = [string]$Member.userPrincipalName
            if (-not $RolesByUser[$Key]) { $RolesByUser[$Key] = [System.Collections.Generic.List[string]]::new() }
            $RolesByUser[$Key].Add([string]$Role.displayName)
        }
    }
    $HasSignInActivity = [bool]@($Data.Users | Where-Object { $_.signInActivity }).Count

    # Accounts: enabled members that can sign in. Rooms and equipment are left out.
    $People = @($Data.Users | Where-Object {
            $_.accountEnabled -eq $true -and $_.userType -ne 'Guest' -and -not $_.isResourceAccount -and
            $MailboxByUpn[[string]$_.userPrincipalName].RecipientTypeDetails -notin @('RoomMailbox', 'EquipmentMailbox')
        })
    $Users = foreach ($U in $People) {
        $Upn = [string]$U.userPrincipalName
        $Skus = @($U.assignedLicenses | ForEach-Object { [string]$_.skuId } | Where-Object { $_ })
        # A licence CIPP has no name for shows as 'Other licence': its ID means nothing to the customer.
        $Licence = @($Skus | ForEach-Object { if ($Data.SkuNames[$_]) { $Data.SkuNames[$_] } else { 'Other licence' } } | Select-Object -Unique) -join ', '
        $Last = & $ToDate ($U.signInActivity.lastSuccessfulSignInDateTime ?? $U.signInActivity.lastSignInDateTime)
        $Created = & $ToDate $U.createdDateTime
        $Methods = @($Mfa[$Upn].MFAMethods | Where-Object { $_ })
        $Type = $MailboxByUpn[$Upn].RecipientTypeDetails
        $Plans = @($U.assignedPlans | Where-Object { $_.capabilityStatus -eq 'Enabled' } | ForEach-Object { [string]$_.servicePlanId })
        $MissingPlans = @($RequiredPlans.Keys | Where-Object { $_ -notin $Plans } | ForEach-Object { $RequiredPlans[$_] } | Sort-Object)

        $Suggested = 'person'; $Note = $null
        if ($SetupAccounts.Count -and (& $NameMatches $Upn $SetupAccounts)) {
            $Suggested = 'provider'; $Note = 'Matches your setup account names'
        } elseif ($Type -eq 'SharedMailbox') {
            $Suggested = 'shared'; $Note = 'Shared mailbox that can be signed in to'
        } elseif (& $NameMatches $Upn @($Rules.reportMailboxNames) -LocalPart) {
            $Suggested = 'reports'; $Note = 'Named like a mailbox for automatic reports'
        } elseif (& $NameMatches $Upn @($Rules.serviceAccountNames) -LocalPart) {
            $Suggested = 'service'; $Note = 'Named like a service account'
        } elseif ($Licence -match 'Teams Rooms|Teams Shared Devices') {
            $Suggested = 'device'; $Note = 'Teams room or shared device'
        } elseif ($SmtpOnly.Contains($Upn)) {
            $Suggested = 'device'; $Note = 'Only sends email the old way (SMTP)'
        } elseif ($HasSignInActivity) {
            if (-not $Last -and $Created -and ($Now - $Created).TotalDays -gt $Rules.inactiveDays) {
                $Suggested = 'leaver'; $Note = 'Has never signed in'
            } elseif ($Last -and ($Now - $Last).TotalDays -gt $Rules.inactiveDays) {
                $Suggested = 'leaver'; $Note = "No sign-in for $([int]($Now - $Last).TotalDays) days"
            }
        }
        [pscustomobject]@{
            id                = [string]$U.id
            displayName       = [string]$U.displayName
            userPrincipalName = $Upn
            jobTitle          = [string]$U.jobTitle
            licence           = $(if ($Licence) { $Licence } else { 'No licence' })
            qualifyingLicence = -not $MissingPlans.Count
            missingPlans      = $MissingPlans
            lastSignIn        = & $Iso $Last
            mfaRegistered     = $(if ($Mfa[$Upn]) { [bool]$Mfa[$Upn].MFARegistration } else { $null })
            mfaMethods        = $Methods
            isAdmin           = [bool]$RolesByUser[$Upn]
            manager           = $Data.Managers[[string]$U.id]
            suggested         = $Suggested
            note              = $Note
        }
    }
    $Users = @($Users | Sort-Object displayName)
    # The people the policies are for: staff who sign in (not likely leavers, shared accounts, devices or apps).
    $Licensed = @($Users | Where-Object suggested -EQ 'person')

    # Note: @(@().Name) is @($null), one item; lists of names below use ForEach-Object so an empty list stays empty.

    # Who approves: the organisation's technical contact if they're a user here, else the first Global Administrator.
    $PrimaryContact = $null
    $TechMails = @($Data.Organization | ForEach-Object { $_.technicalNotificationMails } | Where-Object { $_ })
    $Contact = $Users | Where-Object { $_.userPrincipalName -in $TechMails } | Select-Object -First 1
    if ($Contact) {
        $PrimaryContact = [pscustomobject]@{ displayName = $Contact.displayName; userPrincipalName = $Contact.userPrincipalName; reason = "The tenant's technical contact" }
    } else {
        $Ga = $Users | Where-Object { $RolesByUser[$_.userPrincipalName] -contains 'Global Administrator' } | Select-Object -First 1
        if ($Ga) { $PrimaryContact = [pscustomobject]@{ displayName = $Ga.displayName; userPrincipalName = $Ga.userPrincipalName; reason = 'A Global Administrator' } }
    }

    # How people prove who they are.
    $MfaKnown = @($Licensed | Where-Object { $null -ne $_.mfaRegistered })
    $NoMfa = @($MfaKnown | Where-Object { -not $_.mfaRegistered -or -not @($_.mfaMethods).Count })
    $WithAuthenticator = @($MfaKnown | Where-Object { @($_.mfaMethods | Where-Object { $_ -in $AuthenticatorMethods }).Count })
    $Weak = @($MfaKnown | Where-Object { $_.mfaRegistered -and @($_.mfaMethods).Count -and -not @($_.mfaMethods | Where-Object { $_ -in $StrongMethods }).Count })
    $MfaMethods = [pscustomobject]@{
        users             = $MfaKnown.Count
        withAuthenticator = $WithAuthenticator.Count
        textOrCallOnly    = @($Weak | ForEach-Object userPrincipalName)
        none              = @($NoMfa | ForEach-Object userPrincipalName)
        suggested         = $(if ($MfaKnown.Count -and $WithAuthenticator.Count -eq $MfaKnown.Count) { @('yes') } else { @() })
    }

    $Admins = @(foreach ($Upn in @($RolesByUser.Keys | Sort-Object)) {
            $U = $Users | Where-Object userPrincipalName -EQ $Upn | Select-Object -First 1
            $M = $Mfa[$Upn]
            [pscustomobject]@{
                displayName       = $(if ($U) { $U.displayName } else { ($Data.Roles.members | Where-Object userPrincipalName -EQ $Upn | Select-Object -First 1).displayName })
                userPrincipalName = $Upn
                roles             = @($RolesByUser[$Upn] | Sort-Object -Unique)
                mfaRegistered     = $(if ($M) { [bool]$M.MFARegistration } else { $null })
                lastSignIn        = $U.lastSignIn
                enabled           = [bool]$U
            }
        })

    # Where people sign in from.
    $SignInIps = @($SignIns | Where-Object ipAddress | Group-Object ipAddress | ForEach-Object {
            $Distinct = @($_.Group.userPrincipalName | Sort-Object -Unique)
            $Latest = $_.Group | Sort-Object { & $ToDate $_.createdDateTime } -Descending | Select-Object -First 1
            [pscustomobject]@{
                ip        = $_.Name
                users     = $Distinct.Count
                signIns   = $_.Count
                city      = [string]$Latest.city
                country   = [string]$Latest.country
                lastSeen  = & $Iso (& $ToDate $Latest.createdDateTime)
                suggested = $Distinct.Count -ge [int]$Rules.officeIpMinUsers
            }
        } | Sort-Object @{ Expression = 'users'; Descending = $true }, @{ Expression = 'signIns'; Descending = $true } | Select-Object -First 20)
    $SignInCountries = @($SignIns | Where-Object country | Group-Object country | ForEach-Object {
            [pscustomobject]@{ country = $_.Name; users = @($_.Group.userPrincipalName | Sort-Object -Unique).Count; signIns = $_.Count }
        } | Sort-Object signIns -Descending)

    $LegacySignIns = @($Legacy | Group-Object userPrincipalName, clientAppUsed | ForEach-Object {
            $First = $_.Group[0]
            [pscustomobject]@{
                userPrincipalName = [string]$First.userPrincipalName
                clientApp         = [string]$First.clientAppUsed
                count             = $_.Count
                lastSeen          = & $Iso (@($_.Group | ForEach-Object { & $ToDate $_.createdDateTime } | Sort-Object -Descending)[0])
            }
        } | Sort-Object userPrincipalName, clientApp)

    # Computers and phones.
    $Managed = @($Data.ManagedDevices)
    $Count = { param($Os, $Owner) @($Managed | Where-Object { $_.operatingSystem -like "$Os*" -and (-not $Owner -or $_.managedDeviceOwnerType -eq $Owner) }).Count }
    $Computers = @($Managed | Where-Object { $_.operatingSystem -like 'Windows*' -or $_.operatingSystem -like 'macOS*' })
    $CompanyComputers = @($Computers | Where-Object managedDeviceOwnerType -EQ 'company').Count
    $PersonalRegistered = @($Data.Devices | Where-Object { $_.trustType -eq 'Workplace' -and ($_.operatingSystem -like 'Windows*' -or $_.operatingSystem -like 'Mac*') }).Count
    $DevicesSuggested = if ($CompanyComputers -and $CompanyComputers -ge $Licensed.Count -and -not $PersonalRegistered) { 'company' }
    elseif ($CompanyComputers) { 'mixed' }
    else { $null }
    $Devices = [pscustomobject]@{
        windows            = & $Count 'Windows'
        windowsCompliant   = @($Managed | Where-Object { $_.operatingSystem -like 'Windows*' -and $_.complianceState -eq 'compliant' }).Count
        mac                = & $Count 'macOS'
        iPhone             = & $Count 'iOS'
        android            = & $Count 'Android'
        companyComputers   = $CompanyComputers
        personalComputers  = @($Computers | Where-Object managedDeviceOwnerType -EQ 'personal').Count + $PersonalRegistered
        entraJoined        = @($Data.Devices | Where-Object { $_.trustType -eq 'AzureAd' }).Count
        suggested          = $DevicesSuggested
    }

    # Mailboxes forwarding outside the business.
    $ExternalForwards = @(foreach ($M in @($Data.Mailboxes)) {
            $To = ([string]$M.ForwardingSmtpAddress) -replace '^smtp:', ''
            if (-not $To) { continue }
            $Domain = ($To -split '@')[-1]
            if ($OwnDomains.Contains($Domain)) { continue }
            [pscustomobject]@{ mailbox = [string]($M.UserPrincipalName ?? $M.PrimarySmtpAddress); forwardsTo = $To; keepsCopy = [bool]$M.DeliverToMailboxAndForward }
        })

    # Ready check.
    $SecurityDefaults = @($Data.SecurityDefaults | Select-Object -First 1)
    $OurPrefix = if ($Prefix) { "$Prefix " } else { $null }
    $CaPolicies = @($Data.ConditionalAccessPolicies | Where-Object displayName | ForEach-Object {
            [pscustomobject]@{ displayName = [string]$_.displayName; state = [string]$_.state; ours = [bool]($OurPrefix -and ([string]$_.displayName).StartsWith($OurPrefix)) }
        } | Sort-Object displayName)
    $Ready = [pscustomobject]@{
        licensedUsers            = $Licensed.Count
        withQualifyingLicence    = @($Licensed | Where-Object qualifyingLicence).Count
        withoutQualifyingLicence = @($Licensed | Where-Object { -not $_.qualifyingLicence } | ForEach-Object userPrincipalName)
        securityDefaults         = $(if ($SecurityDefaults) { [bool]$SecurityDefaults[0].isEnabled } else { $null })
        conditionalAccess        = $CaPolicies
    }

    # Flags.
    $Unlicensed = @($Ready.withoutQualifyingLicence)
    if ($Unlicensed.Count) {
        $Names = if ($Unlicensed.Count -le 5) { ": $($Unlicensed -join ', ')" } else { '' }
        & $Flag 'warning' 'Licences' "$(& $Plural $Unlicensed.Count 'member of staff doesn''t' 'members of staff don''t') have $(@($RequiredPlans.Values | Sort-Object) -join ' and ') (in Business Premium, E3 and E5)$Names. Conditional Access and Intune need them."
    }
    if ($Ready.securityDefaults) { & $Flag 'info' 'Ready check' 'Security defaults are on. They are switched off when the Conditional Access policies take over.' }
    $Others = @($CaPolicies | Where-Object { -not $_.ours -and $_.state -ne 'disabled' })
    if ($Others.Count) { & $Flag 'warning' 'Ready check' "$(& $Plural $Others.Count 'Conditional Access policy is' 'Conditional Access policies are') already on or in report-only. Review them before the baseline goes in." }
    if ($NoMfa.Count) { & $Flag 'warning' 'People' "$(& $Plural $NoMfa.Count 'user hasn''t' 'users haven''t') set up sign-in approval (MFA)." }
    if ($Weak.Count) { & $Flag 'info' 'People' "$(& $Plural $Weak.Count 'user only approves' 'users only approve') sign-ins by text or phone call." }
    $Leavers = @($Users | Where-Object suggested -EQ 'leaver')
    if ($Leavers.Count) { & $Flag 'warning' 'People' "$(& $Plural $Leavers.Count 'account hasn''t' 'accounts haven''t') signed in for $($Rules.inactiveDays) days or more." }
    $Shared = @($Users | Where-Object suggested -EQ 'shared')
    if ($Shared.Count) { & $Flag 'warning' 'People' "$(& $Plural $Shared.Count 'shared mailbox can' 'shared mailboxes can') be signed in to directly." }
    $AdminsNoMfa = @($Admins | Where-Object { $_.mfaRegistered -eq $false })
    if ($AdminsNoMfa.Count) { & $Flag 'warning' 'Admins' "$(& $Plural $AdminsNoMfa.Count 'admin hasn''t' 'admins haven''t') set up MFA." }
    if ($Admins.Count -gt 2) { & $Flag 'info' 'Admins' "$($Admins.Count) people have admin rights." }
    if ($LegacySignIns.Count) { & $Flag 'warning' 'Apps' "$(& $Plural @($LegacySignIns.userPrincipalName | Sort-Object -Unique).Count 'account signs' 'accounts sign') in the old way (for example a scanner sending email). They stop working when it's blocked, so they're moved first." }
    $HomeCountries = @($Rules.homeCountries)
    $Abroad = @($SignInCountries | Where-Object { $_.country -notin $HomeCountries })
    if ($Abroad.Count) { & $Flag 'info' 'Locations' "Sign-ins from countries other than $($HomeCountries -join ', '): $(($Abroad | ForEach-Object { "$($_.country) ($($_.users) $(if ($_.users -eq 1) { 'user' } else { 'users' }))" }) -join ', ')." }
    if ($ExternalForwards.Count) { & $Flag 'warning' 'Email' "$(& $Plural $ExternalForwards.Count 'mailbox forwards' 'mailboxes forward') email outside the business." }
    if ($Data.SignInsTruncated) { & $Flag 'info' 'Sign-in log' "The sign-in log was cut short: only the most recent $($SignIns.Count) sign-ins were read." }
    foreach ($P in @($Data.Problems)) { & $Flag 'error' 'Discovery' $P }

    [pscustomobject]@{
        schema           = 1
        takenAt          = & $Iso $Now
        signInDays       = [int]$Rules.signInDays
        sources          = @($Data.Sources.Keys | Sort-Object | ForEach-Object { [pscustomobject]@{ type = $_; count = [int]$Data.Sources[$_].Count; updatedAt = & $Iso (& $ToDate $Data.Sources[$_].UpdatedAt) } })
        signInsRead      = $SignIns.Count
        primaryContact   = $PrimaryContact
        users            = $Users
        mfaMethods       = $MfaMethods
        admins           = $Admins
        signInIps        = $SignInIps
        signInCountries  = $SignInCountries
        legacySignIns    = $LegacySignIns
        devices          = $Devices
        externalForwards = $ExternalForwards
        ready            = $Ready
        flags            = $Flags.ToArray()
    }
}
