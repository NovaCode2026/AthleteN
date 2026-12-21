<div align="center">

<img src="https://raw.githubusercontent.com/NovaCode2026/AthleteN/main/public/athleten-logo.webp" alt="AthleteN logo" width="160">

# AthleteN

### THE ATHLETE OPERATING SYSTEM

**Train Smarter. Compete Stronger.**

![Taekwondo](https://img.shields.io/badge/SPORT-TAEKWONDO-00AEEF?style=for-the-badge)
![Web and Android](https://img.shields.io/badge/PLATFORMS-WEB%20%2B%20ANDROID-6C5CE7?style=for-the-badge)
![Active development](https://img.shields.io/badge/STATUS-ACTIVE%20DEVELOPMENT-E09B32?style=for-the-badge)

**Built by Nova Code**

[Open AthleteN](https://athleten.netlify.app) · [Documentation](./docs/README.md) · [Android guide](./AthleteN-Mobile/README.md) · [Current release status](./docs/RELEASE_STATUS_2026-11-27.md)

</div>

---

> **Release status: not production-approved.** AthleteN is actively developed. The current candidate has outstanding Android startup/device acceptance, production migration-history reconciliation, security and configuration review, billing/rewarded-ad readiness, and release-signing gates. Paid checkout and rewarded ads are not live. See the [dated release status](./docs/RELEASE_STATUS_2026-11-27.md).

## What is AthleteN?

AthleteN is a Taekwondo-first athlete platform that connects training records, competition preparation, development, coaches and academy operations in one workspace.

Athletes choose Taekwondo and then their discipline:

- **Kyorugi** — sparring training, bout records and competition results.
- **Poomsae** — forms practice, repetitions, categories, scores and placings.

The athlete journey:

**TRAIN → TRACK → PREPARE → COMPETE → REVIEW → IMPROVE**

## Product workspaces

| Workspace | Purpose |
|---|---|
| 🥋 Athlete | Profile, training, goals, competitions, medals, certificates, milestones, documents and journey |
| 🧑‍🏫 Coach | Authorized roster, athlete progress, training, attendance, communication and supported reports |
| 🏟️ Academy | Members, coaches, operations, attendance, announcements, fees and reports where implemented |
| 🛡️ Admin | Verification, support, scoped operations, audit and platform controls |

## Feature areas

- Training logs, history, goals and progress
- Taekwondo discipline workflows: Kyorugi and Poomsae
- Competitions, event history, bout/performance records
- Medals, certificates, badges and athlete milestones
- Calendar, attendance, Athlete Journey and documents
- Coach-athlete and Academy relationships
- Messaging, groups, search, reactions, message actions and attachments (implementation/acceptance status varies)
- Notifications and preferences
- AI Coach and reports powered by Groq, with authenticated access, bounded requests and provider-level service limits
- Rewards Centre history; rewarded-ad AI credits are paused while AI Coach is free
- Daily leaderboard with privacy-preserving opt-in and aliases
- Verification, parent/guardian access workflows and admin controls

Feature screens are not proof of production readiness. The [feature inventory](./docs/FEATURES.md) distinguishes implementation from test, staging and production acceptance.

## Web and Android

| Client | Stack | Role |
|---|---|---|
| Web | React 18, TypeScript, Vite, React Router | Detailed dashboards, history, analytics, reports and administration |
| Android | React Native, Expo SDK 57, Expo Router | Daily athlete/coach actions, capture, messaging and focused mobile workflows |

Both clients share identity, backend records and server/database authorization. Web/mobile feature parity and physical-device behaviour are still being validated.

## Free launch model

AthleteN is free for all account types during the user-growth phase. There are no customer-facing paid tiers, subscription requirements or per-user monthly AI quotas during this period.

| Account type | Access |
|---|---|
| Athlete | Default account; free access to athlete features |
| Coach | Free Coach workspace after private Support Center request and Admin role approval |
| Academy | Free Academy workspace after private Support Center request, Admin role approval, setup and contact-email verification |

Coach and Academy roles remain administrator-assigned because those workspaces can access other athletes' records. A user cannot grant themselves a privileged role. Groq AI is included for all account types and is subject to provider service limits plus authenticated, bounded requests. Tournament Scanner uses the same fair-use refresh interval for all accounts.

Paid plans may be introduced later when the product owner decides the user-adoption threshold has been reached. Checkout and trial endpoints remain disabled; existing subscription records are retained for historical compatibility but do not determine free-launch access.

See the [Free Launch Model](./docs/FREE_LAUNCH_MODEL.md) for implementation, migration and release-acceptance details.

## Architecture

```mermaid
flowchart TD
  A["Web / Android clients"] --> B["Supabase Auth"]
  B --> C["Role, relationship and entitlement checks"]
  C --> D["Athlete / Coach / Academy / Admin workspaces"]
  D --> E["Supabase PostgreSQL, RLS and Storage"]
  D --> F["Protected Netlify Functions"]
  F --> G["AI provider and approved integrations"]
```

### Technology

- **Web:** React, TypeScript, Vite, React Router, Recharts
- **Mobile:** React Native, Expo SDK 57, Expo Router
- **Backend:** Supabase Auth, PostgreSQL, Row Level Security, Storage and Realtime
- **Server:** Netlify Functions
- **AI:** server-side Groq API integration; provider consent is recorded and managed through an authenticated Supabase Edge Function

### AI provider consent and data handling

AI Coach uses a separate, explicit consent step for sending prompts and the listed AthleteN records to Groq. Accepting the general Terms does not itself grant AI provider consent.

- The mobile and web clients call the Supabase Edge Function `ai-provider-consent` for consent status, acceptance and withdrawal. The function validates the caller's access token with Supabase Auth before acting.
- Consent events are stored in `public.ai_provider_consent_events` with the user ID, policy version, action and timestamp. Events are append-only: acceptance and withdrawal are recorded as new events rather than overwriting prior history.
- Row Level Security is enabled. Authenticated clients may read only their own consent history and cannot insert consent events directly; writes use the Edge Function's server-side service-role client.
- The current consent policy version is `2026-12-20`. A consent record is valid only when the latest event is an acceptance for the current policy version. Withdrawal therefore makes the current consent state false.
- Clients no longer send a `providerConsent: true` flag as proof of consent. Such a client-supplied flag is not an authorization signal.

**Release gate:** The consent-recording service and client integration are deployed, but production AI generation must independently verify the current server-side consent state before forwarding any prompt or athlete data to Groq. Keep AI provider requests fail-closed until that check is deployed and verified. Do not treat a successful consent write alone as proof that the AI request path enforces consent.

- **CI/security:** GitHub Actions, Node tests, build checks, CodeQL and dedicated SQL integration workflows

## Getting started

### Prerequisites

- Node.js **22.x**
- npm and Git
- Supabase project credentials for connected features
- Android device or emulator for mobile testing

### Web

From the repository root:

```bash
npm ci
npm run dev
```

The development command uses Netlify Dev to serve the Vite app and local functions. For Vite-only UI work:

```bash
npm run dev:vite
```

Checks:

```bash
npm test
npm run build
npm run check
```

### Android

```bash
cd AthleteN-Mobile
npm ci
npx expo start --clear
```

Run on Android:

```bash
npx expo start --android
```

Native build:

```bash
npx expo run:android
```

Mobile checks:

```bash
npm test
npx tsc --noEmit
npx eslint .
npx expo-doctor
```

See [Development](./docs/Development.md) and [AthleteN-Mobile README](./AthleteN-Mobile/README.md) for environment, native setup and device acceptance details.

## Environment and secrets

Client-side values are limited to public configuration such as Supabase URL and anon/public key. Server secrets—including Supabase service-role credentials, GROQ_API_KEY, payment secrets, webhook secrets and private signing material—must remain in server environment configuration and never be committed or embedded in client builds.

## Repository layout

```text
AthleteN/
├── src/                         Web application
├── AthleteN-Mobile/              React Native / Expo app
├── netlify/functions/            Server-side API functions
├── supabase/migrations/          Candidate/versioned database changes
├── supabase/security/            Security SQL and review material
├── tests/                        Automated tests
├── docs/                         Product, engineering and release guides
├── public/                        Web assets
└── .github/workflows/             CI, security and Android workflows
```

## Documentation

| Guide | Purpose |
|---|---|
| [Documentation Hub](./docs/README.md) | Full documentation index |
| [Feature Inventory](./docs/FEATURES.md) | Implemented, partial, planned and gated feature status |
| [Roadmap](./docs/ROADMAP.md) | Product and engineering priorities |
| [Current Release Status](./docs/RELEASE_STATUS_2026-11-27.md) | Current known blockers and evidence boundaries |
| [Release Checklist](./docs/RELEASE_CHECKLIST.md) | Release acceptance gates |
| [Known Issues](./docs/KNOWN_ISSUES.md) | Current investigations and workarounds |
| [Plans and Billing](./docs/PLAN_VERIFICATION_AND_BILLING.md) | Eligibility, billing and checkout safety |
| [Pricing Controls](./docs/PRICING_AND_FINANCIAL_CONTROL_V1.md) | Pricing, AI allowance and budget policy |
| [Architecture](./docs/Architecture.md) | System boundaries |
| [Development](./docs/Development.md) | Local setup and validation |
| [Deployment](./docs/Deployment.md) | Controlled deployment guidance |
| [Security](./docs/SECURITY.md) | Security reporting and practices |
| [Web/Mobile Model](./docs/WEB_MOBILE_EXPERIENCE_MODEL.md) | Client responsibilities and parity |
| [Mobile Guide](./AthleteN-Mobile/README.md) | Expo and Android setup |

## Release principles

1. A screen is not proof that its feature works end-to-end.
2. CI is not production or physical-device acceptance.
3. Candidate migrations must be reconciled and replayed in isolated staging before production changes.
4. RLS and server authorization are the real permission boundary.
5. Checkout, ads, AI and external integrations stay fail-closed until their safety gates pass.
6. Release evidence must reference the exact commit and workflow run.
7. Never claim a feature is live if it is only coded, tested in isolation or awaiting configuration.

---

<div align="center">

**AthleteN — one connected operating system for the athlete journey.**

Made by **Nova Code**

</div>
