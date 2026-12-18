import { useEffect, useMemo, useState } from 'react'
import {
  Alert,
  Box,
  Button,
  Card,
  CardContent,
  CardHeader,
  Checkbox,
  Chip,
  Divider,
  FormControlLabel,
  MenuItem,
  Skeleton,
  Stack,
  Switch,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableRow,
  TextField,
  Typography,
} from '@mui/material'
import { Controller, useForm, useWatch } from 'react-hook-form'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import { CippApiResults } from '../../components/CippComponents/CippApiResults'
import { CippFormComponent } from '../../components/CippComponents/CippFormComponent'
import { useSettings } from '../../hooks/use-settings'
import countryList from '../../data/countryList'
import { when } from './CippBpSecurityDiscovery'
import { useOpenTab } from './CippBpSecurityTabs'

const columnLabel = {
  displayName: 'Name',
  userPrincipalName: 'Account',
  jobTitle: 'Job title',
  licence: 'Licence',
  lastSignIn: 'Last sign-in',
  roles: 'Roles',
  clientApp: 'Signs in with',
  lastSeen: 'Last seen',
  mailbox: 'Mailbox',
  forwardsTo: 'Forwards to',
}

const countryName = Object.fromEntries(countryList.map((c) => [c.Code, c.Name]))
const countryOption = (code) => ({
  label: countryName[code] ? `${countryName[code]} (${code})` : code,
  value: code,
})

/** Every question, in order. */
export const allQuestions = (questions) =>
  (questions?.sections ?? []).flatMap((s) => s.questions ?? [])

/** The rows a list question asks about, keyed as the server keys them (the key fields joined with '|'). */
export const rowsFor = (question, snapshot) => {
  if (question?.type !== 'confirmList' || !question.prefill?.startsWith('snapshot.')) return []
  const field = question.prefill.slice('snapshot.'.length)
  const keys = question.key ?? []
  return (snapshot?.[field] ?? [])
    .filter(Boolean)
    .map((row) => ({ key: keys.map((k) => String(row[k] ?? '')).join('|'), row }))
    .filter((r) => r.key.replace(/\|/g, ''))
}

/** Whether a question is asked, given the answers so far (as the server decides it). */
export const questionShown = (question, questions, answers) => {
  if (!question.showIf) return true
  const dependsOn = allQuestions(questions).find((q) => q.id === question.showIf.question)
  if (!dependsOn || !questionShown(dependsOn, questions, answers)) return false
  const value = answers?.[dependsOn.id]
  if (value === null || value === undefined) return false
  const picked = Array.isArray(value)
    ? value
    : typeof value === 'object'
      ? 'choice' in value
        ? [value.choice]
        : Object.values(value)
      : [value]
  if (question.showIf.includes) return picked.map(String).includes(String(question.showIf.includes))
  if (question.showIf.in) return picked.some((p) => question.showIf.in.includes(String(p)))
  return false
}

/** A person as a picker option: accounts by their sign-in name, anyone else by name. */
export const personOption = (person) =>
  person?.userPrincipalName
    ? {
        label: `${person.displayName || person.userPrincipalName} (${person.userPrincipalName})`,
        value: person.userPrincipalName,
        displayName: person.displayName || person.userPrincipalName,
      }
    : person?.displayName
      ? { label: person.displayName, value: person.displayName }
      : null

/** A picked option back as a person; an account is recognised by its sign-in name. */
export const optionPerson = (option, users = []) => {
  if (!option?.value) return null
  const user = users.find(
    (u) => u.userPrincipalName?.toLowerCase() === String(option.value).toLowerCase()
  )
  if (user) return { displayName: user.displayName, userPrincipalName: user.userPrincipalName }
  if (option.displayName) return { displayName: option.displayName, userPrincipalName: option.value }
  return { displayName: String(option.value), userPrincipalName: '' }
}

/** Whether a person is the one the question suggests from your settings (for example your support mailbox). */
export const isSuggested = (question, person) =>
  !!question?.suggestPerson &&
  String(person?.userPrincipalName ?? '').toLowerCase() ===
    String(question.suggestPerson.userPrincipalName).toLowerCase()

