-- Coach/Athlete/Academy schedule parity, account-link synchronization, and RLS repairs.
-- Keep the age-approval checks in training-group RPCs: this migration does not bypass them.

-- Realtime publication for shared relationship/schedule tables.
DO $$
DECLARE v_table text;
BEGIN
  FOREACH v_table IN ARRAY ARRAY[
    'coach_athlete_links','academy_memberships','training_groups',
    'training_group_members','training_group_sessions','training_group_attendance'
  ] LOOP
    IF to_regclass('public.'||v_table) IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename=v_table
    ) THEN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I',v_table);
    END IF;
  END LOOP;
END $$;

-- The canonical active Coach–athlete link drives the legacy profile pointer.
CREATE OR REPLACE FUNCTION public.sync_profile_coach_from_active_link()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_athlete uuid;
  v_coach uuid;
  v_academy uuid;
BEGIN
  v_athlete := COALESCE(NEW.athlete_user_id, OLD.athlete_user_id);
  SELECT l.coach_user_id,l.academy_id INTO v_coach,v_academy
  FROM public.coach_athlete_links l
  WHERE l.athlete_user_id=v_athlete AND l.status='active'
  ORDER BY (l.academy_id IS NOT NULL) DESC,l.updated_at DESC,l.created_at DESC
  LIMIT 1;

  IF v_coach IS NOT NULL THEN
    UPDATE public.profiles p
    SET coach_user_id=v_coach,
        academy_id=COALESCE(v_academy,p.academy_id),
        updated_at=now()
    WHERE p.user_id=v_athlete
      AND (p.coach_user_id IS DISTINCT FROM v_coach
        OR (v_academy IS NOT NULL AND p.academy_id IS DISTINCT FROM v_academy));
  ELSE
    UPDATE public.profiles p
    SET coach_user_id=NULL,updated_at=now()
    WHERE p.user_id=v_athlete AND p.coach_user_id IS NOT NULL;
  END IF;
  RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.sync_profile_coach_from_active_link() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS coach_link_profile_sync ON public.coach_athlete_links;
CREATE TRIGGER coach_link_profile_sync
AFTER INSERT OR UPDATE OR DELETE ON public.coach_athlete_links
FOR EACH ROW EXECUTE FUNCTION public.sync_profile_coach_from_active_link();

-- Allow a Coach to record their own Academy attendance when either their active
-- membership is present or their profile identifies them as the Academy Coach.
-- Academy staff with attendance.manage can record attendance for active Coaches.
DROP POLICY IF EXISTS academy_coach_attendance_insert ON public.academy_coach_attendance;
CREATE POLICY academy_coach_attendance_insert ON public.academy_coach_attendance
FOR INSERT TO authenticated WITH CHECK (
  recorded_by=auth.uid()
  AND (
    (coach_user_id=auth.uid() AND (
      EXISTS (SELECT 1 FROM public.academy_memberships m
        WHERE m.academy_id=academy_coach_attendance.academy_id
          AND m.user_id=auth.uid() AND m.role='coach' AND m.status='active')
      OR EXISTS (SELECT 1 FROM public.profiles p
        WHERE p.user_id=auth.uid() AND p.role='coach'
          AND p.academy_id=academy_coach_attendance.academy_id)
    ))
    OR (private.user_has_academy_permission(academy_id,'attendance.manage')
      AND EXISTS (SELECT 1 FROM public.academy_memberships m
        WHERE m.academy_id=academy_coach_attendance.academy_id
          AND m.user_id=academy_coach_attendance.coach_user_id
          AND m.role='coach' AND m.status='active'))
);

DROP POLICY IF EXISTS academy_coach_attendance_update ON public.academy_coach_attendance;
CREATE POLICY academy_coach_attendance_update ON public.academy_coach_attendance
FOR UPDATE TO authenticated USING (
  coach_user_id=auth.uid()
  OR private.user_has_academy_permission(academy_id,'attendance.manage')
) WITH CHECK (
  recorded_by=auth.uid()
  AND (
    coach_user_id=auth.uid()
    OR (private.user_has_academy_permission(academy_id,'attendance.manage')
      AND EXISTS (SELECT 1 FROM public.academy_memberships m
        WHERE m.academy_id=academy_coach_attendance.academy_id
          AND m.user_id=academy_coach_attendance.coach_user_id
          AND m.role='coach' AND m.status='active'))
  )
);

-- Availability: own Coach records are writable without a duplicated membership
-- row if the profile is linked to the Academy; Academy staff can manage active Coaches.
DROP POLICY IF EXISTS academy_coach_availability_write ON public.academy_coach_availability;
CREATE POLICY academy_coach_availability_write ON public.academy_coach_availability
FOR ALL TO authenticated USING (
  (coach_user_id=auth.uid() AND (
    EXISTS (SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id=academy_coach_availability.academy_id
        AND m.user_id=auth.uid() AND m.role='coach' AND m.status='active')
    OR EXISTS (SELECT 1 FROM public.profiles p
      WHERE p.user_id=auth.uid() AND p.role='coach'
        AND p.academy_id=academy_coach_availability.academy_id)
  ))
  OR (private.user_has_academy_permission(academy_id,'coaches.manage')
    AND EXISTS (SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id=academy_coach_availability.academy_id
        AND m.user_id=academy_coach_availability.coach_user_id
        AND m.role='coach' AND m.status='active'))
WITH CHECK (
  (coach_user_id=auth.uid() AND (
    EXISTS (SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id=academy_coach_availability.academy_id
        AND m.user_id=auth.uid() AND m.role='coach' AND m.status='active')
    OR EXISTS (SELECT 1 FROM public.profiles p
      WHERE p.user_id=auth.uid() AND p.role='coach'
        AND p.academy_id=academy_coach_availability.academy_id)
  ))
  OR (private.user_has_academy_permission(academy_id,'coaches.manage')
    AND EXISTS (SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id=academy_coach_availability.academy_id
        AND m.user_id=academy_coach_availability.coach_user_id
        AND m.role='coach' AND m.status='active'))
);

-- Notification preferences: a member can manage their own preferences, while
-- approved Academy admins can configure preferences for the workspace.
DROP POLICY IF EXISTS academy_notification_preferences_write ON public.academy_notification_preferences;
CREATE POLICY academy_notification_preferences_write
ON public.academy_notification_preferences FOR ALL TO authenticated
USING (
  (user_id=auth.uid() AND EXISTS (
    SELECT 1 FROM public.academy_memberships m
    WHERE m.academy_id=academy_notification_preferences.academy_id
      AND m.user_id=auth.uid() AND m.status='active'))
  OR private.user_is_approved_academy_admin(academy_id)
)
WITH CHECK (
  (user_id=auth.uid() AND EXISTS (
    SELECT 1 FROM public.academy_memberships m
    WHERE m.academy_id=academy_notification_preferences.academy_id
      AND m.user_id=auth.uid() AND m.status='active'))
  OR private.user_is_approved_academy_admin(academy_id)
);

COMMENT ON FUNCTION public.sync_profile_coach_from_active_link() IS
'Maintains profiles.coach_user_id from canonical active Coach-athlete links. Schedule rows remain shared, never copied.';
