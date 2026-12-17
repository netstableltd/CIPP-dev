import { useMemo } from 'react'
import {
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
  Divider,
  Skeleton,
  Stack,
  Typography,
} from '@mui/material'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import { CippApiResults } from '../../components/CippComponents/CippApiResults'
import { CippDataTable } from '../../components/CippTable/CippDataTable'
import { useSettings } from '../../hooks/use-settings'

const accountLabel = {
  person: 'Member of staff',
  leaver: 'Leaver?',
  shared: 'Shared?',
  provider: 'Our setup account',
  service: 'Service account?',
  device: 'Device?',
  reports: 'Reports only?',
}

const devicesLabel = {
  company: 'Only company computers',
  mixed: 'Mostly company computers, some personal',
  personal: 'Mostly personal computers',
}

/** A date for people to read, or a dash. */
export const when = (iso) =>
  iso
    ? new Date(iso).toLocaleString('en-GB', {
        dateStyle: 'medium',
        timeStyle: 'short',
      })
    : '–'

const yesNo = (v) => (v === true ? 'Yes' : v === false ? 'No' : 'Unknown')

/**
 * CIPP's cached data that is missing or older than maxDays when the snapshot was taken. A type CIPP keeps
 * without a date (security defaults) counts as missing only when it has no rows.
 */
export const staleSources = (snapshot, maxDays = 2) => {
  const taken = new Date(snapshot?.takenAt ?? Date.now()).getTime()
  return (snapshot?.sources ?? []).filter((s) =>
    s.updatedAt
      ? taken - new Date(s.updatedAt).getTime() > maxDays * 24 * 60 * 60 * 1000
      : !s.count
  )
}

/** Asks CIPP to refresh its cached data for the tenant: one request per cache type. */
export const refreshRequest = (tenant, types) => {
  const call = (type) => ({
    // As CIPP's own report pages do: mailboxes without their slower extra collections.
    url: `/api/ExecCIPPDBCache?Name=${encodeURIComponent(type)}&TenantFilter=${encodeURIComponent(tenant)}${type === 'Mailboxes' ? '&Types=None' : ''}`,
    data: {},
  })
  const [first, ...rest] = types.map(call)
  return { ...first, followUps: rest }
}

/** The accounts as table rows. */
export const accountRows = (users = []) =>
  users.map((u) => ({
    Name: u.displayName,
    Account: u.userPrincipalName,
    Licence: u.licence,
    Missing: (u.missingPlans ?? []).join(', '),
    'Last sign-in': when(u.lastSignIn),
    MFA: u.mfaRegistered === null || u.mfaRegistered === undefined ? 'Unknown' : u.mfaRegistered ? (u.mfaMethods ?? []).join(', ') || 'Yes' : 'No',
    Admin: u.isAdmin ? 'Yes' : '',
    Manager: u.manager?.displayName ?? '',
    Suggested: accountLabel[u.suggested] ?? u.suggested,
    Why: u.note ?? '',
  }))

const Table = ({ title, rows, columns, empty }) =>
  rows.length ? (
    <CippDataTable title={title} data={rows} simpleColumns={columns} />
  ) : (
    <Typography variant="body2" color="text.secondary">
      {title}: {empty}
    </Typography>
  )

