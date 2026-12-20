-- AthleteN RLS init-plan remediation runbook — catalog snapshot: 2026-12-04.
-- OPERATIONAL SQL ONLY. This is deliberately NOT a Supabase migration.
-- Do not execute against production until:
--   1. Git-tracked migration history is reconciled with the live 236-record ledger.
--   2. This script has been replayed on a clean isolated staging database.
--   3. Owner/coach/academy/guardian/admin SELECT/INSERT/UPDATE/DELETE authorization tests pass.
--   4. A reviewer approves the resulting policy diff.
--
-- This performance-only change wraps row-independent auth.uid() calls in scalar SELECTs.
-- It preserves every policy name, role, command, permissive/restrictive mode, and predicate.
-- Supabase guidance: https://supabase.com/docs/guides/database/postgres/row-level-security

BEGIN;

DO $preflight$
DECLARE
  actual text[];
  expected text[] := ARRAY[
    'academy_announcements.academy_announcements_read',
    'academy_application_requests.academy_application_select_own_or_admin',
    'academy_athlete_transfer_requests.academy_transfers_read',
    'academy_coach_attendance.academy_coach_attendance_entitlement_restrictive',
    'academy_coach_attendance.academy_coach_attendance_insert',
    'academy_coach_attendance.academy_coach_attendance_read',
    'academy_coach_attendance.academy_coach_attendance_update',
    'academy_coach_availability.academy_coach_availability_entitlement_restrictive',
    'academy_coach_availability.academy_coach_availability_read',
    'academy_coach_availability.academy_coach_availability_write',
    'academy_fee_invoices.academy_fee_invoices_read',
    'academy_guardian_links.academy_guardian_links_read',
    'academy_notification_preferences.academy_notification_preferences_read',
    'academy_notification_preferences.academy_notification_preferences_write',
    'academy_report_exports.academy_reports_read',
    'academy_seat_requests.academy_seat_requests_read',
    'academy_staff_assignments.academy_staff_assignments_read',
    'coach_approval_requests.coach_approval_requests_entitlement_restrictive',
    'coach_athlete_links.coach_athlete_links_coach_entitlement_guard',
    'finance_accounts.finance accounts owner',
    'taekwondo_belt_history.taekwondo_belt_history_coach_entitlement_restrictive',
    'taekwondo_weight_category_decisions.taekwondo_weight_decisions_coach_entitlement_restrictive',
    'tournaments.tournaments_coach_entitlement_restrictive',
    'training_group_attendance.training_group_attendance_coach_entitlement_guard',
    'training_group_attendance.training_group_attendance_coach_workspace_restrictive',
    'training_group_coach_assignments.training_group_assignment_history_read',
    'training_group_coach_assignments.training_group_coach_assignments_entitlement_restrictive',
    'training_group_members.training_group_members_coach_entitlement_guard',
    'training_group_members.training_group_members_coach_workspace_restrictive',
    'training_group_sessions.training_group_sessions_coach_entitlement_read',
    'training_group_sessions.training_group_sessions_coach_workspace_restrictive',
    'training_groups.training_groups_coach_entitlement_read',
    'training_groups.training_groups_coach_workspace_restrictive',
    'training_plans.training_plans_coach_entitlement_restrictive'
  ];
BEGIN
  SELECT array_agg((tablename || '.' || policyname) ORDER BY (tablename || '.' || policyname) COLLATE "C")
    INTO actual
  FROM pg_policies
  WHERE schemaname = 'public'
    AND regexp_replace(
      coalesce(qual, '') || ' ' || coalesce(with_check, ''),
      'select\s+auth\.(uid|jwt|role|email)\s*\(\)',
      '',
      'gi'
    ) ~* 'auth\.(uid|jwt|role|email)\s*\(';

  IF actual IS DISTINCT FROM expected THEN
    RAISE EXCEPTION
      'RLS preflight mismatch. Expected the exact reviewed policy set; found % policies.',
      coalesce(cardinality(actual), 0);
  END IF;
END
$preflight$;

