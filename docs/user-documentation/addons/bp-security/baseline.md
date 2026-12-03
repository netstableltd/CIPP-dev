# Business Premium security baseline (version 1.0.0)

The settings every Business Premium customer gets. The questionnaire only switches parts on or off, picks between
fixed options and fills in names, office IP addresses and countries. Nothing is made up for one customer: an
exception is recorded in the customer's as-built document with a reason and a review date.

The settings themselves are in `backend/Config/Addons/bp-security`:

| File | What it holds |
| --- | --- |
| `baseline.json` | Groups, named locations, which policies deploy by default, CIPP standards and their settings, and the tasks raised as Atera tickets |
| `questions.json` | The questionnaire and what each answer changes |
| `ca01` to `ca09-*.json` | Conditional Access templates, in CIPP's template format |
| `intune-*.json` | Intune templates, in CIPP's template format |

Everything created is named `NS-BP …`, so it is easy to find, report on and roll back.

## What Business Premium can and can't do

Business Premium includes Entra ID P1, Intune P1, Defender for Business and Defender for Office 365 Plan 1. It
does not include Entra ID P2, so there are no risky sign-in or risky user policies and no Privileged Identity
Management. The baseline uses location, device state and strength of sign-in approval instead.

## Break-glass accounts

Two cloud-only Global Administrator accounts on the tenant's `onmicrosoft.com` domain, not named after a person.
Long random passwords are kept in Netstable's password manager, with a security key each where possible. They are
in the group **NS-BP Exclude Break-glass**, which is left out of every NS-BP policy. CIPP alerts on any sign-in by
either account.

## Conditional Access

All policies are created in report-only mode and switched on in waves.

| Policy | What it does | Default | Wave |
| --- | --- | --- | --- |
| CA01 Require MFA for all users | Everyone approves sign-ins, on every app. Service accounts that can't are in **NS-BP Exclude MFA**. | On | 2 |
| CA02 Strong MFA for admins | Admin roles need a security key or passkey (or Authenticator, if the customer chooses). | On | 1 |
| CA03 Block legacy authentication | Blocks old sign-in methods that can't do MFA. | On | 1 |
| CA04 Block countries not in use | Blocks sign-ins from outside **NS-BP Allowed countries**. Travellers go in **NS-BP Exclude Country block**. | On, unless staff travel often | 3 |
| CA05 Require a managed device | Windows and Mac must be compliant or hybrid joined. | Only with company computers | 3 |
| CA06 Require app protection on phones | iOS and Android need a protected Microsoft app or an enrolled phone. | When phones are used | 3 |
| CA07 Limit browser sessions on unmanaged devices | Browsers on unmanaged devices sign in again every 12 hours and can't stay signed in. | On | 3 |
| CA08 Secure MFA registration | Setting up sign-in approval needs MFA, except from **NS-BP Office IPs**. Without an office, new starters get a Temporary Access Pass. | On | 2 |
| CA09 Block device code sign-in | Blocks sign-in by code, used in phishing. Meeting-room devices go in **NS-BP Exclude Device code**. | On | 1 |

Directory sync accounts are left out of the MFA and device rules, so Entra Connect keeps working.

### Waves

1. Admins, and the policies that rarely affect anyone (CA02, CA03, CA09). Watch for 1 day.
2. The customer's pilot group, then everyone, for CA01 and CA08. Watch for 2 days.
3. Everyone, for CA04 to CA07. Watch for 2 days.

Before each wave we check the report-only results in the sign-in logs and fix or exclude anyone who would be
blocked.

## Devices (Intune)

Only when the customer uses company computers or phones.

| Template | What it does |
| --- | --- |
| NS-BP Windows compliance | BitLocker, Secure Boot, TPM, Defender on and up to date, firewall on, Windows 10 22H2 or later. Non-compliant after 72 hours. |
| NS-BP Windows update ring | Quality updates after 3 days, feature updates after 30, restart within 2 days of the deadline. |
| CIPP: Enable Bitlocker Encryption for OS drives | CIPP's own template. |
| CIPP: LAPS | CIPP's own template: a different local admin password on every computer. |
| CIPP: Enable Onedrive Silent Logon and Known Folder Move | CIPP's own template: Desktop and Documents backed up to OneDrive. |
| NS-BP iOS / Android app protection | Work data in Microsoft apps stays in work apps, needs a 6-digit PIN or biometrics, opens links in Edge and is removed after 90 days offline. |

Standards: Intune enrolment for all users (company computers only), devices with no compliance policy count as
non-compliant, users who join a device don't become local admins, LAPS on, users can't read BitLocker keys for their
own devices. Windows devices are onboarded to Defender for Business and registered in Autopilot.

Windows 10 22H2 is the lowest version allowed, because many customers still have Windows 10 computers. Raise
it to Windows 11 once they are replaced.

## Sign-in methods

Microsoft Authenticator with number matching and location shown, and a nudge to register at every sign-in (3-day
snooze, then it's required). Text message, voice call and email codes are switched off. Security keys (FIDO2)
are switched on for anyone who can't use a phone and for admins who choose them. Users can report suspicious
approval requests. Passwords don't expire.

## Apps and consent

Users can no longer approve apps that read company data; they send a request to an admin instead. Users can't
create new tenants or security groups.

## Email (Exchange Online and Defender for Office 365)

- Automatic forwarding outside the business is blocked (exceptions only for mailboxes the customer names).
- SMTP AUTH (sending with a password) is off. Scanners and apps move to direct send or a relay first.
- DKIM is on for every domain. DMARC starts at `p=none` with reporting and moves to `quarantine` after 4 weeks.
- Safe Links, Safe Attachments (block), anti-phishing with impersonation protection, and a malware filter that
  rejects risky file types.
- An "external sender" warning in Outlook, MailTips on, and staff phishing reports go to a mailbox the customer chooses.
- Unified audit log and mailbox auditing on.

## Sharing (SharePoint, OneDrive, Teams)

- External sharing at the level the customer picks. The default is "people we invite", who must sign in, and
  their access expires after 90 days.
- New sharing links go to named people by default, and outside people can't re-share.
- Only admins and the Guest Inviter role can invite guests. Guests can't browse the directory. Guests who haven't
  signed in for 90 days are disabled.
- Guests in Teams are off unless the customer needs them.
- Legacy sign-in to SharePoint is off.

## Changing the baseline

Change the JSON files, raise the version in `baseline.json` (and in `questions.json` if the questions changed),
run the add-on tests, and note the change here. Each customer's as-built document records the versions it was
built with, so we can see who is behind.
