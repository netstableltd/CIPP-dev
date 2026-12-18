import React from 'react'
import fs from 'fs'
import path from 'path'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, fireEvent } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import {
  CippBpSecurityQuestionnaire,
  devicesFound,
  flagsFor,
  fromForm,
  liveData,
  optionPerson,
  questionShown,
  rowsFor,
  safeKey,
  toForm,
} from '../../../src/addons/bp-security/CippBpSecurityQuestionnaire'
import { ApiGetCall, ApiPostCall } from '../../../src/api/ApiCall'
import { useSettings } from '../../../src/hooks/use-settings'

// The pickers (CippAutoComplete) also make a paged call; it needs a result that keeps its identity.
const paged = vi.hoisted(() => ({
  isSuccess: false,
  isFetching: false,
  isLoading: false,
  isError: false,
  data: undefined,
  fetchNextPage: () => {},
  refetch: () => {},
}))
vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: vi.fn(),
  ApiPostCall: vi.fn(),
  ApiGetCallWithPagination: () => paged,
}))
vi.mock('../../../src/hooks/use-settings', () => ({ useSettings: vi.fn() }))
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: (props) => <div>{props.title}</div>,
}))

// The real questionnaire, so the helpers are tested against the shapes the server uses.
const questions = JSON.parse(
  fs.readFileSync(
    path.resolve(__dirname, '../../../../backend/Config/Addons/bp-security/questions.json'),
    'utf8'
  )
)
const q = (id) => questions.sections.flatMap((s) => s.questions).find((x) => x.id === id)

// Synthetic snapshot.
const snapshot = {
  takenAt: '2026-12-08T12:00:00Z',
  users: [
    { displayName: 'Alice Admin', userPrincipalName: 'alice@contoso.example', suggested: 'person' },
    {
      displayName: 'Bob Staff',
      userPrincipalName: 'bob@contoso.example',
      suggested: 'person',
      manager: { displayName: 'Alice Admin', userPrincipalName: 'alice@contoso.example' },
    },
    { displayName: 'Scanner', userPrincipalName: 'scanner@contoso.example', suggested: 'device' },
  ],
  admins: [{ displayName: 'Alice Admin', userPrincipalName: 'alice@contoso.example', roles: ['Global Administrator'] }],
  signInIps: [{ ip: '203.0.113.10', users: 3, city: 'Town', country: 'GB', suggested: true }],
  signInCountries: [{ country: 'GB', users: 3, signIns: 40 }],
  legacySignIns: [{ userPrincipalName: 'scanner@contoso.example', clientApp: 'Authenticated SMTP', count: 9 }],
  externalForwards: [],
}

const complete = {
  'contacts.approver': { displayName: 'Alice Admin', userPrincipalName: 'alice@contoso.example' },
  'contacts.staffContact': [{ displayName: 'Example IT support', userPrincipalName: '' }],
  'people.accounts': {
    'alice@contoso.example': 'person',
    'bob@contoso.example': 'person',
    'scanner@contoso.example': 'device',
  },
  'people.authenticator': ['manager'],
  'people.managerApproves': [
    {
      person: { displayName: 'Bob Staff', userPrincipalName: 'bob@contoso.example' },
      manager: { displayName: 'Alice Admin', userPrincipalName: 'alice@contoso.example' },
    },
  ],
  'people.pilot': [{ displayName: 'Bob Staff', userPrincipalName: 'bob@contoso.example' }],
  'admins.list': { 'alice@contoso.example': 'keep' },
  'locations.officeIps': { choice: 'has', ips: ['203.0.113.10'] },
  'locations.countries': ['GB', 'FR'],
  'apps.scanners': { 'scanner@contoso.example|Authenticated SMTP': 'scanner' },
  'devices.laptops': 'mixed',
  'timing.avoid': 'Month end',
}

