function New-CIPPBpSecurityTicket {
    <#
    .SYNOPSIS
        Raises one plan task as a ticket in Atera, on the customer mapped to the tenant.

    .DESCRIPTION
        Uses CIPP's Atera integration (Integrations > Atera): its API key and its tenant to customer mapping.
        The ticket's end user is the customer's contact with the approver's email; when Atera has no such contact,
        the customer's first contact is used and the ticket says who it is for. The technician is set by email
        when one is given. Atera's ticket-create fields: TicketTitle, Description, TicketPriority, TicketImpact,
        TicketStatus, TicketType, EndUserID, TechnicianEmail.

    .PARAMETER Task
        A task from the plan (ConvertTo-CIPPBpSecurityPlan .tasks): title, text, doneWhen, items, priority, assignee.

    .PARAMETER CustomerId
        The Atera customer ID (from Get-CIPPBpSecurityAteraCustomer).

    .PARAMETER EndUser
        The approver: displayName and userPrincipalName.

    .PARAMETER Tickets
        baseline.json's tickets section (ticketType, ticketImpact, ticketStatus).

    .PARAMETER Contacts
        The customer's Atera contacts, when already read (saves one call per ticket).

    .OUTPUTS
        PSCustomObject: ticketId, title.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Task,
        [Parameter(Mandatory = $true)][string]$CustomerId,
        $EndUser,
        $Tickets,
        $Contacts
    )

    if ($null -eq $Contacts) { $Contacts = @(Invoke-AteraRequest -Path "customers/$CustomerId/contacts" -All) }
    $Email = [string]$EndUser.userPrincipalName
    $Contact = @($Contacts | Where-Object { $Email -and ([string]$_.Email -eq $Email) }) | Select-Object -First 1
    $For = ''
    if (-not $Contact) {
        $Contact = @($Contacts | Where-Object { $_ }) | Select-Object -First 1
        if ($EndUser.displayName) { $For = "For: $($EndUser.displayName) ($Email). They aren't a contact in Atera yet.`n`n" }
    }
    if (-not $Contact) { throw "The Atera customer has no contacts, so a ticket can't be raised. Add the customer's approver as a contact in Atera." }

    $Lines = [System.Collections.Generic.List[string]]::new()
    $Lines.Add("$For$($Task.text)")
    if (@($Task.items).Count) { $Lines.Add("`nWhat this covers:`n" + ((@($Task.items) | ForEach-Object { "- $_" }) -join "`n")) }
    if ($Task.doneWhen) { $Lines.Add("`nDone when: $($Task.doneWhen)") }
    if (@($Task.because).Count) { $Lines.Add("`nBecause the customer answered:`n" + ((@($Task.because) | ForEach-Object { "- $_" }) -join "`n")) }

    $Body = [ordered]@{
        TicketTitle    = [string]$Task.title
        Description    = ($Lines -join "`n")
        TicketPriority = $(if ($Task.priority) { [string]$Task.priority } else { 'Medium' })
        TicketImpact   = $(if ($Tickets.ticketImpact) { [string]$Tickets.ticketImpact } else { 'Minor' })
        TicketStatus   = $(if ($Tickets.ticketStatus) { [string]$Tickets.ticketStatus } else { 'Open' })
        TicketType     = $(if ($Tickets.ticketType) { [string]$Tickets.ticketType } else { 'Change' })
        EndUserID      = [int]$Contact.EndUserID
    }
    if ($Task.assignee) { $Body.TechnicianEmail = [string]$Task.assignee }

    $R = Invoke-CIPPBpSecurityAteraPost -Path 'tickets' -Body $Body
    [pscustomobject]@{ ticketId = [string]($R.ActionID ?? $R.TicketID ?? $R.id); title = [string]$Task.title }
}
