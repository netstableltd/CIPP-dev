import { useState } from 'react'
import {
  Alert,
  Button,
  Card,
  CardContent,
  Chip,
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

const kindLabel = { Group: 'Group', ConditionalAccess: 'Conditional Access', Intune: 'Intune' }

const statusInfo = {
  UpToDate: { label: 'Loaded', color: 'success' },
  Missing: { label: 'Not loaded', color: 'warning' },
  Outdated: { label: 'Newer version available', color: 'warning' },
  Conflict: { label: 'Another template uses this ID', color: 'error' },
  Invalid: { label: "Can't be deployed", color: 'error' },
}

/** How many templates still need loading (missing or out of date). */
export const templatesToLoad = (templates = []) =>
  templates.filter((t) => t.Status === 'Missing' || t.Status === 'Outdated').length

/** A message for a setting that can't be saved, or null. */
export const settingProblem = (definitions = {}, values = {}) => {
  for (const [name, def] of Object.entries(definitions)) {
    const value = (values[name] ?? '').trim()
    if (!value && def.required) return `${def.label} is needed.`
    if (value && def.type === 'email' && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(value))
      return `${def.label} must be an email address.`
  }
  return null
}

const Templates = ({ templates }) => {
  const load = ApiPostCall({ relatedQueryKeys: ['BpSecuritySetup'] })
  const toLoad = templatesToLoad(templates)
  const result = load.data?.data?.Results ?? load.error?.response?.data?.Results
  return (
    <Card variant="outlined">
      <CardContent>
        <Typography variant="h6">NS-BP templates in CIPP</Typography>
        <Typography variant="body2" color="text.secondary" sx={{ mt: 0.5, mb: 2 }}>
          The groups, Conditional Access policies and Intune policies every customer&apos;s
          baseline is built from. Loading them only adds them to CIPP&apos;s template library: no
          tenant changes.
        </Typography>
        <Table size="small" aria-label="NS-BP templates">
          <TableHead>
            <TableRow>
              <TableCell>Template</TableCell>
              <TableCell>Type</TableCell>
              <TableCell>State</TableCell>
            </TableRow>
          </TableHead>
          <TableBody>
            {templates.map((t) => (
              <TableRow key={t.TemplateId}>
                <TableCell>{t.Name}</TableCell>
                <TableCell>{kindLabel[t.Kind] ?? t.Kind}</TableCell>
                <TableCell>
                  <Chip
                    size="small"
                    label={statusInfo[t.Status]?.label ?? t.Status}
                    color={statusInfo[t.Status]?.color ?? 'default'}
                    title={t.Problem || undefined}
                  />
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
        <Stack direction="row" spacing={2} alignItems="center" sx={{ mt: 2 }}>
          <Button
            variant="contained"
            disabled={toLoad === 0 || load.isPending}
            onClick={() =>
              load.mutate({ url: '/api/ExecBpSecuritySetup', data: { Action: 'InstallTemplates' } })
            }
          >
            {load.isPending
              ? 'Loading…'
              : toLoad
                ? `Load ${toLoad} template${toLoad === 1 ? '' : 's'}`
                : 'All templates loaded'}
          </Button>
        </Stack>
        {result && (
          <Alert severity={load.isError ? 'error' : 'success'} sx={{ mt: 2 }}>
            {String(result)}
          </Alert>
        )}
      </CardContent>
    </Card>
  )
}

const Settings = ({ definitions, saved }) => {
  const [values, setValues] = useState(() =>
    Object.fromEntries(Object.keys(definitions).map((k) => [k, saved[k] ?? '']))
  )
  const save = ApiPostCall({ relatedQueryKeys: ['BpSecuritySetup'] })
  const problem = settingProblem(definitions, values)
  const result = save.data?.data?.Results ?? save.error?.response?.data?.Results
  return (
    <Card variant="outlined">
      <CardContent>
        <Typography variant="h6">Settings</Typography>
        <Typography variant="body2" color="text.secondary" sx={{ mt: 0.5, mb: 2 }}>
          Kept in this CIPP only.
        </Typography>
        <Stack spacing={2}>
          {Object.entries(definitions).map(([name, def]) => (
            <TextField
              key={name}
              label={def.label}
              required={!!def.required}
              type={def.type === 'email' ? 'email' : 'text'}
              value={values[name]}
              onChange={(e) => setValues({ ...values, [name]: e.target.value })}
            />
          ))}
          {problem && <Alert severity="info">{problem}</Alert>}
          <Stack direction="row">
            <Button
              variant="contained"
              disabled={!!problem || save.isPending}
              onClick={() =>
                save.mutate({
                  url: '/api/ExecBpSecuritySetup',
                  data: { Action: 'SaveSettings', Settings: values },
                })
              }
            >
              {save.isPending ? 'Saving…' : 'Save settings'}
            </Button>
          </Stack>
          {result && (
            <Alert severity={save.isError ? 'error' : 'success'}>{String(result)}</Alert>
          )}
        </Stack>
      </CardContent>
    </Card>
  )
}

/**
 * Community Additions > Business Premium security (add-on bp-security): set-up. Shows the baseline
 * version, loads the NS-BP templates into CIPP's template library and holds the add-on's settings.
 */
export const CippBpSecuritySetup = () => {
  const setup = ApiGetCall({ url: '/api/ListBpSecurity', queryKey: 'BpSecuritySetup' })
  if (setup.isLoading) return <Skeleton variant="rounded" height={320} />
  if (setup.isError || !setup.data?.Templates)
    return <Alert severity="error">The add-on&apos;s set-up couldn&apos;t be loaded.</Alert>
  const { Versions, Settings: saved, Definitions, Templates: templates } = setup.data
  return (
    <Stack spacing={3}>
      <Typography variant="body1">
        Business Premium security baseline {Versions?.Baseline}, questionnaire{' '}
        {Versions?.Questions}. Customer onboarding comes in the next version; for now this page
        gets CIPP ready.
      </Typography>
      {saved?.Missing?.length > 0 && (
        <Alert severity="warning">
          Some settings are still needed: {saved.Missing.map((m) => Definitions[m]?.label ?? m).join(', ')}.
        </Alert>
      )}
      <Templates templates={templates} />
      <Settings key={setup.dataUpdatedAt ?? 'settings'} definitions={Definitions ?? {}} saved={saved ?? {}} />
    </Stack>
  )
}
