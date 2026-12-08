import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, fireEvent } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import {
  CippBpSecurityDiscovery,
  accountRows,
  refreshRequest,
  staleSources,
} from '../../../src/addons/bp-security/CippBpSecurityDiscovery'
import { ApiGetCall, ApiPostCall } from '../../../src/api/ApiCall'
import { useSettings } from '../../../src/hooks/use-settings'

vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: vi.fn(),
  ApiPostCall: vi.fn(),
}))
vi.mock('../../../src/hooks/use-settings', () => ({ useSettings: vi.fn() }))

const tables = {}
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: (props) => {
    tables[props.title] = props
    return <div>{props.title}</div>
  },
}))

// Synthetic snapshot.
const snapshot = {
  takenAt: '2026-12-08T12:00:00Z',
  takenBy: 'tech@partner.example',
  signInDays: 30,
  signInsRead: 120,
  sources: [
    { type: 'Users', count: 6, updatedAt: '2026-12-08T02:00:00Z' },
    { type: 'Mailboxes', count: 0, updatedAt: null },
    { type: 'SecurityDefaults', count: 1, updatedAt: null },
    { type: 'ManagedDevices', count: 3, updatedAt: '2026-12-01T02:00:00Z' },
  ],
  primaryContact: { displayName: 'Alice Admin', reason: 'A Global Administrator' },
  users: [
    {
      displayName: 'Dan Leaver',
      userPrincipalName: 'dan@contoso.example',
      licence: 'Microsoft 365 Business Standard',
      missingPlans: ['Entra ID P1', 'Intune'],
      lastSignIn: '2026-05-01T09:00:00Z',
      mfaRegistered: true,
      mfaMethods: ['microsoftAuthenticatorPush'],
      isAdmin: false,
      manager: { displayName: 'Alice Admin' },
      suggested: 'leaver',
      note: 'No sign-in for 221 days',
    },
  ],
  mfaMethods: { users: 4, withAuthenticator: 2, textOrCallOnly: ['bob@contoso.example'], none: [] },
  admins: [],
  signInIps: [{ ip: '203.0.113.10', users: 3, signIns: 40, city: 'Town', country: 'GB', suggested: true }],
  signInCountries: [],
  legacySignIns: [],
  devices: { windows: 2, windowsCompliant: 1, suggested: 'mixed' },
  externalForwards: [],
  ready: { licensedUsers: 4, withQualifyingLicence: 3, securityDefaults: true, conditionalAccess: [] },
  flags: [{ level: 'warning', area: 'Email', text: '1 mailbox forwards email outside the business.' }],
}

const mutate = vi.fn()
const setup = ({ tenant = 'contoso.example', saved = snapshot } = {}) => {
  useSettings.mockReturnValue({ currentTenant: tenant })
  const response = { isLoading: false, isError: false, data: { Snapshot: saved } }
  ApiGetCall.mockReturnValue(response)
  ApiPostCall.mockReturnValue({ mutate, isPending: false })
  renderWithProviders(<CippBpSecurityDiscovery />)
}

describe('bp-security discovery helpers', () => {
  it('finds cached data that is missing or more than 2 days old, not undated data that is there', () => {
    expect(staleSources(snapshot).map((s) => s.type)).toEqual(['Mailboxes', 'ManagedDevices'])
  })

  it('refreshes each cache type for the tenant, mailboxes without the slow extras', () => {
    const r = refreshRequest('contoso.example', ['Mailboxes', 'Users'])
    expect(r.url).toBe('/api/ExecCIPPDBCache?Name=Mailboxes&TenantFilter=contoso.example&Types=None')
    expect(r.followUps).toEqual([
      { url: '/api/ExecCIPPDBCache?Name=Users&TenantFilter=contoso.example', data: {} },
    ])
  })

  it('turns accounts into readable rows', () => {
    const [row] = accountRows(snapshot.users)
    expect(row.Suggested).toBe('Leaver?')
    expect(row.Why).toBe('No sign-in for 221 days')
    expect(row.MFA).toBe('microsoftAuthenticatorPush')
    expect(row.Manager).toBe('Alice Admin')
    expect(row.Admin).toBe('')
    expect(row.Missing).toBe('Entra ID P1, Intune')
  })
})

describe('CippBpSecurityDiscovery', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    for (const k of Object.keys(tables)) delete tables[k]
  })

  it('asks for a tenant when all tenants are selected', () => {
    setup({ tenant: 'AllTenants' })
    expect(screen.getByText(/Pick a customer tenant/)).toBeInTheDocument()
    expect(ApiGetCall).toHaveBeenCalledWith(expect.objectContaining({ waiting: false }))
  })

  it('shows the last snapshot: flags, ready check and tables', () => {
    setup()
    expect(screen.getByText('Discovery: contoso.example')).toBeInTheDocument()
    expect(screen.getByText(/1 mailbox forwards email outside the business/)).toBeInTheDocument()
    expect(screen.getByText(/3 of 4 members of staff/)).toBeInTheDocument()
    expect(screen.getByText(/Suggested answer: Mostly company computers, some personal/)).toBeInTheDocument()
    expect(tables.Accounts.data[0].Account).toBe('dan@contoso.example')
    expect(tables['Internet connections'].data[0].Office).toBe('Probably')
    expect(screen.getByText('Older sign-ins: none')).toBeInTheDocument()
    expect(screen.getByText(/Mailboxes, ManagedDevices was missing or more than 2 days old/)).toBeInTheDocument()
  })

  it('runs discovery for the selected tenant', () => {
    setup()
    fireEvent.click(screen.getByRole('button', { name: 'Run discovery again' }))
    expect(mutate).toHaveBeenCalledWith({
      url: '/api/ExecBpSecurityDiscovery',
      data: { tenantFilter: 'contoso.example' },
    })
  })

  it('refreshes only the stale cached data', () => {
    setup()
    fireEvent.click(screen.getByRole('button', { name: "Refresh CIPP's data" }))
    const call = mutate.mock.calls[0][0]
    expect(call.url).toContain('Name=Mailboxes')
    expect(call.followUps).toHaveLength(1)
  })

  it('says when there is no snapshot yet', () => {
    setup({ saved: null })
    expect(screen.getByText('No snapshot yet for this tenant.')).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Run discovery' })).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: "Refresh CIPP's data" })).toBeNull()
  })
})
