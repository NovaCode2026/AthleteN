<div align="center">

<img src="./assets/images/logo-glow.png" alt="AthleteN" width="116">

# AthleteN Mobile

**The AthleteN experience for Android.**

<img src="https://img.shields.io/badge-MOBILE-ANDROID-0B1F3A?style=for-the-badge" alt="Android">
<img src="https://img.shields.io/badge-EXPO-SDK%2057-6C5CE7?style=for-the-badge" alt="Expo SDK 57">
<img src="https://img.shields.io/badge-STATUS-RELEASE%20CANDIDATE-E09B32?style=for-the-badge" alt="Release candidate">

[Main README](../README.md) · [Platform Guide](../docs/ATHLETEN_PLATFORM_GUIDE.md) · [Documentation Hub](../docs/README.md)

</div>

---

> [!WARNING]
> The Android client is part of the open release candidate, not a signed public release. A successful TypeScript check or CI APK does not replace signed AAB creation, installation testing and physical-device acceptance. See the [release-readiness report](../docs/RELEASE_READINESS_2026-11-12.md).
>
> **Additional startup issue tracked on `main`:** recent diagnostic builds have reportedly shown a black screen after the splash/logo. The root cause is not established; physical-device startup acceptance remains open.

## What the mobile app does

AthleteN Mobile is built with **React Native, Expo SDK 57 and Expo Router**. It uses the AthleteN Supabase project and shared identity, verified account-role and record model. Legacy subscription records remain for compatibility but do not control access during free launch.

Mobile is designed for quick daily actions: checking the athlete dashboard, recording training, preparing for competitions, reviewing messages and using supported Coach or Academy tools. The Web client remains the more detailed workspace for deep analytics, long histories and complex administration.

### Athlete workspace

- Athlete profile, journey, goals and medals
- Training sessions and training history
- Taekwondo selector followed by Kyorugi or Poomsae
- Kyorugi bout records and Poomsae practice/performance records
- Competitions, calendar and attendance
- Documents, notifications and coach/academy connections

### Coach and Academy workspaces

- Coach profile, linked roster, training and attendance tools
- Academy workspace, member relationships and operational views
- Competition and medal overviews
- Messages and notifications
- AI Coach and reports for all account types, with owner/role data-scope checks and Groq service limits

A route or button is not proof that the underlying operation is complete. Validate saving, refreshing, permissions and error states against the acceptance checklist.

## Taekwondo discipline selection

Athletes select **Taekwondo** first and then explicitly choose **Kyorugi** or **Poomsae**. AthleteN must not silently assign a discipline when a profile is incomplete. Historical records must retain their original discipline when the profile selection changes.

See the [Taekwondo Disciplines Guide](../docs/TAEKWONDO_DISCIPLINES.md) for the full workflow and acceptance checklist.

## Free launch and account types

AthleteN is free for every account during the user-growth phase. There are no customer-facing paid plans, subscription requirements or per-user monthly AI quotas during this phase.

| Account type | How access is granted |
|---|---|
| Athlete | Default account type |
| Coach | Private Support Center request, then Admin role approval |
| Academy | Private Support Center request, then Admin role approval, Academy Setup and contact-email verification |

A user cannot self-assign Coach or Academy permissions. Server-side role, relationship, ownership, age and consent checks remain authoritative.

AI Coach and AI reports use the server-side Groq integration. Groq provider limits and service availability apply; AthleteN also bounds prompts, conversation history, context and output. The mobile AI Coach requires explicit consent before sending permitted record categories to Groq. Weight and injury records are excluded.

Paid plans may be introduced later after the product owner decides the adoption threshold. Checkout and trial endpoints remain disabled. Existing subscription records are retained for historical compatibility but do not determine access during free launch.

See the [Free Launch Model](../docs/FREE_LAUNCH_MODEL.md) for implementation and database rollout details.

## Workspace and permission rules

