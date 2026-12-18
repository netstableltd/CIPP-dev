import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, fireEvent } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import { CippBpSecurityHistory, howSigned } from '../../../src/addons/bp-security/CippBpSecurityHistory'
import { ApiGetCall, ApiPostCall } from '../../../src/api/ApiCall'
import { useSettings } from '../../../src/hooks/use-settings'

vi.mock('../../../src/api/ApiCall', () => ({ ApiGetCall: vi.fn(), ApiPostCall: vi.fn() }))
vi.mock('../../../src/hooks/use-settings', () => ({ useSettings: vi.fn() }))
vi.mock('../../../src/components/CippComponents/CippApiResults', () => ({ CippApiResults: () => null }))

const mutate = vi.fn()
const round = (n, version) => ({
  round: n,
  signedOffAt: `2026-12-0${n}T10:00:00Z`,
  questionsVersion: version,
  approver: { displayName: 'Alice Admin', userPrincipalName: 'alice@contoso.example' },
  recordedBy: n === 2 ? 'Customer portal' : 'tech@partner.example',
  how: 'Agreed with us on a call; recorded in CIPP',
})
const show = (data) => {
  ApiGetCall.mockReturnValue({ isLoading: false, isError: false, data })
  return renderWithProviders(<CippBpSecurityHistory />)
}

describe('CippBpSecurityHistory', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    useSettings.mockReturnValue({ currentTenant: 'contoso.example' })
    ApiPostCall.mockReturnValue({ mutate, isPending: false })
  })

  it('says how each round was signed off', () => {
    expect(howSigned({ recordedBy: 'Customer portal' })).toBe('In the customer portal')
    expect(howSigned({ how: 'on a call' })).toBe('With us (on a call)')
  })

  it('lists rounds and says nothing needs asking again when up to date', () => {
    show({
      QuestionsVersion: '1.3.0',
      Rounds: [round(2, '1.3.0'), round(1, '1.2.0')],
      NeedsNewRound: false,
      Current: { status: 'signedOff' },
    })
    expect(screen.getByText(/is up to\s+date with today/)).toBeInTheDocument()
    expect(screen.getByText('1.2.0')).toBeInTheDocument()
    expect(screen.getByText('In the customer portal')).toBeInTheDocument()
  })

  it('names the new questions and starts a new round', () => {
    show({
      QuestionsVersion: '1.4.0',
      Rounds: [round(1, '1.3.0')],
      NeedsNewRound: true,
      Changes: { Count: 1, added: [{ id: 'x.new', text: 'A brand new question' }], changed: [], removed: [] },
      Current: { status: 'signedOff', portal: 'closed' },
    })
    expect(screen.getByText(/1 question has changed: ask the customer again/)).toBeInTheDocument()
    expect(screen.getByText('A brand new question')).toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Start a new round' }))
    expect(mutate).toHaveBeenCalledWith({
      url: '/api/ExecBpSecurityHistory',
      data: { tenantFilter: 'contoso.example', Action: 'StartRound' },
    })
  })

  it('loads an earlier round into the questionnaire after a confirm', () => {
    show({
      QuestionsVersion: '1.4.0',
      Rounds: [{ ...round(2, '1.3.0'), canLoad: true }, { ...round(1, '1.2.0'), canLoad: false }],
      NeedsNewRound: false,
      Current: { status: 'draft' },
    })
    const buttons = screen.getAllByRole('button', { name: 'Load into questionnaire' })
    expect(buttons).toHaveLength(1)
    fireEvent.click(buttons[0])
    expect(mutate).not.toHaveBeenCalled()
    expect(screen.getByText(/The draft there now is lost/)).toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Load' }))
    expect(mutate.mock.calls[0][0]).toEqual({
      url: '/api/ExecBpSecurityHistory',
      data: { tenantFilter: 'contoso.example', Action: 'Load', Round: 2, Confirm: true },
    })
  })

  it('cannot start a round while one is under way', () => {
    show({ QuestionsVersion: '1.3.0', Rounds: [], NeedsNewRound: false, Current: { status: 'draft' } })
    expect(screen.getByText(/No round signed off yet/)).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Start a new round' })).toBeDisabled()
  })
})
