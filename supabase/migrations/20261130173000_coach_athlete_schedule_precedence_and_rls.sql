-- PR #76: shared Academy -> Coach -> Athlete training schedule and RLS repair.
-- Candidate migration only. Reconcile production migration history and replay in staging
-- before applying to production.

-- A training group is one canonical schedule record. academy_id marks schedules
-- authored by the Academy; NULL marks Coach fallback schedules.
ALTER TABLE public.training_groups
  ADD COLUMN IF NOT EXISTS academy_id uuid REFERENCES public.academies(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS training_groups_academy_active_idx
  ON public.training_groups(academy_id, active, created_at DESC);

CREATE INDEX IF NOT EXISTS training_group_members_athlete_active_idx
  ON public.training_group_members(athlete_user_id, status, group_id);

-- Existing groups created for an Academy-linked Coach/Athlete relationship are
-- treated as Academy-owned schedules during migration. Only groups whose active
-- members point to exactly one Academy are backfilled.
WITH academy_group_candidates AS (
  SELECT
    gm.group_id,
    (array_agg(DISTINCT l.academy_id))[1] AS academy_id
  FROM public.training_group_members gm
  JOIN public.training_groups tg ON tg.id = gm.group_id
  JOIN public.coach_athlete_links l
    ON l.coach_user_id = tg.coach_user_id
   AND l.athlete_user_id = gm.athlete_user_id
   AND l.status = 'active'
   AND l.academy_id IS NOT NULL
  WHERE gm.status = 'active'
  GROUP BY gm.group_id
  HAVING count(DISTINCT l.academy_id) = 1
)
UPDATE public.training_groups tg
SET academy_id = candidates.academy_id,
    updated_at = now()
FROM academy_group_candidates candidates
WHERE tg.id = candidates.group_id
  AND tg.academy_id IS NULL;

-- Academy-authored schedules are stored once and assigned to the selected Coach
-- and athletes. This is the canonical source consumed by Coach and Athlete screens.
CREATE OR REPLACE FUNCTION public.academy_create_training_group(
  p_name text,
  p_focus text,
  p_recurrence_days text[],
  p_start_time time,
  p_duration_minutes integer,
  p_coach_user_id uuid,
  p_athlete_ids uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_academy uuid;
  v_group uuid;
  v_day text;
  v_date date;
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
  v_i integer;
  v_day_num integer;
  v_athlete uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT public.is_age_approved(v_uid) THEN
    RAISE EXCEPTION 'Account approval is required before creating training groups';
  END IF;
  IF p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 2 AND 120
     OR p_start_time IS NULL
     OR p_duration_minutes IS NULL OR p_duration_minutes NOT BETWEEN 15 AND 360
     OR coalesce(array_length(p_recurrence_days, 1), 0) = 0 THEN
    RAISE EXCEPTION 'Enter a group name, at least one training day, a start time and a 15–360 minute duration';
  END IF;

  SELECT p.academy_id
    INTO v_academy
  FROM public.profiles p
  WHERE p.user_id = v_uid
    AND p.role = 'academy_admin';

  IF v_academy IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.academies a
    WHERE a.id = v_academy
      AND (
        a.owner_user_id = v_uid
        OR EXISTS (
          SELECT 1
          FROM public.academy_memberships am
          WHERE am.academy_id = v_academy
            AND am.user_id = v_uid
            AND am.role = 'academy_admin'
            AND am.status = 'active'
        )
      )
  ) THEN
    RAISE EXCEPTION 'Active Academy Admin access is required';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.academy_memberships am
    WHERE am.academy_id = v_academy
      AND am.user_id = p_coach_user_id
      AND am.role = 'coach'
      AND am.status = 'active'
  ) THEN
    RAISE EXCEPTION 'Select a Coach with an active seat in this Academy';
  END IF;
  IF NOT private.user_age_is_approved(p_coach_user_id) THEN
    RAISE EXCEPTION 'Coach account approval is required before creating a training group. The Coach must complete the required age/guardian approval workflow.';
  END IF;

  FOREACH v_athlete IN ARRAY coalesce(p_athlete_ids, '{}'::uuid[]) LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM public.academy_memberships am
      WHERE am.academy_id = v_academy
        AND am.user_id = v_athlete
        AND am.role = 'athlete'
        AND am.status = 'active'
    ) THEN
      RAISE EXCEPTION 'Every selected athlete must be an active athlete member of this Academy';
    END IF;
    IF NOT private.user_age_is_approved(v_athlete) THEN
      RAISE EXCEPTION 'Every selected athlete must complete the required account/guardian approval before joining a training group';
    END IF;
  END LOOP;

  INSERT INTO public.training_groups(
    coach_user_id, academy_id, name, focus_area, recurrence_days, start_time, duration_minutes
  )
  VALUES(
    p_coach_user_id, v_academy, btrim(p_name), nullif(btrim(coalesce(p_focus, '')), ''),
    coalesce(p_recurrence_days, '{}'::text[]), p_start_time, p_duration_minutes
  )
  RETURNING id INTO v_group;

  FOREACH v_athlete IN ARRAY coalesce(p_athlete_ids, '{}'::uuid[]) LOOP
    -- The Academy assignment is the authoritative Coach–Athlete relationship.
    -- End the prior Coach link within this Academy before activating the target.
    UPDATE public.coach_athlete_links
    SET status = 'ended', updated_at = now()
    WHERE academy_id = v_academy
      AND athlete_user_id = v_athlete
      AND status = 'active'
      AND coach_user_id <> p_coach_user_id;

    INSERT INTO public.coach_athlete_links(
      coach_user_id, athlete_user_id, academy_id, status
    )
    VALUES(p_coach_user_id, v_athlete, v_academy, 'active')
    ON CONFLICT (coach_user_id, athlete_user_id, academy_id)
    DO UPDATE SET status = 'active', updated_at = now();

    UPDATE public.profiles
    SET coach_user_id = p_coach_user_id,
        academy_id = v_academy,
        updated_at = now()
    WHERE user_id = v_athlete;

    INSERT INTO public.training_group_members(group_id, athlete_user_id, status)
    VALUES(v_group, v_athlete, 'active')
    ON CONFLICT (group_id, athlete_user_id)
    DO UPDATE SET status = 'active';
  END LOOP;

  FOREACH v_day IN ARRAY coalesce(p_recurrence_days, '{}'::text[]) LOOP
    v_day_num := CASE lower(btrim(v_day))
      WHEN 'sun' THEN 0 WHEN 'mon' THEN 1 WHEN 'tue' THEN 2
      WHEN 'wed' THEN 3 WHEN 'thu' THEN 4 WHEN 'fri' THEN 5
      WHEN 'sat' THEN 6 ELSE NULL
    END;
    IF v_day_num IS NULL THEN
      RAISE EXCEPTION 'Invalid training day: %', v_day;
    END IF;

    FOR v_i IN 0..55 LOOP
      v_date := v_today + v_i;
      IF extract(dow FROM v_date)::integer = v_day_num THEN
        INSERT INTO public.training_group_sessions(
          group_id, session_date, start_time, title, status, training_type
        )
        VALUES(v_group, v_date, p_start_time, btrim(p_name), 'scheduled', 'regular');
      END IF;
    END LOOP;
  END LOOP;

  RETURN v_group;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_create_training_group(text,text,text[],time,integer,uuid,uuid[])
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.academy_create_training_group(text,text,text[],time,integer,uuid,uuid[])
  TO authenticated;