ALTER POLICY "academy_announcements_read" ON public."academy_announcements"
  USING (
(private.user_is_approved_academy_admin(academy_id) OR (EXISTS ( SELECT 1
   FROM academy_memberships m
  WHERE ((m.academy_id = academy_announcements.academy_id) AND (m.user_id = (select auth.uid())) AND (m.status = 'active'::text) AND ((academy_announcements.audience = 'all'::text) OR ((academy_announcements.audience = 'athletes'::text) AND (m.role = 'athlete'::text)) OR ((academy_announcements.audience = 'coaches'::text) AND (m.role = 'coach'::text))) AND ((academy_announcements.group_id IS NULL) OR ((m.role = 'coach'::text) AND (EXISTS ( SELECT 1
           FROM training_groups tg
          WHERE ((tg.id = academy_announcements.group_id) AND (tg.coach_user_id = (select auth.uid())))))) OR ((m.role = 'athlete'::text) AND (EXISTS ( SELECT 1
           FROM training_group_members gm
          WHERE ((gm.group_id = academy_announcements.group_id) AND (gm.athlete_user_id = (select auth.uid())) AND (gm.status = 'active'::text))))))))) OR (EXISTS ( SELECT 1
   FROM academy_guardian_links g
  WHERE ((g.academy_id = academy_announcements.academy_id) AND (g.guardian_user_id = (select auth.uid())) AND (g.status = 'active'::text) AND ('announcements'::text = ANY (g.scopes)) AND (academy_announcements.audience = ANY (ARRAY['all'::text, 'athletes'::text])) AND ((academy_announcements.group_id IS NULL) OR (EXISTS ( SELECT 1
           FROM training_group_members gm
          WHERE ((gm.group_id = academy_announcements.group_id) AND (gm.athlete_user_id = g.athlete_user_id) AND (gm.status = 'active'::text)))))))))
  );

ALTER POLICY "academy_application_select_own_or_admin" ON public."academy_application_requests"
  USING (
((athlete_user_id = (select auth.uid())) OR private.user_is_approved_academy_admin(academy_id))
  );

ALTER POLICY "academy_transfers_read" ON public."academy_athlete_transfer_requests"
  USING (
((athlete_user_id = (select auth.uid())) OR (from_coach_user_id = (select auth.uid())) OR (to_coach_user_id = (select auth.uid())) OR private.user_has_academy_permission(academy_id, 'transfers.review'::text))
  );

ALTER POLICY "academy_coach_attendance_entitlement_restrictive" ON public."academy_coach_attendance"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR private.user_is_academy_admin(academy_id))
  )
  WITH CHECK (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR private.user_is_academy_admin(academy_id))
  );

ALTER POLICY "academy_coach_attendance_insert" ON public."academy_coach_attendance"
  WITH CHECK (
((recorded_by = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM academy_memberships m
  WHERE ((m.academy_id = academy_coach_attendance.academy_id) AND (m.user_id = academy_coach_attendance.coach_user_id) AND (m.role = 'coach'::text) AND (m.status = 'active'::text)))) AND (((coach_user_id = (select auth.uid())) AND (recorded_by = (select auth.uid()))) OR private.user_has_academy_permission(academy_id, 'attendance.manage'::text)))
  );

ALTER POLICY "academy_coach_attendance_read" ON public."academy_coach_attendance"
  USING (
((coach_user_id = (select auth.uid())) OR private.user_has_academy_permission(academy_id, 'attendance.manage'::text))
  );

ALTER POLICY "academy_coach_attendance_update" ON public."academy_coach_attendance"
  USING (
((coach_user_id = (select auth.uid())) OR private.user_has_academy_permission(academy_id, 'attendance.manage'::text))
  )
  WITH CHECK (
((EXISTS ( SELECT 1
   FROM academy_memberships m
  WHERE ((m.academy_id = academy_coach_attendance.academy_id) AND (m.user_id = academy_coach_attendance.coach_user_id) AND (m.role = 'coach'::text) AND (m.status = 'active'::text)))) AND ((coach_user_id = (select auth.uid())) OR private.user_has_academy_permission(academy_id, 'attendance.manage'::text)))
  );

ALTER POLICY "academy_coach_availability_entitlement_restrictive" ON public."academy_coach_availability"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR private.user_is_academy_admin(academy_id))
  )
  WITH CHECK (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR private.user_is_academy_admin(academy_id))
  );

ALTER POLICY "academy_coach_availability_read" ON public."academy_coach_availability"
  USING (
((coach_user_id = (select auth.uid())) OR private.user_has_academy_permission(academy_id, 'coaches.manage'::text))
  );

