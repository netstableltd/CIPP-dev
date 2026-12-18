import { Fragment, useMemo } from 'react'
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
import { useForm } from 'react-hook-form'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import { CippFormComponent } from '../../components/CippComponents/CippFormComponent'
import { CippApiResults } from '../../components/CippComponents/CippApiResults'
import { CippDataTable } from '../../components/CippTable/CippDataTable'

const kindLabel = {
  Group: 'Group',
  ConditionalAccess: 'Conditional Access',
  Intune: 'Intune',
}

const statusLabel = {
  UpToDate: 'Loaded',
  Missing: 'Not loaded',
  Outdated: 'Newer version available',
  Conflict: 'Another template uses this ID',
  Invalid: "Can't be deployed",
}

/** How many templates still need loading (missing or out of date). */
export const templatesToLoad = (templates = []) =>
  templates.filter((t) => t.Status === 'Missing' || t.Status === 'Outdated')
    .length

/** The template list as table rows. */
export const templateRows = (templates = []) =>
  templates.map((t) => ({
    Template: t.Name,
    Type: kindLabel[t.Kind] ?? t.Kind,
    State: statusLabel[t.Status] ?? t.Status,
    Problem: t.Problem ?? '',
  }))

/** react-hook-form rules for one of the add-on's CIPP variables. */
export const variableRules = (v) => ({
  ...(v.Required ? { required: `${v.Label} is needed.` } : {}),
  ...(v.Pattern
    ? {
        pattern: {
          value: new RegExp(v.Pattern),
          message: `${v.Label} ${v.PatternMessage}.`,
        },
      }
    : {}),
})

/** react-hook-form rules for one of the add-on's own settings. */
export const settingRules = (def) => ({
  ...(def.required ? { required: `${def.label} is needed.` } : {}),
  ...(def.type === 'email'
    ? {
        pattern: {
          value: /^[^@\s]+@[^@\s]+\.[^@\s]+$/,
          message: `${def.label} must be an email address.`,
        },
      }
    : {}),
  ...(def.type === 'url'
    ? {
        pattern: {
          value: /^https:\/\/[A-Za-z0-9.-]+(:\d+)?\/?$/,
          message: `${def.label} must be an https:// address with no path.`,
        },
      }
    : {}),
  ...(def.type === 'guid'
    ? {
        pattern: {
          value: /^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$/,
          message: `${def.label} must be an ID like 00000000-0000-0000-0000-000000000000.`,
        },
      }
    : {}),
})

/**
 * What saving sends: the add-on's settings to ExecBpSecuritySetup, and each changed variable to CIPP's
 * own Custom Variables endpoint for all tenants, so CIPP checks the permission to change them.
 */
export const saveRequest = (variables, values) => ({
  url: '/api/ExecBpSecuritySetup',
  data: { Action: 'SaveSettings', Settings: values.settings ?? {} },
  followUps: variables
    .filter((v) => (values.vars?.[v.Name] ?? '').trim() !== (v.Value ?? ''))
    .map((v) => ({
      url: '/api/ExecCippReplacemap',
      data: {
        Action: 'AddEdit',
        tenantId: 'AllTenants',
        RowKey: v.Name,
        Value: values.vars[v.Name].trim(),
        Description: v.Description,
        VariableType: 'string',
      },
    })),
})

/** Puts the app IDs the portal gave into the form (only the ones it gave), ready to save. */
export const fillPortalIds = (formControl, reply) => {
  for (const name of ['portalSignInAppId', 'portalApiAppId']) {
    if (reply?.[name]) formControl.setValue(`settings.${name}`, reply[name], { shouldDirty: true, shouldValidate: true })
  }
}

