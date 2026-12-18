import { createContext, useContext } from 'react'

/** Lets one tab of the Business Premium security page open another, by its label. */
export const BpSecurityTabs = createContext({ open: () => {} })

export const useOpenTab = () => useContext(BpSecurityTabs).open
