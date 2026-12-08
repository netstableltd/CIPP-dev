import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, fireEvent } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import {
  CippBpSecuritySetup,
  settingProblem,
  templatesToLoad,
} from '../../../src/addons/bp-security/CippBpSecuritySetup'
import { ApiGetCall, ApiPostCall } from '../../../src/api/ApiCall'

vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: vi.fn(),
  ApiPostCall: vi.fn(),
}))

const Definitions = {
  supportMailbox: { label: 'Support mailbox', type: 'email', required: true },
  ateraLead: { label: 'Lead technician', type: 'email', required: false },
}

const load = (templates, settings = { Saved: false, Missing: ['supportMailbox'] }) =>
  ApiGetCall.mockReturnValue({
    isLoading: false,
    isError: false,
    dataUpdatedAt: 1,
    data: {
      Versions: { Baseline: '1.0.0', Questions: '1.0.0' },
      Settings: settings,
      Definitions,
      Templates: templates,
    },
  })

const template = (Name, Status, Kind = 'ConditionalAccess') => ({
  Name,
  Status,
  Kind,
  TemplateId: `${Name}-id`,
})

let mutate
beforeEach(() => {
  vi.clearAllMocks()
  mutate = vi.fn()
  ApiPostCall.mockReturnValue({ mutate, isPending: false, isError: false, data: undefined })
})

describe('bp-security helpers', () => {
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

  it('needs the required settings and real email addresses', () => {
    expect(settingProblem(Definitions, {})).toBe('Support mailbox is needed.')
    expect(settingProblem(Definitions, { supportMailbox: 'x' })).toBe(
      'Support mailbox must be an email address.'
    )
    expect(settingProblem(Definitions, { supportMailbox: 'help@example.com' })).toBeNull()
  })
})

describe('CippBpSecuritySetup', () => {
  it('lists the templates and loads the ones that need it', () => {
    load([template('NS-BP CA01', 'Missing'), template('NS-BP Pilot', 'UpToDate', 'Group')])
    renderWithProviders(<CippBpSecuritySetup />)
    expect(screen.getByText('Not loaded')).toBeInTheDocument()
    expect(screen.getByText('Loaded')).toBeInTheDocument()
    expect(screen.getByText(/Some settings are still needed: Support mailbox/)).toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Load 1 template' }))
    expect(mutate).toHaveBeenCalledWith({
      url: '/api/ExecBpSecuritySetup',
      data: { Action: 'InstallTemplates' },
    })
  })

  it('has nothing to load when every template is loaded', () => {
    load([template('NS-BP CA01', 'UpToDate')])
    renderWithProviders(<CippBpSecuritySetup />)
    expect(screen.getByRole('button', { name: 'All templates loaded' })).toBeDisabled()
  })

  it('saves the settings once they are valid', () => {
    load([template('NS-BP CA01', 'UpToDate')])
    renderWithProviders(<CippBpSecuritySetup />)
    const save = screen.getByRole('button', { name: 'Save settings' })
    expect(save).toBeDisabled()
    fireEvent.change(screen.getByLabelText(/Support mailbox/), {
      target: { value: 'help@example.com' },
    })
    fireEvent.click(save)
    expect(mutate).toHaveBeenCalledWith({
      url: '/api/ExecBpSecuritySetup',
      data: { Action: 'SaveSettings', Settings: { supportMailbox: 'help@example.com', ateraLead: '' } },
    })
  })
})
