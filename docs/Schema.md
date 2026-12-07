# EOCAlert — Schema

Initial table design for the EOCAlert Postgres database, defined as **Django models** and created by
**Django migrations**. This is a **starting point to iterate on**, not final. Roles, routing, and
authentication are described in [SystemOverview.md](SystemOverview.md); shell distribution in
[Distribution.md](Distribution.md); this document covers the data.

## Conventions
- **One municipality per database.** Each municipality runs its own database, so there is a single
  tenant per database — no `municipality_id` columns anywhere.
- **Primary keys are `uuid`** (Django `UUIDField(primary_key=True, default=uuid.uuid4)`), including
  the custom user model. A device UDID is stored as a *field* on `devices`, never used as a primary
  key.
- **Naming:** `snake_case` columns; boolean permission/membership flags are `is_*`. Django names
  tables `<app>_<model>` by default; the names below are the model names.
- Most tables carry `created_at` / `updated_at` (`timestamptz`); omitted from the lists below for
  brevity unless notable.
- **Access control is enforced in Django views** — every view checks the session, role flags, and
  `is_active`. The database credential lives only on the server. Postgres row-level security is
  optional extra defense.
- **Standard Postgres only** (no vendor-specific features), so the schema runs on Azure Database
  for PostgreSQL, Neon, or any managed Postgres.
- **Django apps:** `accounts` (the custom user model), `alerts` (EOC features: roster, alerts,
  responses, reference data), and the reusable `distribution` app (devices and shell releases) —
  see [Distribution.md](Distribution.md).

---

## Targeting — how recipients are chosen
Recipient selection is **level-only** (the proven model): an activation at level *N* contacts
everyone at tiers *1…N*, cumulatively. Level 1 is the core group (always contacted); each higher
level widens the net.

- Applies to **both EOC and ESS**. ESS volunteers are mobile within the municipality, so a small
  event is handled by activating at a **low level** (a few core people), not by geography.
- **Services and regions do NOT filter recipients.** They are **descriptive** — the operator marks
  the services required / areas impacted, which are recorded on the alert and folded into the
  voice/SMS message. They never change *who* is contacted.
- Geographic (area) targeting is intentionally **not** built; it can be added later if a large
  adopter genuinely needs to dispatch by location.

---

## People

### `users` — the app operators / admins (the few who log in)
A **custom Django user model** (`AUTH_USER_MODEL`, extending `AbstractUser`) with EOCAlert's
fields. Accounts are created by an admin (invite-only — no public sign-up).
| field | type | notes |
|---|---|---|
| id | uuid PK | |
| name | text | |
| email | text | unique; used for sign-in codes |
| cell_phone | text | for SMS install links |
| is_eoc | bool | may run EOC emergencies |
| is_ess | bool | may run ESS emergencies |
| is_admin | bool | may manage users/roster/devices; also grants Django admin access (`is_staff`) |
| is_active | bool | Django's built-in flag — set false to revoke access (checked on every request) |

Django and django-allauth also manage their own tables: **sessions** (`django_session`), **email
addresses**, **social accounts** (sign-in links, e.g. Microsoft Entra, Google, Apple), and **MFA
authenticators** (passkeys), created by their own migrations.

### `recipients` — the roster of people to be contacted
One table for both rosters; membership is set by the `is_eoc` / `is_ess` flags (a person can be on
both). EOC-oriented fields are optional for ESS-only people.
| field | type | notes |
|---|---|---|
| id | uuid PK | |
| name | text | |
| email | text | |
| home_phone / home_ext | text | |
| work_phone / work_ext | text | |
| cell_phone | text | |
| level | int | escalation tier (1 = highest priority / contacted first) — the sole targeting field |
| municipal_position | text | e.g. "Roads" (descriptive, optional) |
| organization | text | optional |
| is_eoc | bool | on the EOC roster |
| is_ess | bool | on the ESS roster |
| active | bool | |

---

## Alerting