/** A form-safe key for an account (sign-in names have dots, which react-hook-form reads as paths). */
export const safeKey = (upn) => `m_${String(upn ?? '').toLowerCase().replace(/[^a-z0-9]/g, '_')}`

/** An option's label, marking the recommended one. */
const optionLabel = (o) => `${o.label}${o.recommended ? ' (recommended)' : ''}`

/**
 * What needs a look on each question, by question id: not answered (as last saved), or new or asked differently
 * since the answers were given (in the customer portal, or in an earlier round loaded from the History tab).
 */
export const flagsFor = (data) => {
  const flags = {}
  const add = (id, kind, text) => {
    if (!id) return
    flags[id] = [...(flags[id] ?? []), { kind, text }]
  }
  if (data?.Status !== 'signedOff') (data?.Problems ?? []).forEach((p) => add(p.question, 'missing', p.text))
  const since = data?.Basis?.label ? ` since ${data.Basis.label}` : ''
  ;(data?.Basis?.changes?.added ?? []).forEach((q) => add(q.id, 'new', `New question${since}`))
  ;(data?.Basis?.changes?.changed ?? []).forEach((q) =>
    add(q.id, 'changed', `Asked differently${since}: check the answer`)
  )
  return flags
}

/** How often the live view asks the portal for the customer's latest answers. */
export const LIVE_EVERY_MS = 10000

/** The questionnaire as the customer has it on the portal right now, for the read-only live view. */
export const liveData = (data, engagement) => ({
  ...data,
  Answers: engagement?.answers ?? {},
  Status: engagement?.answersStatus === 'signedOff' ? 'signedOff' : 'draft',
  Problems: engagement?.problems ?? [],
  Basis: null,
  Prefilled: false,
  SnapshotChanged: false,
  Live: engagement,
})

/** Where the answers came from, in a sentence. */
export const basisText = (b) =>
  `These answers came from ${b.label}: ${b.signedOff ? 'signed off' : 'last saved'}${b.by ? ` by ${b.by}` : ''}${
    b.at ? ` on ${when(b.at)}` : ''
  }${b.questionsVersion ? ` (questionnaire version ${b.questionsVersion})` : ''}.`

const questionAnchor = (id) => `bpq-${String(id).replace(/[^a-zA-Z0-9_-]/g, '-')}`

const Flagged = ({ question, flags, children }) =>
  flags ? (
    <Box
      id={questionAnchor(question.id)}
      sx={{
        borderLeft: 4,
        borderColor: flags.some((f) => f.kind === 'missing') ? 'warning.main' : 'info.main',
        pl: 2,
        scrollMarginTop: 96,
      }}
    >
      <Stack direction="row" spacing={1} flexWrap="wrap" useFlexGap sx={{ mb: 1 }}>
        {flags.map((f) => (
          <Chip
            key={f.kind}
            size="small"
            color={f.kind === 'missing' ? 'warning' : 'info'}
            label={f.kind === 'missing' ? `Not answered: ${f.text}` : f.text}
          />
        ))}
      </Stack>
      {children}
    </Box>
  ) : (
    <Box id={questionAnchor(question.id)} sx={{ scrollMarginTop: 96 }}>
      {children}
    </Box>
  )

const Basis = ({ data, list, flags, shown, signedOff }) => {
  const b = data.Basis
  const flagged = list.filter((q) => flags[q.id] && shown(q))
  const removed = b?.changes?.removed ?? []
  if (!b && !flagged.length) return null
  return (
    <Alert severity={flagged.length ? 'warning' : 'info'}>
      {b && <>{basisText(b)} </>}
      {signedOff
        ? 'They are signed off: reopen them to change anything.'
        : 'Check them before signing off: you can change any answer here.'}
      {flagged.length > 0 && (
        <>
          <Typography variant="body2" sx={{ fontWeight: 600, mt: 1 }}>
            {flagged.length === 1 ? '1 question needs' : `${flagged.length} questions need`} a look (marked below):
          </Typography>
          <ul style={{ margin: 0, paddingLeft: 20 }}>
            {flagged.map((q) => (
              <li key={q.id}>
                <Button
                  size="small"
                  sx={{ p: 0, minWidth: 0, textTransform: 'none', textAlign: 'left' }}
                  onClick={() =>
                    document.getElementById(questionAnchor(q.id))?.scrollIntoView({ behavior: 'smooth' })
                  }
                >
                  {q.text}
                </Button>{' '}
                <Typography component="span" variant="body2" color="text.secondary">
                  ({flags[q.id].map((f) => (f.kind === 'missing' ? 'not answered' : f.kind === 'new' ? 'new' : 'asked differently')).join(', ')})
                </Typography>
              </li>
            ))}
          </ul>
        </>
      )}
      {removed.length > 0 && (
        <Typography variant="body2" sx={{ mt: 1 }}>
          No longer asked: {removed.map((q) => q.text || q.id).join('; ')}.
        </Typography>
      )}
    </Alert>
  )
}

