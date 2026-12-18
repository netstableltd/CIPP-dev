---
description: Set up Microsoft 365 Business Premium security for a customer in stages, from one baseline and a questionnaire.
---

# Business Premium security

**Business Premium security** (add-on `bp-security`) sets up Conditional Access, Intune and CIPP standards for a
Business Premium customer from one baseline, switched on in waves. It is built on **CIPP Baselines**: CIPP deploys
the policies and watches them for drift, and the add-on adds what CIPP doesn't have: the customer questionnaire, a
check of who would be blocked before each wave, and tickets for the work done by hand.

What the baseline contains, and why: [The baseline](baseline.md).

The page has seven tabs, left to right in the order you use them (0.9.0): **Set-up**, **Discovery**, **Customer
portal**, **Questionnaire**, **Plan**, **Rollout** and **History**. It opens on **Discovery**.

## What's new in 0.9.1

* The **Plan** and **Rollout** tabs load again each time you open them, so they no longer show warnings that were already sorted (answers signed off, templates loaded).

## What's new in 0.9.0

* **Set-up**: type the customer portal's address and press **Fill in from the portal**: the portal publishes its two
  app IDs, so you don't have to look them up in Entra.
* **Customer portal**: you pick the approver yourself, when inviting and with **Change approver or contacts**. The
  answers then name the same person, in CIPP's draft and on the portal. If the customer's answers name someone else
  (only the approver contact can sign off, and only if the answers name them), the tab warns you and offers **Make
  them the approver**.
* **Questionnaire**: **Follow the customer's answers on the portal live** shows what the customer is filling in on
  the portal, updated every 10 seconds, so you can go through it with them on a call. It's read-only: copy the
  answers into CIPP on the **Customer portal** tab to work on them.
* **Admin sign-in** can be mixed: some admins with a security key or passkey, others with Microsoft Authenticator.
  The questionnaire then lists the admins with a choice for each. Admins on Authenticator go in the group **Admins
  Authenticator**, which CA02 leaves out and the new CA10 covers (questionnaire 1.4.0). Load the templates again
  on the **Set-up** tab, and press **Send latest discovery** for customers already invited, so they get the new
  question.

## Rollout: applying the plan (0.8.0)

Once the customer's answers are signed off (and copied in from the customer portal, if they used it), the
**Rollout** tab builds the plan in their tenant. You need **Tenant.Administration.ReadWrite**.

**Apply** asks first, then:

1. Makes this tenant's own copy of each sign-in (Conditional Access) policy, with its allowed countries, office
   internet addresses and the choices from the answers. The copies go in CIPP's template library (marked with the
   add-on and the tenant).
2. Sets the tenant's custom variables, for example `%BP_OfficeIP%`.
3. Makes the groups and adds the people the answers name. Nobody is ever removed from a group.
4. Makes one **CIPP baseline** for the tenant with a stage per wave, and runs it. Every policy starts in
   **report-only**, so nobody is blocked yet. The standards and Intune policies in the plan go in at the same time.

The stages:

| Stage | What it does |
| --- | --- |
| 1. Build | Everything in report-only. |
| 2. Wave 1 | Admins, legacy sign-in, device code. Security Defaults are switched off. |
| 3. Wave 2: early adopters | MFA and secure registration for the early adopters only (skipped if nobody is named). |
| 4. Wave 2: everyone | The same for everyone; the early adopters' copies are switched off. |
| 5. Wave 3 | Countries, devices and phones. |

Before each wave, **Check who it would block** reads the last 7 days of sign-ins and lists who the wave's
policies would have blocked or asked for more, while they were in report-only. Fix or exclude them, then
**Move to** the next wave. The baseline runs straight away. **Back one stage** puts the last wave's policies back to
report-only.

**Apply again** after the answers change: it updates the policies, groups and baseline, and keeps the stage the
tenant is at. CIPP's own Baselines page shows the same baseline, its drift and its history; change it from the
add-on, not there, or the next Apply overwrites your change.

**Tickets**: with the tenant mapped to an Atera customer (Integrations > Atera > Tenant Mapping), raise the plan's
tasks as Atera tickets one stage at a time. Each task is raised once. The ticket's end user is the approver if they
are an Atera contact.

## History: asking again (0.7.0)

Each time the customer signs the answers off (on a call, or in the customer portal) is a **round**. CIPP keeps a
copy of every round: the answers, who signed off, how, and which version of the questionnaire they answered.

The **History** tab lists the rounds, newest first, and compares the last round with today's questions:

