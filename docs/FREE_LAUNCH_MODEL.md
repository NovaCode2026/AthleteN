# AthleteN Free-Launch Model

**Status:** Candidate implementation in PR #100. Not yet merged or deployed.

## Product model

AthleteN is free for every account during the user-growth phase. There are no customer-facing paid tiers, subscriptions or per-user monthly AI quotas during this phase. The duration is not a fixed calendar period; the product owner will decide when the user base is sufficient to introduce paid plans.

| Account type | Access |
|---|---|
| Athlete | Default account type; free access to athlete features |
| Coach | Free Coach workspace after private Support Center request and Admin role approval |
| Academy | Free Academy workspace after private Support Center request, Admin role approval, workspace setup and contact-email verification |

A user cannot self-assign Coach or Academy privileges. The access migration revokes authenticated execution of the legacy self-enrolment RPC. The app keeps the existing server-side role, ownership, relationship, age and consent checks. Coach/Academy accounts can access only records authorized by their verified role and relationships.

## AI

- AI Coach and AI reports use the server-side Groq integration.
- Netlify secret: GROQ_API_KEY.
- Provider defaults to groq; model defaults to openai/gpt-oss-20b.
- No per-user monthly request quota or subscription entitlement is enforced during free launch.
- Groq's provider rate limits and service availability apply. AthleteN also requires authentication, allowlisted topics, bounded prompts/history/context, a model timeout and bounded output tokens.
- Web and mobile AI Coach and report screens obtain explicit consent before sending prompts and permitted account-record context to Groq. Dedicated weight and injury tables are excluded; free-text training or match notes may contain personal details, so users are warned not to include information they do not want sent.
- AI Match and Monthly Reports are owner-scoped; report inserts must match the signed-in account role.

## Fair use

Tournament Scanner uses the same 12-hour per-source refresh interval for every account during free launch. This is a service-protection limit, not a paid-tier entitlement.

## Billing and future monetisation

- Paid plans are removed from user-facing web and mobile screens.
- Checkout and trial endpoints remain server-disabled.
- Existing subscription and billing records are retained for historical compatibility; they do not determine free-launch feature access.
- Do not activate checkout or introduce charges until the product owner defines the adoption threshold, the future plan catalogue, user notice and end-to-end billing acceptance.

## Database rollout

PR #100 adds:

- 20261220160000_free_launch_ai_reports.sql
- 20261220170000_free_launch_coach_academy_access.sql
- 20261220180000_free_launch_finance_role_security.sql

These are candidate forward migrations only. The finance migration preserves Coach/Academy finance features while requiring approved age status, verified role and account ownership or active Academy membership. They have not been applied to Supabase. The repository has a known migration-history reconciliation requirement; do not run a blind production supabase db push, reset or migration repair. Reconcile history, test both migrations and role/ownership/age policies on a non-production database, then use the approved controlled rollout.

## Release acceptance

Before merging or deploying, confirm:

1. Web and Android build/type checks pass.
2. AI Coach works with the configured Groq secret for Athlete, Coach and Academy roles.
3. No customer-facing UI exposes paid tiers or monthly AI quotas.
4. Coach/Academy role requests create private tickets and cannot self-assign roles.
5. AI report RLS remains owner- and role-scoped.
6. Coach/Academy workspace and age/consent authorization tests pass.
7. Scanner fair-use behavior is the same for all account types.
8. No paid build, paid staging or production database migration is triggered without explicit approval.
