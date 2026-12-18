import { useMemo } from 'react'
import {
  Alert,
  Card,
  CardContent,
  CardHeader,
  Divider,
  Skeleton,
  Stack,
  Typography,
} from '@mui/material'
import { ApiGetCall } from '../../api/ApiCall'
import { CippDataTable } from '../../components/CippTable/CippDataTable'
import { useSettings } from '../../hooks/use-settings'
import { when } from './CippBpSecurityDiscovery'

const yes = (v) => (v ? 'Yes' : 'No')
const why = (because) => (because ?? []).join('; ')
const assignLabel = { allDevices: 'All devices', allUsers: 'All users' }
const stageLabel = {
  invite: '1 Invite',
  review: '2 Review',
  build: '3 Build',
  impact: '4 Impact check',
  enforce: '5 Switch on',
  handover: '6 Hand over',
}
const setting = (v) => (v === null || v === undefined ? '' : typeof v === 'object' ? JSON.stringify(v) : String(v))
const person = (p) => (p?.userPrincipalName ? `${p.displayName} (${p.userPrincipalName})` : (p?.displayName ?? ''))

/** The plan as table rows, one list per table. */
export const planTables = (plan) => ({
  conditionalAccess: (plan?.conditionalAccess ?? []).map((c) => ({
    Policy: c.name,
    Included: yes(c.deploy),
    Variant: c.variant ?? '',
    'Switched on in': c.deploy ? `Wave ${c.enforceWave}` : '',
    Why: why(c.because),
  })),
  groups: (plan?.groups ?? []).map((g) => ({
    Group: g.name,
    Members: (g.members ?? []).map(person).join(', '),
    Notes: (g.notes ?? []).join(' '),
    'Used for': g.purpose,
  })),
  locations: (plan?.namedLocations ?? []).map((l) => ({
    Location: l.name,
    Made: yes(l.create),
    Values: (l.values ?? []).join(', '),
    Note: l.note ?? '',
  })),
  variables: (plan?.variables ?? []).map((v) => ({
    Variable: `%${v.name}%`,
    Value: v.value,
    Why: v.because ?? '',
  })),
  intune: (plan?.intune ?? []).map((i) => ({
    Template: i.name,
    Included: yes(i.deploy),
    'Assigned to': assignLabel[i.assign] ?? i.assign,
    Why: why(i.because),
  })),
  standards: (plan?.standards ?? []).map((s) => ({
    Standard: s.name,
    Included: yes(s.deploy),
    Settings: Object.entries(s.settings ?? {})
      .map(([k, v]) => `${k}: ${setting(v)}`)
      .join(', '),
    Why: [why(s.because), s.note].filter(Boolean).join(' '),
  })),
  tickets: (plan?.tasks ?? []).map((t) => ({
    Stage: stageLabel[t.stage] ?? t.stage,
    Ticket: t.title,
    Priority: t.priority,
    'Assigned to': t.assignee || 'Unassigned',
    Minutes: t.estimateMinutes,
    About: (t.items ?? []).join('; '),
    Why: t.always ? 'Every customer' : why(t.because),
  })),
  existing: (plan?.takesOver?.conditionalAccess ?? []).map((p) => ({
    Policy: p.displayName,
    State: p.state,
  })),
  engagement: Object.values(plan?.engagement ?? {}).map((e) => ({
    Question: e.asked,
    Answer: e.answer,
  })),
})

/** One line saying what the plan adds up to. */
export const planSummary = (plan) => {
  const count = (list) => (list ?? []).filter((x) => x.deploy).length
  const hours = Math.round(((plan?.tickets?.minutes ?? 0) / 60) * 10) / 10
  return (
    `${plan?.baseline?.name}: ${count(plan?.conditionalAccess)} Conditional Access policies, ` +
    `${count(plan?.intune)} Intune templates, ${count(plan?.standards)} standards, ` +
    `${(plan?.groups ?? []).length} groups and ${plan?.tickets?.count ?? 0} tickets (about ${hours} hours).`
  )
}

const Table = ({ title, rows, columns, empty }) =>
  rows.length ? (
    <CippDataTable title={title} data={rows} simpleColumns={columns} />
  ) : (
    <Typography variant="body2" color="text.secondary">
      {title}: {empty}
    </Typography>
  )