const Settings = ({ variables, definitions, saved }) => {
  const formControl = useForm({
    mode: 'onChange',
    defaultValues: {
      vars: Object.fromEntries(
        variables.map((v) => [v.Name, v.Value || v.Suggested || ''])
      ),
      settings: Object.fromEntries(
        Object.keys(definitions).map((k) => [k, saved[k] ?? ''])
      ),
    },
  })
  const save = ApiPostCall({ relatedQueryKeys: ['BpSecuritySetup'] })
  const portal = ApiPostCall({})
  return (
    <Card>
      <CardHeader title="Settings" />
      <Divider />
      <CardContent>
        <Stack spacing={2}>
          <Typography variant="body2" color="text.secondary">
            Your business name and short name are CIPP custom variables for all
            tenants ({variables.map((v) => `%${v.Name}%`).join(', ')}), also
            under CIPP &gt; Custom Variables. Changing them needs the
            Tenant.GlobalVariables.ReadWrite permission.
          </Typography>
          {variables.map((v) => (
            <CippFormComponent
              key={v.Name}
              type="textField"
              name={`vars.${v.Name}`}
              label={v.Label}
              helperText={v.Help}
              validators={variableRules(v)}
              formControl={formControl}
            />
          ))}
          <Typography variant="body2" color="text.secondary">
            Kept in this CIPP only.
          </Typography>
          {Object.entries(definitions).map(([name, def]) => (
            <Fragment key={name}>
              <CippFormComponent
                type="textField"
                name={`settings.${name}`}
                label={def.label}
                helperText={def.help}
                validators={settingRules(def)}
                formControl={formControl}
              />
              {name === 'portalUrl' && (
                <Stack direction="row" spacing={2} alignItems="center">
                  <Button
                    variant="outlined"
                    disabled={portal.isPending}
                    onClick={() =>
                      portal.mutate(
                        {
                          url: '/api/ExecBpSecuritySetup',
                          data: { Action: 'PortalInfo', Url: formControl.getValues('settings.portalUrl') },
                        },
                        { onSuccess: (response) => fillPortalIds(formControl, response?.data) }
                      )
                    }
                  >
                    {portal.isPending ? 'Asking the portal…' : 'Fill in from the portal'}
                  </Button>
                  <CippApiResults apiObject={portal} />
                </Stack>
              )}
            </Fragment>
          ))}
          <Stack direction="row">
            <Button
              variant="contained"
              disabled={save.isPending}
              onClick={formControl.handleSubmit((values) =>
                save.mutate(saveRequest(variables, values))
              )}
            >
              {save.isPending ? 'Saving…' : 'Save settings'}
            </Button>
          </Stack>
          <CippApiResults apiObject={save} />
        </Stack>
      </CardContent>
    </Card>
  )
}

const Templates = ({ templates, prefix, ready, problems, isFetching }) => {
  const load = ApiPostCall({ relatedQueryKeys: ['BpSecuritySetup'] })
  const toLoad = templatesToLoad(templates)
  // A stable array: CippDataTable resyncs whenever the data it is given changes identity.
  const rows = useMemo(() => templateRows(templates), [templates])
  return (
    <Stack spacing={2}>
      <CippDataTable
        title={`${prefix} templates in CIPP`}
        data={rows}
        simpleColumns={['Template', 'Type', 'State', 'Problem']}
        isFetching={isFetching}
      />
      <Typography variant="body2" color="text.secondary">
        The groups, Conditional Access policies and Intune policies every
        customer&apos;s baseline is built from. Loading them only adds them to
        CIPP&apos;s template library: no tenant changes.
      </Typography>
      {!ready && (
        <Alert severity="info">
          Set your business name and short name first: they go in every template
          name. {problems.join(' ')}
        </Alert>
      )}
      <Stack direction="row">
        <Button
          variant="contained"
          disabled={!ready || toLoad === 0 || load.isPending}
          onClick={() =>
            load.mutate({
              url: '/api/ExecBpSecuritySetup',
              data: { Action: 'InstallTemplates' },
            })
          }
        >
          {load.isPending
            ? 'Loading…'
            : toLoad
              ? `Load ${toLoad} template${toLoad === 1 ? '' : 's'}`
              : 'All templates loaded'}
        </Button>
      </Stack>
      <CippApiResults apiObject={load} />
    </Stack>
  )
}

/**
 * Community Additions > Business Premium security (add-on bp-security): set-up. Shows the baseline
 * version, holds the add-on's settings and its CIPP custom variables (business name and short name,
 * which go in every template name) and loads the templates into CIPP's template library.
 */
export const CippBpSecuritySetup = () => {
  const setup = ApiGetCall({
    url: '/api/ListBpSecurity',
    queryKey: 'BpSecuritySetup',
  })
  if (setup.isLoading) return <Skeleton variant="rounded" height={320} />
  if (setup.isError || !setup.data?.Templates)
    return (
      <Alert severity="error">
        The add-on&apos;s set-up couldn&apos;t be loaded.
      </Alert>
    )
  const {
    Versions,
    Variables,
    Ready,
    Problems,
    Prefix,
    Settings: saved,
    Definitions,
  } = setup.data
  return (
    <Stack spacing={3}>
      <Typography variant="body1">
        Business Premium security baseline {Versions?.Baseline}, questionnaire{' '}
        {Versions?.Questions}. The settings and templates below get CIPP ready.
      </Typography>
      {saved?.Missing?.length > 0 && (
        <Alert severity="warning">
          Some settings are still needed:{' '}
          {saved.Missing.map((m) => Definitions?.[m]?.label ?? m).join(', ')}.
        </Alert>
      )}
      <Settings
        key={setup.dataUpdatedAt ?? 'settings'}
        variables={Variables ?? []}
        definitions={Definitions ?? {}}
        saved={saved ?? {}}
      />
      <Templates
        templates={setup.data.Templates}
        prefix={Prefix}
        ready={!!Ready}
        problems={Problems ?? []}
        isFetching={setup.isFetching}
      />
    </Stack>
  )
}
