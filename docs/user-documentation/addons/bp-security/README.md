---
description: Set up Microsoft 365 Business Premium security for a customer in stages, from one baseline and a questionnaire.
---

# Business Premium security

**Business Premium security** (add-on `bp-security`) sets up Conditional Access, Intune and CIPP standards for a
Business Premium customer from one baseline, switched on in waves. It is built on **CIPP Baselines**: CIPP deploys
the policies and watches them for drift, and the add-on adds what CIPP doesn't have: the customer questionnaire, a
check of who would be blocked before each wave, and Atera tickets for the work done by hand.

What the baseline contains, and why: [The baseline](baseline.md).

## This version (0.1.0): getting CIPP ready

Open **Community Additions > Business Premium security**. You need the **CIPP.AppSettings.ReadWrite** permission.

* **NS-BP templates in CIPP** lists every group, Conditional Access policy and Intune policy the baseline uses, and
  whether it is in CIPP's template library. **Load templates** adds the missing ones and updates the ones that have
  changed since. This only changes the template library: no tenant is touched.
  * Each template has a fixed ID, so customers' baselines keep pointing at the right one when a new version of the
    add-on updates it.
  * A template under the same ID that the add-on didn't write is never overwritten (shown as **Another template
    uses this ID**).
  * An Intune template CIPP says can't be deployed is not loaded (shown as **Can't be deployed**; hover for why).
  * The templates also show in CIPP's own template pages, where you can tag them into a package. Updating keeps the
    tag.
* **Settings** are kept in this CIPP only, never in the add-on's files:
  * **Netstable support mailbox**: where phishing reports go when a customer picks Netstable support. Needed.
  * **Atera technicians** for lead and technician tickets: who tickets are assigned to by default.

Customer onboarding (discovery, the questionnaire, the plan preview, applying and moving through the waves) comes
in the next versions. How it will work: the plan's process flow and decision structure.
