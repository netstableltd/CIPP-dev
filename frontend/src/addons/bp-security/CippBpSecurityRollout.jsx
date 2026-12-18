import { useState } from 'react'
import {
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
  Chip,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  Divider,
  Skeleton,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableRow,
  Typography,
} from '@mui/material'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import { CippApiResults } from '../../components/CippComponents/CippApiResults'
import { useSettings } from '../../hooks/use-settings'
import { when } from './CippBpSecurityDiscovery'

const ticketStages = ['invite', 'review', 'build', 'impact', 'enforce', 'handover']
const stageWords = {
  invite: 'Invite',
  review: 'Review',
  build: 'Build',
  impact: 'Check impact',
  enforce: 'Switch on',
  handover: 'Hand over',
}

/** Where each stage stands, given the tenant's current stage (null before Apply). */
export const stageStatus = (stage, current) =>
  current == null ? 'planned' : stage < current ? 'done' : stage === current ? 'current' : stage === current + 1 ? 'next' : 'later'

const statusChip = {
  done: <Chip size="small" color="success" label="Done" />,
  current: <Chip size="small" color="primary" label="Now" />,
  next: <Chip size="small" variant="outlined" label="Next" />,
  later: null,
  planned: null,
}

/** What a stage does, in a sentence. */
export const stageText = (s) => {
  const on = s.on ?? []
  const off = s.off ?? []
  if (s.stage === 1) {
    const c = s.counts ?? {}
    return `Creates ${c.policies ?? 0} sign-in policies in report-only, ${c.standards ?? 0} standards and ${c.intune ?? 0} Intune policies. Nobody is blocked yet.`
  }
  return [on.length ? `Switches on: ${on.join(', ')}.` : 'Switches nothing on.', off.length ? `Switches off: ${off.join(', ')}.` : '']
    .filter(Boolean)
    .join(' ')
}

const Confirm = ({ open, title, children, button, busy, onClose, onConfirm }) => (
  <Dialog open={open} onClose={onClose} maxWidth="sm" fullWidth>
    <DialogTitle>{title}</DialogTitle>
    <DialogContent>
      <Stack spacing={1}>{children}</Stack>
    </DialogContent>
    <DialogActions>
      <Button onClick={onClose}>Cancel</Button>
      <Button variant="contained" color="warning" disabled={busy} onClick={onConfirm}>
        {button}
      </Button>
    </DialogActions>
  </Dialog>
)