const Plan = ({ data }) => {
  const plan = data.Plan
  // Stable arrays: CippDataTable resyncs whenever the data it is given changes identity.
  const tables = useMemo(() => planTables(plan), [plan])
  const problems = data.Problems ?? []
  const signedOff = data.Status === 'signedOff'
  return (
    <Stack spacing={2}>
      {signedOff ? (
        <Alert severity="success">
          From the answers signed off by {data.SignOff?.approver?.displayName} on {when(data.SignOff?.at)}.
        </Alert>
      ) : (
        <Alert severity="warning">
          From draft answers saved {when(data.SavedAt)}. The plan can still change until they&apos;re signed
          off.
        </Alert>
      )}
      {problems.length > 0 && (
        <Alert severity="warning">
          {problems.length} {problems.length === 1 ? 'thing still needs' : 'things still need'} sorting on the
          Questionnaire tab, so parts of this plan may be missing.
        </Alert>
      )}
      {(plan.warnings ?? []).map((w) => (
        <Alert key={w} severity="info">
          {w}
        </Alert>
      ))}
      <Typography variant="body1">{planSummary(plan)}</Typography>
      <Typography variant="body2" color="text.secondary">
        Nothing has been created here. The Rollout tab applies it: one CIPP baseline for this tenant, with every
        policy in report-only first, then switched on in waves.
        {plan.takesOver?.securityDefaults ? ' Security defaults are on and are switched off when the policies take over.' : ''}
      </Typography>

      <Typography variant="h6">Sign-in rules</Typography>
      <Table
        title="Conditional Access"
        rows={tables.conditionalAccess}
        columns={['Policy', 'Included', 'Variant', 'Switched on in', 'Why']}
        empty="none"
      />
      <Typography variant="body2" color="text.secondary">
        {(plan.baseline?.waves ?? []).map((w) => `Wave ${w.wave}: ${w.who}.`).join(' ')}
      </Typography>
      <Table
        title="Policies already in the tenant"
        rows={tables.existing}
        columns={['Policy', 'State']}
        empty="none"
      />
      <Table title="Groups" rows={tables.groups} columns={['Group', 'Members', 'Notes', 'Used for']} empty="none" />
      <Table
        title="Named locations"
        rows={tables.locations}
        columns={['Location', 'Made', 'Values', 'Note']}
        empty="none"
      />
      <Table
        title="Custom variables for this tenant"
        rows={tables.variables}
        columns={['Variable', 'Value', 'Why']}
        empty="none"
      />

      <Typography variant="h6">Devices and settings</Typography>
      <Table
        title="Intune templates"
        rows={tables.intune}
        columns={['Template', 'Included', 'Assigned to', 'Why']}
        empty="none"
      />
      <Table
        title="Standards"
        rows={tables.standards}
        columns={['Standard', 'Included', 'Settings', 'Why']}
        empty="none"
      />

      <Typography variant="h6">Tickets</Typography>
      <Typography variant="body2" color="text.secondary">
        Raised on the customer in Atera when each stage starts
        {plan.tickets?.endUser ? `, with ${person(plan.tickets.endUser)} as the contact` : ''}.
      </Typography>
      <Table
        title="Tickets"
        rows={tables.tickets}
        columns={['Stage', 'Ticket', 'Priority', 'Assigned to', 'Minutes', 'About', 'Why']}
        empty="none"
      />
      <Table
        title="Engagement details"
        rows={tables.engagement}
        columns={['Question', 'Answer']}
        empty="none"
      />
    </Stack>
  )
}

/**
 * Community Additions > Business Premium security (add-on bp-security): the plan for the tenant picked at the
 * top of CIPP, worked out from its questionnaire answers. A preview: nothing is created or changed.
 */
export const CippBpSecurityPlan = () => {
  const tenant = useSettings()?.currentTenant
  const single = !!tenant && tenant !== 'AllTenants'
  const plan = ApiGetCall({
    url: '/api/ListBpSecurityPlan',
    data: { tenantFilter: tenant },
    queryKey: `BpSecurityPlan-${tenant}`,
    waiting: single,
    // Always reload when the tab opens: sign-off, copying answers in and loading templates all change it.
    staleTime: 0,
  })
  const data = plan.data

  return (
    <Card>
      <CardHeader title={single ? `Plan: ${tenant}` : 'Plan'} />
      <Divider />
      <CardContent>
        {!single ? (
          <Alert severity="info">Pick a customer tenant at the top of CIPP to see its plan.</Alert>
        ) : plan.isLoading ? (
          <Skeleton variant="rounded" height={200} />
        ) : plan.isError ? (
          <Alert severity="error">The plan couldn&apos;t be worked out.</Alert>
        ) : !data?.Plan ? (
          <Alert severity="info">
            {data?.HasSnapshot
              ? 'Save answers on the Questionnaire tab to see the plan.'
              : 'Run discovery, then fill in the questionnaire, to see the plan.'}
          </Alert>
        ) : (
          <Plan data={data} />
        )}
      </CardContent>
    </Card>
  )
}
