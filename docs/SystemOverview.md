# EOCAlert — System Overview

A briefing document for municipalities adopting EOCAlert. It captures the system's architecture
and the reasoning behind each decision. It is a starting point, not gospel — revisit any decision
if the terrain changes. Companion docs: [SystemArchitecture.md](SystemArchitecture.md) (stack
rationale), [Schema.md](Schema.md) (data), and [Distribution.md](Distribution.md) (shell releases
and device management).

---

## 1. What EOCAlert Is

**EOCAlert** is an open-source **emergency operations / mustering app for municipalities**. It lets
a small number of operators send emergency alerts (voice + SMS) to a roster of people and track who
responds ("muster"). Modes: **EOC** (emergency operations), **ESS** (Emergency Support Services —
the volunteer group for evacuees/shelter/etc.), and **admin**.

### License and project
- **Open source under the Apache 2.0 license** — free to use, modify, and deploy, with no license
  fees. Apache 2.0 also grants an explicit patent license and includes the standard "as is"
  warranty disclaimer.
- **Project home: [eocalert.org](https://eocalert.org)** — documentation, source, and demo. (The
  repositories are private during initial development and will be published under Apache 2.0.)
- **Installation and customization services** are available at
  **[eocalert.com](https://eocalert.com)** for municipalities that want help.
- Each municipality deploys and runs its own copy and may customize it. **All customization happens
  in the Django app**; the shells never change.

### Benefits to municipalities
- **Free — no license fees, no subscription.** Staff notification and mustering services (e.g.
  Everbridge, Rave Mobile Safety, OnSolve CodeRED, AlertMedia) are sold as ongoing subscriptions.
  With EOCAlert, the only ongoing costs are the municipality's own hosting plus telephony usage —
  an estimated $600–1,100 a year for a typical small municipality.
- **Use it however suits them.** Desktop browser, installable web app (PWA), or an installed phone
  app (native iOS and/or native Android) — any mix.
- **Everything managed from one admin.** The Django admin manages the roster, users, and — for the
  installed phone apps — devices, releases, and install links, with no separate app-distribution
  service.
- **Low running costs.** The Azure setup — app hosting plus a small managed Postgres — runs roughly
  **$22–35/month**, entirely in Canada (Section 4).
- **Runs where they want.** **Azure by default** — a natural fit for municipalities already on
  Microsoft 365 and Entra ID — with other clouds supportable later. Azure, AWS, and GCP each offer
  Canadian regions for in-Canada data.
- **They own their data and their deployment.** Each municipality runs its own database and
  hosting, so it controls its own data and isn't dependent on a vendor-operated service.
- **One place to customize.** Branding, wording, and features all live in the Django app.

---

## 2. The Core Architecture ("few operators, mass reach")

Two types of participants — this shapes everything:

1. **App users (~7 people):** operators (~5) + admins (~2) who *send* alerts and *see* muster
   status. These are the only people who use the app (browser, PWA, or an installed phone app).
   **The primary users are EOC officers in the field, on phones and tablets**, mobile during the
   emergency — so the phone experience (PWA or shell) matters most. Admins on desktops are
   secondary, though desktop admin functions may draw more officers to desks during an operation.
2. **Alert recipients (dozens–thousands):** the roster being mustered. They need **NO app**. They
   get a phone call or SMS on *any* phone (smartphone, flip phone, landline). A voice call reads
   them a message; the recipient presses 1 (can respond) or 2 (cannot) and hangs up. A third
   outcome is no-answer — the recipient does not answer.

Consequence: the app is tiny (serves ~7), while reach is unlimited and app-free (via telephony).
The hard problems of most apps (mass adoption, mass distribution, high concurrent load) **do not
apply**. This is why the whole system is lean.

---

## 3. Frontend & Access

- **One Django app is the whole UI and every feature** — server-rendered HTML templates, with
  **HTMX** for partial page updates (forms, the muster board) and **Alpine.js** for small
  client-side behaviour (toggles, dialogs). Every way of reaching EOCAlert shows this same app.
- **Access options — the municipality's choice, in any mix:**

| Option | How it's installed | Good for |
|---|---|---|
| Desktop / laptop browser | Nothing to install | Admins and staff at desks; muster on a large display (browser kiosk mode) |
| PWA (iOS / Android) | "Add to Home Screen" | Phones, with no app build |
| `eocalert-ios` (Swift shell) | Install link from the Django-managed install page (Ad Hoc) | iPhones and iPads |
| `eocalert-android` (Kotlin shell) | Install link from the Django-managed install page (signed APK) | Android phones and tablets |

Because every option shows the same Django app, any mix works at no extra cost — e.g. web only,
web + the iOS shell, or both shells. **MDM delivery (e.g. Microsoft Intune) can be supported later**
for municipalities that require it; initially, shells are distributed through the Django admin
(Section 10, [Distribution.md](Distribution.md)).

- **Thin shells.** Each shell is a full-screen WebView that loads the municipality's EOCAlert URL —
  very little code, and it never changes for customizations. On top of the WebView, a shell adds:
  - an **offline screen** that auto-reloads when the connection returns;
  - a **custom user-agent tag** — `EOCAlert/<version> (<platform>)` — sent on every request, so the
    server knows it's a shell, which platform, and which shell version;
  - a **device-ID cookie** — a random ID the shell generates once (kept in the Keychain / app-private
    storage) and sets in the WebView's cookie store, so the server can tie requests to a device;
  - the **native biometric bridge** for the send-gate (Section 5).

  (Custom HTTP headers are *not* used for this: WebViews only attach them to the first page load,
  not to link taps, form posts, or HTMX requests.)
- **Online client — no local persistence.** Every core action (login, sending an alert, muster)
  requires the network. (Offline compose is deferred — Section 12.)
- **Every alert carries a unique ID (idempotency key)**, so a retry or a double-tap on Send can
  never send the same alert twice.
- **Updates.** Deploying the Django app updates every surface at once — no reinstall. Shells only
  need rebuilding for shell changes, OS updates, or the yearly iOS re-sign (Section 10).
  - **Why this matters in an emergency:** every page load gets the current version from the
    server, so there's never a question of whether a phone is running the right version. A native
    or React Native app needs rebuilds and redistribution for SDK upgrades and native changes, and
    even over-the-air updates usually apply only on the next launch — or, if forced, make app start
    depend on the network.
  - **Errors stay contained:** a server error returns an error page or message while the rest of
    the app keeps working, errors land in server logs, and the thin shells have little code to
    crash. Debugging uses standard browser tools (Safari Web Inspector, `chrome://inspect`), even
    inside the shells.
  - **Open pages pick up new deployments automatically** (the pattern already in production in
    theotokos): a small `/version` endpoint returns the current deployment's ID (a build-time ID
    such as the git commit SHA), and a few lines of client script compare it with the ID the page
    loaded with whenever the page comes back into view — in the browser, the PWA, and the shells'
    WebViews alike. If it changed, the page reloads, **but only "at rest"**: never mid-compose,
    mid-send, or during sign-in or a passkey/biometric step. Always-visible screens (an EOC wall
    display) also need a periodic at-rest check, since they never "come back into view."
  - **Still, don't deploy during an active emergency** — an open page runs the old page until it
    reloads.

