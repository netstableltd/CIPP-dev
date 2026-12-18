import { useMemo, useState } from 'react'
import { Box, CardContent, Tab, Tabs } from '@mui/material'
import { Layout as DashboardLayout } from '../../../layouts/index'
import CippPageCard from '../../../components/CippCards/CippPageCard'
import { CippBpSecuritySetup } from '../../../addons/bp-security/CippBpSecuritySetup'
import { CippBpSecurityDiscovery } from '../../../addons/bp-security/CippBpSecurityDiscovery'
import { CippBpSecurityQuestionnaire } from '../../../addons/bp-security/CippBpSecurityQuestionnaire'
import { CippBpSecurityPlan } from '../../../addons/bp-security/CippBpSecurityPlan'
import { CippBpSecurityPortal } from '../../../addons/bp-security/CippBpSecurityPortal'
import { CippBpSecurityHistory } from '../../../addons/bp-security/CippBpSecurityHistory'
import { CippBpSecurityRollout } from '../../../addons/bp-security/CippBpSecurityRollout'
import { BpSecurityTabs } from '../../../addons/bp-security/CippBpSecurityTabs'

const parts = [
  { label: 'Set-up', Part: CippBpSecuritySetup },
  { label: 'Discovery', Part: CippBpSecurityDiscovery },
  { label: 'Customer portal', Part: CippBpSecurityPortal },
  { label: 'Questionnaire', Part: CippBpSecurityQuestionnaire },
  { label: 'Plan', Part: CippBpSecurityPlan },
  { label: 'Rollout', Part: CippBpSecurityRollout },
  { label: 'History', Part: CippBpSecurityHistory },
]

const Page = () => {
  // Opens on Discovery: set-up is done once.
  const [tab, setTab] = useState(1)
  const { Part } = parts[tab]
  const tabs = useMemo(
    () => ({
      open: (label) => {
        const i = parts.findIndex((p) => p.label === label)
        if (i >= 0) setTab(i)
      },
    }),
    []
  )
  return (
    <CippPageCard title="Business Premium security" hideBackButton>
      <CardContent>
        <Tabs value={tab} onChange={(e, value) => setTab(value)} sx={{ mb: 3 }}>
          {parts.map((p) => (
            <Tab key={p.label} label={p.label} />
          ))}
        </Tabs>
        <BpSecurityTabs.Provider value={tabs}>
          <Box>
            <Part />
          </Box>
        </BpSecurityTabs.Provider>
      </CardContent>
    </CippPageCard>
  )
}

Page.getLayout = (page) => <DashboardLayout>{page}</DashboardLayout>

export default Page
