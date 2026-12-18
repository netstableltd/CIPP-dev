import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, fireEvent, waitFor } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import {
  CippBpSecuritySetup,
  fillPortalIds,
  saveRequest,
  settingRules,
  templateRows,
  templatesToLoad,
  variableRules,
} from '../../../src/addons/bp-security/CippBpSecuritySetup'
import { ApiGetCall, ApiPostCall } from '../../../src/api/ApiCall'

vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: vi.fn(),
  ApiPostCall: vi.fn(),
}))

let tableProps
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: (props) => {
    tableProps = props
    return <div>{props.title}</div>
  },
}))

const variable = (Name, Label, Value, extra = {}) => ({
  Name,
  Label,
  Value,
  Required: true,
  Description: `${Name} description`,
  Suggested: '',
  ...extra,
})

const shortName = (Value) =>
  variable('BP_ShortName', 'Short name', Value, {
    Pattern: '^[A-Za-z0-9]{2,6}$',
    PatternMessage: 'must be 2 to 6 letters or numbers',
  })

const Definitions = {
  supportMailbox: { label: 'Support mailbox', type: 'email', required: true },
  leadTechnician: { label: 'Lead technician', type: 'email', required: false },
}

const template = (Name, Status, Kind = 'ConditionalAccess') => ({
  Name,
  Status,
  Kind,
  TemplateId: `${Name}-id`,
})

// One response object per test: CippDataTable and the form must see stable data.
const load = (templates, extra = {}) => {
  const response = {
    isLoading: false,
    isError: false,
    isFetching: false,
    dataUpdatedAt: 1,
    data: {
      Versions: { Baseline: '1.0.0', Questions: '1.0.0' },
      Variables: [
        variable('BP_BusinessName', 'Your business name', 'Example IT'),
        shortName('EX'),
      ],
      Ready: true,
      Problems: [],
      Prefix: 'EX-BP',
      Settings: {
        Saved: true,
        Missing: [],
        supportMailbox: 'help@example.com',
        leadTechnician: '',
      },
      Definitions,
      Templates: templates,
      ...extra,
    },
  }
  ApiGetCall.mockReturnValue(response)
}

let mutate
beforeEach(() => {
  vi.clearAllMocks()
  tableProps = undefined
  mutate = vi.fn()
  ApiPostCall.mockReturnValue({
    mutate,
    isPending: false,
    isError: false,
    data: undefined,
  })
})

describe('bp-security helpers', () => {
  it('fills in only the portal app IDs the portal gave', () => {
    const setValue = vi.fn()
    fillPortalIds({ setValue }, { portalSignInAppId: 'aaaaaaaa-0000-0000-0000-000000000001', portalApiAppId: null })
    expect(setValue).toHaveBeenCalledTimes(1)
    expect(setValue).toHaveBeenCalledWith('settings.portalSignInAppId', 'aaaaaaaa-0000-0000-0000-000000000001', { shouldDirty: true, shouldValidate: true })
  })
  it('counts missing and out-of-date templates as needing loading', () => {
    expect(
      templatesToLoad([
        template('a', 'Missing'),
        template('b', 'Outdated'),
        template('c', 'UpToDate'),
        template('d', 'Conflict'),
      ])
    ).toBe(2)
  })

  it('turns templates into table rows people can read', () => {
    expect(templateRows([template('EX-BP CA01', 'UpToDate')])).toEqual([
      {
        Template: 'EX-BP CA01',
        Type: 'Conditional Access',
        State: 'Loaded',
        Problem: '',
      },
    ])
  })

  it('builds form rules from the variable and setting definitions', () => {
    const rules = variableRules(shortName(''))
    expect(rules.required).toBe('Short name is needed.')
    expect(rules.pattern.value.test('NS')).toBe(true)
    expect(rules.pattern.value.test('NS-1')).toBe(false)
    expect(rules.pattern.message).toBe(
      'Short name must be 2 to 6 letters or numbers.'
    )
    expect(settingRules(Definitions.leadTechnician)).toEqual({
      pattern: {
        value: expect.any(RegExp),
        message: 'Lead technician must be an email address.',
      },
    })
  })

  it('saves only the variables that changed, through CIPP for all tenants', () => {
    const vars = [
      variable('BP_BusinessName', 'Business', 'Example IT'),
      shortName('EX'),
    ]
    const request = saveRequest(vars, {
      vars: { BP_BusinessName: 'Example IT', BP_ShortName: ' NS ' },
      settings: { supportMailbox: 'help@example.com' },
    })
    expect(request.data).toEqual({
      Action: 'SaveSettings',
      Settings: { supportMailbox: 'help@example.com' },
    })
    expect(request.followUps).toEqual([
      {
        url: '/api/ExecCippReplacemap',
        data: {
          Action: 'AddEdit',
          tenantId: 'AllTenants',
          RowKey: 'BP_ShortName',
          Value: 'NS',
          Description: 'BP_ShortName description',
          VariableType: 'string',
        },
      },
    ])
  })
})