-- Coach-created schedules are a fallback only. When an Academy schedule exists
-- for an athlete in the linked Academy, it is authoritative and the Coach edits
-- that shared group rather than creating a second competing weekly schedule.
CREATE OR REPLACE FUNCTION public.create_coach_training_group(
  p_name text,
  p_focus text,
  p_recurrence_days text[],
  p_start_time time,
  p_duration_minutes integer,
  p_athlete_ids uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_group uuid;
  v_day text;
  v_date date;
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
  v_i integer;
  v_day_num integer;
  v_athlete uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.user_id = v_uid AND p.role = 'coach'
  ) THEN
    RAISE EXCEPTION 'Coach access required';
  END IF;
  IF NOT public.is_age_approved(v_uid) THEN
    RAISE EXCEPTION 'Coach account approval is required before creating training groups';
  END IF;
  IF p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 2 AND 120
     OR p_start_time IS NULL
     OR p_duration_minutes IS NULL OR p_duration_minutes NOT BETWEEN 15 AND 360
     OR coalesce(array_length(p_recurrence_days, 1), 0) = 0
     OR coalesce(array_length(p_athlete_ids, 1), 0) = 0 THEN
    RAISE EXCEPTION 'Choose a group name, at least one connected athlete, one training day and a 15–360 minute duration';
  END IF;

  FOREACH v_athlete IN ARRAY coalesce(p_athlete_ids, '{}'::uuid[]) LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM public.coach_athlete_links l
      WHERE l.coach_user_id = v_uid
        AND l.athlete_user_id = v_athlete
        AND l.status = 'active'
    ) THEN
      RAISE EXCEPTION 'Every selected athlete must be actively connected to this Coach';
    END IF;
    IF NOT private.user_age_is_approved(v_athlete) THEN
      RAISE EXCEPTION 'Every selected athlete must complete the required account/guardian approval before joining a training group';
    END IF;

    IF EXISTS (
      SELECT 1
      FROM public.coach_athlete_links l
      JOIN public.training_groups academy_group
        ON academy_group.academy_id = l.academy_id
       AND academy_group.active = true
      JOIN public.training_group_members gm
        ON gm.group_id = academy_group.id
       AND gm.athlete_user_id = v_athlete
       AND gm.status = 'active'
      WHERE l.coach_user_id = v_uid
        AND l.athlete_user_id = v_athlete
        AND l.status = 'active'
        AND l.academy_id IS NOT NULL
    ) THEN
      RAISE EXCEPTION 'This athlete already has an active Academy schedule. Use the existing Academy group so Coach and Athlete stay in sync.';
    END IF;
  END LOOP;

  INSERT INTO public.training_groups(
    coach_user_id, academy_id, name, focus_area, recurrence_days, start_time, duration_minutes
  )
  VALUES(
    v_uid, NULL, btrim(p_name), nullif(btrim(coalesce(p_focus, '')), ''),
    coalesce(p_recurrence_days, '{}'::text[]), p_start_time, p_duration_minutes
  )
  RETURNING id INTO v_group;

  FOREACH v_athlete IN ARRAY coalesce(p_athlete_ids, '{}'::uuid[]) LOOP
    INSERT INTO public.training_group_members(group_id, athlete_user_id, status)
    VALUES(v_group, v_athlete, 'active')
    ON CONFLICT (group_id, athlete_user_id)
    DO UPDATE SET status = 'active';
  END LOOP;

  FOREACH v_day IN ARRAY coalesce(p_recurrence_days, '{}'::text[]) LOOP
    v_day_num := CASE lower(btrim(v_day))
      WHEN 'sun' THEN 0 WHEN 'mon' THEN 1 WHEN 'tue' THEN 2
      WHEN 'wed' THEN 3 WHEN 'thu' THEN 4 WHEN 'fri' THEN 5
      WHEN 'sat' THEN 6 ELSE NULL
    END;
    IF v_day_num IS NULL THEN
      RAISE EXCEPTION 'Invalid training day: %', v_day;
    END IF;

    FOR v_i IN 0..55 LOOP
      v_date := v_today + v_i;
      IF extract(dow FROM v_date)::integer = v_day_num THEN
        INSERT INTO public.training_group_sessions(
          group_id, session_date, start_time, title, status, training_type
        )
        VALUES(v_group, v_date, p_start_time, btrim(p_name), 'scheduled', 'regular');
      END IF;
    END LOOP;
  END LOOP;

  RETURN v_group;