- **Up to date**: nothing needs asking again.
- **Ask the customer again**: it lists the questions that were added, changed or are no longer asked since the last
  round. Changes to help text alone don't count.

To ask again, press **Start a new round**. The signed-off answers become a draft again, kept as they were, so the
customer only checks them and answers what's new. A questionnaire still open in the customer portal is closed.
Then invite the customer from the **Customer portal** tab, or go through it on a call. When they sign off, it
becomes the next round. Earlier rounds are never changed.

Answers signed off before 0.7.0 show as round 1. CIPP didn't keep the questions they answered, so the tab goes by
the questionnaire version number for them.

**Load into questionnaire** (0.8.1) puts a round's answers back on the **Questionnaire** tab as a draft, after a
confirm, to go through them with the customer. It replaces the answers there; answers signed off now stay in the
history as their own round. Rounds from before 0.7.0 can't be loaded.

## Checking answers on the Questionnaire tab (0.8.1)

When the answers came from the customer portal or from an earlier round, the **Questionnaire** tab says so: where
they came from, who gave them and when. Questions that need a look are marked with a coloured edge and listed at
the top (click one to jump to it):

- **Not answered**: what still stops sign-off, as last saved.
- **New question**: added since the customer answered.
- **Asked differently**: the question or its choices changed since, so check the answer still fits.

Questions no longer asked are listed too. Change any answer and save, then sign off as usual. Answers the customer
signed off in the portal arrive signed off: press **Reopen** to change them.

## Customer portal (0.6.0)

Instead of going through the questionnaire on a call, the customer can answer it themselves on your own customer
portal: a separate web app, hosted by you, where their staff sign in with their own Microsoft 365 accounts. The
portal never calls CIPP or the customer's tenant; CIPP calls the portal.

**Setting up** (once): in the **Set-up** tab type the portal's address and press **Fill in from the portal** for its
two app IDs (the multi-tenant sign-in app customers sign in with, and the API app in your own tenant that CIPP
calls). The portal publishes them at `<address>/api/portal/about`; you can also copy them from Entra (App
registrations, Application (client) ID). Give this CIPP's managed identity the API app's
`Engagements.Manage` app role, and add the identity's client ID to the portal's allowed callers.