- A plan selection never changes a user's account role.
- Coach access requires an Admin-approved Coach role or an authorized active Academy coach connection; no Coach subscription is required during free launch.
- Academy access requires the Admin-approved Academy Admin role, an active owned workspace, completed setup and verified contact email; no Academy subscription is required.
- The server and database re-check role, relationship, age/consent and ownership. Hiding a button is not an authorization boundary.

## Develop locally

From the repository root:

```bash
cd AthleteN-Mobile
npm ci
npx expo start --clear
```

Start directly on an Android emulator/device:

```bash
npx expo start --android
```

Build and run the native Android project locally:

```bash
npx expo run:android
```

## Validate before sign-off

Run from `AthleteN-Mobile`:

```bash
npm ci
npx tsc --noEmit
npx eslint .
npx expo-doctor
```

Then test on a physical Android device using separate test accounts where applicable:

- Sign up, email confirmation, Google login, password recovery, logout and session restore
- Athlete, Coach and Academy routing and role boundaries
- Training, competition, medal and attendance save/read/refresh
- Private document upload and authorized file access
- Scanner/camera permissions and recovery from denial
- Messaging persistence, retries, delivery/ read receipts and refresh
- Push-token registration and actual push delivery
- Report entitlement, usage limits and authorized data scope
- Network interruption, empty states, loading and error feedback

## Configuration and secrets

Copy the supported public configuration from `.env.example`. Only the Supabase project URL and public/anon client key belong in the Android app.

Never put any of the following in mobile environment variables or the app bundle:

- Supabase service-role key
- OpenAI API key
- Payment-provider secret or webhook-signing secret
- Any other server credential

OAuth and password-reset redirects use the configured `athleten://auth/callback` app scheme. Keep the Supabase Site URL and mobile redirect allowlist correctly configured; do not replace the Site URL with a mobile deep link.


### Rewarded-ad configuration (Android only)

Development builds use Google's sample AdMob App IDs and the SDK's rewarded test unit. The native SDK does not run in Expo Go; use a development build for device testing.

A production rewarded-ad unit ID is a public placement identifier, not a server secret, but it must not be copied into tracked source files. The responsible adult who owns the approved publisher account must configure the same unit ID in both places:

- EAS build environment: EXPO_PUBLIC_ADMOB_REWARDED_AD_UNIT_ID
- Netlify server environment: ADMOB_REWARDED_AD_UNIT_ID

The Android App ID must be supplied separately as ADMOB_ANDROID_APP_ID. The config plugin checks that its publisher number matches the rewarded ad unit's publisher number and delays app measurement until the UMP consent flow. A mismatch fails configuration rather than sending a request under the wrong app identity.

Server-side flags ATHLETEN_REWARDED_ADS_ENABLED, ATHLETEN_REWARDED_ADS_LIVE_APPROVED, and ATHLETEN_REWARDED_ADS_MINOR_SAFETY_APPROVED must remain disabled until the adult publisher owner and the required policy/privacy reviewers approve the release. This release only permits server-verified adult accounts; every account under 18 is denied an ad session. The production ad unit ID supplied during setup is not a substitute for publisher ownership or approval.

**Age-assurance limitation:** the current server checks the account's first-saved DOB record and rejects records below 18, but that DOB is supplied by the account holder; it is not independent identity proof. This code must not be treated as a complete age-assurance system. Keep all live-ad approval flags off until the responsible adult and policy/privacy reviewers approve the age-assurance method required for the intended audience and that method is implemented and tested. Users under 18 must continue to use AthleteN without rewarded ads.


## Related guides

- [Main README](../README.md)
- [Web + Mobile Experience Model](../docs/WEB_MOBILE_EXPERIENCE_MODEL.md)
- [Plans, Verification & Billing](../docs/PLAN_VERIFICATION_AND_BILLING.md)
- [API Guide](../docs/API.md)
- [Deployment Guide](../docs/Deployment.md)
- [Release Readiness](../docs/RELEASE_READINESS_2026-11-12.md)