END;
$function$;
REVOKE ALL ON FUNCTION public.create_coach_training_group(text,text,text[],time,integer,uuid[])
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_coach_training_group(text,text,text[],time,integer,uuid[])
  TO authenticated;

-- Academy owner/admin may record only their own Academy-operator attendance.
-- A normal Coach may record only their own attendance. Authorized attendance
-- managers may record for an active Coach, with authenticated attribution.
DROP POLICY IF EXISTS academy_coach_attendance_insert ON public.academy_coach_attendance;
CREATE POLICY academy_coach_attendance_insert
ON public.academy_coach_attendance
FOR INSERT TO authenticated
WITH CHECK (
  recorded_by = auth.uid()
  AND (
    (
      coach_user_id = auth.uid()
      AND (
        EXISTS (
          SELECT 1 FROM public.academy_memberships m
          WHERE m.academy_id = academy_coach_attendance.academy_id
            AND m.user_id = auth.uid()
            AND m.role = 'coach'
            AND m.status = 'active'
        )
        OR private.user_is_approved_academy_admin(academy_id)
        OR EXISTS (
          SELECT 1 FROM public.academies a
          WHERE a.id = academy_coach_attendance.academy_id
            AND a.owner_user_id = auth.uid()
        )
      )
    )
    OR (
      private.user_has_academy_permission(academy_id, 'attendance.manage')
      AND EXISTS (
        SELECT 1 FROM public.academy_memberships m
        WHERE m.academy_id = academy_coach_attendance.academy_id
          AND m.user_id = academy_coach_attendance.coach_user_id
          AND m.role = 'coach'
          AND m.status = 'active'
      )
    )
  )
);