### Message composition
The alert text is **auto-composed from a template + the alert's fields** — the operator does not
free-type the whole message. Roughly:
`"{Municipality} {EOC|ESS} Alert. If available go to {location}. The emergency event is {incident}."`
The **same text is sent two ways**: **raw as the SMS**, and **rendered to speech by the telephony
provider (TTS)** for the voice call. The municipality name and template wording are per-deployment
config, so a deployment could include more fields (e.g. services/regions) if it wanted — the old
model used incident + location only. The one operator-entered variable is the **location** ("go to
…"): a typed address for ESS, a location for EOC.

### `sent_alerts` — one activation / broadcast
| field | type | notes |
|---|---|---|
| id | uuid PK | also serves as the idempotency key for the send |
| mode | text | `eoc` / `ess` |
| level | int | activation level (e.g. 1/2/3) |
| is_test | bool | drill vs. live |
| incident_id | uuid FK → incidents.id | the event type (nullable) |
| incident_label | text | snapshot of the event name at send time |
| risk_rating | text | snapshot: `high` / `medium` / `low` |
| location | text | where to report — "go to …" (ESS: typed address; EOC: location) |
| message | text | the auto-composed alert text — sent raw as SMS, and spoken via provider TTS |
| status | text | `active` / `deactivated` |
| created_by | uuid FK → users.id | operator who sent it |
| created_at | timestamptz | |
| deactivated_at | timestamptz | nullable |

### `sent_alert_services` — services the operator marked as required (descriptive; many-to-many)
Recorded for the message + reporting; does **not** filter recipients (see Targeting). In Django, a
`ManyToManyField` on `sent_alerts`.
| field | type | notes |
|---|---|---|
| sent_alert_id | uuid FK → sent_alerts.id | |
| service_id | uuid FK → services.id | |

### `sent_alert_regions` — areas the operator marked as impacted (descriptive; many-to-many)
Recorded for the message + reporting; does **not** filter recipients (see Targeting).
| field | type | notes |
|---|---|---|
| sent_alert_id | uuid FK → sent_alerts.id | |
| region_id | uuid FK → regions.id | |

### `alert_responses` — the muster (one row per recipient contacted, per alert)
| field | type | notes |
|---|---|---|
| id | uuid PK | |
| sent_alert_id | uuid FK → sent_alerts.id | |
| recipient_id | uuid FK → recipients.id | |
| channel | text | `voice` / `sms` |
| phone_dialed | text | the number actually used |
| response | text | `pending` / `yes` / `no` / `no_answer` (yes = pressed 1, no = pressed 2) |
| responded_at | timestamptz | nullable until they respond |
| provider_call_id | text | telephony provider's call/message id — matches the response webhook |
| attempts | int | |

---

## Reference / configuration (lookup tables)

### `incidents` — the catalog of emergency event types
| field | type | notes |
|---|---|---|
| id | uuid PK | |
| label | text | |
| long_label | text | |
| image | text | icon filename / storage path |
| risk_rating | text | `high` / `medium` / `low` |
| instructions | text | |
| mode | text | `eoc` / `ess` / `both` |
| sort_order | int | |
| active | bool | |

### `services` — service groups (Roads, Utilities, IT, Search & Rescue, …)
`id uuid PK, name text, sort_order int, active bool`

### `regions` — geographic areas within the municipality
`id uuid PK, name text, sort_order int, active bool`

### `plans` — reference documents (PDFs) operators can view
| field | type | notes |
|---|---|---|
| id | uuid PK | |
| title | text | |
| file | file | stored via django-storages (Azure Blob by default) |
| mode | text | `eoc` / `ess` |
| sort_order | int | |

---

## Devices & shell releases (reusable `distribution` app)
Outline only — fields, flows, and rules are in [Distribution.md](Distribution.md). Only installed
shells have rows here; browser and PWA users have none.

| Model | Purpose |
|---|---|
| `devices` | One installed shell: operator (FK users), platform, name, `device_id` (random ID from the shell's cookie), UDID (iOS), Apple device ID + status, shell version, OS version, `last_seen`, active |
| `apple_accounts` | The deployment's App Store Connect API settings: team ID, key ID, issuer ID (the private key itself lives in a key vault / encrypted setting, not a plain column) |
| `provisioning_profiles` | Ad Hoc profile file, Apple profile ID, created / expires, the devices it includes |
| `builds` | A requested shell build: platform, version, status (requested / building / ready / failed), CI run URL, requested by, one-time upload token |
| `releases` | A shell version available to install: platform, version, `is_minimum_supported`, notes, the IPA/APK file (`BinaryField`, i.e. Postgres `bytea`), filename, size, SHA-256 |
| `release_notifications` | Per release, per operator: SMS sent, link opened, downloaded, running since (first check-in reporting the new version) |

---

## Relationships (what links to what)

- **`users` 1 — many `devices`** — an operator can have more than one registered device.
- **`users` 1 — many `sent_alerts`** — via `sent_alerts.created_by`; who sent each alert.
- **`sent_alerts` 1 — many `alert_responses`** — the muster for that alert.
- **`recipients` 1 — many `alert_responses`** — a person's responses across alerts. Each response
  row links exactly one alert to one recipient.
- **`sent_alerts` many — many `services`** — through `sent_alert_services`; the services the operator
  marked as required (descriptive, not a recipient filter).
- **`sent_alerts` many — many `regions`** — through `sent_alert_regions`; the areas marked as
  impacted (descriptive, not a recipient filter).
- **`sent_alerts` many — 1 `incidents`** — the event type chosen (optional).
- **`releases` 1 — many `release_notifications`**, and **`users` 1 — many `release_notifications`**
  — who was told about which release, and how far they got.
- **`provisioning_profiles` many — many `devices`** — which devices each Ad Hoc profile includes.
- **`incidents`, `services`, `regions`, `plans`** are standalone lookup tables (referenced by the
  above; they don't depend on other tables).

---

## Decisions & remaining questions

**Resolved:**
- **Targeting is level-only** (cumulative tiers) for both EOC and ESS. Services and regions are
  descriptive, never recipient filters (see Targeting).
- Because of that, `recipients` carry **no** service/region FK — a person's tier is their `level`.

**Remaining:**
- **Recording services/regions on an alert** — many-to-many relations (join tables, as drafted) vs.
  simple array / JSON fields on `sent_alerts`. Join tables give cleaner reporting (e.g. "areas
  impacted over time") and are natural in Django; arrays are simpler. Leaning join tables.
- Whether to store a **descriptive area** on `recipients` (e.g. an ESS volunteer's home area) for
  future reference — not needed for targeting; add only if it proves useful.