const optionFor = (question, value) => {
  const option = (question.options ?? []).find((o) => o.value === value)
  return option ? { label: optionLabel(option), value: option.value } : { label: value, value }
}

/** Answers (as stored) to form values. Field names are q0, q1… so question ids with dots stay flat. */
export const toForm = (questions, answers = {}, snapshot) =>
  Object.fromEntries(
    allQuestions(questions).map((q, i) => {
      const a = answers?.[q.id]
      switch (q.type) {
        case 'multi':
          return [`q${i}`, (a ?? []).map((v) => optionFor(q, v))]
        case 'countryList':
          return [`q${i}`, (a ?? []).map(countryOption)]
        case 'person':
          return [`q${i}`, personOption(a)]
        case 'people': {
          const list = Array.isArray(a) ? a : a ? [a] : []
          // The suggested contact (for example your support mailbox) is a tick box; everyone else is picked.
          if (q.suggestPerson)
            return [
              `q${i}`,
              {
                suggested: list.some((p) => isSuggested(q, p)),
                people: list.filter((p) => !isSuggested(q, p)).map(personOption).filter(Boolean),
              },
            ]
          return [`q${i}`, list.map(personOption).filter(Boolean)]
        }
        case 'peopleWithManager':
          return [
            `q${i}`,
            {
              people: (a ?? []).map((x) => personOption(x.person)).filter(Boolean),
              managers: Object.fromEntries(
                (a ?? [])
                  .filter((x) => x.person && x.manager)
                  .map((x) => [safeKey(x.person.userPrincipalName || x.person.displayName), personOption(x.manager)])
              ),
            },
          ]
        case 'confirmList':
          return [
            `q${i}`,
            Object.fromEntries(rowsFor(q, snapshot).map((r, j) => [`r${j}`, a?.[r.key] ?? ''])),
          ]
        case 'ipList':
          return [
            `q${i}`,
            { choice: a?.choice ?? '', ips: (a?.ips ?? []).map((ip) => ({ label: ip, value: ip })) },
          ]
        default:
          return [`q${i}`, a ?? '']
      }
    })
  )

/** Form values back to answers, in the shapes questions.json describes. Empty answers are left out. */
export const fromForm = (questions, values = {}, snapshot) => {
  const users = snapshot?.users ?? []
  const answers = {}
  allQuestions(questions).forEach((q, i) => {
    const v = values[`q${i}`]
    let a
    switch (q.type) {
      case 'multi':
      case 'countryList':
        a = (v ?? []).map((o) => o?.value).filter(Boolean)
        if (!a.length) a = undefined
        break
      case 'person':
        a = optionPerson(v, users) ?? undefined
        break
      case 'people':
        a = (q.suggestPerson ? v?.people ?? [] : v ?? []).map((o) => optionPerson(o, users)).filter(Boolean)
        if (q.suggestPerson && v?.suggested)
          a = [{ displayName: q.suggestPerson.displayName, userPrincipalName: q.suggestPerson.userPrincipalName }, ...a]
        if (!a.length) a = undefined
        break
      case 'peopleWithManager':
        a = (v?.people ?? [])
          .map((o) => optionPerson(o, users))
          .filter(Boolean)
          .map((person) => ({
            person,
            manager: optionPerson(v?.managers?.[safeKey(person.userPrincipalName || person.displayName)], users),
          }))
        if (!a.length) a = undefined
        break
      case 'confirmList': {
        const rows = rowsFor(q, snapshot)
        a = Object.fromEntries(
          rows.map((r, j) => [r.key, v?.[`r${j}`]]).filter(([, answer]) => answer)
        )
        if (!Object.keys(a).length) a = undefined
        break
      }
      case 'ipList':
        a = { choice: v?.choice ?? '', ips: (v?.ips ?? []).map((o) => o?.value).filter(Boolean) }
        if (!a.choice && !a.ips.length) a = undefined
        break
      default:
        a = typeof v === 'string' && v.trim() ? v.trim() : undefined
    }
    if (a !== undefined) answers[q.id] = a
  })
  return answers
}

