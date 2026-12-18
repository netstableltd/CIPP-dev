import { useState } from 'react'
import {
  Alert,
  Autocomplete,
  Button,
  Card,
  CardContent,
  CardHeader,
  Chip,
  Divider,
  Link,
  Skeleton,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableRow,
  TextField,
  Typography,
} from '@mui/material'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import { CippApiResults } from '../../components/CippComponents/CippApiResults'
import { useSettings } from '../../hooks/use-settings'
import { when } from './CippBpSecurityDiscovery'
import { useOpenTab } from './CippBpSecurityTabs'

const emailPattern = /^[^@\s]+@[^@\s]+\.[^@\s]+$/

export const answersLabel = {
  new: 'Not started',
  draft: 'Being answered',
  signedOff: 'Signed off',
}

/** Contributors typed one per line (or separated by commas or spaces): the clean addresses and any that aren't. */
export const parseEmails = (text) => {
  const all = String(text ?? '')
    .split(/[\s,;]+/)
    .map((e) => e.trim().toLowerCase())
    .filter(Boolean)
  const unique = [...new Set(all)]
  return { good: unique.filter((e) => emailPattern.test(e)), bad: unique.filter((e) => !emailPattern.test(e)) }
}

/** The contacts sent to the portal: the questionnaire's approver, then the contributors (not repeating the approver). */
export const contactsFor = (approver, contributorText, known = []) => {
  const approverEmail = String(approver?.userPrincipalName ?? '').toLowerCase()
  const nameOf = (email) =>
    known.find((p) => String(p.userPrincipalName ?? '').toLowerCase() === email)?.displayName ?? email
  return [
    { email: approverEmail, displayName: approver?.displayName ?? approverEmail, role: 'approver' },
    ...parseEmails(contributorText)
      .good.filter((e) => e !== approverEmail)
      .map((email) => ({ email, displayName: nameOf(email), role: 'contributor' })),
  ]
}

/** The people to pick the approver from: everyone discovery found, plus the current pick if it isn't among them. */
export const approverOptions = (people = [], current) => {
  const list = people.filter((p) => p?.userPrincipalName)
  const upn = String(current?.userPrincipalName ?? '').toLowerCase()
  return upn && !list.some((p) => String(p.userPrincipalName).toLowerCase() === upn) ? [current, ...list] : list
}

/**
 * The person the customer's answers name as approver, when that isn't the approver on the contact list. Only the
 * approver contact can sign off, and only if the answers name them, so this blocks sign-off until one changes.
 */
export const approverMismatch = (engagement) => {
  const named = engagement?.namedApprover
  const upn = String(named?.userPrincipalName ?? '').toLowerCase()
  if (!upn) return null
  const contact = (engagement.contacts ?? []).find((c) => c.role === 'approver')
  return String(contact?.email ?? '').toLowerCase() === upn ? null : named
}

/** The contact list with this person as the approver; the old approver stays on as someone who can answer. */
export const withApprover = (contacts = [], person) => {
  const upn = String(person.userPrincipalName).toLowerCase()
  return [
    { email: upn, displayName: person.displayName || upn, role: 'approver' },
    ...contacts
      .filter((c) => String(c.email).toLowerCase() !== upn)
      .map((c) => ({ email: c.email, displayName: c.displayName, role: 'contributor' })),
  ]
}

const personLabel = (p) =>
  typeof p === 'string' ? p : p?.userPrincipalName ? `${p.displayName || p.userPrincipalName} (${p.userPrincipalName})` : ''

const ContactsForm = ({ approver: start, people, known, initial, button, onSend, busy }) => {
  const [text, setText] = useState(initial)
  const [approver, setApprover] = useState(start?.userPrincipalName ? start : null)
  const { bad } = parseEmails(text)
  return (
    <Stack spacing={2}>
      <Autocomplete
        options={approverOptions(people, approver)}
        value={approver}
        freeSolo
        getOptionLabel={personLabel}
        isOptionEqualToValue={(a, b) =>
          String(a?.userPrincipalName).toLowerCase() === String(b?.userPrincipalName).toLowerCase()
        }
        onChange={(e, v) => {
          if (typeof v === 'string') {
            const email = v.trim().toLowerCase()
            setApprover(emailPattern.test(email) ? { displayName: email, userPrincipalName: email } : null)
          } else setApprover(v)
        }}
        renderInput={(params) => (
          <TextField
            {...params}
            label="Approver"
            helperText="Signs off the answers. Only this person can sign off on the portal, and the answers name them as the approver."
          />
        )}
      />
      <TextField
        label="Others who can answer (one email per line)"
        helperText={
          bad.length
            ? `Not email addresses: ${bad.join(', ')}`
            : 'They can fill in answers but not sign off. Each signs in with their own Microsoft 365 account in this tenant.'
        }
        error={bad.length > 0}
        multiline
        minRows={2}
        value={text}
        onChange={(e) => setText(e.target.value)}
      />
      <Stack direction="row">
        <Button
          variant="contained"
          disabled={busy || !approver?.userPrincipalName || bad.length > 0}
          onClick={() => onSend(contactsFor(approver, text, known))}
        >
          {busy ? 'Working…' : button}
        </Button>
      </Stack>
    </Stack>
  )
}

