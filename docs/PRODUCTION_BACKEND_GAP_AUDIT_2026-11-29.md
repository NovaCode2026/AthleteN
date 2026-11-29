# Production backend gap audit — 2026-11-29

## Confirmed live production gaps
Checked against Supabase project wjegokgtrewtoopbsiol.

### Missing Academy tables (11)
- academy_fee_invoices
- academy_coach_attendance
- academy_coach_availability
- academy_athlete_transfer_requests
- academy_announcements
- academy_guardian_links
- academy_report_exports
- academy_seat_requests
- academy_staff_assignments
- academy_audit_log
- academy_notification_preferences

### Missing feature objects
- Rewarded ads: reward_ledger, reward_ad_controls, reward_ad_admin_audit and related RPCs
- Daily leaderboard: leaderboard database objects/migration not deployed
- Quest completion: athlete_quest_completions absent
- Message reactions: message_reactions absent
- Global account directory: search_athleten_accounts RPC absent
- Push delivery: Expo ticket/receipt tracking tables absent

## Migration safety blocker
Production migration history differs from repository migration naming/version history. Supabase preview branch currently reports MIGRATIONS_FAILED. Do not bulk-apply migrations to production until a clean replay is achieved and schema diffs are reviewed.

## Security advisor review
Supabase reports 60 authenticated-executable SECURITY DEFINER functions. This is an audit queue, not proof that each is vulnerable. Review each function's caller authorization, input validation, data ownership, and grants. Do not blanket-revoke because user-facing RPCs intentionally require authenticated execution.

Current security advisor findings also include:
- RLS-enabled tables with no policies: public.athleten_ai_budget_monthly, public.athleten_ai_budget_reservations (review service-only access), private.qa_age_verification_overrides (temporary QA table; remove before launch)
- pg_net extension in public schema (review relocation)
- finance_accounts RLS policy uses auth/current_setting without SELECT initplan optimization

## Release remediation order
1. Repair and validate staging branch migration replay.
2. Compare production schema with repo migrations and produce a reviewed forward-only reconciliation.
3. Deploy Academy migrations and validate RLS/function grants.
4. Deploy reward wallet/ads and validate server-side reward verification/idempotency.
5. Deploy leaderboard opt-in and privacy-safe scoring.
6. Deploy quests/Away Mode.
7. Deploy messaging reactions/lifecycle and push ticket/receipt tracking.
8. Deploy global account search RPC and test selectors.
9. Resolve security advisor findings, remove QA override, and run security/performance advisors again.
10. Verify end-to-end app flows on web and physical Android before release.

## Acceptance criteria
- Every required migration applied and tracked once.
- All new tables have RLS and least-privilege grants/policies.
- Every SECURITY DEFINER function has explicit authorization checks and deliberate grants.
- No UI silently treats backend failure as empty/healthy data.
- Tests cover authenticated/unauthenticated, cross-user, blocked users, age-approval, and academy-role boundaries.
- Production smoke tests pass for Academy, messaging, rewards, leaderboard, quests, account search, and push.