**Inviting a customer**: open the **Customer portal** tab with the tenant picked. Run discovery first. Pick the
approver (it starts with the one the questionnaire names; the answers then name whoever you pick) and add anyone else who should help answer (they can't sign off). **Invite**:

* adds the portal's sign-in app to the customer's tenant and gives it admin consent for sign-in only (openid,
  profile, email), so staff aren't asked to approve an app. This is the only change in the tenant.
* opens the questionnaire on the portal with the answers so far (or discovery's suggestions) and what discovery
  found: people, admins, sign-in locations, older sign-ins, devices and forwarding. Discovery's flags and checks
  stay in CIPP. The portal deletes what discovery found 30 days after sign-off.

Send the customer the portal's address: they sign in, the portal checks they're one of the contacts in that tenant,
and their answers save as they go. Only the approver can sign off.

The staff contact has a tick box for your support mailbox (Set-up tab), "<your business name> support", ticked to
start with, and a picker for people in the customer's business; they can untick it. A licence CIPP has no name for shows as "Other licence".

**Following up**: the tab shows each contact and whether they've signed in, how far the answers are, what still
needs answering and a log of who changed what.

* **Copy answers into CIPP** brings the customer's answers in: signed off once the approver has signed off
  (recorded as signed off in the portal, with the account they signed in with), otherwise as a draft. It doesn't
  overwrite answers already signed off in CIPP. Then press **Check them on the Questionnaire tab** to see what the
  customer picked (see *Checking answers on the Questionnaire tab*).
* **Send latest discovery** after running discovery again (not once signed off).
* **Change approver or contacts**, **Reopen** (the customer can change signed-off answers and must sign off again) and
  **Close** (the customer can no longer open it; inviting again starts afresh).

You need **Tenant.Administration.ReadWrite** for these, **Tenant.Administration.Read** to see the tab. CIPP keeps
which portal engagement belongs to each tenant in table `BpSecurityPortal`.

## Plan (0.5.0)

The **Plan** tab shows what the add-on would build for the customer, worked out from the saved answers and the
discovery snapshot. It is a preview: nothing is created or changed. You need **Tenant.Administration.Read**.

* **Sign-in rules**: each Conditional Access policy, whether it's included, any variant (for example Authenticator
  instead of a security key for admins) and the wave it's switched on in. Policies the tenant already has are
  listed, so you can decide what happens to them before wave 1.
* **Groups** and who goes in them, **named locations** (office IPs, allowed countries) and the **custom variables**
  set for this tenant (for example `%BP_OfficeIP%`).
* **Intune templates** and **standards**, with the settings the answers chose.
* **Tickets**: the Atera tickets for each stage, who they're assigned to, what each is about (for example the
  leavers' accounts) and roughly how long they take.
* **Why**: every choice names the answers that led to it.
* Warnings point out what to check first: no early adopters, countries in the sign-in log that would be blocked,
  staff without the licences, a missing setting.

A plan from draft answers can still change; sign the answers off first for the plan you'll apply. The Rollout
tab applies it (0.8.0).

## Questionnaire (0.4.0, account types 0.4.1)

Run discovery first: the questions are about what it finds. Open the **Questionnaire** tab with the customer's
tenant picked and go through it with the customer on a call. Nothing in the tenant changes: the answers are kept in
CIPP (table `BpSecurityAnswers`). You need **Tenant.Administration.ReadWrite** to save, **Tenant.Administration.Read**
to see it.

* **Pre-filled from discovery**: the approver (the tenant's technical contact, or a Global Administrator), what each
  account is, whether everyone already uses Microsoft Authenticator, office internet connections (used by 2 or more
  people) and which computers people use. Admin rights, older sign-ins and forwarding are left for the customer,
  except that your own setup accounts keep their admin rights.
* **Account types**: member of staff, leaver, shared, your setup account, service account, device (scanner or
  copier) and reports only (for example DMARC). Put the names of your setup accounts in the add-on's settings
  (**Your setup account names**, wildcards allowed, for example `ab-admin@*.onmicrosoft.com`) and discovery marks
  them before the customer sees the list. Discovery also suggests service accounts and report mailboxes from their
  names (the lists are in `baseline.json` under `discovery`). Setup accounts are left out of the company-computer
  rule; report mailboxes become shared mailboxes with no sign-in. Run discovery again after changing the setting.
* **Follow-up questions** appear when an answer needs them (for example who needs a security key).
* **Save answers** keeps a draft. The list at the bottom shows what still stops sign-off, as last saved.
* **Sign-off**: read the declaration to the approver, tick that they agreed on the call and click **Record
  sign-off**. CIPP records who agreed, who recorded it and when. Signed-off answers are locked; **Reopen** turns
  them back into a draft, and they need signing off again.
* If discovery is run again after answers were saved, the page says so: check the lists for new accounts,
  sign-ins or forwarding. Rows that are no longer there are dropped when you save.

The questions are in `questions.json`. Later the customer portal will show the same questions.

## Discovery (0.3.0)

Pick a customer tenant at the top of CIPP, open **Community Additions > Business Premium security** and click
**Run discovery**. It takes a read-only snapshot of the tenant: nothing in the tenant changes. You need the
**Tenant.Administration.ReadWrite** permission to run it, and **Tenant.Administration.Read** to see it.

* **To raise with the customer**: members of staff without the Entra ID P1 and Intune service plans (in Business
  Premium, including "no Teams" versions, E3 and E5), Conditional Access
  policies already in place, people without MFA or approving only by text or call, accounts with no sign-in for 90
  days, shared mailboxes that can be signed in to, admins without MFA, older sign-ins (for example a scanner sending
  email), sign-ins from other countries and email forwarded outside the business.
* **Ready check**: Business Premium coverage, security defaults (switched off when Conditional Access takes over),
  the Conditional Access policies already there and a suggested approver.
* **Tables** for accounts (with a suggestion: member of staff, leaver, shared, device or app), admin rights,
  internet connections (one used by several people is probably an office), countries, older sign-ins and
  forwarding. These pre-fill the questionnaire; the customer confirms every answer.

Where the data comes from: CIPP's own cached tenant data (users, MFA, roles, mailboxes, devices, domains, security
defaults, Conditional Access), plus the sign-in log for the last 30 days (needs Entra ID P1; read a day at a time) and managers, read live.
If CIPP's data is missing or more than 2 days old, the page says so: click **Refresh CIPP's data**, wait a few
minutes and run discovery again. Each run replaces the tenant's last snapshot (table `BpSecuritySnapshots`).

The rules (days, how many people make an office, which service plans count, home countries) are in the `discovery`
block of `baseline.json`.

## Getting CIPP ready (0.2.0)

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

The rest of customer onboarding (the questionnaire, the plan preview, applying and moving through the waves) comes
in the next versions. How it will work: the plan's process flow and decision structure.