const Invite = ({ data, tenant, run, action }) => {
  const approver = data.Suggested?.approver
  const helpers = data.Suggested?.helpers ?? []
  return (
    <Stack spacing={2}>
      <Typography variant="body2">
        Invite the customer to answer the questionnaire themselves at{' '}
        <Link href={`${data.PortalUrl}/`} target="_blank" rel="noopener noreferrer">
          {data.PortalUrl}
        </Link>
        . They start from the answers in CIPP (or the ones discovery suggests) and see what discovery found.
      </Typography>
      <Alert severity="info">
        Inviting adds the portal&apos;s sign-in app to {tenant} and gives it admin consent for sign-in only
        (name and email), so staff aren&apos;t asked to approve it. Nothing else in the tenant changes.
      </Alert>
      <ContactsForm
        approver={approver}
        people={data.People ?? []}
        known={helpers}
        initial={helpers.map((h) => h.userPrincipalName).join('\n')}
        button="Invite"
        busy={action.isPending}
        onSend={(Contacts) => run('Invite', { Contacts })}
      />
    </Stack>
  )
}

const Engagement = ({ data, run, action }) => {
  const e = data.Engagement
  const [editing, setEditing] = useState(false)
  const [copied, setCopied] = useState(false)
  const openTab = useOpenTab()
  const signed = e.answersStatus === 'signedOff'
  const contributors = (e.contacts ?? []).filter((c) => c.role !== 'approver')
  const approverContact = (e.contacts ?? []).find((c) => c.role === 'approver')
  const mismatch = approverMismatch(e)
  return (
    <Stack spacing={2}>
      <Stack direction="row" spacing={1} alignItems="center" flexWrap="wrap">
        <Chip
          label={answersLabel[e.answersStatus] ?? e.answersStatus}
          color={signed ? 'success' : e.answersStatus === 'draft' ? 'info' : 'default'}
        />
        {e.status === 'closed' && <Chip label="Closed" />}
        <Typography variant="body2">
          Link for the customer:{' '}
          <Link href={e.link} target="_blank" rel="noopener noreferrer">
            {e.link}
          </Link>
        </Typography>
      </Stack>
      <Typography variant="body2">
        Invited {when(data.Invite?.invitedAt)}
        {data.Invite?.invitedBy ? ` by ${data.Invite.invitedBy}` : ''}.{' '}
        {e.savedAt ? `Last saved ${when(e.savedAt)} by ${e.savedBy}.` : 'Nothing saved by the customer yet.'}
        {signed && e.signOff ? ` Signed off ${when(e.signOff.at)} by ${e.signOff.approver?.displayName ?? 'the approver'}.` : ''}
        {!signed && e.problems?.length
          ? ` ${e.problems.length} ${e.problems.length === 1 ? 'thing still needs' : 'things still need'} answering.`
          : ''}
      </Typography>
      {mismatch && !signed && (
        <Alert
          severity="warning"
          action={
            <Button
              color="inherit"
              size="small"
              disabled={action.isPending}
              onClick={() => run('Contacts', { Contacts: withApprover(e.contacts, mismatch) })}
            >
              Make them the approver
            </Button>
          }
        >
          The customer&apos;s answers name {mismatch.displayName} ({mismatch.userPrincipalName}) as the approver, but
          the approver on the portal is {approverContact?.displayName ?? 'someone else'}. Nobody can sign off until
          they match: make {mismatch.displayName} the approver, or ask the customer to change that answer.
        </Alert>
      )}
      {signed && data.CippStatus !== 'signedOff' && (
        <Alert severity="success">The approver signed off. Copy the answers into CIPP to see the plan.</Alert>
      )}
      <Table size="small">
        <TableHead>
          <TableRow>
            <TableCell>Name</TableCell>
            <TableCell>Email</TableCell>
            <TableCell>Role</TableCell>
            <TableCell>Signed in</TableCell>
          </TableRow>
        </TableHead>
        <TableBody>
          {(e.contacts ?? []).map((c) => (
            <TableRow key={c.email}>
              <TableCell>{c.displayName}</TableCell>
              <TableCell>{c.email}</TableCell>
              <TableCell>{c.role === 'approver' ? 'Approver' : 'Can answer'}</TableCell>
              <TableCell>{c.signedIn ? 'Yes' : 'Not yet'}</TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
      <Stack direction="row" spacing={1} flexWrap="wrap" useFlexGap>
        <Button
          variant="contained"
          disabled={action.isPending}
          onClick={() => {
            setCopied(true)
            run('Fetch')
          }}
        >
          Copy answers into CIPP
        </Button>
        {copied && action.isSuccess && (
          <Button variant="contained" color="success" onClick={() => openTab('Questionnaire')}>
            Check them on the Questionnaire tab
          </Button>
        )}
        {!signed && (
          <Button variant="outlined" disabled={action.isPending} onClick={() => run('Refresh')}>
            Send latest discovery
          </Button>
        )}
        <Button variant="outlined" disabled={action.isPending} onClick={() => setEditing(!editing)}>
          Change approver or contacts
        </Button>
        {(signed || e.status === 'closed') && (
          <Button variant="outlined" disabled={action.isPending} onClick={() => run('Reopen')}>
            Reopen
          </Button>
        )}
        {e.status !== 'closed' && (
          <Button color="error" variant="outlined" disabled={action.isPending} onClick={() => run('Close')}>
            Close
          </Button>
        )}
      </Stack>
      {editing && (
        <ContactsForm
          approver={(e.contacts ?? []).filter((c) => c.role === 'approver').map((c) => ({ displayName: c.displayName, userPrincipalName: c.email }))[0] ?? data.Suggested?.approver}
          people={data.People ?? []}
          known={[...(data.Suggested?.helpers ?? []), ...(e.contacts ?? []).map((c) => ({ userPrincipalName: c.email, displayName: c.displayName }))]}
          initial={contributors.map((c) => c.email).join('\n')}
          button="Save contacts"
          busy={action.isPending}
          onSend={(Contacts) => run('Contacts', { Contacts })}
        />
      )}
      {e.log?.length > 0 && (
        <>
          <Typography variant="subtitle2">What happened</Typography>
          <Table size="small">
            <TableHead>
              <TableRow>
                <TableCell>When</TableCell>
                <TableCell>Who</TableCell>
                <TableCell>What</TableCell>
              </TableRow>
            </TableHead>
            <TableBody>
              {e.log.map((l, i) => (
                <TableRow key={`${l.at}-${i}`}>
                  <TableCell>{when(l.at)}</TableCell>
                  <TableCell>{l.by}</TableCell>
                  <TableCell>{[l.action, l.detail].filter(Boolean).join(': ')}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </>
      )}
    </Stack>
  )
}

/**
 * Customer portal tab of the Business Premium security add-on: invites the customer to answer the questionnaire
 * on the portal, shows how far they are, and copies their answers back into CIPP.
 */
export const CippBpSecurityPortal = () => {
  const tenant = useSettings()?.currentTenant
  const single = !!tenant && tenant !== 'AllTenants'
  const queryKey = `BpSecurityPortal-${tenant}`
  const portal = ApiGetCall({
    url: '/api/ListBpSecurityPortal',
    data: { tenantFilter: tenant },
    queryKey,
    waiting: single,
  })
  const action = ApiPostCall({
    relatedQueryKeys: [queryKey, `BpSecurityQuestionnaire-${tenant}`, `BpSecurityPlan-${tenant}`],
  })
  const run = (Action, extra = {}) =>
    action.mutate({ url: '/api/ExecBpSecurityPortal', data: { tenantFilter: tenant, Action, ...extra } })
  const data = portal.data
  const invited = data?.Engagement && data?.Invite?.status !== 'closed'

  return (
    <Card>
      <CardHeader title={single ? `Customer portal: ${tenant}` : 'Customer portal'} />
      <Divider />
      <CardContent>
        {!single ? (
          <Alert severity="info">Pick a customer tenant at the top of CIPP.</Alert>
        ) : portal.isLoading ? (
          <Skeleton variant="rounded" height={160} />
        ) : portal.isError || !data ? (
          <Alert severity="error">The customer portal couldn&apos;t be read.</Alert>
        ) : !data.Configured ? (
          <Alert severity="info">
            Customers can answer the questionnaire themselves on your customer portal. Set its address and app
            IDs in the Set-up tab to use it.
          </Alert>
        ) : (
          <Stack spacing={2}>
            {data.PortalError && <Alert severity="warning">{data.PortalError}</Alert>}
            {invited ? (
              <Engagement data={data} run={run} action={action} />
            ) : (
              <>
                {data.Engagement?.status === 'closed' && (
                  <Alert severity="info">
                    The last invitation was closed. Inviting again starts a new questionnaire on the portal.
                  </Alert>
                )}
                <Invite data={data} tenant={tenant} run={run} action={action} />
              </>
            )}
            <CippApiResults apiObject={action} />
          </Stack>
        )}
      </CardContent>
    </Card>
  )
}