const Snapshot = ({ snapshot }) => {
  // Stable arrays: CippDataTable resyncs whenever the data it is given changes identity.
  const tables = useMemo(
    () => ({
      accounts: accountRows(snapshot.users),
      admins: (snapshot.admins ?? []).map((a) => ({
        Name: a.displayName,
        Account: a.userPrincipalName,
        Roles: (a.roles ?? []).join(', '),
        MFA: yesNo(a.mfaRegistered),
        'Last sign-in': when(a.lastSignIn),
      })),
      ips: (snapshot.signInIps ?? []).map((i) => ({
        'IP address': i.ip,
        People: i.users,
        'Sign-ins': i.signIns,
        Where: [i.city, i.country].filter(Boolean).join(', '),
        'Last seen': when(i.lastSeen),
        Office: i.suggested ? 'Probably' : '',
      })),
      countries: (snapshot.signInCountries ?? []).map((c) => ({
        Country: c.country,
        People: c.users,
        'Sign-ins': c.signIns,
      })),
      legacy: (snapshot.legacySignIns ?? []).map((l) => ({
        Account: l.userPrincipalName,
        'Signs in with': l.clientApp,
        Times: l.count,
        'Last seen': when(l.lastSeen),
      })),
      forwards: (snapshot.externalForwards ?? []).map((f) => ({
        Mailbox: f.mailbox,
        'Forwards to': f.forwardsTo,
        'Keeps a copy': f.keepsCopy ? 'Yes' : 'No',
      })),
      ca: (snapshot.ready?.conditionalAccess ?? []).map((p) => ({
        Policy: p.displayName,
        State: p.state,
        Baseline: p.ours ? 'Yes' : '',
      })),
    }),
    [snapshot]
  )
  const flags = snapshot.flags ?? []
  const stale = staleSources(snapshot)
  const d = snapshot.devices ?? {}
  const ready = snapshot.ready ?? {}
  const mfa = snapshot.mfaMethods ?? {}
  return (
    <Stack spacing={2}>
      <Typography variant="body2" color="text.secondary">
        Taken {when(snapshot.takenAt)}
        {snapshot.takenBy ? ` by ${snapshot.takenBy}` : ''}.{' '}
        {snapshot.signInsRead} successful sign-ins from the last{' '}
        {snapshot.signInDays} days.
      </Typography>
      {stale.length > 0 && (
        <Alert severity="info">
          CIPP&apos;s data for {stale.map((s) => s.type).join(', ')} was
          missing or more than 2 days old when this was taken. Refresh it, wait
          a few minutes, then run discovery again.
        </Alert>
      )}
      {flags.length > 0 ? (
        <Stack spacing={1}>
          <Typography variant="h6">To raise with the customer</Typography>
          {flags.map((f, i) => (
            <Alert key={i} severity={f.level === 'error' ? 'error' : f.level}>
              <strong>{f.area}:</strong> {f.text}
            </Alert>
          ))}
        </Stack>
      ) : (
        <Alert severity="success">Nothing to raise.</Alert>
      )}

      <Typography variant="h6">Ready check</Typography>
      <Typography variant="body2">
        {ready.withQualifyingLicence} of {ready.licensedUsers} members of staff
        have Entra ID P1 and Intune (in Business Premium, E3 and E5). Security
        defaults:{' '}
        {ready.securityDefaults === null || ready.securityDefaults === undefined
          ? 'unknown'
          : ready.securityDefaults
            ? 'on'
            : 'off'}
        . Suggested approver:{' '}
        {snapshot.primaryContact
          ? `${snapshot.primaryContact.displayName} (${snapshot.primaryContact.reason})`
          : 'none found'}
        .
      </Typography>
      <Table
        title="Conditional Access policies already there"
        rows={tables.ca}
        columns={['Policy', 'State', 'Baseline']}
        empty="none"
      />

      <Typography variant="h6">People</Typography>
      <Typography variant="body2">
        {mfa.withAuthenticator} of {mfa.users} members of staff approve sign-ins
        with Microsoft Authenticator; {(mfa.textOrCallOnly ?? []).length} only
        by text or call; {(mfa.none ?? []).length} not at all.
      </Typography>
      <Table
        title="Accounts"
        rows={tables.accounts}
        columns={['Name', 'Account', 'Licence', 'Missing', 'Last sign-in', 'MFA', 'Admin', 'Manager', 'Suggested', 'Why']}
        empty="none found"
      />
      <Table
        title="Admin rights"
        rows={tables.admins}
        columns={['Name', 'Account', 'Roles', 'MFA', 'Last sign-in']}
        empty="nobody"
      />

      <Typography variant="h6">Where people sign in</Typography>
      <Table
        title="Internet connections"
        rows={tables.ips}
        columns={['IP address', 'People', 'Sign-ins', 'Where', 'Last seen', 'Office']}
        empty="none read"
      />
      <Table
        title="Countries"
        rows={tables.countries}
        columns={['Country', 'People', 'Sign-ins']}
        empty="none read"
      />

      <Typography variant="h6">Devices and apps</Typography>
      <Typography variant="body2">
        Managed in Intune: {d.windows ?? 0} Windows, {d.mac ?? 0} Mac,{' '}
        {d.iPhone ?? 0} iPhone or iPad, {d.android ?? 0} Android.{' '}
        {d.windowsCompliant ?? 0} of the Windows computers are compliant.{' '}
        {d.personalComputers ?? 0} personal computers are signed in to work.
        {d.suggested ? ` Suggested answer: ${devicesLabel[d.suggested]}.` : ''}
      </Typography>
      <Table
        title="Older sign-ins"
        rows={tables.legacy}
        columns={['Account', 'Signs in with', 'Times', 'Last seen']}
        empty="none"
      />

      <Typography variant="h6">Email</Typography>
      <Table
        title="Forwarding outside the business"
        rows={tables.forwards}
        columns={['Mailbox', 'Forwards to', 'Keeps a copy']}
        empty="none"
      />
    </Stack>
  )
}