/** What discovery found on computers and phones, in a sentence. */
export const devicesFound = (d) => {
  if (!d) return 'Run discovery to see which computers and phones are managed.'
  const count = (n, one, many) => `${n ?? 0} ${(n ?? 0) === 1 ? one : many}`
  const managed = (d.windows ?? 0) + (d.mac ?? 0) + (d.iPhone ?? 0) + (d.android ?? 0)
  const personal = d.personalComputers
    ? ` ${count(d.personalComputers, 'personal computer is', 'personal computers are')} signed in to work.`
    : ''
  if (!managed) return `Discovery found no computers or phones managed in Intune.${personal}`
  return (
    `Discovery found ${count(d.windows, 'Windows computer', 'Windows computers')} ` +
    `(${d.windowsCompliant ?? 0} compliant), ${count(d.mac, 'Mac', 'Macs')}, ` +
    `${count(d.iPhone, 'iPhone or iPad', 'iPhones or iPads')} and ${count(d.android, 'Android device', 'Android devices')} ` +
    `managed in Intune; ${count(d.companyComputers, 'computer is', 'computers are')} company-owned.${personal}`
  )
}

const cell = (value, field) => {
  if (Array.isArray(value)) return value.join(', ')
  if (field === 'lastSignIn' || field === 'lastSeen') return when(value)
  return value ?? ''
}

const ListQuestion = ({ question, index, rows, formControl, disabled }) =>
  rows.length ? (
    <Table size="small">
      <TableHead>
        <TableRow>
          {(question.columns ?? []).map((c) => (
            <TableCell key={c}>{columnLabel[c] ?? c}</TableCell>
          ))}
          <TableCell sx={{ minWidth: 260 }}>Answer</TableCell>
        </TableRow>
      </TableHead>
      <TableBody>
        {rows.map((r, j) => (
          <TableRow key={r.key}>
            {(question.columns ?? []).map((c) => (
              <TableCell key={c}>{cell(r.row[c], c)}</TableCell>
            ))}
            <TableCell>
              <Controller
                name={`q${index}.r${j}`}
                control={formControl.control}
                render={({ field }) => (
                  <TextField
                    select
                    size="small"
                    fullWidth
                    disabled={disabled}
                    value={field.value ?? ''}
                    onChange={(e) => field.onChange(e.target.value)}
                    slotProps={{ htmlInput: { 'aria-label': `${question.text} ${r.key}` } }}
                  >
                    <MenuItem value="">
                      <em>Not answered</em>
                    </MenuItem>
                    {(question.options ?? []).map((o) => (
                      <MenuItem key={o.value} value={o.value}>
                        {o.label}
                        {o.recommended ? ' (recommended)' : ''}
                      </MenuItem>
                    ))}
                  </TextField>
                )}
              />
            </TableCell>
          </TableRow>
        ))}
      </TableBody>
    </Table>
  ) : (
    <Typography variant="body2" color="text.secondary">
      Discovery found none, so there&apos;s nothing to answer here.
    </Typography>
  )