ALTER POLICY "academy_coach_availability_write" ON public."academy_coach_availability"
  USING (
(((coach_user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM academy_memberships m
  WHERE ((m.academy_id = academy_coach_availability.academy_id) AND (m.user_id = (select auth.uid())) AND (m.role = 'coach'::text) AND (m.status = 'active'::text))))) OR (private.user_has_academy_permission(academy_id, 'coaches.manage'::text) AND (EXISTS ( SELECT 1
   FROM academy_memberships m
  WHERE ((m.academy_id = academy_coach_availability.academy_id) AND (m.user_id = academy_coach_availability.coach_user_id) AND (m.role = 'coach'::text) AND (m.status = 'active'::text))))))
  )
  WITH CHECK (
((EXISTS ( SELECT 1
   FROM academy_memberships m
  WHERE ((m.academy_id = academy_coach_availability.academy_id) AND (m.user_id = academy_coach_availability.coach_user_id) AND (m.role = 'coach'::text) AND (m.status = 'active'::text)))) AND (((coach_user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM academy_memberships m
  WHERE ((m.academy_id = academy_coach_availability.academy_id) AND (m.user_id = (select auth.uid())) AND (m.role = 'coach'::text) AND (m.status = 'active'::text))))) OR private.user_has_academy_permission(academy_id, 'coaches.manage'::text)))
  );

ALTER POLICY "academy_fee_invoices_read" ON public."academy_fee_invoices"
  USING (
((athlete_user_id = (select auth.uid())) OR private.user_has_academy_permission(academy_id, 'fees.manage'::text) OR (EXISTS ( SELECT 1
   FROM coach_athlete_links l
  WHERE ((l.academy_id = academy_fee_invoices.academy_id) AND (l.athlete_user_id = academy_fee_invoices.athlete_user_id) AND (l.coach_user_id = (select auth.uid())) AND (l.status = 'active'::text)))))
  );

ALTER POLICY "academy_guardian_links_read" ON public."academy_guardian_links"
  USING (
((guardian_user_id = (select auth.uid())) OR (athlete_user_id = (select auth.uid())) OR private.user_has_academy_permission(academy_id, 'guardians.manage'::text))
  );

ALTER POLICY "academy_notification_preferences_read" ON public."academy_notification_preferences"
  USING (
((user_id = (select auth.uid())) OR private.user_is_approved_academy_admin(academy_id))
  );

ALTER POLICY "academy_notification_preferences_write" ON public."academy_notification_preferences"
  USING (
((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM academy_memberships m
  WHERE ((m.academy_id = academy_notification_preferences.academy_id) AND (m.user_id = (select auth.uid())) AND (m.status = 'active'::text)))))
  )
  WITH CHECK (
((user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM academy_memberships m
  WHERE ((m.academy_id = academy_notification_preferences.academy_id) AND (m.user_id = (select auth.uid())) AND (m.status = 'active'::text)))))
  );

ALTER POLICY "academy_reports_read" ON public."academy_report_exports"
  USING (
((exported_by = (select auth.uid())) OR private.user_has_academy_permission(academy_id, 'reports.export'::text))
  );

ALTER POLICY "academy_seat_requests_read" ON public."academy_seat_requests"
  USING (
((coach_user_id = (select auth.uid())) OR private.user_has_academy_permission(academy_id, 'seats.manage'::text))
  );

ALTER POLICY "academy_staff_assignments_read" ON public."academy_staff_assignments"
  USING (
((user_id = (select auth.uid())) OR private.user_is_approved_academy_admin(academy_id))
  );

ALTER POLICY "coach_approval_requests_entitlement_restrictive" ON public."coach_approval_requests"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND private.user_is_academy_admin(academy_id)))
  )
  WITH CHECK (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND private.user_is_academy_admin(academy_id)))
  );

ALTER POLICY "coach_athlete_links_coach_entitlement_guard" ON public."coach_athlete_links"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND private.user_is_academy_admin(academy_id)))
  )
  WITH CHECK (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND private.user_is_academy_admin(academy_id)))
  );