/**
 * Community Additions > Business Premium security (add-on bp-security): discovery for the tenant picked at
 * the top of CIPP. Shows the last snapshot and takes a new one. Read-only: nothing in the tenant changes.
 */
export const CippBpSecurityDiscovery = () => {
  const tenant = useSettings()?.currentTenant
  const single = !!tenant && tenant !== 'AllTenants'
  const queryKey = `BpSecurityDiscovery-${tenant}`
  const saved = ApiGetCall({
    url: '/api/ListBpSecurityDiscovery',
    data: { tenantFilter: tenant },
    queryKey,
    waiting: single,
  })
  const run = ApiPostCall({ relatedQueryKeys: [queryKey, `BpSecurityPlan-${tenant}`] })
  const refresh = ApiPostCall({})
  const snapshot = saved.data?.Snapshot

  return (
    <Card>
      <CardHeader title={single ? `Discovery: ${tenant}` : 'Discovery'} />
      <Divider />
      <CardContent>
        {!single ? (
          <Alert severity="info">
            Pick a customer tenant at the top of CIPP to see or take its
            snapshot.
          </Alert>
        ) : (
          <Stack spacing={2}>
            <Typography variant="body2" color="text.secondary">
              A read-only snapshot of the tenant before the questionnaire: who
              the users and admins are, how they sign in and from where, older
              sign-ins, devices and email forwarding. Most of it is CIPP&apos;s
              own cached data; the sign-in log and managers are read live.
              Nothing in the tenant changes.
            </Typography>
            <Stack direction="row" spacing={2}>
              <Button
                variant="contained"
                disabled={run.isPending}
                onClick={() =>
                  run.mutate({
                    url: '/api/ExecBpSecurityDiscovery',
                    data: { tenantFilter: tenant },
                  })
                }
              >
                {run.isPending
                  ? 'Reading the tenant…'
                  : snapshot
                    ? 'Run discovery again'
                    : 'Run discovery'}
              </Button>
              {snapshot && staleSources(snapshot).length > 0 && (
                <Button
                  variant="outlined"
                  disabled={refresh.isPending}
                  onClick={() =>
                    refresh.mutate(
                      refreshRequest(
                        tenant,
                        staleSources(snapshot).map((s) => s.type)
                      )
                    )
                  }
                >
                  Refresh CIPP&apos;s data
                </Button>
              )}
            </Stack>
            <CippApiResults apiObject={run} />
            <CippApiResults apiObject={refresh} />
            {saved.isLoading ? (
              <Skeleton variant="rounded" height={200} />
            ) : saved.isError ? (
              <Alert
                severity="error"
                action={
                  <Button color="inherit" size="small" onClick={() => saved.refetch()}>
                    Try again
                  </Button>
                }
              >
                The last snapshot couldn&apos;t be loaded
                {saved.error?.response?.data?.Results
                  ? `: ${saved.error.response.data.Results}`
                  : saved.error?.message
                    ? ` (${saved.error.message}). CIPP may still be starting up; try again in a minute.`
                    : '.'}
              </Alert>
            ) : snapshot ? (
              <Snapshot snapshot={snapshot} />
            ) : (
              <Typography variant="body2">
                No snapshot yet for this tenant.
              </Typography>
            )}
          </Stack>
        )}
      </CardContent>
    </Card>
  )
}