DROP POLICY IF EXISTS academy_coach_attendance_update ON public.academy_coach_attendance;
CREATE POLICY academy_coach_attendance_update
ON public.academy_coach_attendance
FOR UPDATE TO authenticated
USING (
  (
    coach_user_id = auth.uid()
    AND (
      EXISTS (
        SELECT 1 FROM public.academy_memberships m
        WHERE m.academy_id = academy_coach_attendance.academy_id
          AND m.user_id = auth.uid()
          AND m.role = 'coach'
          AND m.status = 'active'
      )
      OR private.user_is_approved_academy_admin(academy_id)
      OR EXISTS (
        SELECT 1 FROM public.academies a
        WHERE a.id = academy_coach_attendance.academy_id
          AND a.owner_user_id = auth.uid()
      )
    )
  )
  OR private.user_has_academy_permission(academy_id, 'attendance.manage')
)
WITH CHECK (
  recorded_by = auth.uid()
  AND (
    (
      coach_user_id = auth.uid()
      AND (
        EXISTS (
          SELECT 1 FROM public.academy_memberships m
          WHERE m.academy_id = academy_coach_attendance.academy_id
            AND m.user_id = auth.uid()
            AND m.role = 'coach'
            AND m.status = 'active'
        )
        OR private.user_is_approved_academy_admin(academy_id)
        OR EXISTS (
          SELECT 1 FROM public.academies a
          WHERE a.id = academy_coach_attendance.academy_id
            AND a.owner_user_id = auth.uid()
        )
      )
    )
    OR (
      private.user_has_academy_permission(academy_id, 'attendance.manage')
      AND EXISTS (
        SELECT 1 FROM public.academy_memberships m
        WHERE m.academy_id = academy_coach_attendance.academy_id
          AND m.user_id = academy_coach_attendance.coach_user_id
          AND m.role = 'coach'
          AND m.status = 'active'
      )
    )
  )
);

-- A Coach edits their own availability. An Academy owner/admin can edit only
-- their own operator availability; delegated managers can edit active Coaches.
DROP POLICY IF EXISTS academy_coach_availability_write ON public.academy_coach_availability;
CREATE POLICY academy_coach_availability_write
ON public.academy_coach_availability
FOR ALL TO authenticated
USING (
  (
    coach_user_id = auth.uid()
    AND (
      EXISTS (
        SELECT 1 FROM public.academy_memberships m
        WHERE m.academy_id = academy_coach_availability.academy_id
          AND m.user_id = auth.uid()
          AND m.role = 'coach'
          AND m.status = 'active'
      )
      OR private.user_is_approved_academy_admin(academy_id)
      OR EXISTS (
        SELECT 1 FROM public.academies a
        WHERE a.id = academy_coach_availability.academy_id
          AND a.owner_user_id = auth.uid()
      )
    )
  )
  OR (
    private.user_has_academy_permission(academy_id, 'coaches.manage')
    AND EXISTS (
      SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id = academy_coach_availability.academy_id
        AND m.user_id = academy_coach_availability.coach_user_id
        AND m.role = 'coach'
        AND m.status = 'active'
    )
  )
)
WITH CHECK (
  (
    coach_user_id = auth.uid()
    AND (
      EXISTS (
        SELECT 1 FROM public.academy_memberships m
        WHERE m.academy_id = academy_coach_availability.academy_id
          AND m.user_id = auth.uid()
          AND m.role = 'coach'
          AND m.status = 'active'
      )
      OR private.user_is_approved_academy_admin(academy_id)
      OR EXISTS (
        SELECT 1 FROM public.academies a
        WHERE a.id = academy_coach_availability.academy_id
          AND a.owner_user_id = auth.uid()
      )
    )
  )
  OR (
    private.user_has_academy_permission(academy_id, 'coaches.manage')
    AND EXISTS (
      SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id = academy_coach_availability.academy_id
        AND m.user_id = academy_coach_availability.coach_user_id
        AND m.role = 'coach'
        AND m.status = 'active'
    )
  )
);