const Question = ({ question, questions, index, formControl, snapshot, answers, disabled }) => {
  const users = snapshot?.users ?? []
  const name = `q${index}`
  // Questions whose people come from another answer (for example accounts marked as a device or app).
  const [, sourceQuestion, sourceValues] = /^answer:([^=]+)=(.+)$/.exec(question.source ?? '') ?? []
  const sourceRows = sourceQuestion
    ? rowsFor(allQuestions(questions).find((q) => q.id === sourceQuestion), snapshot)
    : []
  const people = sourceQuestion
    ? users.filter((u) =>
        sourceRows.some(
          (r) =>
            r.key === u.userPrincipalName &&
            sourceValues.split(',').includes(answers?.[sourceQuestion]?.[r.key])
        )
      )
    : users
  const peopleOptions = people.filter((u) => !isSuggested(question, u)).map(personOption)
  const needsAccount = question.fills?.startsWith('group:') || question.id === questions.signOff?.by
  const label = `${question.text}${question.required ? '' : ' (optional)'}`
  const common = { label, helperText: question.help, formControl, disabled }
  const selected = (question.options ?? []).find((o) => o.value === answers?.[question.id])

  switch (question.type) {
    case 'single':
      return (
        <Stack spacing={0.5}>
          <CippFormComponent
            type="radio"
            name={name}
            {...common}
            options={(question.options ?? []).map((o) => ({
              label: optionLabel(o),
              value: o.value,
            }))}
          />
          {question.prefill === 'snapshot.devices' && (
            <Typography variant="body2" color="text.secondary">
              {devicesFound(snapshot?.devices)}
            </Typography>
          )}
          {selected?.means && (
            <Typography variant="body2" color="text.secondary">
              {selected.means}
            </Typography>
          )}
        </Stack>
      )
    case 'multi':
      return (
        <Stack spacing={0.5}>
          <CippFormComponent
            type="autoComplete"
            name={name}
            {...common}
            multiple
            creatable={false}
            options={(question.options ?? []).map((o) => ({
              label: optionLabel(o),
              value: o.value,
            }))}
          />
          {(question.options ?? [])
            .filter((o) => o.means && (answers?.[question.id] ?? []).includes(o.value))
            .map((o) => (
              <Typography key={o.value} variant="body2" color="text.secondary">
                {o.means}
              </Typography>
            ))}
        </Stack>
      )
    case 'text':
      return <CippFormComponent type="textField" name={name} {...common} multiline rows={2} />
    case 'email':
      return <CippFormComponent type="textField" name={name} {...common} />
    case 'person':
      return (
        <CippFormComponent
          type="autoComplete"
          name={name}
          {...common}
          multiple={false}
          creatable={!needsAccount}
          options={peopleOptions}
        />
      )
    case 'people':
      if (question.suggestPerson)
        // Your own contact (for example your support mailbox) is a tick box, ticked to start with.
        return (
          <Stack spacing={1}>
            <Typography variant="body2">{label}</Typography>
            {/* CIPP's own checkbox doesn't show a value set in advance, so this one is wired up directly. */}
            <Controller
              name={`${name}.suggested`}
              control={formControl.control}
              render={({ field }) => (
                <FormControlLabel
                  control={
                    <Checkbox
                      checked={!!field.value}
                      onChange={(e) => field.onChange(e.target.checked)}
                      onBlur={field.onBlur}
                      inputRef={field.ref}
                      disabled={disabled}
                    />
                  }
                  label={personOption(question.suggestPerson).label}
                />
              )}
            />
            <CippFormComponent
              type="autoComplete"
              name={`${name}.people`}
              label="People in the customer's business"
              helperText={question.help}
              formControl={formControl}
              disabled={disabled}
              multiple
              creatable={false}
              options={peopleOptions}
            />
          </Stack>
        )
      return (
        <CippFormComponent
          type="autoComplete"
          name={name}
          {...common}
          multiple
          creatable={false}
          options={peopleOptions}
        />
      )
    case 'countryList': {
      const seen = snapshot?.signInCountries ?? []
      return (
        <Stack spacing={0.5}>
          <CippFormComponent type="CountryCodeMultiSelect" name={name} {...common} />
          {seen.length > 0 && (
            <Typography variant="body2" color="text.secondary">
              Seen in the sign-in log:{' '}
              {seen
                .map((c) => `${countryName[c.country] ?? c.country} (${c.users} ${c.users === 1 ? 'person' : 'people'})`)
                .join(', ')}
              .
            </Typography>
          )}
        </Stack>
      )
    }
    case 'ipList':
      return (
        <Stack spacing={1}>
          <CippFormComponent
            type="radio"
            name={`${name}.choice`}
            {...common}
            options={(question.options ?? []).map((o) => ({
              label: optionLabel(o),
              value: o.value,
            }))}
          />
          {answers?.[question.id]?.choice === 'has' && (
            <CippFormComponent
              type="autoComplete"
              name={`${name}.ips`}
              label="Office internet addresses (type one to add it)"
              formControl={formControl}
              disabled={disabled}
              multiple
              creatable
              options={(snapshot?.signInIps ?? []).map((ip) => ({
                label: `${ip.ip} (${[ip.city, ip.country].filter(Boolean).join(', ')}; ${ip.users} ${ip.users === 1 ? 'person' : 'people'})`,
                value: ip.ip,
              }))}
            />
          )}
        </Stack>
      )
    case 'confirmList':
      return (
        <Stack spacing={1}>
          <Typography variant="subtitle2">{label}</Typography>
          {question.help && (
            <Typography variant="body2" color="text.secondary">
              {question.help}
            </Typography>
          )}
          <ListQuestion
            question={question}
            index={index}
            rows={rowsFor(question, snapshot)}
            formControl={formControl}
            disabled={disabled}
          />
          {(question.options ?? [])
            .filter((o) => o.means && Object.values(answers?.[question.id] ?? {}).includes(o.value))
            .map((o) => (
              <Typography key={o.value} variant="body2" color="text.secondary">
                {o.label}: {o.means}
              </Typography>
            ))}
        </Stack>
      )
    case 'peopleWithManager': {
      const picked = answers?.[question.id] ?? []
      return (
        <Stack spacing={1}>
          <CippFormComponent
            type="autoComplete"
            name={`${name}.people`}
            {...common}
            multiple
            creatable={false}
            options={peopleOptions}
          />
          {picked.map((x) => (
            <CippFormComponent
              key={x.person.userPrincipalName || x.person.displayName}
              type="autoComplete"
              name={`${name}.managers.${safeKey(x.person.userPrincipalName || x.person.displayName)}`}
              label={`${x.person.displayName}'s manager`}
              formControl={formControl}
              disabled={disabled}
              multiple={false}
              creatable={false}
              options={users.map(personOption)}
            />
          ))}
        </Stack>
      )
    }
    default:
      return null
  }
}

