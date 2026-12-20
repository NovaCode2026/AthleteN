# AthleteN Release Readiness — 4 December 2026

## Decision

**Not approved for public production release.** PR #76 is merged into `main`, but source integration is only one release gate. The currently published Netlify deploy predates the merge, production migration history is not reconciled, and device/provider acceptance is incomplete.

## Source integration

- Repository: [NovaCode2026/AthleteN](https://github.com/NovaCode2026/AthleteN)
- PR #76: [merged](https://github.com/NovaCode2026/AthleteN/pull/76)
- Merge commit: `7f17d1776f48e540146cbe50c0c69f6d33c8f8c3`
- Exact merge-head verification: root CI, Mobile Check, CodeQL, Security SQL Draft Integration, Payment Activation SQL Integration, AI Budget/Reward Ledger, Daily Leaderboard, Messaging Lifecycle, Message Reactions, Notification System and Push Delivery workflows passed.
- Android Standalone APK Build run [47332857222](https://github.com/NovaCode2026/AthleteN/actions/runs/47332857222) completed successfully on the exact merge commit and uploaded the `AthleteN-standalone-apk (60,589,046 bytes; 57.7 MiB)` artifact. This verifies CI artifact generation, not physical-device installation, startup acceptance or production signing.

## Deployment state

- Netlify site: `athleten`
- Latest published production deploy: [`6afacd1f1942bf308824382c`](https://app.netlify.com/sites/16df2d3e-fb40-4400-bc39-b2adc6cfb7dd/deploys/6afacd1f1942bf308824382c)
- Published: 16 November 2026
- Deployed source commit: `df01b18935811c1a93c3246f039f07454ff91f45`
- The deployment is ready, but it predates the 4 December merge. No deployment was triggered during this audit.

## Supabase production state

- Project: `wjegokgtrewtoopbsiol`
- Status: `ACTIVE_HEALTHY`
- PostgreSQL: 17.6.1.147
- Migration ledger: 236 recorded migrations, latest `20261203124059`
- Migration-history reconciliation: **open**. The repository's tracked migration files and the live migration ledger must be reconciled by trusted SQL content, not timestamp/name matching alone.
- Connected development/preview branch: `MIGRATIONS_FAILED`; it is not a successful staging replay.

### Current advisories

| Finding | Count / state | Required handling |
|---|---:|---|
| Leaked Password Protection | Disabled | Enable and verify in Supabase Auth settings |
| Auth RLS initialization-plan | 34 policies | Use the guarded operational runbook after staging replay |
| Multiple permissive RLS policies | 102 | Review per table/role/action; do not blindly consolidate |
| Authenticated-callable SECURITY DEFINER functions | 110 | Review each authorization body; do not revoke all authenticated grants |
| `pg_net` in `public` | 1 extension | Review dependencies before any schema relocation |
| Supabase health warnings | 0 | Does not mean every security/performance advisory is resolved |

A prior catalog review found that all 110 SECURITY DEFINER functions had a fixed `search_path`, directly referenced `auth.uid()`, and were not executable by `anon`. This is a useful baseline, not proof that every function's authorization logic is correct. Each function still needs a semantic review.

### RLS performance remediation prepared

The operations file `supabase/operations/2026-12-04-rls-initplan-policy-remediation.sql` is generated from the current `pg_policies` catalog. It:

- targets the exact 34 affected policy identities;
- wraps row-independent `auth.uid()` calls with scalar SELECTs;
- preserves policy commands, roles, permissive/restrictive mode and predicate logic;
- checks the live policy catalog before applying any alteration and aborts if it differs;
- is explicitly an operational script, **not a migration**.

The companion assertion file is `tests/sql/rls-initplan-policy-remediation-assertions.sql`. The script has **not** been executed in staging or production. It must first be replayed in a clean, isolated staging database with owner, athlete, coach, academy-admin, guardian and platform-admin authorization regression tests.

## Push and background notifications

- Live production audit on 4 December 2026: 114 in-app notification rows, one registered Android Expo push token, and three recorded push-delivery attempts. All three attempts failed at the Expo ticket stage with `InvalidCredentials` and the provider message that the Android FCM server key could not be retrieved.
- The notification insert trigger `notifications_push_after_insert` is enabled and calls `dispatch_notification_push`. The `athleten-push-delivery-cycle` database cron job is active at one-minute cadence; the ten most recent inspected runs succeeded. Ticket/receipt processing and bounded retries are therefore running, but cannot repair a missing provider credential.
- The root cause is the Android FCM V1 credential for the matching EAS project, not SMTP and not a missing database trigger. An authorized adult project owner must upload the Firebase service-account JSON in the Expo project's Android credentials for application identifier `com.novacode.athleten` and EAS project `ce8055a1-6547-4dae-b93f-1ab9b2751ad7`. Never commit or paste the private key. Expo's current setup guide: [FCM V1 credentials](https://docs.expo.dev/push-notifications/fcm-credentials/).
- The tracked `AthleteN-Mobile/app.json` does not currently reference a `google-services.json` file. Before producing a new Android build, the release owner must also confirm that the Firebase client configuration for the same Firebase project is securely supplied to the Expo build configuration. Do not add a placeholder or private service-account JSON to source control.
- The optional `process-push-delivery-receipts` Edge Function is not deployed, but it is not required while the database cron worker remains active; do not enable a second receipt schedule. `cleanup-message-attachments` is a separate storage-retention worker and is not part of push delivery.
- Browser background Push API/VAPID subscriptions are not configured; web background push is a separate implementation gate.
- After the FCM credential is configured, require a fresh test from the registered physical Android device: token remains registered, Expo ticket is accepted, receipt reports provider handoff, and the notification is visibly received in foreground, background and terminated-app states. A ticket alone is not proof of device display.

## Android release and device acceptance

- The latest PR #76 CI and Mobile Check passed source-level tests, TypeScript, lint and Android bundle validation.
- The standalone APK build [completed successfully](https://github.com/NovaCode2026/AthleteN/actions/runs/47332857222) and published the `AthleteN-standalone-apk (60,589,046 bytes; 57.7 MiB)` artifact. Physical-device install/startup acceptance and production signing remain open.
- Diagnostic builds have reportedly shown a black screen after the splash/logo; root cause and fix are not verified.
- Physical-device acceptance remains open for clean install, startup, upgrade, authentication/recovery, athlete/coach/academy roles, training records, messaging persistence, push delivery, camera/scanner permission, network interruption and account switching.
- A signed production APK/AAB and install validation are not claimed.

## Commercial, privacy and youth-safety gates

- Paid checkout, recurring billing and subscription cancellation remain disabled.
- Rewarded ads remain disabled. Keep under-18 accounts excluded from ad sessions. Adult publisher ownership, age assurance, youth privacy, consent, legal/policy review and provider approval must be completed before any live ad configuration.
- Do not send athlete health, biometric, weight, injury, school or competition data to ad networks.

## Release gate checklist

- [x] PR #76 reconciled with `main` and merged.
- [x] Exact merge-head CI, Mobile Check, CodeQL and dedicated SQL/security workflows passed.
- [x] Standalone Android APK workflow completes and artifact is verified.
- [ ] Supabase migration ledger reconciled against trusted SQL sources.
- [ ] RLS operations script replayed in isolated staging with authorization regression tests.
- [ ] SECURITY DEFINER authorization logic reviewed per function.
- [ ] Multiple permissive policies reviewed table-by-table.
- [ ] Leaked Password Protection enabled and verified in Supabase Auth.
- [ ] FCM V1 credentials configured and real delivery ticket/receipt verified.
- [ ] Push-receipt and attachment-cleanup Edge Functions deployed and scheduled.
- [ ] Browser background push decision and acceptance completed.
- [ ] Android signed build and physical-device acceptance completed.
- [ ] Intended main commit deployed to Netlify and post-deploy smoke tests recorded.
- [ ] Billing and cancellation acceptance completed before activation.
- [ ] Youth/privacy/ad policy review completed before any monetization activation.

**Release rule:** do not bypass a critical security, privacy, migration, signing or device-acceptance gate to meet a date.
