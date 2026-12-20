# Coach and Academy account lifecycle

This document records the Coach and Academy account lifecycle. The current free-launch access model in [FREE_LAUNCH_MODEL.md](./FREE_LAUNCH_MODEL.md) supersedes historical paid-plan references below.

## Product distinction

- **Athlete Intelligence** is the saved-record analytics destination. It calculates training, weight, competition and goal trends from the signed-in account.
- **AI Coach** is the conversational assistant. The mobile client calls the protected Netlify function `/.netlify/functions/ai-coach` with the signed-in access token. The endpoint uses authenticated Groq access with bounded requests and provider-level limits. No subscription or per-user monthly quota applies during free launch.

## Historical plan catalogue (inactive during free launch)

| Plan | Monthly | Yearly | Monthly AI requests |
|---|---:|---:|---:|
| Free | ₹0 | ₹0 | 0 |
| Student (legacy) | ₹99 reference | ₹999 reference | 50 |
| Pro | ₹99 | ₹999 | 50 |
| Elite | ₹199 | ₹1,999 | 200 |
| Coach | ₹499 | ₹4,999 | 750 |
| Academy | ₹799 | ₹7,999 | 1,000 shared |

Student is a legacy entitlement for existing approved subscribers only. Its displayed numbers are the legacy entitlement catalogue reference; existing subscription terms are preserved and no new Student purchases are offered.

The mobile and web catalogues state that displayed plan amounts are GST inclusive where applicable. Paid checkout is currently disabled in both client and server; the prices are catalogue information, not proof that a purchase can be completed.

## Requesting a Coach account

1. Create a normal AthleteN login.
2. Open **Plans → Coach → Request Role Review**. This opens a prefilled, private Support Center ticket.
3. AthleteN Admin reviews eligibility and any required verification, then assigns the Coach role through the administrator-controlled workflow. The user cannot self-assign the role.
4. After role assignment, the app routes the account into the Coach workspace automatically; confirm the account email and complete any workspace onboarding.
5. Coach workspace access is free during launch. No Coach subscription is required.

The Coach role remains Admin-assigned after private Support Center review. The role cannot be self-assigned.

## Requesting an Academy account

1. Create a normal AthleteN login.
2. Open **Plans → Academy → Request Role Review**. This opens a prefilled, private Support Center ticket.
3. After an administrator assigns the role, the app routes the account into Academy mode and opens Academy Setup.
4. Complete academy name, city, state, country, contact email and phone.
5. Verify the contact email and finish setup.
6. Academy workspace access is free during launch once the Admin-approved role, active owned workspace, completed setup and verified contact email are in place.

The mobile Academy Setup screen checks for the Academy Admin role before it creates or edits a workspace. The Academy workspace includes its existing operational features without a paid subscription.

## Closing or deleting Coach / Academy accounts

Deleting a login and closing a Coach or Academy workspace are different actions.

- A user can request account closure, personal-data deletion, or both through [the published deletion instructions](/data-deletion.html).
- The request should be sent from the registered account email with the subject **AthleteN Account and Data Deletion Request**.
- The operator may verify identity or a parent/guardian's authority. Never send a password, government ID number or payment-card details by email.
- A Coach role cannot be switched away while pending or active athlete links remain. An Academy Admin role cannot be switched away while invited or active academy memberships remain. Arrange a transfer or closure of those relationships with Support before requesting workspace removal.
- Deletion is not instant. Lawful transaction, accounting, security, fraud-prevention, dispute and retention requirements may apply; backups may expire later.

There is currently no one-tap delete control for the Coach/Academy account in the app. The deletion page provides the supported request process.

## Security release gate

The repository contains `supabase/security/role_and_finance_authorization_hardening.sql` as a **review draft only**. It revokes authenticated execution of `public.switch_my_product_role(text)`, which the 2026-11-12 readiness audit found could otherwise let an authenticated user self-assign Coach or Academy Admin without verification. This separate role/finance draft has not been applied to production; it remains subject to migration-history reconciliation and full-schema security review. Do not treat the role-review UI as a substitute for backend authorization.

The baseline `supabase/policies.sql` still contains the older owner-only Academy policy. The active Coach/Academy candidate migration `20261124233000_harden_academy_workspace_management.sql` replaces that policy with role-aware RLS, blocks direct Academy and membership creation, prevents membership-role promotion and ownership transfer, and adds isolated PostgreSQL denial tests. It also moves contact-email verification and setup completion behind SECURITY DEFINER RPCs that read the signed-in account's actual `auth.users.email_confirmed_at`; authenticated clients cannot forge those fields. This candidate has not been applied to production. The live database remains unchanged until migration history is reconciled and the complete candidate is replayed and reviewed in staging.

Coach and Academy requests remain Admin-reviewed. The free-launch candidate removes subscription gates but does not enable self-assigned roles. Apply the new role-access migration only after migration-history reconciliation and negative authorization tests.


## Coach and Academy management hardening — 24 November 2026

- Coach workspaces display the Coach connection code. Athletes create team links by redeeming that code from their own signed-in My Team screen. Coach dashboards list only active `coach_athlete_links`, not profiles inferred from the legacy `coach_user_id` field.
- Web and mobile Academy Setup use the same `create_academy_workspace` SECURITY DEFINER RPC. It requires an already-assigned `academy_admin` role, creates the Academy record, owner membership, included owner Coach seat, and profile link in one database transaction. Contact verification and setup completion are handled by separate SECURITY DEFINER RPCs that read the signed-in user's actual `auth.users.email_confirmed_at`; clients cannot submit a verification or completion timestamp.
- Direct authenticated inserts into `academies` and `academy_memberships` are revoked. Membership changes are limited to status updates; authenticated clients cannot directly promote membership roles or transfer Academy ownership.
- Academy reads, updates, and membership administration require the current approved Academy Admin profile role plus ownership or an active Academy Admin membership. A stale membership no longer preserves admin powers after the profile role is downgraded.
- The free-launch candidate migration replaces the legacy `create_academy` wrapper so it delegates to the role-checked workspace creation function without requiring an Academy subscription.

The migration and isolated SQL assertions are candidate-only. They are not applied to production. Migration-history reconciliation, staging replay, web/mobile acceptance, and a human security review remain required before release.
