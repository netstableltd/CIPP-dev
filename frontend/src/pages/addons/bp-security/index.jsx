import { CardContent, Stack } from '@mui/material'
import { Layout as DashboardLayout } from '../../../layouts/index'
import CippPageCard from '../../../components/CippCards/CippPageCard'
import { CippBpSecuritySetup } from '../../../addons/bp-security/CippBpSecuritySetup'
import { CippBpSecurityDiscovery } from '../../../addons/bp-security/CippBpSecurityDiscovery'

const Page = () => (
  <CippPageCard title="Business Premium security" hideBackButton>
    <CardContent>
      <Stack spacing={3}>
        <CippBpSecurityDiscovery />
        <CippBpSecuritySetup />
      </Stack>
    </CardContent>
  </CippPageCard>
)

Page.getLayout = (page) => <DashboardLayout>{page}</DashboardLayout>

export default Page