describe('CippBpSecuritySetup', () => {
  it('lists the templates under the prefix and loads the ones that need it', () => {
    load([
      template('EX-BP CA01', 'Missing'),
      template('EX-BP Pilot', 'UpToDate', 'Group'),
    ])
    renderWithProviders(<CippBpSecuritySetup />)
    expect(screen.getByText('EX-BP templates in CIPP')).toBeInTheDocument()
    expect(tableProps.data.map((r) => r.State)).toEqual([
      'Not loaded',
      'Loaded',
    ])
    fireEvent.click(screen.getByRole('button', { name: 'Load 1 template' }))
    expect(mutate).toHaveBeenCalledWith({
      url: '/api/ExecBpSecuritySetup',
      data: { Action: 'InstallTemplates' },
    })
  })

  it('has nothing to load when every template is loaded', () => {
    load([template('EX-BP CA01', 'UpToDate')])
    renderWithProviders(<CippBpSecuritySetup />)
    expect(
      screen.getByRole('button', { name: 'All templates loaded' })
    ).toBeDisabled()
  })

  it('loads nothing until the variables are set, and says why', () => {
    load([template('%BP_ShortName%-BP CA01', 'Missing')], {
      Ready: false,
      Prefix: '%BP_ShortName%-BP',
      Problems: ['Short name (%BP_ShortName%) is not set.'],
    })
    renderWithProviders(<CippBpSecuritySetup />)
    expect(
      screen.getByRole('button', { name: 'Load 1 template' })
    ).toBeDisabled()
    expect(
      screen.getByText(/Short name \(%BP_ShortName%\) is not set/)
    ).toBeInTheDocument()
  })

  it('suggests the partner tenant name as the business name', () => {
    load([template('%BP_ShortName%-BP CA01', 'Missing')], {
      Ready: false,
      Variables: [
        variable('BP_BusinessName', 'Your business name', '', {
          Suggested: 'Example Partner Ltd',
        }),
        shortName(''),
      ],
    })
    renderWithProviders(<CippBpSecuritySetup />)
    expect(
      screen.getByRole('textbox', { name: /Your business name/ })
    ).toHaveValue('Example Partner Ltd')
  })

  it('saves the settings and the changed variable', async () => {
    load([template('EX-BP CA01', 'UpToDate')])
    renderWithProviders(<CippBpSecuritySetup />)
    fireEvent.change(screen.getByRole('textbox', { name: /Short name/ }), {
      target: { value: 'NS' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Save settings' }))
    await waitFor(() => expect(mutate).toHaveBeenCalled())
    const sent = mutate.mock.calls[0][0]
    expect(sent.data.Settings.supportMailbox).toBe('help@example.com')
    expect(sent.followUps.map((f) => [f.data.RowKey, f.data.Value])).toEqual([
      ['BP_ShortName', 'NS'],
    ])
  })

  it("doesn't save a short name CIPP couldn't use", async () => {
    load([template('EX-BP CA01', 'UpToDate')])
    renderWithProviders(<CippBpSecuritySetup />)
    fireEvent.change(screen.getByRole('textbox', { name: /Short name/ }), {
      target: { value: 'NS-1' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Save settings' }))
    expect(
      await screen.findByText('Short name must be 2 to 6 letters or numbers.')
    ).toBeInTheDocument()
    expect(mutate).not.toHaveBeenCalled()
  })
})
