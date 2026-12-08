---
description: Set up Microsoft 365 Business Premium security for a customer in stages, from one baseline and a questionnaire.
---

# Business Premium security

**Business Premium security** (add-on `bp-security`) sets up Conditional Access, Intune and CIPP standards for a
Business Premium customer from one baseline, switched on in waves. It is built on **CIPP Baselines**: CIPP deploys
the policies and watches them for drift, and the add-on adds what CIPP doesn't have: the customer questionnaire, a
check of who would be blocked before each wave, and tickets for the work done by hand.

What the baseline contains, and why: [The baseline](baseline.md).

## This version (0.2.0): getting CIPP ready

Open **Community Additions > Business Premium security**. You need the **CIPP.AppSettings.ReadWrite** permission.

* **Settings** come first.
  * **Your business name** and **Short name** are CIPP custom variables for all tenants, `%BP_BusinessName%` and
    `%BP_ShortName%`, so they also show under CIPP's **Custom Variables**. Changing them needs the
    **Tenant.GlobalVariables.ReadWrite** permission. A tenant's own value for them is not used.
    * Customers see the business name in the questionnaire, the declaration and the staff email. While it isn't
      set, the page suggests your CIPP partner tenant's name.
    * The short name is 2 to 6 letters or numbers and goes in front of every policy and group name, with `-BP`:
      `AB` gives `AB-BP CA01 Require MFA for all users`. Choose it once: CIPP finds a policy in a tenant by its
      name, so changing it after customers have the policies gives them a second copy.
  * Kept in this CIPP only, never in the add-on's files:
    * **Your support mailbox**: where phishing reports go when a customer picks you rather than an internal
      address. Needed.
    * **Lead technician** and **Technician**: who tickets are assigned to by default.
* **Templates in CIPP** (titled with your prefix, for example **AB-BP templates in CIPP**) lists every group, Conditional Access policy and Intune policy the baseline uses, and
  whether it is in CIPP's template library. **Load templates** adds the missing ones and updates the ones that have
  changed since. This only changes the template library: no tenant is touched.
  * Each template has a fixed ID, so customers' baselines keep pointing at the right one when a new version of the
    add-on updates it.
  * A template under the same ID that the add-on didn't write is never overwritten (shown as **Another template
    uses this ID**).
  * An Intune template CIPP says can't be deployed is not loaded (shown as **Can't be deployed**; hover for why).
  * The templates also show in CIPP's own template pages, where you can tag them into a package. Updating keeps the
    tag.

Customer onboarding (discovery, the questionnaire, the plan preview, applying and moving through the waves) comes
in the next versions. How it will work: the plan's process flow and decision structure.
