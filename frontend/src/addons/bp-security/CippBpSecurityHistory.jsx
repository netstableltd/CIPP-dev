import { useState } from 'react'
import {
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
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
import { useOpenTab } from './CippBpSecurityTabs'

/** How a round was signed off, in words. */
export const howSigned = (round) =>
  /portal/i.test(`${round?.recordedBy ?? ''} ${round?.savedBy ?? ''}`)
    ? 'In the customer portal'
    : round?.how
      ? `With us (${round.how})`
      : 'With us'

const currentText = (c) =>
  !c || c.status === 'new'
    ? 'Not started yet.'
    : c.status === 'signedOff'
      ? 'The latest answers are signed off.'
      : `The answers are a draft${c.savedAt ? `, last saved ${when(c.savedAt)}` : ''}: this round isn't finished.`

const ChangeList = ({ title, items }) =>
  items?.length ? (
    <>
      <Typography variant="body2" sx={{ fontWeight: 600, mt: 1 }}>
        {title}
      </Typography>
      <ul style={{ margin: 0 }}>
        {items.map((q) => (
          <li key={q.id}>
            <Typography variant="body2">{q.text || q.id}</Typography>
          </li>
        ))}
      </ul>
    </>
  ) : null

/**
 * History tab: each time the customer signed the questionnaire off (a round), which version they answered, and
 * whether questions were added or changed since, so you know when to ask them again.
 */
export const CippBpSecurityHistory = () => {
  const tenant = useSettings()?.currentTenant
  const single = !!tenant && tenant !== 'AllTenants'
  const queryKey = `BpSecurityHistory-${tenant}`
  const history = ApiGetCall({
    url: '/api/ListBpSecurityHistory',
    data: { tenantFilter: tenant },
    queryKey,
    waiting: single,
  })
  const start = ApiPostCall({
    relatedQueryKeys: [
      queryKey,
      `BpSecurityQuestionnaire-${tenant}`,
      `BpSecurityPortal-${tenant}`,
      `BpSecurityPlan-${tenant}`,
    ],
  })
  const openTab = useOpenTab()
  const [loading, setLoading] = useState(null)
  const d = history.data
  const rounds = d?.Rounds ?? []
  const load = (round) => {
    setLoading(null)
    start.mutate(
      { url: '/api/ExecBpSecurityHistory', data: { tenantFilter: tenant, Action: 'Load', Round: round, Confirm: true } },
      { onSuccess: () => openTab('Questionnaire') }
    )
  }
  const last = rounds[0]
  const c = d?.Current
  const canStart = c?.status === 'signedOff' || c?.portal === 'open'

  return (
    <Card>
      <CardHeader title={single ? `History: ${tenant}` : 'History'} />
      <Divider />
      <CardContent>
        {!single ? (
          <Alert severity="info">Pick a customer tenant at the top of CIPP to see its history.</Alert>
        ) : history.isLoading ? (
          <Skeleton variant="rounded" height={160} />
        ) : history.isError ? (
          <Alert
            severity="error"
            action={
              <Button color="inherit" size="small" onClick={() => history.refetch()}>
                Try again
              </Button>
            }
          >
            {history.error?.response?.data?.Results ?? "The history couldn't be loaded."}
          </Alert>
        ) : (
          <Stack spacing={2}>
            <Typography variant="body2" color="text.secondary">
              Each time the customer signs the answers off is a round. The questionnaire is now version{' '}
              {d?.QuestionsVersion}. When questions are added or changed, start a new round: their earlier answers
              are kept, so they only check them and answer what&apos;s new.
            </Typography>

            {!last ? (
              <Alert severity="info">No round signed off yet. {currentText(c)}</Alert>
            ) : d?.NeedsNewRound ? (
              <Alert severity="warning">
                Round {last.round} was signed off on version {last.questionsVersion || 'unknown'} ({when(last.signedOffAt)}).
                {d?.Changes
                  ? ` Since then ${d.Changes.Count} ${d.Changes.Count === 1 ? 'question has' : 'questions have'} changed: ask the customer again.`
                  : ` The questionnaire is now version ${d?.QuestionsVersion}: ask the customer again.`}{' '}
                {currentText(c)}
                <ChangeList title="New questions" items={d?.Changes?.added} />
                <ChangeList title="Changed questions" items={d?.Changes?.changed} />
                <ChangeList title="Questions no longer asked" items={d?.Changes?.removed} />
              </Alert>
            ) : (
              <Alert severity="success">
                Round {last.round} (version {last.questionsVersion || 'unknown'}, {when(last.signedOffAt)}) is up to
                date with today&apos;s questions. {currentText(c)}
              </Alert>
            )}

            <Stack direction="row" spacing={2} alignItems="center">
              <Button
                variant={d?.NeedsNewRound ? 'contained' : 'outlined'}
                disabled={!canStart || start.isPending}
                onClick={() =>
                  start.mutate({
                    url: '/api/ExecBpSecurityHistory',
                    data: { tenantFilter: tenant, Action: 'StartRound' },
                  })
                }
              >
                Start a new round
              </Button>
              <Typography variant="body2" color="text.secondary">
                {canStart
                  ? 'Makes the signed-off answers a draft again and closes the portal questionnaire, so you can invite the customer again.'
                  : 'A round is already under way (or not started): invite the customer from the Customer portal tab, or go through it on a call.'}
              </Typography>
            </Stack>
            <CippApiResults apiObject={start} />

            {rounds.length > 0 && (
              <Table size="small">
                <TableHead>
                  <TableRow>
                    <TableCell>Round</TableCell>
                    <TableCell>Signed off</TableCell>
                    <TableCell>Questionnaire version</TableCell>
                    <TableCell>Approver</TableCell>
                    <TableCell>How</TableCell>
                    <TableCell />
                  </TableRow>
                </TableHead>
                <TableBody>
                  {rounds.map((r) => (
                    <TableRow key={r.round}>
                      <TableCell>{r.round}</TableCell>
                      <TableCell>{when(r.signedOffAt)}</TableCell>
                      <TableCell>{r.questionsVersion || 'unknown'}</TableCell>
                      <TableCell>
                        {r.approver?.displayName ?? ''}
                        {r.approver?.userPrincipalName ? ` (${r.approver.userPrincipalName})` : ''}
                      </TableCell>
                      <TableCell>{howSigned(r)}</TableCell>
                      <TableCell>
                        {r.canLoad && (
                          <Button size="small" disabled={start.isPending} onClick={() => setLoading(r)}>
                            Load into questionnaire
                          </Button>
                        )}
                      </TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            )}
          </Stack>
        )}
        <Dialog open={!!loading} onClose={() => setLoading(null)} maxWidth="sm" fullWidth>
          <DialogTitle>Load round {loading?.round} into the questionnaire?</DialogTitle>
          <DialogContent>
            <Stack spacing={1}>
              <Typography variant="body2">
                The answers signed off on {when(loading?.signedOffAt)} (version {loading?.questionsVersion || 'unknown'})
                replace the answers on the Questionnaire tab, as a draft.
                {c?.status === 'signedOff'
                  ? ' The answers signed off now stay in the history as their own round.'
                  : c?.status === 'draft'
                    ? ' The draft there now is lost.'
                    : ''}
              </Typography>
              <Typography variant="body2">
                Questions that are new or asked differently since round {loading?.round} are marked, so you can go
                through them with the customer. Nothing changes in the customer&apos;s tenant or the portal.
              </Typography>
            </Stack>
          </DialogContent>
          <DialogActions>
            <Button onClick={() => setLoading(null)}>Cancel</Button>
            <Button variant="contained" color="warning" onClick={() => load(loading.round)}>
              Load
            </Button>
          </DialogActions>
        </Dialog>
      </CardContent>
    </Card>
  )
}