describe('bp-security questionnaire helpers', () => {
  it('keys list rows as the server does', () => {
    expect(rowsFor(q('apps.scanners'), snapshot).map((r) => r.key)).toEqual([
      'scanner@contoso.example|Authenticated SMTP',
    ])
    expect(rowsFor(q('people.accounts'), snapshot)).toHaveLength(3)
    expect(rowsFor(q('email.forwarding'), snapshot)).toEqual([])
    expect(rowsFor(q('admins.method'), snapshot)).toEqual([])
  })

  it('asks follow-up questions only when an answer needs them', () => {
    expect(questionShown(q('people.noPhone'), questions, { 'people.authenticator': ['yes'] })).toBe(false)
    expect(questionShown(q('people.noPhone'), questions, { 'people.authenticator': ['yes', 'some'] })).toBe(true)
    expect(questionShown(q('people.serviceAccounts'), questions, complete)).toBe(true)
    expect(questionShown(q('devices.unmanagedAllowed'), questions, complete)).toBe(true)
    const service = { 'people.accounts': { 'app@contoso.example': 'service' } }
    expect(questionShown(q('people.serviceAccounts'), questions, service)).toBe(true)
    const staffOnly = { 'people.accounts': { 'bob@contoso.example': 'person' } }
    expect(questionShown(q('people.serviceAccounts'), questions, staffOnly)).toBe(false)
    expect(questionShown(q('email.reportPhishAddress'), questions, { 'email.reportPhish': 'provider' })).toBe(false)
    expect(questionShown(q('email.reportPhishAddress'), questions, { 'email.reportPhish': 'internal' })).toBe(true)
  })

  it('flags questions not answered, new or asked differently, but not missing answers once signed off', () => {
    const data = {
      Status: 'draft',
      Problems: [{ question: 'a', text: 'Needs an answer.' }, { text: 'No question id' }],
      Basis: { label: 'round 2', changes: { added: [{ id: 'b' }], changed: [{ id: 'a' }], removed: [] } },
    }
    expect(flagsFor(data)).toEqual({
      a: [
        { kind: 'missing', text: 'Needs an answer.' },
        { kind: 'changed', text: 'Asked differently since round 2: check the answer' },
      ],
      b: [{ kind: 'new', text: 'New question since round 2' }],
    })
    expect(Object.keys(flagsFor({ ...data, Status: 'signedOff' })).sort()).toEqual(['a', 'b'])
    expect(flagsFor({ ...data, Status: 'signedOff' }).a).toHaveLength(1)
  })

  it('says what discovery found on computers and phones', () => {
    expect(devicesFound(undefined)).toMatch(/Run discovery/)
    expect(devicesFound({ windows: 0, mac: 0, iPhone: 0, android: 0, personalComputers: 1 })).toBe(
      'Discovery found no computers or phones managed in Intune. 1 personal computer is signed in to work.'
    )
    expect(
      devicesFound({ windows: 2, windowsCompliant: 1, mac: 1, iPhone: 3, android: 0, companyComputers: 2 })
    ).toBe(
      'Discovery found 2 Windows computers (1 compliant), 1 Mac, 3 iPhones or iPads and 0 Android devices managed in Intune; 2 computers are company-owned.'
    )
  })

  it('turns answers into form values and back unchanged', () => {
    expect(fromForm(questions, toForm(questions, complete, snapshot), snapshot)).toEqual(complete)
  })

  it('leaves empty answers out and keeps the form flat', () => {
    const values = toForm(questions, {}, snapshot)
    expect(Object.keys(values).every((k) => /^q\d+$/.test(k))).toBe(true)
    expect(fromForm(questions, values, snapshot)).toEqual({})
  })

  it('recognises accounts and keeps anyone else by name', () => {
    expect(optionPerson({ label: 'x', value: 'BOB@contoso.example' }, snapshot.users)).toEqual({
      displayName: 'Bob Staff',
      userPrincipalName: 'bob@contoso.example',
    })
    expect(optionPerson({ label: 'Example IT support', value: 'Example IT support' }, snapshot.users)).toEqual({
      displayName: 'Example IT support',
      userPrincipalName: '',
    })
    expect(safeKey('Bob.Staff@contoso.example')).toBe('m_bob_staff_contoso_example')
  })
})

describe('the live view', () => {
  it('shows the portal\'s answers and what is missing there, not CIPP\'s', () => {
    const d = liveData({ Questions: {}, Answers: { a: 1 }, Status: 'draft', Basis: { label: 'x' } }, { answers: { a: 2 }, answersStatus: 'signedOff', problems: [] })
    expect(d.Answers).toEqual({ a: 2 })
    expect(d.Status).toBe('signedOff')
    expect(d.Basis).toBeNull()
    expect(d.Live).toBeTruthy()
  })
})

