import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, fireEvent } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import {
  CippBpSecurityRollout,
  stageStatus,
  stageText,
} from '../../../src/addons/bp-security/CippBpSecurityRollout'
import { ApiGetCall, ApiPostCall } from '../../../src/api/ApiCall'
import { useSettings } from '../../../src/hooks/use-settings'

vi.mock('../../../src/api/ApiCall', () => ({ ApiGetCall: vi.fn(), ApiPostCall: vi.fn() }))
vi.mock('../../../src/hooks/use-settings', () => ({ useSettings: vi.fn() }))
vi.mock('../../../src/components/CippComponents/CippApiResults', () => ({ CippApiResults: () => null }))

const mutate = vi.fn()
const stages = [
  { stage: 1, name: 'Build: everything in report-only', who: 'Nobody is blocked yet.', on: [], off: [], counts: { policies: 9, standards: 30, intune: 2 } },
  { stage: 2, name: 'Wave 1', who: 'Admins', on: ['EX-BP CA03 Block legacy authentication'], off: [] },
  { stage: 3, name: 'Wave 2: everyone', who: 'Everyone', on: ['EX-BP CA01 Require MFA'], off: ['EX-BP CA01 Require MFA (early adopters)'] },
]
const show = (data) => {
  ApiGetCall.mockReturnValue({ isLoading: false, isError: false, data })
  return renderWithProviders(<CippBpSecurityRollout />)
}

describe('rollout stages', () => {
  it('says where each stage stands', () => {
    expect(stageStatus(1, null)).toBe('planned')
    expect(stageStatus(1, 2)).toBe('done')
    expect(stageStatus(2, 2)).toBe('current')
    expect(stageStatus(3, 2)).toBe('next')
    expect(stageStatus(4, 2)).toBe('later')
  })
  it('says what a stage does', () => {
    expect(stageText(stages[0])).toMatch(/Creates 9 sign-in policies in report-only, 30 standards and 2 Intune/)
    expect(stageText(stages[2])).toBe('Switches on: EX-BP CA01 Require MFA. Switches off: EX-BP CA01 Require MFA (early adopters).')
  })
})

describe('CippBpSecurityRollout', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    useSettings.mockReturnValue({ currentTenant: 'contoso.example' })
    ApiPostCall.mockReturnValue({ mutate, isPending: false })
  })

  it('shows what stops Apply', () => {
    show({ Blockers: ['The answers need signing off first.'], Preview: null })
    expect(screen.getByText('The answers need signing off first.')).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Apply' })).toBeDisabled()
  })

  it('asks before applying, then sends Confirm', () => {
    show({ Blockers: [], Preview: { stages, policies: [{}, {}], groups: [{}], warnings: [] }, Rollout: null, Tasks: [] })
    expect(screen.getByText(/Not applied yet/)).toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Apply' }))
    expect(mutate).not.toHaveBeenCalled()
    expect(screen.getByText(/This changes the customer/)).toBeInTheDocument()
    fireEvent.click(screen.getAllByRole('button', { name: 'Apply' }).at(-1))
    expect(mutate).toHaveBeenCalledWith({
      url: '/api/ExecBpSecurityRollout',
      data: { tenantFilter: 'contoso.example', Action: 'Apply', Confirm: true },
    })
  })

  it('once applied, offers the impact check and the next wave, and raises tickets by stage', () => {
    show({
      Blockers: [],
      Rollout: { appliedAt: '2026-12-17T10:00:00Z', appliedBy: 'tech@partner.example', stages },
      BaselineFound: true,
      Stage: 1,
      StageCount: 3,
      Changed: false,
      Atera: { id: '42', name: 'Contoso Ltd' },
      Tasks: [
        { id: 'stage-build', stage: 'build', title: 'M365 security: Build in report-only', estimateMinutes: 60, ticketId: '1001' },
        { id: 'stage-wave1', stage: 'enforce', title: 'M365 security: Enforce wave 1', estimateMinutes: 20 },
      ],
    })
    expect(screen.getByText(/Stage 1 of 3: Build/)).toBeInTheDocument()
    expect(screen.getByText('#1001')).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Raise Build tickets' })).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: 'Raise Switch on tickets' }))
    expect(mutate).toHaveBeenLastCalledWith({
      url: '/api/ExecBpSecurityRollout',
      data: { tenantFilter: 'contoso.example', Action: 'Tickets', Stage: 'enforce' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Check who Wave 1 would block' }))
    expect(mutate).toHaveBeenCalledWith({
      url: '/api/ExecBpSecurityRollout',
      data: { tenantFilter: 'contoso.example', Action: 'Impact' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Move to Wave 1' }))
    expect(screen.getByText(/You haven't checked who this would block/)).toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Switch on' }))
    expect(mutate).toHaveBeenLastCalledWith({
      url: '/api/ExecBpSecurityRollout',
      data: { tenantFilter: 'contoso.example', Action: 'Next', Confirm: true },
    })
  })
})