---

## 4. Backend — Django + Postgres (Azure by default)

- **The Django app does all server-side work:** authentication (Django auth + django-allauth),
  views and HTMX partials, the **Django admin**, the telephony webhook views, provider secrets,
  report generation + email, and shell distribution (Section 10). There is no separate functions
  layer and no separate API service.
- **Azure is the default deployment for municipalities:** the Django app (gunicorn) as a container
  on **Azure Container Apps**, the database on **Azure Database for PostgreSQL (Flexible Server)**,
  and files (plan PDFs) in **Azure Blob Storage**, all in a Canadian region. It suits
  municipalities already on Microsoft 365, Entra ID, and Azure agreements, keeps app and data in
  Canada, and keeps everything in the municipality's own subscription.
- **Neon Postgres for now:** during development and early pilots, the database runs on **Neon**
  (lower cost); the move to Azure Database for PostgreSQL is a connection-setting change plus a
  data migration (`pg_dump` / `pg_restore`), because the schema is plain Postgres.
- **The database credential and all provider secrets live only on the server**, never in a browser
  or app.
- **Keep the core portable:** all logic lives in the Django app and the database stays plain,
  standard Postgres. No vendor-specific features (no Neon Auth, Neon Functions, Azure Functions).
  File storage goes through **django-storages**, which has ready-made backends for Azure Blob and
  S3-compatible storage. Then EOCAlert moves to another Postgres and another cloud with
  configuration changes only.

### Deployment targets

| | **Azure (default)** | Development / early pilots | Later options |
|---|---|---|---|
| **App hosting** | Container Apps (Consumption plan, one replica always on), or App Service | Container Apps (same) | AWS (Lightsail Containers or ECS Fargate), GCP (Cloud Run) |
| **Database** | Azure Database for PostgreSQL (Flexible Server) | **Neon** Postgres | RDS for PostgreSQL, Cloud SQL for PostgreSQL |
| **Canada regions** | Canada Central / East | Neon: none yet (expected) | AWS Montréal / Calgary; GCP Montréal / Toronto |
| **File storage** | Azure Blob (django-storages) | Azure Blob, or Neon Object Storage (S3-compatible) | S3, Cloud Storage |
| **Natural sign-in** | Microsoft Entra ID | any | any (Google for Google Workspace shops) |

- Use each cloud's **Postgres** offering — not Azure SQL, which is SQL Server, not Postgres.
- **Static files** (CSS, JS, images) are served by the app itself (e.g. WhiteNoise) — no separate
  CDN needed at this scale.
