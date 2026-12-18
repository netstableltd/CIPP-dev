import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, fireEvent } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import {
  CippBpSecurityPortal,
  approverMismatch,
  approverOptions,
  contactsFor,
  parseEmails,
  withApprover,
} from '../../../src/addons/bp-security/CippBpSecurityPortal'
import { ApiGetCall, ApiPostCall } from '../../../src/api/ApiCall'
import { useSettings } from '../../../src/hooks/use-settings'

vi.mock('../../../src/api/ApiCall', () => ({ ApiGetCall: vi.fn(), ApiPostCall: vi.fn() }))
vi.mock('../../../src/hooks/use-settings', () => ({ useSettings: vi.fn() }))
vi.mock('../../../src/components/CippComponents/CippApiResults', () => ({ CippApiResults: () => null }))

const alice = { displayName: 'Alice Admin', userPrincipalName: 'alice@contoso.example' }
const bob = { displayName: 'Bob Staff', userPrincipalName: 'bob@contoso.example' }
const mutate = vi.fn()

const show = (data) => {
  ApiGetCall.mockReturnValue({ isLoading: false, isError: false, data })
  return renderWithProviders(<CippBpSecurityPortal />)
}

describe('customer portal contacts', () => {
  it('reads contributors typed one per line or with commas, and spots bad ones', () => {
    expect(parseEmails('Bob@Contoso.example, carol@contoso.example\nnot-an-email\nbob@contoso.example')).toEqual({
      good: ['bob@contoso.example', 'carol@contoso.example'],
      bad: ['not-an-email'],
    })
  })

  it('puts the approver first and does not repeat them as a contributor', () => {
    expect(contactsFor(alice, 'alice@contoso.example\nbob@contoso.example', [bob])).toEqual([
      { email: 'alice@contoso.example', displayName: 'Alice Admin', role: 'approver' },
      { email: 'bob@contoso.example', displayName: 'Bob Staff', role: 'contributor' },
    ])
  })
})

describe('CippBpSecurityPortal', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    useSettings.mockReturnValue({ currentTenant: 'contoso.example' })
    ApiPostCall.mockReturnValue({ mutate, isPending: false })
  })

  it('points to the Set-up tab until the portal is set up', () => {
    show({ Configured: false })
    expect(screen.getByText(/Set its address and app IDs in the Set-up tab/)).toBeInTheDocument()
  })

  it('invites the approver and the helpers the questionnaire names', () => {
    show({ Configured: true, PortalUrl: 'https://portal.partner.example', Suggested: { approver: alice, helpers: [bob] } })
    expect(screen.getByText(/admin consent for sign-in only/)).toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Invite' }))
    expect(mutate).toHaveBeenCalledWith({
      url: '/api/ExecBpSecurityPortal',
      data: {
        tenantFilter: 'contoso.example',
        Action: 'Invite',
        Contacts: [
          { email: 'alice@contoso.example', displayName: 'Alice Admin', role: 'approver' },
          { email: 'bob@contoso.example', displayName: 'Bob Staff', role: 'contributor' },
        ],
      },
    })
  })

  it('cannot invite before the questionnaire names an approver', () => {
    show({ Configured: true, PortalUrl: 'https://portal.partner.example', Suggested: { approver: null, helpers: [] } })
    expect(screen.getByRole('button', { name: 'Invite' })).toBeDisabled()
  })

  it('shows how far the customer is and copies the answers back', () => {
    show({
      Configured: true,
      PortalUrl: 'https://portal.partner.example',
      CippStatus: 'draft',
      Suggested: { approver: alice, helpers: [] },
      Invite: { invitedAt: '2026-12-10T09:00:00Z', invitedBy: 'tech@partner.example', status: 'open' },
      Engagement: {
        status: 'open',
        answersStatus: 'signedOff',
        savedAt: '2026-12-12T15:30:00Z',
        savedBy: 'alice@contoso.example',
        signOff: { approver: alice, at: '2026-12-12T15:30:00Z' },
        contacts: [{ email: 'alice@contoso.example', displayName: 'Alice Admin', role: 'approver', signedIn: true }],
        problems: [],
        log: [{ at: '2026-12-12T15:30:00Z', action: 'signedOff', by: 'alice@contoso.example' }],
        link: 'https://portal.partner.example/',
      },
    })
    expect(screen.getByText('Signed off')).toBeInTheDocument()
    expect(screen.getByText(/Copy the answers into CIPP to see the plan/)).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Send latest discovery' })).not.toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Copy answers into CIPP' }))
    expect(mutate).toHaveBeenCalledWith({
      url: '/api/ExecBpSecurityPortal',
      data: { tenantFilter: 'contoso.example', Action: 'Fetch' },
    })
  })
  it('warns when the answers name another approver, and makes them the approver in one click', () => {
    const contacts = [
      { email: 'support@partner.example', displayName: 'Support', role: 'approver', signedIn: false },
      { email: 'bob@contoso.example', displayName: 'Bob Staff', role: 'contributor', signedIn: true },
    ]
    show({
      Configured: true,
      PortalUrl: 'https://portal.partner.example',
      Suggested: { approver: alice, helpers: [] },
      People: [alice, bob],
      Invite: { invitedAt: '2026-12-10T09:00:00Z', status: 'open' },
      Engagement: { status: 'open', answersStatus: 'draft', contacts, problems: [], log: [], namedApprover: bob, link: 'x' },
    })
    expect(screen.getByText(/Nobody can sign off until they match/)).toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Make them the approver' }))
    expect(mutate).toHaveBeenCalledWith({
      url: '/api/ExecBpSecurityPortal',
      data: {
        tenantFilter: 'contoso.example',
        Action: 'Contacts',
        Contacts: [
          { email: 'bob@contoso.example', displayName: 'Bob Staff', role: 'approver' },
          { email: 'support@partner.example', displayName: 'Support', role: 'contributor' },
        ],
      },
    })
  })
})

describe('picking the approver', () => {
  it('only reports a mismatch when the answers name someone other than the approver contact', () => {
    const e = { contacts: [{ email: 'Alice@contoso.example', role: 'approver' }], namedApprover: alice }
    expect(approverMismatch(e)).toBeNull()
    expect(approverMismatch({ ...e, namedApprover: null })).toBeNull()
    expect(approverMismatch({ ...e, namedApprover: bob })).toEqual(bob)
  })
  it('keeps the current approver in the list even when discovery did not find them', () => {
    const typed = { displayName: 'x@partner.example', userPrincipalName: 'x@partner.example' }
    expect(approverOptions([alice, bob], typed)).toEqual([typed, alice, bob])
    expect(approverOptions([alice, bob], alice)).toEqual([alice, bob])
  })
  it('makes the new approver first and keeps everyone else as someone who can answer', () => {
    expect(withApprover([{ email: 'alice@contoso.example', displayName: 'Alice Admin', role: 'approver' }], bob)).toEqual([
      { email: 'bob@contoso.example', displayName: 'Bob Staff', role: 'approver' },
      { email: 'alice@contoso.example', displayName: 'Alice Admin', role: 'contributor' },
    ])
  })
})