const Form = ({ data, snapshot, tenant, queryKey, onSaved }) => {
  const questions = data.Questions
  const list = useMemo(() => allQuestions(questions), [questions])
  const formControl = useForm({
    mode: 'onChange',
    defaultValues: toForm(questions, data.Answers ?? {}, snapshot),
  })
  const values = useWatch({ control: formControl.control })
  const answers = useMemo(() => fromForm(questions, values, snapshot), [questions, values, snapshot])
  const save = ApiPostCall({ relatedQueryKeys: [queryKey, `BpSecurityPlan-${tenant}`] })
  const [agreed, setAgreed] = useState(false)
  const live = data.Live
  const signedOff = data.Status === 'signedOff'
  const locked = signedOff || !!live
  const approver = answers[questions.signOff?.by]
  const flags = useMemo(() => flagsFor(data), [data])
  const shown = (q) => questionShown(q, questions, answers)

  // A person picked for manager approval starts with the manager recorded in Microsoft 365.
  useEffect(() => {
    list.forEach((q, i) => {
      if (q.type !== 'peopleWithManager') return
      ;(answers[q.id] ?? []).forEach((x) => {
        const key = safeKey(x.person.userPrincipalName || x.person.displayName)
        const recorded = (snapshot?.users ?? []).find(
          (u) => u.userPrincipalName === x.person.userPrincipalName
        )?.manager
        if (!x.manager && recorded?.userPrincipalName) {
          formControl.setValue(`q${i}.managers.${key}`, personOption(recorded))
        }
      })
    })
  }, [answers, list, snapshot, formControl])

  const send = (Action, extra = {}) =>
    save.mutate(
      { url: '/api/ExecBpSecurityQuestionnaire', data: { tenantFilter: tenant, Action, Answers: answers, ...extra } },
      // Sign-off refused still saves the answers: show what is missing either way.
      { onSettled: () => onSaved?.() }
    )

  return (
    <Stack spacing={3}>
      {live ? (
        <Alert severity="info">
          Showing the customer&apos;s answers on the portal as they type (checked every {LIVE_EVERY_MS / 1000}{' '}
          seconds).{' '}
          {live.savedAt ? `Last saved ${when(live.savedAt)} by ${live.savedBy}.` : 'Nothing saved by the customer yet.'}
          {signedOff ? ' The approver has signed them off.' : ''} You can&apos;t change answers here: the customer
          changes them on the portal. Turn this off and copy the answers into CIPP on the Customer portal tab to work
          on them in CIPP.
        </Alert>
      ) : signedOff ? (
        <Alert
          severity="success"
          action={
            <Button color="inherit" size="small" disabled={save.isPending} onClick={() => save.mutate({ url: '/api/ExecBpSecurityQuestionnaire', data: { tenantFilter: tenant, Action: 'Reopen' } })}>
              Reopen
            </Button>
          }
        >
          Signed off by {data.SignOff?.approver?.displayName} on {when(data.SignOff?.at)}
          {data.SignOff?.recordedBy ? ` (recorded by ${data.SignOff.recordedBy})` : ''}. The
          answers are locked: reopen them to change anything.
        </Alert>
      ) : data.Prefilled ? (
        <Alert severity="info">
          Pre-filled from discovery taken {when(data.SnapshotTakenAt)}. Check every answer with
          the customer.
        </Alert>
      ) : (
        <Typography variant="body2" color="text.secondary">
          Draft saved {when(data.SavedAt)}
          {data.SavedBy ? ` by ${data.SavedBy}` : ''}.
        </Typography>
      )}
      <Basis data={data} list={list} flags={flags} shown={shown} signedOff={signedOff} />
      {data.SnapshotChanged && !signedOff && (
        <Alert severity="info">
          Discovery was run again after these answers were saved. Check the lists for new
          accounts, sign-ins or forwarding.
        </Alert>
      )}

      {(questions.sections ?? []).map((section) => (
        <Stack key={section.id} spacing={2}>
          <Divider />
          <Typography variant="h6">{section.title}</Typography>
          {section.intro && (
            <Typography variant="body2" color="text.secondary">
              {section.intro}
            </Typography>
          )}
          {section.questions
            .filter(shown)
            .map((q) => (
              <Flagged key={q.id} question={q} flags={flags[q.id]}>
                <Question
                  question={q}
                  questions={questions}
                  index={list.indexOf(q)}
                  formControl={formControl}
                  snapshot={snapshot}
                  answers={answers}
                  disabled={locked}
                />
              </Flagged>
            ))}
        </Stack>
      ))}

      <Divider />
      {live && !signedOff && (data.Problems ?? []).length > 0 && (
        <Alert severity="warning">
          <strong>Still to answer on the portal:</strong>
          <ul style={{ margin: 0, paddingLeft: 20 }}>
            {data.Problems.map((p, i) => (
              <li key={i}>
                {p.section}: {p.asked} {p.text}
              </li>
            ))}
          </ul>
        </Alert>
      )}
      {!locked && (
        <Stack spacing={2}>
          {(data.Problems ?? []).length > 0 ? (
            <Alert severity="warning">
              <strong>Before sign-off (as last saved):</strong>
              <ul style={{ margin: 0, paddingLeft: 20 }}>
                {data.Problems.map((p, i) => (
                  <li key={i}>
                    {p.section}: {p.asked} {p.text}
                  </li>
                ))}
              </ul>
            </Alert>
          ) : (
            data.Status === 'draft' && <Alert severity="success">The saved answers are ready to sign off.</Alert>
          )}
          <Stack direction="row" spacing={2}>
            <Button variant="contained" disabled={save.isPending} onClick={() => send('Save')}>
              {save.isPending ? 'Saving…' : 'Save answers'}
            </Button>
          </Stack>
          <Typography variant="subtitle1">Sign-off</Typography>
          <Typography variant="body2">&ldquo;{questions.signOff?.declaration}&rdquo;</Typography>
          <FormControlLabel
            control={<Checkbox checked={agreed} onChange={(e) => setAgreed(e.target.checked)} />}
            label={`${approver?.displayName ?? 'The approver'} agreed to this on the call`}
          />
          <Stack direction="row">
            <Button
              variant="outlined"
              disabled={!agreed || !approver || save.isPending}
              onClick={() => send('SignOff', { Approved: true })}
            >
              Record sign-off
            </Button>
          </Stack>
        </Stack>
      )}
      <CippApiResults apiObject={save} />
    </Stack>
  )
}

