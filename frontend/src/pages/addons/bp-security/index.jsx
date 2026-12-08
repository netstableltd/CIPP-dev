import { CardContent } from '@mui/material'
import { Layout as DashboardLayout } from '../../../layouts/index'
import CippPageCard from '../../../components/CippCards/CippPageCard'
import { CippBpSecuritySetup } from '../../../addons/bp-security/CippBpSecuritySetup'

const Page = () => (
  <CippPageCard title="Business Premium security" hideBackButton>
    <CardContent>
      <CippBpSecuritySetup />
    </CardContent>
  </CippPageCard>
)

Page.getLayout = (page) => <DashboardLayout>{page}</DashboardLayout>

export default Page
