# EOCAlert — System Architecture

Why the stack was chosen, and how it's used. Data model is in [Schema.md](Schema.md); roles, auth
flow, and deployment detail are in [SystemOverview.md](SystemOverview.md); shell releases and
device management are in [Distribution.md](Distribution.md).

## Stack at a glance
- **App:** one **Django** app (Python) — all UI, features, admin, and customization. Server-rendered
  templates with **HTMX** (partial page updates) and **Alpine.js** (small client-side behaviour).
  Reached through a desktop browser, a PWA, or a thin WebView shell (`eocalert-ios` Swift,
  `eocalert-android` Kotlin). Main repo: `eocalert` (the Django app + docs). Online client, no local
  persistence.
- **Server:** the Django app itself — auth, views and HTMX partials, the Django admin, telephony
  webhook views, provider secrets, report generation, shell distribution. No separate functions
  layer, no separate API service.
- **Database:** Postgres — **Azure Database for PostgreSQL** (Flexible Server) as the municipal
  default; **Neon** during development and early pilots.
- **Files:** plan PDFs via **django-storages** (Azure Blob by default; S3-compatible also works).
- **Auth:** Django's built-in auth + **django-allauth** — email codes, passkeys, Apple/Google,
  Microsoft Entra ID. Users live in the app's own Postgres.
- **Telephony:** swappable provider (Plivo by default; Sinch or Infobip) — native voice + SMS broadcast.
- **Email:** transactional provider (e.g. Resend) via django-anymail — reports + sign-in codes.
- **Hosting:** a container (gunicorn) on **Azure Container Apps** by default, in a Canadian region.
- **Tenancy:** each municipality runs its own deployment and its own database.
- **Tooling:** Astral's **uv** (Python, dependencies, lockfile), **ruff** (lint + format), and
  **ty** (type checking, with `django-types`). Typed from the start.
- **License:** open source, Apache 2.0 (repositories private during initial development). Project
  home: [eocalert.org](https://eocalert.org); installation and customization services:
  [eocalert.com](https://eocalert.com).

## Why this stack
1. **One codebase for every surface.** The Django app serves desktop, PWA, and both shells.
   Customizations happen in one place, in one language.
2. **Updates without reinstalls.** Deploying the app updates every operator at once. Shells only
   change for OS updates or the yearly iOS re-sign — which removes most of the app-distribution
   burden.
3. **The Django admin is a ready-made back office.** Users, roster, incidents, services, regions,
   and plans get full management screens (search, filters, bulk actions) for almost no code — and
   the same admin manages shell releases, device enrollment, and install links, replacing Expo/EAS
   and MDM for distribution. That's a large share of EOCAlert's screens, already built.
4. **Server-rendered HTML with HTMX keeps the client simple.** Pages and form results come from the
   server; HTMX swaps in partial updates (form errors, the muster board) without a JavaScript
   framework, a build pipeline, or an API layer. That suits a small app used mainly through
   WebViews on phones — little client code to break or debug.
5. **Django's auth ecosystem covers every sign-in method.** Django auth + django-allauth provide
   email codes, MFA, passkeys, and Microsoft Entra / Google / Apple sign-in, all running in the app
   and storing **users in the municipality's own database**: no external service as the source of
   truth, no user syncing, and auth moves with the app to any cloud.
6. **Thin shells are cheap.** A WebView shell is roughly a day's work per platform and rarely
   changes; with only two native shells, the support burden stays small.
7. **Mature, stable, and readable.** Django is a long-established framework with a predictable
   release and long-term-support cycle, built-in security protections (CSRF, XSS, SQL injection),
   and readable Python — easy for municipal IT or a consultant to pick up and maintain.
8. **Fits municipal IT.** It runs in the municipality's own Azure subscription, and Microsoft Entra
   ID sign-in matches how those municipalities already manage staff accounts.

## Portability
**The principle: all logic lives in the Django app; the database stays plain.** The core uses only
**standard Postgres**, **django-storages** for files, Django auth + allauth, and plain Django views
for webhooks — no vendor-only features such as Azure Functions, Neon Auth, or Neon Functions. Logic
stored inside a vendor's platform would have to be rewritten to move clouds; logic in the app moves
with it. So:
- The app runs as a container on Azure (default), and later AWS or GCP, against Azure Database for
  PostgreSQL, Neon, AWS RDS, or GCP Cloud SQL — see [SystemOverview.md](SystemOverview.md)
  Section 4.
- **Switching is configuration, not code:** the database connection string and the
  django-storages backend (Azure Blob or S3-compatible) are settings.
- **Moving from Neon to Azure Database for PostgreSQL** is a connection-string change plus a data
  migration (`pg_dump` / `pg_restore`).
- Sign-in is unchanged everywhere; only domain-tied settings (redirect URLs, passkey domain) change.
- This also answers Canadian data residency: the Azure deployment runs in Canada Central or Canada
  East; Neon has no Canadian region yet.

## How it's used
- **Data access** — Django views query the database through the **Django ORM**; schema changes are
  **Django migrations**. The database credential never leaves the server.
- **Authorization** — every view checks the session, the user's role flags (`is_eoc` / `is_ess` /
  `is_admin`), and `is_active` (decorators / mixins). Postgres row-level security is optional extra
  defense.
- **Auth** — Django auth + allauth handle sign-in and long-lived sessions for all surfaces; the
  shells show the same web login inside their WebView. Admin-only actions (e.g. deleting a user's
  sessions) require `is_admin`.
- **Send-gate** — native biometric bridge in shells; passkey re-verification in browser/PWA.
- **Telephony** — the send view makes one voice broadcast request and one SMS broadcast request to
  the provider, which fans out the calls and texts.
  **IVR webhooks** (`answer_url` / `action_url`) are Django views — CSRF-exempt, with the
  provider's request signature verified — that record each recipient's 1/2 response.
- **Reports** — Postgres views → openpyxl on the server → download or email.
- **Muster updates** — HTMX **polling** of the muster board partial (e.g. every few seconds) while
  an alert is active — simple and portable at this volume. Server-sent events could be added later
  if needed.
- **Version pickup** — a `/version` endpoint returns the build's ID; a few lines of client script
  reload open pages "at rest" after a deploy ([SystemOverview.md](SystemOverview.md) Section 3).
- **Files** — plan PDFs in Azure Blob via django-storages, served through the app.
- **Revoking access** — set `is_active = false` and delete the user's sessions from the admin;
  effective on every surface immediately.
- **Region & cost** — see [SystemOverview.md](SystemOverview.md) Section 4 (deployment targets;
  Canada regions; Azure cost estimate; why one app replica stays always on).

## Distribution (installed shells)
- Browser and PWA need no distribution. The iOS and Android shells are distributed and tracked from
  the **Django admin**: iOS Ad Hoc (devices enrolled over the air and registered with Apple through
  the App Store Connect API), Android signed APK, per-operator install pages, SMS install links, and
  version check-ins. MDM delivery can be added later for municipalities that require it.
- Full design: [Distribution.md](Distribution.md).