ALTER POLICY "finance accounts owner" ON public."finance_accounts"
  USING (
(is_platform_admin() OR (is_age_approved((select auth.uid())) AND (((owner_type = 'coach'::text) AND (owner_user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.user_id = (select auth.uid())) AND (p.role = 'coach'::text))))) OR ((owner_type = 'academy'::text) AND (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.user_id = (select auth.uid())) AND (p.role = 'academy_admin'::text)))) AND ((EXISTS ( SELECT 1
   FROM academy_memberships am
  WHERE ((am.academy_id = finance_accounts.academy_id) AND (am.user_id = (select auth.uid())) AND (am.role = 'academy_admin'::text) AND (am.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM academies a
  WHERE ((a.id = finance_accounts.academy_id) AND (a.owner_user_id = (select auth.uid()))))))))))
  )
  WITH CHECK (
(is_platform_admin() OR (is_age_approved((select auth.uid())) AND (((owner_type = 'coach'::text) AND (owner_user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.user_id = (select auth.uid())) AND (p.role = 'coach'::text))))) OR ((owner_type = 'academy'::text) AND (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.user_id = (select auth.uid())) AND (p.role = 'academy_admin'::text)))) AND ((EXISTS ( SELECT 1
   FROM academy_memberships am
  WHERE ((am.academy_id = finance_accounts.academy_id) AND (am.user_id = (select auth.uid())) AND (am.role = 'academy_admin'::text) AND (am.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM academies a
  WHERE ((a.id = finance_accounts.academy_id) AND (a.owner_user_id = (select auth.uid()))))))))))
  );

ALTER POLICY "taekwondo_belt_history_coach_entitlement_restrictive" ON public."taekwondo_belt_history"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND private.user_is_academy_admin(academy_id)))
  )
  WITH CHECK (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND private.user_is_academy_admin(academy_id)))
  );

ALTER POLICY "taekwondo_weight_decisions_coach_entitlement_restrictive" ON public."taekwondo_weight_category_decisions"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND private.user_is_academy_admin(academy_id)))
  )
  WITH CHECK (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND private.user_is_academy_admin(academy_id)))
  );

ALTER POLICY "tournaments_coach_entitlement_restrictive" ON public."tournaments"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((user_id IS NOT NULL) AND (EXISTS ( SELECT 1
   FROM (profiles p
     JOIN academy_memberships m ON ((m.academy_id = p.academy_id)))
  WHERE ((p.user_id = tournaments.user_id) AND (m.user_id = (select auth.uid())) AND (m.role = 'academy_admin'::text) AND (m.status = 'active'::text))))))
  )
  WITH CHECK (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((user_id IS NOT NULL) AND (EXISTS ( SELECT 1
   FROM (profiles p
     JOIN academy_memberships m ON ((m.academy_id = p.academy_id)))
  WHERE ((p.user_id = tournaments.user_id) AND (m.user_id = (select auth.uid())) AND (m.role = 'academy_admin'::text) AND (m.status = 'active'::text))))))
  );

ALTER POLICY "training_group_attendance_coach_entitlement_guard" ON public."training_group_attendance"
  USING (
((NOT (EXISTS ( SELECT 1
   FROM (training_group_sessions s
     JOIN training_groups g ON ((g.id = s.group_id)))
  WHERE ((s.id = training_group_attendance.session_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM (training_group_sessions s
     JOIN training_groups g ON ((g.id = s.group_id)))
  WHERE ((s.id = training_group_attendance.session_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
           FROM academy_memberships m
          WHERE ((m.academy_id = g.academy_id) AND (m.user_id = (select auth.uid())) AND (m.role = 'academy_admin'::text) AND (m.status = 'active'::text)))))))))
  )
  WITH CHECK (
((NOT (EXISTS ( SELECT 1
   FROM (training_group_sessions s
     JOIN training_groups g ON ((g.id = s.group_id)))
  WHERE ((s.id = training_group_attendance.session_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM (training_group_sessions s
     JOIN training_groups g ON ((g.id = s.group_id)))
  WHERE ((s.id = training_group_attendance.session_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
           FROM academy_memberships m
          WHERE ((m.academy_id = g.academy_id) AND (m.user_id = (select auth.uid())) AND (m.role = 'academy_admin'::text) AND (m.status = 'active'::text)))))))))
  );

ALTER POLICY "training_group_attendance_coach_workspace_restrictive" ON public."training_group_attendance"
  USING (
((NOT (EXISTS ( SELECT 1
   FROM (training_group_sessions s
     JOIN training_groups g ON ((g.id = s.group_id)))
  WHERE ((s.id = training_group_attendance.session_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM (training_group_sessions s
     JOIN training_groups g ON ((g.id = s.group_id)))
  WHERE ((s.id = training_group_attendance.session_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR private.user_is_academy_admin(g.academy_id))))))
  )
  WITH CHECK (
((NOT (EXISTS ( SELECT 1
   FROM (training_group_sessions s
     JOIN training_groups g ON ((g.id = s.group_id)))
  WHERE ((s.id = training_group_attendance.session_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM (training_group_sessions s
     JOIN training_groups g ON ((g.id = s.group_id)))
  WHERE ((s.id = training_group_attendance.session_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR private.user_is_academy_admin(g.academy_id))))))
  );

ALTER POLICY "training_group_assignment_history_read" ON public."training_group_coach_assignments"
  USING (
(EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_coach_assignments.group_id) AND ((g.coach_user_id = (select auth.uid())) OR (g.created_by = (select auth.uid())) OR ((g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
           FROM academy_memberships m
          WHERE ((m.academy_id = g.academy_id) AND (m.user_id = (select auth.uid())) AND (m.role = ANY (ARRAY['coach'::text, 'academy_admin'::text])) AND (m.status = 'active'::text))))))))))
  );

ALTER POLICY "training_group_coach_assignments_entitlement_restrictive" ON public."training_group_coach_assignments"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_coach_assignments.group_id) AND (g.academy_id IS NOT NULL) AND private.user_is_academy_admin(g.academy_id)))))
  )
  WITH CHECK (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_coach_assignments.group_id) AND (g.academy_id IS NOT NULL) AND private.user_is_academy_admin(g.academy_id)))))
  );

