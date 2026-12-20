-- Attendance edge-case hardening for Academy and Coach session workflows.
-- Serialize attendance writes against session completion to prevent a late
-- upsert from slipping through after a session has been locked.
CREATE OR REPLACE FUNCTION private.guard_locked_training_group_attendance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_session_ids uuid[] := '{}'::uuid[];
  v_session record;
BEGIN
  IF TG_OP <> 'INSERT' THEN
    v_session_ids := array_append(v_session_ids, OLD.session_id);
  END IF;
  IF TG_OP <> 'DELETE' THEN
    v_session_ids := array_append(v_session_ids, NEW.session_id);
  END IF;

  -- Lock old/new sessions in deterministic order so concurrent row moves do
  -- not deadlock by acquiring the same pair in opposite order.
  FOR v_session IN
    SELECT s.id, s.locked, s.status, s.session_date
    FROM public.training_group_sessions s
    WHERE s.id = ANY(v_session_ids)
    ORDER BY s.id
    FOR UPDATE
  LOOP
    IF coalesce(v_session.locked, false)
       OR v_session.status IN ('cancelled', 'completed') THEN
      RAISE EXCEPTION 'Attendance is locked for this session';
    END IF;
    IF v_session.session_date > (now() AT TIME ZONE 'Asia/Kolkata')::date THEN
      RAISE EXCEPTION 'Attendance cannot be recorded before the training date';
    END IF;
  END LOOP;

  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.guard_locked_training_group_attendance()
  FROM PUBLIC, anon, authenticated, service_role;

-- Do not allow an empty group to be marked as a completed training session.
-- This protects both Academy Admin and Coach completion paths.
CREATE OR REPLACE FUNCTION private.validate_training_group_session_completion()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_active_count integer;
  v_missing_count integer;
BEGIN
  -- A completed session can only be upgraded from legacy unlocked to locked.
  -- It cannot be reopened, unlocked or have its historical session details edited.
  IF OLD.status = 'completed' AND (
    NEW.status IS DISTINCT FROM 'completed'
    OR NEW.locked IS DISTINCT FROM true
    OR NEW.session_date IS DISTINCT FROM OLD.session_date
    OR NEW.start_time IS DISTINCT FROM OLD.start_time
    OR NEW.duration_minutes IS DISTINCT FROM OLD.duration_minutes
    OR NEW.title IS DISTINCT FROM OLD.title
    OR NEW.training_type IS DISTINCT FROM OLD.training_type
    OR NEW.venue IS DISTINCT FROM OLD.venue
    OR NEW.notes IS DISTINCT FROM OLD.notes
  ) THEN
    RAISE EXCEPTION 'Completed sessions cannot be reopened, unlocked or edited';
  END IF;

  IF NEW.status = 'completed' AND (OLD.status IS DISTINCT FROM 'completed' OR (NEW.locked IS TRUE AND OLD.locked IS DISTINCT FROM TRUE)) THEN
    IF NEW.locked IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'Lock attendance before completing the session';
    END IF;
    IF NEW.session_date > (now() AT TIME ZONE 'Asia/Kolkata')::date THEN
      RAISE EXCEPTION 'A future session cannot be completed';
    END IF;

    SELECT count(*) INTO v_active_count
    FROM public.training_group_members m
    WHERE m.group_id = NEW.group_id AND m.status = 'active';

    IF v_active_count = 0 THEN
      RAISE EXCEPTION 'A training session needs at least one active athlete before it can be completed';
    END IF;

    SELECT count(*) INTO v_missing_count
    FROM public.training_group_members m
    WHERE m.group_id = NEW.group_id
      AND m.status = 'active'
      AND NOT EXISTS (
        SELECT 1 FROM public.training_group_attendance a
        WHERE a.session_id = NEW.id
          AND a.athlete_user_id = m.athlete_user_id
      );

    IF v_missing_count > 0 THEN
      RAISE EXCEPTION 'Mark attendance for every active athlete before completing the session';
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.validate_training_group_session_completion()
  FROM PUBLIC, anon, authenticated, service_role;

-- Reattach to every session update, not only status/locked updates, so a
-- completed record cannot be edited through date/time/title/venue mutations.
DROP TRIGGER IF EXISTS training_group_session_completion_guard
  ON public.training_group_sessions;
CREATE TRIGGER training_group_session_completion_guard
  BEFORE UPDATE ON public.training_group_sessions
  FOR EACH ROW
  EXECUTE FUNCTION private.validate_training_group_session_completion();


-- The Coach path also pre-creates eight weeks of recurring rows. Batch those
-- alerts into one group-level notification per athlete, just like the Academy
-- path. This prevents setup from generating dozens of identical push alerts.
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
  v_first_session uuid;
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

  -- Suppress one alert per pre-generated row; one group-level notice follows.
  PERFORM set_config('app.athleten_suppress_session_notifications', 'on', true);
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
  PERFORM set_config('app.athleten_suppress_session_notifications', 'off', true);

  SELECT s.id INTO v_first_session
  FROM public.training_group_sessions s
  WHERE s.group_id = v_group
  ORDER BY s.session_date, s.start_time, s.id
  LIMIT 1;

  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route, training_group_session_id
  )
  SELECT DISTINCT gm.athlete_user_id,
    'New training group',
    'Your Coach created "' || btrim(p_name) || '". Regular sessions: '
      || array_to_string(p_recurrence_days, ', ')
      || ' at ' || to_char(p_start_time, 'HH12:MI AM') || '.',
    'training',
    CASE WHEN v_first_session IS NOT NULL
      THEN '/notifications?trainingGroupSessionId=' || v_first_session::text
      ELSE NULL END,
    v_first_session
  FROM public.training_group_members gm
  WHERE gm.group_id = v_group AND gm.status = 'active';

  RETURN v_group;
END;
$function$;
REVOKE ALL ON FUNCTION public.create_coach_training_group(text,text,text[],time,integer,uuid[])
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_coach_training_group(text,text,text[],time,integer,uuid[])
  TO authenticated;