describe('CippBpSecurityQuestionnaire', () => {
  const mutate = vi.fn()
  const setup = ({ tenant = 'contoso.example', saved = snapshot, data = {}, portal } = {}) => {
    useSettings.mockReturnValue({ currentTenant: tenant })
    const discovery = { isLoading: false, isError: false, data: { Snapshot: saved } }
    const other = { isLoading: false, isError: false, isSuccess: false, data: undefined }
    const questionnaire = {
      isLoading: false,
      isError: false,
      dataUpdatedAt: 1,
      refetch: vi.fn(),
      data: {
        Questions: questions,
        Status: 'new',
        Prefilled: true,
        SnapshotTakenAt: snapshot.takenAt,
        Answers: { 'devices.laptops': 'mixed', 'contacts.approver': complete['contacts.approver'] },
        Problems: [{ section: 'Your people', asked: 'Who should be your early adopters, trying each change before everyone else?', text: 'Needs an answer.' }],
        ...data,
      },
    }
    ApiGetCall.mockImplementation((opts) =>
      opts?.url === '/api/ListBpSecurityDiscovery'
        ? discovery
        : opts?.url === '/api/ListBpSecurityQuestionnaire'
          ? questionnaire
          : opts?.url === '/api/ListBpSecurityPortal' && portal
            ? { isLoading: false, isError: false, data: portal }
            : other
    )
    ApiPostCall.mockReturnValue({ mutate, isPending: false })
    renderWithProviders(<CippBpSecurityQuestionnaire />)
  }

  beforeEach(() => vi.clearAllMocks())

  it('asks for a tenant when all tenants are selected', () => {
    setup({ tenant: 'AllTenants' })
    expect(screen.getByText(/Pick a customer tenant/)).toBeInTheDocument()
  })

  it('needs discovery first', () => {
    setup({ saved: null })
    expect(screen.getByText(/Run discovery for this tenant first/)).toBeInTheDocument()
  })

  it('shows the pre-filled questions, the list rows and what still needs an answer', () => {
    setup()
    expect(screen.getByText('Questionnaire: contoso.example')).toBeInTheDocument()
    expect(screen.getByText(/Pre-filled from discovery/)).toBeInTheDocument()
    expect(screen.getByText('Your people')).toBeInTheDocument()
    expect(screen.getByLabelText(/Mostly company computers, some personal/)).toBeChecked()
    expect(screen.getAllByText('scanner@contoso.example').length).toBeGreaterThan(0)
    expect(screen.getByText(/Who should be your early adopters, trying each change before everyone else\? Needs an answer\./)).toBeInTheDocument()
  })

  it('saves the answers for the tenant', () => {
    setup()
    fireEvent.click(screen.getByRole('button', { name: 'Save answers' }))
    const [call] = mutate.mock.calls[0]
    expect(call.url).toBe('/api/ExecBpSecurityQuestionnaire')
    expect(call.data.tenantFilter).toBe('contoso.example')
    expect(call.data.Action).toBe('Save')
    expect(call.data.Answers['devices.laptops']).toBe('mixed')
    expect(call.data.Answers['contacts.approver'].userPrincipalName).toBe('alice@contoso.example')
  })

  it('records the sign-off only once the approver agreed', () => {
    setup()
    const button = screen.getByRole('button', { name: 'Record sign-off' })
    expect(button).toBeDisabled()
    fireEvent.click(screen.getByLabelText('Alice Admin agreed to this on the call'))
    fireEvent.click(button)
    const [call] = mutate.mock.calls[0]
    expect(call.data.Action).toBe('SignOff')
    expect(call.data.Approved).toBe(true)
  })

  it('says where copied answers came from and marks the questions that need a look', () => {
    setup({
      data: {
        Status: 'draft',
        Prefilled: false,
        Problems: [{ question: 'devices.laptops', section: 'Devices', asked: 'Laptops?', text: 'Needs an answer.' }],
        Basis: {
          source: 'portal',
          label: 'the customer portal',
          at: '2026-12-12T15:30:00Z',
          by: 'bob@contoso.example',
          signedOff: false,
          questionsVersion: '1.2.0',
          changes: {
            added: [],
            changed: [{ id: 'contacts.approver', text: 'Who signs off?' }],
            removed: [{ id: 'old.one', text: 'An old question' }],
          },
        },
      },
    })
    expect(screen.getByText(/These answers came from the customer portal: last saved by bob@contoso.example/)).toBeInTheDocument()
    expect(screen.getByText(/2 questions need a look/)).toBeInTheDocument()
    expect(screen.getByText('Not answered: Needs an answer.')).toBeInTheDocument()
    expect(screen.getByText('Asked differently since the customer portal: check the answer')).toBeInTheDocument()
    expect(screen.getByText(/No longer asked: An old question/)).toBeInTheDocument()
  })

  it('shows the support contact ticked when the answer has it, and saves it unticked', () => {
    const support = { displayName: 'Example IT support', userPrincipalName: 'support@partner.example' }
    const withSupport = JSON.parse(JSON.stringify(questions))
    withSupport.sections
      .flatMap((s) => s.questions)
      .find((q) => q.id === 'contacts.staffContact').suggestPerson = support
    setup({ data: { Questions: withSupport, Answers: { 'contacts.staffContact': [support] } } })
    const box = screen.getByRole('checkbox', { name: 'Example IT support (support@partner.example)' })
    expect(box).toBeChecked()
    fireEvent.click(box)
    expect(box).not.toBeChecked()
    fireEvent.click(screen.getByRole('button', { name: 'Save answers' }))
    expect(mutate.mock.calls[0][0].data.Answers['contacts.staffContact']).toBeUndefined()
  })

  it('follows the customer\'s answers on the portal live, read-only', () => {
    const engagement = {
      status: 'open',
      answersStatus: 'draft',
      revision: 3,
      savedAt: '2026-12-18T14:53:00Z',
      savedBy: 'Bob Staff',
      answers: { 'devices.laptops': 'personal' },
      problems: [{ question: 'people.pilot', section: 'Your people', asked: 'Who?', text: 'Needs an answer.' }],
    }
    setup({ portal: { Engagement: engagement, Invite: { status: 'open' } } })
    expect(screen.getByLabelText(/Mostly company computers, some personal/)).not.toBeDisabled()
    fireEvent.click(screen.getByRole('switch'))
    expect(screen.getByText(/Showing the customer's answers on the portal as they type/)).toBeInTheDocument()
    expect(screen.getByText(/Still to answer on the portal/)).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Save answers' })).not.toBeInTheDocument()
    expect(screen.getByLabelText(/Mostly company computers, some personal/)).toBeDisabled()
    const call = ApiGetCall.mock.calls.findLast(([o]) => o.url === '/api/ListBpSecurityPortal')
    expect(call[0].refetchInterval).toBe(10000)
  })

  it('has nothing to follow without an open portal invitation', () => {
    setup()
    expect(screen.queryByRole('switch')).not.toBeInTheDocument()
  })

  it('locks signed-off answers and offers to reopen them', () => {
    setup({
      data: {
        Status: 'signedOff',
        Prefilled: false,
        Problems: [],
        SignOff: { approver: { displayName: 'Alice Admin' }, at: '2026-12-09T10:00:00Z', recordedBy: 'tech@partner.example' },
      },
    })
    expect(screen.getByText(/Signed off by Alice Admin/)).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Save answers' })).not.toBeInTheDocument()
    expect(screen.getByLabelText(/Mostly company computers, some personal/)).toBeDisabled()
    fireEvent.click(screen.getByRole('button', { name: 'Reopen' }))
    expect(mutate.mock.calls[0][0].data).toEqual({ tenantFilter: 'contoso.example', Action: 'Reopen' })
  })
})

describe('the suggested staff contact', () => {
  const support = { displayName: 'Example IT support', userPrincipalName: 'support@partner.example' }
  const qs = {
    sections: [
      { id: 'contacts', questions: [{ id: 'contacts.staffContact', type: 'people', suggestPerson: support }] },
    ],
  }
  const bob = { displayName: 'Bob Staff', userPrincipalName: 'bob@contoso.example' }
  const snap = { users: [bob] }

  it('is a tick box next to the people picked', () => {
    const form = toForm(qs, { 'contacts.staffContact': [support, bob] }, snap)
    expect(form.q0.suggested).toBe(true)
    expect(form.q0.people.map((o) => o.value)).toEqual(['bob@contoso.example'])
    expect(fromForm(qs, form, snap)['contacts.staffContact']).toEqual([support, bob])
  })

  it('can be unticked, leaving only people in the business', () => {
    const form = toForm(qs, { 'contacts.staffContact': [support, bob] }, snap)
    expect(fromForm(qs, { q0: { ...form.q0, suggested: false } }, snap)['contacts.staffContact']).toEqual([bob])
    expect(fromForm(qs, { q0: { suggested: false, people: [] } }, snap)['contacts.staffContact']).toBeUndefined()
  })
})
