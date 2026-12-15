# AthleteN audit and remediation record — 15 December 2026

## Scope and evidence

Read-only review of GitHub `main`, open pull-request metadata, recent GitHub Actions, Supabase project health/advisors, migration preview status, and deployed Edge Function configuration.

- Repository: `NovaCode2026/AthleteN`
- Audited main commit: `7f17d1776f48e540146cbe50c0c69f6d33c8f8c3`
- Supabase project: `wjegokgtrewtoopbsiol` (Mumbai, active/healthy)
- Fresh Android workflow: [run 49566301100](https://github.com/NovaCode2026/AthleteN/actions/runs/49566301100)

This record deliberately distinguishes verified findings from unverified application behavior. It does not claim production remediation or physical-device acceptance.

## Verified findings

### Security and database

1. Supabase Auth leaked-password protection is disabled.
2. Supabase advisor reports 110 authenticated-executable `SECURITY DEFINER` functions. This is a review queue, not proof that all 110 are exploitable. Verify each function's caller authorization, ownership checks, input validation, search_path, and grants before changing permissions.
3. Supabase advisor reports 102 multiple-permissive-policy findings. Review each table/action/role combination; overlapping permissive policies are not automatically authorization defects.
4. Supabase advisor reports 34 RLS auth initialization-plan findings. These are query-performance concerns; optimize only after preserving policy semantics and running role-based regression tests.
5. `pg_net` is installed in the `public` schema. Relocation requires extension dependency and notification-trigger validation.
6. The Supabase preview branch reports `MIGRATIONS_FAILED`, while the production project reports active/healthy. Do not bulk-replay, reset, repair the production migration ledger, or apply a generated SQL bundle until a trusted migration baseline and isolated replay are established.
7. The GitHub repository is public. This report does not change visibility; the owner must decide whether public source visibility is intentional.

### Build and application verification

The fresh Android standalone APK workflow is running on the audited main SHA. At the time of this record:
- Dependency installation passed.
- TypeScript validation passed.
- ESLint passed.
- WebP normalization passed.
- Expo native project generation passed.
- Gradle APK assembly was still running.
- APK embedded-bundle verification and artifact upload had not yet completed.

A successful build is not equivalent to physical-device acceptance. Verify installation, clean launch, upgrade launch, authentication/session restoration, push permissions, notification delivery and logout on a real Android device.

### Edge Functions and notifications

- `push-device-token` is active and configured with JWT verification.
- `approve-parent` is active with platform JWT verification disabled. Its source validates a high-entropy token by hash, checks expiry and performs a conditional one-time approval update. This appears to be a public approval-link design; keep it public only if intended and retain token/rate-limit/abuse tests.
- Edge Function deployment status does not establish successful end-to-end push delivery. Validate Expo tickets and receipts, foreground/background/killed-app delivery, account switching, logout, deep links, and token cleanup.

### Open integration work observed

- PR #85 contains AI Coach athlete-context integration work.
- PR #86 contains Gemini provider migration work and targets an outdated non-main base branch. It specifies `gemini-2.5-flash-lite`; it records that live API and production smoke tests are outstanding.
- PR #84 contains DD-MM-YYYY date input work; end-to-end web/mobile coverage must be verified.
- PR #78 contains the admin verification workflow; its migration and acceptance tests remain gated by migration-history reconciliation.
- PR #89 is a draft release-readiness follow-up. Its SQL runbook is not a migration and must not be executed directly in production.

## Remediation order and acceptance gates

### Gate A — source and CI
- Consolidate stale branches/PRs only after comparing their changes against current `main`.
- Correct PR #86's base only after verifying its complete diff against main and resolving conflicts.
- Run web tests/build, mobile tests, TypeScript, lint, Expo Doctor, dependency audit, CodeQL, and Android artifact checks on the final candidate SHA.

### Gate B — database
- Reconcile local migration files against the live ledger and actual schema; filename equality alone is insufficient.
- Restore an isolated preview/staging branch and prove a clean ordered replay.
- Build a table-by-table RLS authorization matrix for athlete, coach, academy owner/admin, guardian, support admin and platform admin.
- Review every SECURITY DEFINER function individually. Do not blanket-revoke authenticated execution.
- Enable leaked-password protection after checking auth flows and documenting the setting change.
- Re-run Supabase security/performance advisors and record before/after results.

### Gate C — app behavior
- Test two-account messaging, persistence after refresh/relogin, attachments, receipts and privacy preferences.
- Test push notifications on physical Android devices in foreground, background and terminated states.
- Test date entry/display in all identified web/mobile forms and confirm ISO storage.
- Test AI Coach provider, quota reservation/settlement, timeout and fail-closed behavior with a controlled API budget.
- Verify coach/academy permissions and admin verification with non-admin and admin test accounts.

### Gate D — release
- Verify production deployment SHA and post-deploy smoke tests.
- Produce and retain a signed release APK/AAB separately from the testing APK.
- Complete physical-device acceptance and record device/OS/build SHA.
- Keep checkout, paid entitlements and rewarded ads disabled until their own end-to-end gates pass.

## Changes intentionally not made

No production SQL, migration ledger, Supabase Auth setting, Edge Function deployment, Netlify deployment, repository visibility, billing, ads, or user data was changed during this audit. These actions need validated staging evidence or an explicit owner decision.

## Definition of done

A finding is closed only when the exact fix commit, automated test evidence, staging/production evidence where applicable, and acceptance result are recorded. A clean build alone does not close security, data-integrity, notification-delivery, or release-acceptance findings.