const Impact = ({ result }) => {
  const impact = result?.Impact
  if (!impact) return null
  const rows = (impact.policies ?? []).flatMap((p) => (p.people ?? []).map((x) => ({ ...x, policy: p.name })))
  return (
    <Stack spacing={1}>
      {impact.truncated && (
        <Alert severity="info">Only the most recent {impact.signIns} sign-ins were read.</Alert>
      )}
      {rows.length === 0 ? (
        <Typography variant="body2">Nobody would have been blocked or asked for more.</Typography>
      ) : (
        <Table size="small">
          <TableHead>
            <TableRow>
              <TableCell>Person</TableCell>
              <TableCell>App</TableCell>
              <TableCell>Policy</TableCell>
              <TableCell>Would be blocked</TableCell>
              <TableCell>Asked for more</TableCell>
              <TableCell>Last</TableCell>
            </TableRow>
          </TableHead>
          <TableBody>
            {rows.map((r) => (
              <TableRow key={`${r.policy}|${r.userPrincipalName}|${r.app}`}>
                <TableCell>{r.displayName || r.userPrincipalName}</TableCell>
                <TableCell>{r.app}</TableCell>
                <TableCell>{r.policy}</TableCell>
                <TableCell>{r.blocked}</TableCell>
                <TableCell>{r.interrupted}</TableCell>
                <TableCell>{when(r.last)}</TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      )}
    </Stack>
  )
}

/**
 * Rollout tab: applies the plan to the tenant as a CIPP baseline (everything in report-only first), checks who
 * each wave would block, moves the tenant wave by wave, and raises the plan's tasks as Atera tickets.
 */
export const CippBpSecurityRollout = () => {
  const tenant = useSettings()?.currentTenant
  const single = !!tenant && tenant !== 'AllTenants'
  const queryKey = `BpSecurityRollout-${tenant}`
  const rollout = ApiGetCall({
    url: '/api/ListBpSecurityRollout',
    data: { tenantFilter: tenant },
    queryKey,
    waiting: single,
    // Always reload when the tab opens: sign-off, copying answers in and loading templates all change it.
    staleTime: 0,
  })
  const action = ApiPostCall({ relatedQueryKeys: [queryKey] })
  const impact = ApiPostCall({})
  const [ask, setAsk] = useState(null)
  const d = rollout.data
  const applied = d?.Rollout
  const stages = (applied ? applied.stages : d?.Preview?.stages) ?? []
  const current = applied && d?.BaselineFound ? d.Stage : null
  const next = stages.find((s) => s.stage === (current ?? 0) + 1)
  const run = (Action, extra = {}) => {
    setAsk(null)
    action.mutate({ url: '/api/ExecBpSecurityRollout', data: { tenantFilter: tenant, Action, ...extra } })
  }
  const impactResult = impact.data?.data
  const tasks = d?.Tasks ?? []

  return (
    <Card>
      <CardHeader title={single ? `Rollout: ${tenant}` : 'Rollout'} />
      <Divider />
      <CardContent>
        {!single ? (
          <Alert severity="info">Pick a customer tenant at the top of CIPP to roll out its plan.</Alert>
        ) : rollout.isLoading ? (
          <Skeleton variant="rounded" height={200} />
        ) : rollout.isError ? (
          <Alert
            severity="error"
            action={
              <Button color="inherit" size="small" onClick={() => rollout.refetch()}>
                Try again
              </Button>
            }
          >
            {rollout.error?.response?.data?.Results ?? "The rollout couldn't be loaded."}
          </Alert>
        ) : (
          <Stack spacing={2}>
            <Typography variant="body2" color="text.secondary">
              Apply builds the plan in the customer&apos;s tenant as a CIPP baseline: every sign-in policy starts in
              report-only, so nobody is blocked. Then you switch the policies on wave by wave, after checking who
              each wave would have blocked.
            </Typography>

            {(d?.Blockers ?? []).map((b) => (
              <Alert key={b} severity="warning">
                {b}
              </Alert>
            ))}
            {applied && !d?.BaselineFound && (
              <Alert severity="error">
                The baseline this tenant was applied with is no longer in CIPP. Apply again to make it.
              </Alert>
            )}
            {applied ? (
              <Alert severity={d?.Changed ? 'warning' : 'success'}>
                Applied {when(applied.appliedAt)}
                {applied.appliedBy ? ` by ${applied.appliedBy}` : ''}.
                {current ? ` Stage ${current} of ${d?.StageCount}: ${stages.find((s) => s.stage === current)?.name}.` : ''}
                {applied.lastRunAt ? ` Last run ${when(applied.lastRunAt)}.` : ''}
                {d?.Changed
                  ? ' The answers or the plan have changed since: apply again to bring the tenant in line.'
                  : ''}
              </Alert>
            ) : (
              !d?.Blockers?.length && <Alert severity="info">Not applied yet. This is what Apply will do.</Alert>
            )}

            <Table size="small">
              <TableHead>
                <TableRow>
                  <TableCell>Stage</TableCell>
                  <TableCell>Who</TableCell>
                  <TableCell>What it does</TableCell>
                  <TableCell />
                </TableRow>
              </TableHead>
              <TableBody>
                {stages.map((s) => (
                  <TableRow key={s.stage}>
                    <TableCell>
                      {s.stage}. {s.name}
                    </TableCell>
                    <TableCell>{s.who}</TableCell>
                    <TableCell>{stageText(s)}</TableCell>
                    <TableCell>{statusChip[stageStatus(s.stage, current)]}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>

            {(d?.Preview?.warnings ?? []).map((w) => (
              <Alert key={w} severity="info">
                {w}
              </Alert>
            ))}

            <Stack direction="row" spacing={1} flexWrap="wrap" useFlexGap>
              <Button
                variant={applied ? 'outlined' : 'contained'}
                disabled={!!d?.Blockers?.length || action.isPending}
                onClick={() => setAsk('Apply')}
              >
                {applied ? 'Apply again' : 'Apply'}
              </Button>
              {current && next && (
                <>
                  <Button
                    variant="outlined"
                    disabled={impact.isPending}
                    onClick={() =>
                      impact.mutate({
                        url: '/api/ExecBpSecurityRollout',
                        data: { tenantFilter: tenant, Action: 'Impact' },
                      })
                    }
                  >
                    {impact.isPending ? 'Reading sign-ins…' : `Check who ${next.name} would block`}
                  </Button>
                  <Button variant="contained" disabled={action.isPending} onClick={() => setAsk('Next')}>
                    Move to {next.name}
                  </Button>
                </>
              )}
              {current > 1 && (
                <Button variant="outlined" disabled={action.isPending} onClick={() => setAsk('Back')}>
                  Back one stage
                </Button>
              )}
              {current && (
                <Button variant="outlined" disabled={action.isPending} onClick={() => run('Run')}>
                  Run now
                </Button>
              )}
            </Stack>
            <CippApiResults apiObject={action} />
            <CippApiResults apiObject={impact} />
            <Impact result={impactResult} />

            {applied && (
              <>
                <Typography variant="h6">Tickets</Typography>
                {d?.Atera ? (
                  <Typography variant="body2" color="text.secondary">
                    Raised in Atera on {d.Atera.name}, one stage at a time, so the queue only holds work that can be
                    done now. Each task is raised once.
                  </Typography>
                ) : (
                  <Alert severity="info">
                    Map this tenant to an Atera customer (Integrations &gt; Atera &gt; Tenant Mapping) to raise
                    tickets.
                  </Alert>
                )}
                <Table size="small">
                  <TableHead>
                    <TableRow>
                      <TableCell>Stage</TableCell>
                      <TableCell>Ticket</TableCell>
                      <TableCell>For</TableCell>
                      <TableCell>Minutes</TableCell>
                      <TableCell>In Atera</TableCell>
                    </TableRow>
                  </TableHead>
                  <TableBody>
                    {tasks.map((t) => (
                      <TableRow key={t.id}>
                        <TableCell>{stageWords[t.stage] ?? t.stage}</TableCell>
                        <TableCell>{t.title}</TableCell>
                        <TableCell>{t.assignee || 'Unassigned'}</TableCell>
                        <TableCell>{t.estimateMinutes}</TableCell>
                        <TableCell>{t.ticketId ? `#${t.ticketId}` : ''}</TableCell>
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
                <Stack direction="row" spacing={1} flexWrap="wrap" useFlexGap>
                  {ticketStages
                    .filter((s) => tasks.some((t) => t.stage === s && !t.ticketId))
                    .map((s) => (
                      <Button
                        key={s}
                        variant="outlined"
                        disabled={!d?.Atera || action.isPending}
                        onClick={() => run('Tickets', { Stage: s })}
                      >
                        Raise {stageWords[s]} tickets
                      </Button>
                    ))}
                </Stack>
              </>
            )}
          </Stack>
        )}

        <Confirm
          open={ask === 'Apply'}
          title={applied ? `Apply again to ${tenant}?` : `Apply to ${tenant}?`}
          button={applied ? 'Apply again' : 'Apply'}
          busy={action.isPending}
          onClose={() => setAsk(null)}
          onConfirm={() => run('Apply', { Confirm: true })}
        >
          <Typography variant="body2">This changes the customer&apos;s tenant:</Typography>
          <Typography variant="body2" component="ul" sx={{ m: 0 }}>
            <li>Creates the groups ({(d?.Preview?.groups ?? []).length}) and adds the people the answers name.</li>
            <li>
              Creates {(d?.Preview?.policies ?? []).length} sign-in policies, in report-only
              {applied ? ' (policies already switched on stay on)' : ''}, with their named locations.
            </li>
            <li>Sets up the standards and Intune policies in the plan.</li>
            <li>Makes (or updates) the CIPP baseline for this tenant and runs it now.</li>
          </Typography>
          <Typography variant="body2">Nobody is removed from a group, and no policy is switched on yet.</Typography>
        </Confirm>
        <Confirm
          open={ask === 'Next'}
          title={`Move ${tenant} to ${next?.name}?`}
          button="Switch on"
          busy={action.isPending}
          onClose={() => setAsk(null)}
          onConfirm={() => run('Next', { Confirm: true })}
        >
          <Typography variant="body2">{next ? stageText(next) : ''}</Typography>
          <Typography variant="body2">Who: {next?.who}</Typography>
          {impactResult?.Impact ? (
            <Alert severity={impactResult.Impact.wouldBlock ? 'warning' : 'success'}>{impactResult.Results}</Alert>
          ) : (
            <Alert severity="warning">You haven&apos;t checked who this would block.</Alert>
          )}
          <Typography variant="body2">The baseline runs straight away and switches these policies on.</Typography>
        </Confirm>
        <Confirm
          open={ask === 'Back'}
          title={`Move ${tenant} back one stage?`}
          button="Move back"
          busy={action.isPending}
          onClose={() => setAsk(null)}
          onConfirm={() => run('Back', { Confirm: true })}
        >
          <Typography variant="body2">
            The policies the current stage switched on go back to how the stage before left them (report-only). The
            baseline runs straight away.
          </Typography>
        </Confirm>
      </CardContent>
    </Card>
  )
}
