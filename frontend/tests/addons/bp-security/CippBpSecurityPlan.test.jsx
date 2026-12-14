import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import {
  CippBpSecurityPlan,
  planSummary,
  planTables,
} from '../../../src/addons/bp-security/CippBpSecurityPlan'
import { ApiGetCall } from '../../../src/api/ApiCall'
import { useSettings } from '../../../src/hooks/use-settings'

vi.mock('../../../src/api/ApiCall', () => ({ ApiGetCall: vi.fn(), ApiPostCall: vi.fn() }))
vi.mock('../../../src/hooks/use-settings', () => ({ useSettings: vi.fn() }))

const tables = {}
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: (props) => {
    tables[props.title] = props
    return <div>{props.title}</div>
  },
}))

// A synthetic plan, as ListBpSecurityPlan returns it.
const plan = {
  baseline: { name: 'EX-BP Contoso', waves: [{ wave: 1, who: 'Admins' }] },
  conditionalAccess: [
    { id: 'ca01', name: 'EX-BP CA01 Require MFA', deploy: true, enforceWave: 2, because: [] },
    {
      id: 'ca05',
      name: 'EX-BP CA05 Require a managed device',
      deploy: false,
      enforceWave: 3,
      because: ['Which computers? Mostly personal computers'],
    },
  ],
  intune: [{ name: 'EX-BP Windows compliance', deploy: false, assign: 'allDevices', because: [] }],
  standards: [
    { name: 'UserSubmissions', deploy: true, settings: { state: 'enable', email: 'support@partner.example' }, because: [] },
  ],
  groups: [
    {
      name: 'EX-BP Pilot',
      members: [{ displayName: 'Bob Staff', userPrincipalName: 'bob@contoso.example' }],
      notes: [],
      purpose: 'Early adopters',
    },
  ],
  namedLocations: [{ name: 'EX-BP Office IPs', create: true, values: ['203.0.113.10'] }],
  variables: [{ name: 'BP_OfficeIP', value: '203.0.113.10', because: 'Office? 203.0.113.10' }],
  tasks: [
    {
      stage: 'review',
      title: 'M365 security: Block accounts of leavers',
      priority: 'Medium',
      assignee: '',
      estimateMinutes: 20,
      items: ['Dan Leaver (dan@contoso.example)'],
      because: ['Accounts: leaver (1)'],
      always: false,
    },
    { stage: 'build', title: 'M365 security: Build', priority: 'Medium', assignee: 'lead@partner.example', estimateMinutes: 70, items: [], always: true },
  ],
  tickets: { count: 2, minutes: 90, endUser: { displayName: 'Alice Admin', userPrincipalName: 'alice@contoso.example' } },
  engagement: { approver: { asked: 'Who approves?', answer: 'Alice Admin' } },
  takesOver: { securityDefaults: true, conditionalAccess: [{ displayName: 'Old MFA', state: 'enabled' }] },
  warnings: ['Nobody is named as an early adopter.'],
}

describe('CippBpSecurityPlan', () => {
  beforeEach(() => {
    useSettings.mockReturnValue({ currentTenant: 'contoso.example' })
    for (const k of Object.keys(tables)) delete tables[k]
  })

  it('turns the plan into table rows', () => {
    const t = planTables(plan)
    expect(t.conditionalAccess[1]).toEqual({
      Policy: 'EX-BP CA05 Require a managed device',
      Included: 'No',
      Variant: '',
      'Switched on in': '',
      Why: 'Which computers? Mostly personal computers',
    })
    expect(t.conditionalAccess[0]['Switched on in']).toBe('Wave 2')
    expect(t.groups[0].Members).toBe('Bob Staff (bob@contoso.example)')
    expect(t.standards[0].Settings).toBe('state: enable, email: support@partner.example')
    expect(t.variables[0].Variable).toBe('%BP_OfficeIP%')
    expect(t.tickets[0]).toMatchObject({ Stage: '2 Review', 'Assigned to': 'Unassigned', About: 'Dan Leaver (dan@contoso.example)' })
    expect(t.tickets[1].Why).toBe('Every customer')
    expect(t.intune[0]['Assigned to']).toBe('All devices')
  })

  it('sums the plan up', () => {
    expect(planSummary(plan)).toBe(
      'EX-BP Contoso: 1 Conditional Access policies, 0 Intune templates, 1 standards, 1 groups and 2 tickets (about 1.5 hours).'
    )
  })

  it('shows a draft plan with its warnings', () => {
    ApiGetCall.mockReturnValue({
      isLoading: false,
      isError: false,
      data: { Status: 'draft', SavedAt: '2026-12-10T10:00:00Z', Problems: [{ question: 'timing.day' }], Plan: plan },
    })
    renderWithProviders(<CippBpSecurityPlan />)
    expect(screen.getByText(/From draft answers saved/)).toBeInTheDocument()
    expect(screen.getByText(/1 thing still needs sorting/)).toBeInTheDocument()
    expect(screen.getByText('Nobody is named as an early adopter.')).toBeInTheDocument()
    expect(screen.getByText(/Security defaults are on/)).toBeInTheDocument()
    expect(screen.getByText(/with Alice Admin \(alice@contoso.example\) as the contact/)).toBeInTheDocument()
    expect(tables['Policies already in the tenant'].data).toEqual([{ Policy: 'Old MFA', State: 'enabled' }])
    expect(ApiGetCall).toHaveBeenCalledWith(
      expect.objectContaining({ url: '/api/ListBpSecurityPlan', data: { tenantFilter: 'contoso.example' } })
    )
  })

  it('says what is needed before there is a plan', () => {
    ApiGetCall.mockReturnValue({ isLoading: false, isError: false, data: { Status: 'new', HasSnapshot: true, Plan: null } })
    renderWithProviders(<CippBpSecurityPlan />)
    expect(screen.getByText(/Save answers on the Questionnaire tab/)).toBeInTheDocument()
  })

  it('shows signed-off answers', () => {
    ApiGetCall.mockReturnValue({
      isLoading: false,
      isError: false,
      data: {
        Status: 'signedOff',
        SignOff: { approver: { displayName: 'Alice Admin' }, at: '2026-12-11T10:00:00Z' },
        Problems: [],
        Plan: plan,
      },
    })
    renderWithProviders(<CippBpSecurityPlan />)
    expect(screen.getByText(/signed off by Alice Admin/)).toBeInTheDocument()
  })
})
