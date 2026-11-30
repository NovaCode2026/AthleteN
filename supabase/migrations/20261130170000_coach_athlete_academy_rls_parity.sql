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

-- Explicit schedule ownership lets Academy schedules take precedence without
-- treating Coach-created groups as Academy-published schedules.
ALTER TABLE public.training_groups ADD COLUMN IF NOT EXISTS academy_id uuid;
ALTER TABLE public.training_groups ADD COLUMN IF NOT EXISTS schedule_source text NOT NULL DEFAULT 'coach';
ALTER TABLE public.training_groups DROP CONSTRAINT IF EXISTS training_groups_schedule_source_check;
ALTER TABLE public.training_groups ADD CONSTRAINT training_groups_schedule_source_check
  CHECK (schedule_source IN ('coach','academy'));
CREATE INDEX IF NOT EXISTS training_groups_academy_source_idx
  ON public.training_groups(academy_id,schedule_source,active);

-- Replace Academy group creation so it persists Academy ownership/source.
CREATE OR REPLACE FUNCTION public.academy_create_training_group(
  p_name text,p_focus text,p_recurrence_days text[],p_start_time time,
  p_duration_minutes integer,p_coach_user_id uuid,p_athlete_ids uuid[]
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  v_uid uuid:=auth.uid(); v_academy uuid; v_group uuid;
  v_day text; v_date date; v_i integer; v_day_num integer; v_athlete uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_uid) THEN
    RAISE EXCEPTION 'Account approval is required before creating training groups';
  END IF;
  SELECT p.academy_id INTO v_academy FROM public.profiles p
  WHERE p.user_id=v_uid AND p.role='academy_admin';
  IF v_academy IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.academies a WHERE a.id=v_academy AND (
      a.owner_user_id=v_uid OR EXISTS(
        SELECT 1 FROM public.academy_memberships am
        WHERE am.academy_id=v_academy AND am.user_id=v_uid
          AND am.role='academy_admin' AND am.status='active'
      )
    )
  ) THEN RAISE EXCEPTION 'Active academy administrator access required'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.academy_memberships am
    WHERE am.academy_id=v_academy AND am.user_id=p_coach_user_id
      AND am.role='coach' AND am.status='active'
  ) THEN RAISE EXCEPTION 'Coach is not an active member of this academy'; END IF;
  IF NOT private.user_age_is_approved(p_coach_user_id) THEN
    RAISE EXCEPTION 'Coach account approval is required before creating a training group';
  END IF;
  FOREACH v_athlete IN ARRAY coalesce(p_athlete_ids,'{}') LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.academy_memberships am
      WHERE am.academy_id=v_academy AND am.user_id=v_athlete
        AND am.role='athlete' AND am.status='active'
    ) THEN RAISE EXCEPTION 'Every selected athlete must be an active academy member'; END IF;
    IF NOT private.user_age_is_approved(v_athlete) THEN
      RAISE EXCEPTION 'Every selected athlete must have account approval before joining a training group';
    END IF;
  END LOOP;
  INSERT INTO public.training_groups(
    coach_user_id,academy_id,schedule_source,name,focus_area,recurrence_days,start_time,duration_minutes
  ) VALUES (
    p_coach_user_id,v_academy,'academy',trim(p_name),nullif(trim(p_focus),''),
    coalesce(p_recurrence_days,'{}'),p_start_time,greatest(15,coalesce(p_duration_minutes,90))
  ) RETURNING id INTO v_group;
  FOREACH v_athlete IN ARRAY coalesce(p_athlete_ids,'{}') LOOP
    INSERT INTO public.training_group_members(group_id,athlete_user_id)
    VALUES(v_group,v_athlete) ON CONFLICT DO NOTHING;
  END LOOP;
  FOREACH v_day IN ARRAY coalesce(p_recurrence_days,'{}') LOOP
    v_day_num:=CASE lower(v_day)
      WHEN 'sun' THEN 0 WHEN 'mon' THEN 1 WHEN 'tue' THEN 2 WHEN 'wed' THEN 3
      WHEN 'thu' THEN 4 WHEN 'fri' THEN 5 WHEN 'sat' THEN 6 ELSE NULL END;
    IF v_day_num IS NOT NULL THEN
      FOR v_i IN 0..55 LOOP
        v_date:=current_date+v_i;
        IF extract(dow FROM v_date)::integer=v_day_num THEN
          INSERT INTO public.training_group_sessions(group_id,session_date,start_time,title,status,training_type)
          VALUES(v_group,v_date,p_start_time,trim(p_name),'scheduled','regular');
        END IF;
      END LOOP;
    END IF;
  END LOOP;
  RETURN v_group;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_create_training_group(text,text,text[],time,integer,uuid,uuid[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.academy_create_training_group(text,text,text[],time,integer,uuid,uuid[]) TO authenticated;

-- Coach-created groups inherit the Academy link when one exists but remain the
-- fallback schedule source. Age approval and active Coach–athlete links stay enforced.
CREATE OR REPLACE FUNCTION public.create_coach_training_group(
  p_name text,p_focus text,p_recurrence_days text[],p_start_time time,
  p_duration_minutes integer,p_athlete_ids uuid[]
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  v_uid uuid:=auth.uid(); v_academy uuid; v_group uuid;
  v_day text; v_date date; v_i integer; v_day_num integer; v_athlete uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.user_id=v_uid AND p.role='coach') THEN
    RAISE EXCEPTION 'Coach access required';
  END IF;
  IF NOT public.is_age_approved(v_uid) THEN
    RAISE EXCEPTION 'Account approval is required before creating training groups';
  END IF;
  SELECT p.academy_id INTO v_academy FROM public.profiles p WHERE p.user_id=v_uid;
  FOREACH v_athlete IN ARRAY coalesce(p_athlete_ids,'{}') LOOP
    IF NOT EXISTS (SELECT 1 FROM public.coach_athlete_links l
      WHERE l.coach_user_id=v_uid AND l.athlete_user_id=v_athlete AND l.status='active'
    ) THEN RAISE EXCEPTION 'Every selected athlete must be actively connected to this coach'; END IF;
    IF NOT private.user_age_is_approved(v_athlete) THEN
      RAISE EXCEPTION 'Every selected athlete must have account approval before joining a training group';
    END IF;
  END LOOP;
  INSERT INTO public.training_groups(
    coach_user_id,academy_id,schedule_source,name,focus_area,recurrence_days,start_time,duration_minutes
  ) VALUES (
    v_uid,v_academy,'coach',trim(p_name),nullif(trim(p_focus),''),
    coalesce(p_recurrence_days,'{}'),p_start_time,greatest(15,coalesce(p_duration_minutes,90))
  ) RETURNING id INTO v_group;
  FOREACH v_athlete IN ARRAY coalesce(p_athlete_ids,'{}') LOOP
    INSERT INTO public.training_group_members(group_id,athlete_user_id)
    VALUES(v_group,v_athlete) ON CONFLICT DO NOTHING;
  END LOOP;
  FOREACH v_day IN ARRAY coalesce(p_recurrence_days,'{}') LOOP
    v_day_num:=CASE lower(v_day)
      WHEN 'sun' THEN 0 WHEN 'mon' THEN 1 WHEN 'tue' THEN 2 WHEN 'wed' THEN 3
      WHEN 'thu' THEN 4 WHEN 'fri' THEN 5 WHEN 'sat' THEN 6 ELSE NULL END;
    IF v_day_num IS NOT NULL THEN
      FOR v_i IN 0..55 LOOP
        v_date:=current_date+v_i;
        IF extract(dow FROM v_date)::integer=v_day_num THEN
          INSERT INTO public.training_group_sessions(group_id,session_date,start_time,title,status,training_type)
          VALUES(v_group,v_date,p_start_time,trim(p_name),'scheduled','regular');
        END IF;
      END LOOP;
    END IF;
  END LOOP;
  RETURN v_group;
END;
$function$;
REVOKE ALL ON FUNCTION public.create_coach_training_group(text,text,text[],time,integer,uuid[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.create_coach_training_group(text,text,text[],time,integer,uuid[]) TO authenticated;