- The telephony webhook endpoints just need stable public HTTPS URLs on any target.
- **Database connections:** Django's persistent connections (or its built-in psycopg connection
  pool) are enough at this scale; on Neon, use the pooled connection string.

### Region / data residency
- **Region is locked when the database is created** — choose up front. Moving later means a new
  database and a data migration (small for EOCAlert: a roster and alert history).
- **Canada:** the Azure deployment keeps app and data in **Canada Central or Canada East**. Neon has
  **no Canada region yet** (expected), so a Neon-backed pilot keeps its data in the US — acceptable
  for development and evaluation, or with the municipality's privacy officer's approval. Canadian
  production deployments should use Azure Database for PostgreSQL.
- **United States:** any target works; pick a US region.
- Residency applies to **compute as well as data** — host the app in the same region as the
  database.
- Cross-cloud latency (e.g. app on Azure, database on Neon) isn't a concern at EOCAlert's handful of
  queries per request — region choice is about residency, not speed.

### Plans & cost
Rough monthly costs for one municipality in Canada Central — confirm in the Azure Pricing
Calculator before quoting:

| Part | Choice | ≈ per month |
|---|---|---|
| App | Container Apps, Consumption plan, 1 replica always on (0.25–0.5 vCPU) | $4–10 |
| Container image | Azure Container Registry Basic, or GitHub Container Registry | $0–5 |
| Database | Flexible Server **Burstable B1ms** (1 vCore, 2 GiB) + 32 GiB storage; backups included | $18–20 |
| **Total** | | **≈ $22–35** |

- **Keep one app replica always on — don't scale to zero.** A cold start takes several seconds,
  which would delay the first page in an emergency and can exceed the telephony providers' webhook
  timeouts (typically only seconds), losing muster responses. An idle replica is billed at a
  reduced rate. **App Service B1** (≈ $13/month, Always On) is the simplest alternative.
- **Burstable B1ms has no high availability** — it's a single server; Azure restores it after a
  failure, with some downtime. Zone-redundant HA needs the General Purpose tier, at much higher
  cost. Don't use the database "stop server" feature — it would be off exactly when needed.
- **Neon (current):** the Free plan covers development and demos; production on Neon needs a paid
  plan — the **Scale** plan (for SOC 2 / HIPAA) with the smallest compute always on is roughly
  **$40/month** (compute $0.222/CU-hour).

---

## 5. Data Model (tables in [Schema.md](Schema.md))

Keep it simple — this is a small relational schema, not a sprawling one.

- **App users (~7):** each user carries three boolean permission flags — **`is_eoc`, `is_ess`,
  `is_admin`** — which drive access (enforced on the server) and the post-login routing below. Any
  combination is valid. **Invite-only:** the admin creates accounts; there is no public sign-up.
- **Roster (recipients):** the people to be contacted, with which roster(s) they're on (EOC/ESS)
  and their escalation `level`. Recipients are DATA (rows), not app users; they never log in or
  install anything.
- **Muster / events:** per emergency, records who was contacted and their response
  (yes / no / no-answer).
- **Modes:** EOC / ESS / admin, enforced on the server for every request.

### Login routing (by role flags)
**Rule:** show one button per true flag — **EOC Emergency** (`is_eoc`), **ESS Emergency**
(`is_ess`), **Admin** (`is_admin`). With exactly one flag, skip the buttons and jump straight in;
with two or more, show those buttons.

| `is_eoc` | `is_ess` | `is_admin` | After login attempt |
|:---:|:---:|:---:|---|
|   |   |   | Ask Admin for login privileges popup |
| ✓ |   |   | EOC screen |
|   | ✓ |   | ESS screen |
|   |   | ✓ | Admin screen |
| ✓ | ✓ |   | `Buttons: ( EOC Emergency )` `( ESS Emergency )` |
| ✓ |   | ✓ | `Buttons: ( EOC Emergency )` `( Admin )` |
|   | ✓ | ✓ | `Buttons: ( ESS Emergency )` `( Admin )` |
| ✓ | ✓ | ✓ | `Buttons: ( EOC Emergency )` `( ESS Emergency )` `( Admin )` |

**Admin sees everyone:** an `is_admin` user can review all users/roster for both EOC and ESS,
regardless of their own `is_eoc` / `is_ess` flags. (`is_admin` users also get Django admin access.)

### Authentication Flow
- **Django's built-in auth plus django-allauth handles all sign-in** — open-source libraries inside
  the app. One implementation for every surface; **the shells contain no auth code** — the web
  login page simply appears inside the WebView.
- **Users live in the municipality's own Postgres** — no external service is the source of truth
  for users. That means no user syncing (foreign keys like "who sent this alert" are plain joins),
  the municipality controls backups, exports, and deletion of its own user data, and auth moves with
  the app to any deployment target.