-- Every Academy member may manage their own preference row. The verified
-- Academy owner/admin is also allowed even if an older workspace row has no
-- matching membership record.
DROP POLICY IF EXISTS academy_notification_preferences_write
  ON public.academy_notification_preferences;
CREATE POLICY academy_notification_preferences_write
ON public.academy_notification_preferences
FOR ALL TO authenticated
USING (
  user_id = auth.uid()
  AND (
    EXISTS (
      SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id = academy_notification_preferences.academy_id
        AND m.user_id = auth.uid()
        AND m.status = 'active'
    )
    OR private.user_is_approved_academy_admin(academy_id)
    OR EXISTS (
      SELECT 1 FROM public.academies a
      WHERE a.id = academy_notification_preferences.academy_id
        AND a.owner_user_id = auth.uid()
    )
  )
)
WITH CHECK (
  user_id = auth.uid()
  AND (
    EXISTS (
      SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id = academy_notification_preferences.academy_id
        AND m.user_id = auth.uid()
        AND m.status = 'active'
    )
    OR private.user_is_approved_academy_admin(academy_id)
    OR EXISTS (
      SELECT 1 FROM public.academies a
      WHERE a.id = academy_notification_preferences.academy_id
        AND a.owner_user_id = auth.uid()
    )
  )
);

-- These source tables must be published for immediate cross-account refresh.
DO $migration$
DECLARE
  v_table text;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    FOREACH v_table IN ARRAY ARRAY[
      'coach_athlete_links',
      'academy_memberships',
      'training_groups',
      'training_group_members',
      'training_group_sessions',
      'training_group_attendance',
      'academy_coach_attendance',
      'academy_coach_availability',
      'academy_notification_preferences',
      'academy_fee_invoices',
      'academy_fee_payments',
      'academy_athlete_transfer_requests',
      'academy_announcements',
      'academy_guardian_links',
      'academy_report_exports',
      'academy_seat_requests',
      'academy_staff_assignments',
      'academy_audit_log'
    ] LOOP
      IF to_regclass('public.' || v_table) IS NOT NULL
         AND NOT EXISTS (
           SELECT 1
           FROM pg_publication_tables
           WHERE pubname = 'supabase_realtime'
             AND schemaname = 'public'
             AND tablename = v_table
         ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', v_table);
      END IF;
    END LOOP;
  END IF;
END;
$migration$;


-- Academy read helpers must use the canonical group academy id first; relying
-- only on a Coach profile's denormalized academy_id can hide attendance and
-- schedules if that profile field is stale.
CREATE OR REPLACE FUNCTION private.is_academy_admin_for_training_group(p_group_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT (SELECT auth.uid()) IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.training_groups g
      JOIN public.profiles coach_profile
        ON coach_profile.user_id = g.coach_user_id
      WHERE g.id = p_group_id
        AND private.user_is_academy_admin(
          coalesce(g.academy_id, coach_profile.academy_id)
        )
    );
$function$;

CREATE OR REPLACE FUNCTION private.is_academy_admin_for_training_session(p_session_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT (SELECT auth.uid()) IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.training_group_sessions s
      JOIN public.training_groups g ON g.id = s.group_id
      JOIN public.profiles coach_profile
        ON coach_profile.user_id = g.coach_user_id
      WHERE s.id = p_session_id
        AND private.user_is_academy_admin(
          coalesce(g.academy_id, coach_profile.academy_id)
        )
    );
$function$;