ALTER POLICY "training_group_members_coach_entitlement_guard" ON public."training_group_members"
  USING (
((NOT (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_members.group_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_members.group_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
           FROM academy_memberships m
          WHERE ((m.academy_id = g.academy_id) AND (m.user_id = (select auth.uid())) AND (m.role = 'academy_admin'::text) AND (m.status = 'active'::text)))))))))
  )
  WITH CHECK (
((NOT (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_members.group_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_members.group_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
           FROM academy_memberships m
          WHERE ((m.academy_id = g.academy_id) AND (m.user_id = (select auth.uid())) AND (m.role = 'academy_admin'::text) AND (m.status = 'active'::text)))))))))
  );

ALTER POLICY "training_group_members_coach_workspace_restrictive" ON public."training_group_members"
  USING (
((NOT (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_members.group_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_members.group_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR private.user_is_academy_admin(g.academy_id))))))
  )
  WITH CHECK (
((NOT (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_members.group_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_members.group_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR private.user_is_academy_admin(g.academy_id))))))
  );

ALTER POLICY "training_group_sessions_coach_entitlement_read" ON public."training_group_sessions"
  USING (
((NOT (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_sessions.group_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_sessions.group_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
           FROM academy_memberships m
          WHERE ((m.academy_id = g.academy_id) AND (m.user_id = (select auth.uid())) AND (m.role = 'academy_admin'::text) AND (m.status = 'active'::text)))))))))
  );

ALTER POLICY "training_group_sessions_coach_workspace_restrictive" ON public."training_group_sessions"
  USING (
((NOT (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_sessions.group_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_sessions.group_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR private.user_is_academy_admin(g.academy_id))))))
  )
  WITH CHECK (
((NOT (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_sessions.group_id) AND (g.coach_user_id = (select auth.uid())))))) OR private.current_user_has_coach_workspace() OR (EXISTS ( SELECT 1
   FROM training_groups g
  WHERE ((g.id = training_group_sessions.group_id) AND (g.academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
           FROM academies a
          WHERE ((a.id = g.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR private.user_is_academy_admin(g.academy_id))))))
  );

ALTER POLICY "training_groups_coach_entitlement_read" ON public."training_groups"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
   FROM academies a
  WHERE ((a.id = training_groups.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM academy_memberships m
  WHERE ((m.academy_id = training_groups.academy_id) AND (m.user_id = (select auth.uid())) AND (m.role = 'academy_admin'::text) AND (m.status = 'active'::text)))))))
  );

ALTER POLICY "training_groups_coach_workspace_restrictive" ON public."training_groups"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
   FROM academies a
  WHERE ((a.id = training_groups.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR private.user_is_academy_admin(academy_id))))
  )
  WITH CHECK (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND ((EXISTS ( SELECT 1
   FROM academies a
  WHERE ((a.id = training_groups.academy_id) AND (a.owner_user_id = (select auth.uid()))))) OR private.user_is_academy_admin(academy_id))))
  );

ALTER POLICY "training_plans_coach_entitlement_restrictive" ON public."training_plans"
  USING (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND private.user_is_academy_admin(academy_id)))
  )
  WITH CHECK (
((coach_user_id IS DISTINCT FROM (select auth.uid())) OR private.current_user_has_coach_workspace() OR ((academy_id IS NOT NULL) AND private.user_is_academy_admin(academy_id)))
  );

COMMIT;