- **Sign-in methods (the municipality chooses):** email one-time code (allauth "login by code"),
  passkeys, Apple / Google, and **Microsoft Entra ID** (see below). Social and Entra sign-in work
  inside shell WebViews in practice; re-test after OS or provider updates. If a provider ever blocks
  the WebView, the shell can hand that one step to the system browser sheet.
- **Sign in once.** The session is long-lived (database-backed Django sessions with a long cookie
  lifetime) and persists in the browser, PWA, or shell WebView (Android shells must enable and
  flush cookies). Operators are **not asked to log in during an emergency**.
- **The send-gate** (re-verify before sending) has one interface with two implementations:
  - **In a phone shell:** the native biometric bridge — Face / Touch ID with fallback to the device
    passcode.
  - **In a browser or PWA:** passkey re-verification — Touch ID, Face ID, Windows Hello, or the
    device PIN (allauth's reauthentication flow with a WebAuthn passkey).

**Exactly one gate per flow, placed where the risk is** — at the **send** for an emergency (with a
confirm dialog), at **entry** for admin. Opening the app or viewing the button chooser needs no
gate. When a user has more than one capability, the chooser shows buttons with a **back arrow**:
tapping **Admin** gates straight into admin; backing out and tapping **EOC/ESS** instead enters that
flow, which gates only at send. So switching flows via the back arrow still yields exactly one gate
— for whichever flow the user actually commits to.

| Flow | Auth gate | When |
|---|---|---|
| Open app / button chooser | — (none) | identity comes from the session |
| EOC Emergency | Send-gate + confirm | right before the final send |
| ESS Emergency | Send-gate + confirm | right before the final send |
| Admin | Send-gate | on entering admin |

### Microsoft Entra ID / Active Directory
Many municipalities use Microsoft Entra ID (formerly Azure Active Directory) for staff accounts.
- **Supported directly** (allauth's Microsoft provider, OpenID Connect): staff sign in with their
  existing municipal Microsoft account, password, and MFA. Entra holds the identity; allauth
  records the account link in Postgres; EOCAlert's user record holds the app permissions
  (`is_eoc` / `is_ess` / `is_admin` / `is_active`), still set by the EOCAlert admin.
- **Restrict sign-in to the municipality's own Entra tenant**, so only its staff accounts can sign
  in.
- **Keep invite-only:** a valid Microsoft account alone doesn't grant access — the person also needs
  an EOCAlert user record created by the admin.
- **On-premises Active Directory** synced to Entra ID (the usual setup with Microsoft 365) works the
  same way. On-prem AD *without* Entra would go through ADFS via a generic OpenID Connect or SAML
  provider — a rare case, to test if it comes up.
- **Later enhancement:** set EOCAlert roles automatically from Entra groups (e.g. an "EOC Operators"
  group grants `is_eoc`), so municipal IT manages access in one place.

### Setting user identity (enrollment)
1. The **admin creates the user** with their role flags (`is_eoc` / `is_ess` / `is_admin`). The
   person enrolling never picks their own flags, so no one can self-assign admin.
2. The person **signs in once** with the municipality's chosen method, which starts their
   long-lived session.
3. Browser and PWA users also **register a passkey**, used for the send-gate.
4. Shell users **install the app from their install link**; iPhones are first enrolled so their
   device can be added to the Ad Hoc profile ([Distribution.md](Distribution.md)).

| Surface | Install | Sign-in | Send-gate |
|---|---|---|---|
| Desktop browser | none | web login | passkey |
| PWA | Add to Home Screen | web login | passkey |
| iOS / Android shell | install link from the Django install page (iOS devices enrolled first) | the same web login, inside the WebView | native biometric bridge |

### Revoking access
- **Lock out** (lost or compromised device, or someone leaves): set the user's **`is_active = false`**
  (checked on every request) and **delete their sessions** from the admin. Takes effect on every
  surface immediately. The device can also be marked inactive in the admin.
- **Force re-login** (still-trusted user): delete their sessions only; they sign in again.
- A municipality that later uses MDM can additionally wipe or retire the device there.

### PII note
- **PII = personally identifiable information** — here, roster members' real names and phone
  numbers.
- The roster lives in the municipality's database so admins can keep it current. Data residency is
  handled by region choice (Section 4), and the phone numbers must be on the server at broadcast
  time anyway — the server passes them to the telephony provider (such as Plivo). Keep PII minimal
  where it doesn't hurt functionality.

---

## 6. Telephony (voice broadcast + SMS)

- **Voice is the muster.** Voice broadcast = TTS (text-to-speech): the system synthesizes the alert
  message and places automated calls to the roster that read it aloud; the recipient presses 1/2
  and hangs up. An emergency needs the answer **right away** — "are you coming or not" while the
  person is on the line, tied to the alert they just heard. A response an hour later matters much
  less.
- **SMS is the backup notification.** A plain SMS broadcast goes to the roster in parallel, so
  people who miss the call still see the alert text. (Collecting 1/2 by SMS reply needs more
  research — see Section 12.) This voice-1/2 + plain-SMS pattern is proven in production with
  Plivo.
- **Re-send to non-responders.** After the first send-out, the operator uses the **same send
  action on the unanswered list** — everyone with no 1 or 2 yet (missed calls, busy lines,
  voicemail, answered without pressing a key). One re-send usually reaches most of the rest.
  - **Proven baseline (Plivo):** a broadcast to ~350 recipients placed the first round of calls
    quickly; the EOC person re-sent to non-responders after a few minutes.
  - Operator-triggered, not automatic: the muster board shows e.g. "42 not yet responded —
    Re-send", keeping a person in control.
  - **Later option — automatic re-send** (a per-municipality setting, off by default): once,
    voice only, a set number of minutes after each person's **first call ends** without a 1 or 2
    (not minutes after the send — at realistic call rates the first round takes time to dial), with
    a countdown on the muster board the operator can cancel or trigger early.
  - The re-send is linked to the original alert, so the muster board shows each person's single,
    latest answer.
  - It goes through the same confirm step and idempotency key as the first send, so a double tap
    can't send it twice.
- **Requirement: native broadcast for both voice and SMS.** EOCAlert makes **one API request for
  the voice broadcast and one for the SMS broadcast**; the provider fans out the calls and texts.
  Providers that need one request per recipient are excluded.
- **Provider abstraction — swappable service.** Do NOT hardcode one provider. Build a thin
  interface (`broadcast(roster, message)` etc.) with adapters. The provider is ultimately the
  **municipality's choice** (they own provider selection + compliance); the app just needs to
  support swapping. Providers that meet the requirement:
  1. **Plivo — default.** Voice and SMS broadcast through the same API: up to **1,000
     destinations per request**, separated by `<` in the `to` field.
  2. **Sinch** — Voice API v2 **batch calling** (one request with the call flow and a recipient
     list, paced at a calls-per-second rate you set) and SMS **batches** (one message, many
     recipients). Recipient limit per SMS batch to be confirmed.
  3. **Infobip** — voice messages (text-to-speech) and SMS both take a **list of destinations**
     in one request. Per-recipient 1/2 (DTMF) reporting for a multi-destination voice message to be
     confirmed.
- **Excluded (no native voice + SMS broadcast):** Twilio, Telnyx, and Vonage (one request per call),
  and Bandwidth (one request per call; multi-recipient SMS is group MMS, capped at 10).
- **Call rate is critical.** A broadcast request is fanned out at the account's
  **calls-per-second (CPS)** and messages-per-second limits. Because the muster depends on fast
  voice answers, each municipality must confirm and raise those limits before go-live — e.g. 2,000
  calls at 1 CPS means the last person is called over 30 minutes later.
  - **Size it to the largest realistic send — the top activation level.** Send size is set by the
    level (targeting is level-only — see [Schema.md](Schema.md), Targeting), so most sends — especially ESS (e.g. a house fire,
    a few core volunteers at level 1) — are small and go out in seconds. Only a large city's
    top-level EOC activation might approach thousands, and rarely. Example: 1,000 people in under
    5 minutes needs about 4 CPS.

### CRITICAL security rule
- **Telephony calls MUST originate from the Django server, NEVER from a browser or app.** The
  provider API secret must live only in the server's environment (a credential shipped to a client
  can be extracted and used to run up the account's bill).

### Response callbacks (muster)
- The telephony provider sends a **webhook per response** → a **Django view** → which writes the
  response to the muster table.
- Webhook views are exempt from Django's CSRF check, so they must **verify the provider's request
  signature** (e.g. Plivo's `X-Plivo-Signature-V3` header, or the equivalent for Sinch/Infobip) before trusting
  anything.
- Throughput is a non-issue (Section 8); connection handling is the only thing to get right.

---

## 7. Reporting & Email (SEPARATE from alerting)

Reports are the after-action / record-keeping side of the system (e.g. muster results per
event, roster exports, activation logs). They are **not** part of the emergency broadcast path
and must stay architecturally separate from it.

### Pipeline
1. **Data source: Postgres views.** Define the reporting shapes as SQL views (e.g. a
   muster-summary view per event). Keeps reporting logic in the DB, close to the data.
2. **Generate on the server: openpyxl.** Django builds the report file (`.xlsx`) with **openpyxl**
   — downloadable in the browser, or emailed.
3. **Deliver: email service (see ranked list below).** The report is emailed to the admin(s) via a
   transactional email provider, through **django-anymail** (one interface for Resend, Postmark,
   Brevo, and others).

### CRITICAL separation rule
- **Reports/email go through the email provider, NEVER through the alert telephony provider
  (Plivo/Sinch/Infobip).** The emergency broadcast path (voice/SMS to the roster) and the
  reporting/email path are two independent channels and must stay that way. A delayed or
  rate-limited report email must be structurally incapable of affecting an actual emergency
  broadcast. The email service handles only **reports + sign-in codes** — both low-volume and
  non-time-critical.

### Report library: openpyxl
- **openpyxl** is the standard maintained Python library for `.xlsx`, free (MIT), with rich cell
  styling and formatting (fonts, colors, column widths, number formats) — everything reports need.

### Email provider — ranked (free tier only; volume is tiny, so optimize for reliability + DX)
Email volume here is genuinely tiny: a report to a few admins occasionally (around emergencies)
plus low-volume sign-in codes. Nowhere near any free-tier limit, so "best" means reliability +
deliverability + developer simplicity, not price/volume.

1. **Resend — top pick.** Free 3,000 emails/month (you'll use a fraction). Modern API, simple
   setup. The sweet spot for this project.
2. **Postmark — pick if deliverability is paramount.** The deliverability gold standard for
   transactional email (reports, codes that must land). Smaller free tier than Resend, rock-solid
   delivery.
3. **Brevo — permanent free daily allowance.** 300 emails/day permanently free — more than
   enough, forever. Includes marketing features we don't need, but the transactional free tier
   is solid. (Mailtrap — 4,000/month permanent free — is a fine honorable-mention alternative.)

- Recommendation of record: **Resend.** As with telephony (Section 6), the email provider is the
  **municipality's choice**; the provider secret lives only in the server's environment.

---

## 8. Load Profile (why the simple backend is correct)

- Broadcasting is done BY the telephony provider (Plivo/Sinch/Infobip), not the backend. The
  server makes one voice request and one SMS request ("broadcast to this list" — with Plivo, one
  request per 1,000 recipients); the provider fans out the calls/texts. The backend does almost
  nothing during send.
- **Send size depends on the activation level.** Most sends are small (an ESS house fire at level
  1 reaches a few core volunteers; a proven send reached ~350 people). Only a large
  city's top-level EOC activation might reach the low thousands, and rarely.
- Responses **trickle in over minutes** (people listen to a 1–3 min call, then press a key), each
  a tiny single-row write. Peak maybe low-tens/sec worst case.
- **Even the smallest managed Postgres handles this with enormous headroom** (hundreds of simple
  writes/sec possible; need is a fraction of that). This is a featherweight, bursty workload — NOT
  sustained high concurrency.
- Therefore: **no microservices, no autoscaling clusters, no heavy infra.** One Django app and one
  managed Postgres are not just adequate but correct.

---

## 9. Repositories

Three repositories — **private during initial development**, to be published under **Apache 2.0**
(project home: [eocalert.org](https://eocalert.org)):

| Repo | Contents |
|---|---|
| `eocalert` | **The main repo:** the Django app — all features, UI, auth, admin, telephony, reports, shell distribution; Django migrations and seed data; and these docs (`docs/`) |
| `eocalert-ios` | Swift WebView shell (optional), with its build script and CI workflow |
| `eocalert-android` | Kotlin WebView shell (optional), with its build script and CI workflow |

- **Django apps in `eocalert`:** `accounts` (custom user model, sign-in), `alerts` (EOC
  features), and `distribution` (shell distribution and device management).
- **Separate repos, not a monorepo:** the shells are optional, thin, and rarely change, and the
  user-agent tag plus the minimum-shell-version check keep older shells working against a newer
  server.
- **Possible future shell: `eocalert-electron`** (Windows/macOS desktop) — another optional, thin
  shell repo with its own toolchain (npm, electron-builder, code signing / notarization), same
  user-agent tag and device cookie. Build it only if it adds something over the desktop browser
  (e.g. an always-open, auto-starting muster board, or more reliable desktop notifications). See
  [Distribution.md](Distribution.md).
- Each municipality deploys `eocalert`, then builds only the shells it wants. Branding (app name,
  EOCAlert URL, bundle ID) is passed as build parameters, so the shell repos aren't forked.
- Keep the database schema as **Django migrations** in `eocalert`, so a fresh instance is stood up
  by running them.
- **Per-municipality accounts, owned by the municipality:** cloud (an Azure subscription by
  default), telephony, email — plus an Apple Developer account (for the iOS shell) and an Android
  signing keystore (for the Android shell) if used.
- Setup docs will walk a municipality through: create the database (target and region per Section
  4), deploy the Django app, run migrations, configure telephony, email, and sign-in methods, then
  build and distribute any shells (Section 10).

---

## 10. Distribution (installed shells)

The **desktop browser and PWA need no distribution** — operators just go to the municipality's
EOCAlert URL. The installed shells are **distributed and tracked from the Django admin** — no
app store, no Expo/EAS, and no MDM required. Full design: [Distribution.md](Distribution.md).

- **iOS — Ad Hoc.** Each municipality uses its own **Apple Developer Program** account ($99/yr —
  the standard program, not Enterprise). Only registered devices can install and run the app.
  - **Device enrollment:** the operator opens an enrollment link on the iPhone and installs a small
    configuration profile, which sends the device's UDID back to Django. Tell users to expect the
    "install profile" prompt so it doesn't read as phishing.
  - **Django registers the device with Apple** through the App Store Connect API and **regenerates
    the Ad Hoc provisioning profile**; the next build includes the device. Apple can take a while
    to process new devices — register before building.
  - **Limit:** 100 devices per device type per membership year — plenty for ~7 operators.
  - ⚠️ **1-year expiry.** Ad Hoc profiles (and the distribution certificate) expire; the app then
    stops launching. Re-sign and redistribute every year — the admin shows the expiry date and
    warns well in advance.
- **Android — signed APK.** A signed `.apk` (not `.aab`, which is Play-Store-only), signed with the
  municipality's keystore. The signing certificate is long-lived (25+ years), so there's **no
  annual expiry**. Any device can install it; the user enables "install unknown apps" once.
- **Builds** run on the developer's Mac or in CI (GitHub Actions or Azure Pipelines), triggered from
  the admin — never on the production server. Signing credentials stay in CI secrets or the local
  keychain.
- **Install page:** a per-operator install page served by Django — HTTPS on the municipality's own
  domain, which satisfies iOS's `itms-services` install requirement. The admin sends the install
  link by SMS as a deliberate action.
- **Version tracking:** each shell reports its version in its user-agent tag; the admin shows who
  is notified, who downloaded, and who is actually **running** the new version. An **update
  banner** appears when a newer release exists, and an **"update required"** screen below the
  minimum supported version — but **sending an emergency alert is always allowed**, even from an
  outdated shell.
- **Shell updates are rare:** only for shell changes, OS updates, or the yearly iOS re-sign.
- **Later option: MDM** (e.g. Microsoft Intune) delivery, for municipalities that require it.

---

## 11. Guardrails / Principles to Preserve

- **Simplicity is the product.** Every decision should preserve "dead simple for a small
  municipality to adopt." When in doubt, choose the simpler option.
- **Everything lives in the Django app; shells stay thin.** No features or customizations in the
  shells.
- **Keep the core portable.** No hard dependency on any one vendor's features — Azure-only,
  Neon-only, or any other cloud's.
- **No secrets in the repositories, ever.** The code is open source, so every credential (database,
  telephony, email, sign-in providers, Apple API key, signing keys) lives only in each deployment's
  environment settings, a key vault, or CI secrets — never in code or config files committed to a
  repo.
- **Customize through a config/branding layer.** Keep municipality-specific settings (name,
  branding, message wording, incident list, regions) separate from core code, so future updates
  merge cleanly into each municipality's copy.
- **Handle per-municipality features in the Django app, in this order of preference:**
  1. **Configuration and feature flags** (database or environment settings) — turn features on per
     municipality with no code fork.
  2. **A per-municipality copy of `eocalert`** that tracks the open-source project, for genuine
     code customizations — still one deploy, no app builds.
  3. **Contribute improvements back** to the open-source project when the municipality agrees,
     with DCO sign-off (or a contributor agreement) so contributions are cleanly licensed under
     Apache 2.0.
- **Keep shell distribution reusable.** The device and release management lives in its own Django
  app (`distribution`), separate from EOC features, so future municipal products can reuse it.

### Tooling and typing
EOCAlert uses Astral's tools for the whole Python toolchain — one fast, consistent set:

- **uv** — Python version, virtual environment, dependencies, and the lockfile (`uv.lock`).
- **ruff** — linting and formatting (replaces black, isort, and flake8).
- **ty** — type checking. Django model types come from the **`django-types`** stub package, which
  ty's built-in Django support uses. Don't install `django-stubs` alongside it — the stub files
  conflict.

**The code is typed from the start**, because adding types later is slow and error-prone:
- **Strict** for EOCAlert's own logic, where a bug would hurt during an emergency: the telephony
  layer, the send flow (send-gate, idempotency, re-send), webhook parsing, and `distribution`'s
  App Store Connect client.
- **The telephony layer is a typed interface** — one `TelephonyProvider` protocol, implemented
  for Plivo, Sinch, and Infobip — so the type checker confirms each provider matches.
- **Annotated but relaxed** for views and the admin (`request: HttpRequest` → `HttpResponse`);
  `django-htmx` provides a typed HTMX request. **Migrations are excluded**; tests are relaxed.
- **Templates aren't type-checked**, so HTMX partials still need tests.
- **uv, ruff, and ty run in `pre-commit` and CI**, so the standards apply to every contributor.

### Working with AI assistants
Municipal IT staff, contractors, and consultants will often customize EOCAlert with an AI coding
assistant. Each public repo includes guidance so the assistant follows the project's guardrails.

- **A `CLAUDE.md` in each public repo** (`eocalert`, `eocalert-ios`, `eocalert-android`): how
  to run and test it, how the code is organized, and the guardrails in this section (voice is
  the muster, telephony only from the server, verify webhook signatures, no secrets in the repo,
  shells stay thin). It links to `docs/` rather than repeating it.
- **Other AI tools:** if wanted, the guidance can live in an `AGENTS.md` (the cross-tool format)
  with `CLAUDE.md` importing it (`@AGENTS.md`), so there is one copy.
- **Standards live in normal tooling first** — `ruff` (lint/format), `ty` (types), Django tests, `pre-commit`,
  and CI — so they apply with or without an AI assistant. Claude Code hooks in the repo's
  `.claude/settings.json` only call those same tools (e.g. format a Python file after an edit).
- **Public hooks stay obvious and non-destructive** — format, lint, test. Never network calls or
  deploys. Personal hooks belong in a developer's own settings, not the public repos.

---

## 12. Open Items / To Verify

- **HTMX form performance inside the native shells** — test form submits, partial updates, and the
  muster board's polling in WKWebView and Android WebView on real devices (and on slow mobile
  connections), since field officers on phones are the primary users.
- **Microsoft Entra sign-in inside the shell WebViews**, tested against a real municipal account
  (municipal security policies vary).
- **Passkeys inside the shell WebViews** (iOS associated domains; Android Digital Asset Links +
  WebView WebAuthn support). If reliable, the send-gate becomes pure web everywhere and the native
  biometric bridge can be dropped.
- **django-allauth fit** — confirm login-by-code, passkey sign-in and reauthentication, and the
  Microsoft provider's tenant restriction cover EOCAlert's flows.
- **SMS 1/2 replies — needs more research.** Baseline until then (proven with Plivo): voice
  text-to-speech collects the 1/2; the SMS is a plain broadcast message. Notes so far:
  - **Who replied:** the sender's number (`From` on the provider's incoming-SMS webhook)
    identifies the roster member. Store numbers in E.164, keep mobile numbers unique in the
    roster, and log replies from unknown numbers as unmatched.
  - **Which alert:** the open question. Options: allow only one open alert per recipient, or
    include a short alert code in the text ("Reply 1 or 2 for alert A7"). Also decide the reply
    window and what happens to late replies (e.g. an automatic "this alert is closed" response).
  - **Parsing:** e.g. take the first `1` or `2` in the reply ("1 on my way"); anything else is
    logged as unmatched and shown to the operator.
  - **Canadian number type:** the sending number must accept replies — a long code, toll-free
    number, or short code, not a one-way alphanumeric sender. They differ in throughput and
    approval time (short codes: best throughput, weeks to approve).
  - **STOP opt-outs:** carriers require STOP handling (usually automatic at the provider). A
    roster member who texts STOP silently stops receiving alerts, so admins need to see
    opted-out numbers.
  - **No tap-to-respond links:** each recipient would need their own link, i.e. a different
    message per person, which breaks the one-request SMS broadcast.
- **Telephony broadcast details** — for each provider, first and foremost the **calls-per-second
  limit and how to raise it** (the muster depends on it); then SMS throughput, Canadian numbers and
  coverage, per-recipient 1/2 webhooks from a voice broadcast (confirmed for Plivo; test Sinch
  batch calls and Infobip multi-destination voice messages), and the Sinch SMS batch size.
- **Apple device processing time** — how long new device registrations take before a build can
  include them (reportedly up to 24–72 hours on new or renewed accounts).
- **Neon → Azure Database for PostgreSQL** — rehearse the move (`pg_dump` / `pg_restore`) before the
  first Canadian production deployment.
- **Azure costs in Canada Central** — confirm the Section 4 estimates (Container Apps,
  Flexible Server B1ms, storage) in the Azure Pricing Calculator before quoting municipalities.
- **Neon Canada region** — watch for availability.
- **Deferred — offline-capable compose screen (research, not a priority).** Loss of connectivity
  is rarely the problem in an emergency, and redundancy comes from people: if one officer can't
  send, another officer — or a desktop admin — can. HTMX is server-driven by design, so offline
  support would need a separate client-side compose screen (e.g. a service worker plus local
  storage such as SQLite WASM or IndexedDB). If ever built:
  - **No automatic sending.** A queued alert needs review plus a fresh, server-verified
    send-gate once online — so a found or unattended device can't send.
  - **Queued alerts expire** and then require re-confirmation, with a clear "queued — not sent
    yet" state.
  - **The idempotency key** prevents duplicate sends on retry.
  - **Cache only non-personal reference data** (incidents, levels, services/regions, templates) —
    **never the roster.** Recipients are resolved on the server at send time.
  - **Shell config:** iOS needs the domain under `WKAppBoundDomains` (required for service workers
    in WKWebView); Android needs DOM storage enabled.