/**
 * Community Additions > Business Premium security (add-on bp-security): the questionnaire for the tenant picked at
 * the top of CIPP, pre-filled from discovery. We fill it in with the customer on a call, save it as a draft and
 * record the approver's sign-off. Only CIPP's own storage changes: nothing in the tenant.
 */
export const CippBpSecurityQuestionnaire = () => {
  const tenant = useSettings()?.currentTenant
  const single = !!tenant && tenant !== 'AllTenants'
  const queryKey = `BpSecurityQuestionnaire-${tenant}`
  const discovery = ApiGetCall({
    url: '/api/ListBpSecurityDiscovery',
    data: { tenantFilter: tenant },
    queryKey: `BpSecurityDiscovery-${tenant}`,
    waiting: single,
  })
  const questionnaire = ApiGetCall({
    url: '/api/ListBpSecurityQuestionnaire',
    data: { tenantFilter: tenant },
    queryKey,
    waiting: single,
  })
  const [following, setFollowing] = useState(false)
  const openTab = useOpenTab()
  // Same query as the Customer portal tab, so both show the same engagement.
  const portal = ApiGetCall({
    url: '/api/ListBpSecurityPortal',
    data: { tenantFilter: tenant },
    queryKey: `BpSecurityPortal-${tenant}`,
    waiting: single,
    refetchInterval: following ? LIVE_EVERY_MS : false,
  })
  const engagement = portal.data?.Engagement
  const canFollow = !!engagement && engagement.status !== 'closed' && portal.data?.Invite?.status !== 'closed'
  const live = following && canFollow
  const snapshot = discovery.data?.Snapshot

  return (
    <Card>
      <CardHeader title={single ? `Questionnaire: ${tenant}` : 'Questionnaire'} />
      <Divider />
      <CardContent>
        {!single ? (
          <Alert severity="info">Pick a customer tenant at the top of CIPP to fill in its questionnaire.</Alert>
        ) : discovery.isLoading || questionnaire.isLoading ? (
          <Skeleton variant="rounded" height={200} />
        ) : questionnaire.isError || !questionnaire.data?.Questions ? (
          <Alert severity="error">The questionnaire couldn&apos;t be loaded.</Alert>
        ) : !snapshot ? (
          <Alert severity="info">
            Run discovery for this tenant first: the questions are about what it finds.
          </Alert>
        ) : (
          <Stack spacing={2}>
            {canFollow && (
              <Stack direction="row" spacing={2} alignItems="center" flexWrap="wrap" useFlexGap>
                <FormControlLabel
                  control={<Switch checked={following} onChange={(e) => setFollowing(e.target.checked)} />}
                  label="Follow the customer's answers on the portal live"
                />
                {!live && (
                  <Typography variant="body2" color="text.secondary">
                    Shows what the customer is filling in on the portal, so you can go through it with them on a
                    call. To work on the answers in CIPP, copy them in on the{' '}
                    <Button size="small" onClick={() => openTab('Customer portal')}>
                      Customer portal tab
                    </Button>
                  </Typography>
                )}
              </Stack>
            )}
            {live ? (
              <Form
                key={`live-${engagement.revision}-${engagement.savedAt}-${snapshot.takenAt}`}
                data={liveData(questionnaire.data, engagement)}
                snapshot={snapshot}
                tenant={tenant}
                queryKey={queryKey}
              />
            ) : (
              <Form
                key={`${questionnaire.dataUpdatedAt}-${snapshot.takenAt}`}
                data={questionnaire.data}
                snapshot={snapshot}
                tenant={tenant}
                queryKey={queryKey}
                onSaved={() => questionnaire.refetch()}
              />
            )}
          </Stack>
        )}
      </CardContent>
    </Card>
  )
}
