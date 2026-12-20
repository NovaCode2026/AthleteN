-- Smart Training Sync: only locked/completed sessions become athlete history.
-- Scheduled duration is snapshotted per session; per-athlete attended_minutes
-- overrides it without rewriting historical durations when a group changes.

ALTER TABLE public.training_group_sessions
  ADD COLUMN IF NOT EXISTS duration_minutes integer
    CHECK (duration_minutes IS NULL OR duration_minutes BETWEEN 1 AND 1440);

UPDATE public.training_group_sessions s
SET duration_minutes = g.duration_minutes
FROM public.training_groups g
WHERE g.id = s.group_id AND s.duration_minutes IS NULL;

ALTER TABLE public.training_group_sessions
  ADD COLUMN IF NOT EXISTS completed_at timestamptz;

ALTER TABLE public.training_group_attendance
  ADD COLUMN IF NOT EXISTS attended_minutes integer
    CHECK (attended_minutes IS NULL OR attended_minutes BETWEEN 1 AND 1440);

ALTER TABLE public.training_sessions
  ADD COLUMN IF NOT EXISTS source_training_group_session_id uuid,
  ADD COLUMN IF NOT EXISTS source_session_deleted_at timestamptz,
  ADD COLUMN IF NOT EXISTS source_attendance_status text
    CHECK (source_attendance_status IS NULL OR source_attendance_status IN ('present','late')),
  ADD COLUMN IF NOT EXISTS source_start_time time,
  ADD COLUMN IF NOT EXISTS source_group_name text,
  ADD COLUMN IF NOT EXISTS source_academy_id uuid
    REFERENCES public.academies(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS source_coach_user_id uuid
    REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS source_actual_minutes integer
    CHECK (source_actual_minutes IS NULL OR source_actual_minutes BETWEEN 1 AND 1440),
  ADD COLUMN IF NOT EXISTS source_completed_at timestamptz;

CREATE UNIQUE INDEX IF NOT EXISTS training_sessions_group_session_athlete_uidx
  ON public.training_sessions(source_training_group_session_id, user_id)
  WHERE source_training_group_session_id IS NOT NULL;

-- A private audit ledger records every attendance correction without exposing
-- audit rows through the public Data API.
CREATE TABLE IF NOT EXISTS private.training_group_attendance_audit (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  session_id uuid NOT NULL,
  athlete_user_id uuid NOT NULL,
  action text NOT NULL CHECK (action IN ('insert','update','delete')),
  old_status text,
  new_status text,
  old_attended_minutes integer,
  new_attended_minutes integer,
  actor_user_id uuid,
  changed_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON private.training_group_attendance_audit FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.audit_training_group_attendance_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  INSERT INTO private.training_group_attendance_audit(
    session_id, athlete_user_id, action, old_status, new_status,
    old_attended_minutes, new_attended_minutes, actor_user_id
  ) VALUES (
    CASE WHEN TG_OP = 'DELETE' THEN OLD.session_id ELSE NEW.session_id END,
    CASE WHEN TG_OP = 'DELETE' THEN OLD.athlete_user_id ELSE NEW.athlete_user_id END,
    lower(TG_OP),
    CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE OLD.status END,
    CASE WHEN TG_OP = 'DELETE' THEN NULL ELSE NEW.status END,
    CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE OLD.attended_minutes END,
    CASE WHEN TG_OP = 'DELETE' THEN NULL ELSE NEW.attended_minutes END,
    auth.uid()
  );
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.audit_training_group_attendance_change() FROM PUBLIC, anon, authenticated, service_role;

-- Freeze attendance after the Coach locks it; corrections must be handled
-- through a controlled administrative workflow rather than silent edits.
CREATE OR REPLACE FUNCTION private.guard_locked_training_group_attendance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_check_session_id uuid;
  v_locked boolean;
  v_status text;
BEGIN
  -- An UPDATE that moves a row must be allowed by neither the old nor the new
  -- session's lock state.
  IF TG_OP <> 'INSERT' THEN
    SELECT s.locked, s.status INTO v_locked, v_status
    FROM public.training_group_sessions s WHERE s.id = OLD.session_id;
    IF coalesce(v_locked, false) OR v_status IN ('cancelled','completed') THEN
      RAISE EXCEPTION 'Attendance is locked for this session';
    END IF;
  END IF;

  IF TG_OP <> 'DELETE' THEN
    SELECT s.locked, s.status INTO v_locked, v_status
    FROM public.training_group_sessions s WHERE s.id = NEW.session_id;
    IF coalesce(v_locked, false) OR v_status IN ('cancelled','completed') THEN
      RAISE EXCEPTION 'Attendance is locked for this session';
    END IF;
  END IF;

  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.guard_locked_training_group_attendance() FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.snapshot_training_group_session_duration()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_group_duration integer;
BEGIN
  IF TG_OP = 'INSERT' AND NEW.duration_minutes IS NULL THEN
    SELECT g.duration_minutes INTO v_group_duration
    FROM public.training_groups g WHERE g.id = NEW.group_id;
    NEW.duration_minutes := greatest(1, coalesce(v_group_duration, 1));
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.snapshot_training_group_session_duration() FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.sync_training_group_session_training_records(p_session_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF p_session_id IS NULL THEN RETURN; END IF;

  INSERT INTO public.training_sessions (
    user_id, title, session_date, minutes, intensity, notes,
    source_training_group_session_id, source_attendance_status,
    source_start_time, source_group_name, source_academy_id,
    source_coach_user_id, source_actual_minutes, source_completed_at
  )
  SELECT
    a.athlete_user_id,
    s.title,
    s.session_date,
    greatest(1, coalesce(a.attended_minutes, s.duration_minutes, g.duration_minutes, 1)),
    'Group attendance: ' || a.status,
    concat(
      'Automatically synced from ',
      CASE WHEN g.academy_id IS NOT NULL THEN 'Academy' ELSE 'Coach' END,
      ' training attendance.',
      CASE WHEN s.start_time IS NOT NULL THEN ' Scheduled start: ' || to_char(s.start_time, 'HH24:MI') || '.' ELSE '' END
    ),
    s.id, a.status, s.start_time, g.name, g.academy_id, g.coach_user_id,
    a.attended_minutes, coalesce(s.completed_at, s.updated_at)
  FROM public.training_group_attendance a
  JOIN public.training_group_sessions s ON s.id = a.session_id
  JOIN public.training_groups g ON g.id = s.group_id
  WHERE s.id = p_session_id
    AND s.status = 'completed'
    AND s.locked = true
    AND a.status IN ('present','late')
  ON CONFLICT (source_training_group_session_id, user_id)
    WHERE source_training_group_session_id IS NOT NULL
  DO UPDATE SET
    title = EXCLUDED.title,
    session_date = EXCLUDED.session_date,
    minutes = CASE
      WHEN EXCLUDED.source_actual_minutes IS NOT NULL THEN EXCLUDED.minutes
      ELSE public.training_sessions.minutes
    END,
    intensity = EXCLUDED.intensity,
    notes = EXCLUDED.notes,
    source_attendance_status = EXCLUDED.source_attendance_status,
    source_start_time = EXCLUDED.source_start_time,
    source_group_name = EXCLUDED.source_group_name,
    source_academy_id = EXCLUDED.source_academy_id,
    source_coach_user_id = EXCLUDED.source_coach_user_id,
    source_actual_minutes = coalesce(EXCLUDED.source_actual_minutes, public.training_sessions.source_actual_minutes),
    source_completed_at = EXCLUDED.source_completed_at,
    updated_at = now();

  DELETE FROM public.training_sessions generated
  WHERE generated.source_training_group_session_id = p_session_id
    -- Once a workout was completed, preserve that historical record even if
    -- the source schedule is later cancelled or its attendance is corrected.
    AND generated.source_completed_at IS NULL
    AND EXISTS (SELECT 1 FROM public.training_group_sessions live_session WHERE live_session.id = p_session_id)
    AND NOT EXISTS (
      SELECT 1
      FROM public.training_group_attendance a
      JOIN public.training_group_sessions s ON s.id = a.session_id
      WHERE a.session_id = p_session_id
        AND a.athlete_user_id = generated.user_id
        AND a.status IN ('present','late')
        AND s.status = 'completed'
        AND s.locked = true
    );
END;
$function$;
REVOKE ALL ON FUNCTION private.sync_training_group_session_training_records(uuid) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.sync_training_attendance_trigger()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_old_session uuid;
  v_new_session uuid;
  v_group_id uuid;
  v_row record;
BEGIN
  IF TG_TABLE_NAME = 'training_group_attendance' THEN
    IF TG_OP <> 'INSERT' THEN v_old_session := OLD.session_id; END IF;
    IF TG_OP <> 'DELETE' THEN v_new_session := NEW.session_id; END IF;
    IF v_old_session IS NOT NULL THEN PERFORM private.sync_training_group_session_training_records(v_old_session); END IF;
    IF v_new_session IS NOT NULL AND v_new_session IS DISTINCT FROM v_old_session THEN
      PERFORM private.sync_training_group_session_training_records(v_new_session);
    ELSIF v_new_session IS NOT NULL THEN
      PERFORM private.sync_training_group_session_training_records(v_new_session);
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  ELSIF TG_TABLE_NAME = 'training_group_sessions' THEN
    IF TG_OP = 'DELETE' THEN
      -- A Coach may remove a source schedule row later, but completed athlete
      -- history is a record of work already done and must survive that deletion.
      UPDATE public.training_sessions
      SET source_session_deleted_at = now(),
          notes = concat(coalesce(notes, ''), ' Source group session was later deleted; this historical training entry is retained.'),
          updated_at = now()
      WHERE source_training_group_session_id = OLD.id;
      RETURN OLD;
    END IF;
    PERFORM private.sync_training_group_session_training_records(NEW.id);
    RETURN NEW;
  ELSIF TG_TABLE_NAME = 'training_groups' THEN
    v_group_id := CASE WHEN TG_OP = 'DELETE' THEN OLD.id ELSE NEW.id END;
    -- Group edits affect only not-yet-completed sessions. Completed session
    -- duration and generated athlete records remain immutable snapshots.
    IF TG_OP = 'UPDATE' AND NEW.duration_minutes IS DISTINCT FROM OLD.duration_minutes THEN
      UPDATE public.training_group_sessions
      SET duration_minutes = NEW.duration_minutes, updated_at = now()
      WHERE group_id = NEW.id AND status = 'scheduled' AND locked = false;
    END IF;
    FOR v_row IN SELECT id FROM public.training_group_sessions WHERE group_id = v_group_id LOOP
      PERFORM private.sync_training_group_session_training_records(v_row.id);
    END LOOP;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;
  RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION private.sync_training_attendance_trigger() FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS training_group_attendance_audit ON public.training_group_attendance;
CREATE TRIGGER training_group_attendance_audit
AFTER INSERT OR UPDATE OR DELETE ON public.training_group_attendance
FOR EACH ROW EXECUTE FUNCTION private.audit_training_group_attendance_change();

DROP TRIGGER IF EXISTS training_group_attendance_lock_guard ON public.training_group_attendance;
CREATE TRIGGER training_group_attendance_lock_guard
BEFORE INSERT OR UPDATE OR DELETE ON public.training_group_attendance
FOR EACH ROW EXECUTE FUNCTION private.guard_locked_training_group_attendance();

DROP TRIGGER IF EXISTS training_group_session_duration_snapshot ON public.training_group_sessions;
CREATE TRIGGER training_group_session_duration_snapshot
BEFORE INSERT ON public.training_group_sessions
FOR EACH ROW EXECUTE FUNCTION private.snapshot_training_group_session_duration();

DROP TRIGGER IF EXISTS training_group_attendance_sync_training_history ON public.training_group_attendance;
CREATE TRIGGER training_group_attendance_sync_training_history
AFTER INSERT OR UPDATE OR DELETE ON public.training_group_attendance
FOR EACH ROW EXECUTE FUNCTION private.sync_training_attendance_trigger();

DROP TRIGGER IF EXISTS training_group_session_sync_training_history ON public.training_group_sessions;
CREATE TRIGGER training_group_session_sync_training_history
AFTER INSERT OR UPDATE OR DELETE ON public.training_group_sessions
FOR EACH ROW EXECUTE FUNCTION private.sync_training_attendance_trigger();

DROP TRIGGER IF EXISTS training_group_sync_training_history ON public.training_groups;
CREATE TRIGGER training_group_sync_training_history
AFTER UPDATE OR DELETE ON public.training_groups
FOR EACH ROW EXECUTE FUNCTION private.sync_training_attendance_trigger();

-- Backfill only sessions already explicitly locked and completed. Existing
-- scheduled sessions are deliberately not treated as completed workouts.
DO $backfill$
DECLARE v_session record;
BEGIN
  FOR v_session IN
    SELECT DISTINCT s.id
    FROM public.training_group_sessions s
    JOIN public.training_group_attendance a ON a.session_id = s.id
    WHERE s.status = 'completed' AND s.locked = true
      AND a.status IN ('present','late')
  LOOP
    PERFORM private.sync_training_group_session_training_records(v_session.id);
  END LOOP;
END;
$backfill$;


-- Athlete-side correction requests are separate from coach-owned attendance.
-- Athletes can create/read their own requests; authorized group managers can
-- review them without changing the original attendance audit trail.
CREATE TABLE IF NOT EXISTS public.training_attendance_disputes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id uuid NOT NULL REFERENCES public.training_group_sessions(id) ON DELETE CASCADE,
  athlete_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  message text NOT NULL CHECK (char_length(btrim(message)) BETWEEN 5 AND 1000),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','reviewing','resolved','rejected')),
  resolution_note text,
  reviewed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS training_attendance_disputes_session_idx
  ON public.training_attendance_disputes(session_id, created_at DESC);
ALTER TABLE public.training_attendance_disputes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.training_attendance_disputes FROM anon;
GRANT SELECT, INSERT ON public.training_attendance_disputes TO authenticated;
GRANT UPDATE (status, resolution_note, reviewed_by, reviewed_at, updated_at)
  ON public.training_attendance_disputes TO authenticated;

DROP POLICY IF EXISTS training_attendance_disputes_select ON public.training_attendance_disputes;
CREATE POLICY training_attendance_disputes_select
ON public.training_attendance_disputes FOR SELECT TO authenticated
USING (
  athlete_user_id = (SELECT auth.uid())
  OR private.can_manage_training_group_attendance(session_id, athlete_user_id)
);

DROP POLICY IF EXISTS training_attendance_disputes_insert ON public.training_attendance_disputes;
CREATE POLICY training_attendance_disputes_insert
ON public.training_attendance_disputes FOR INSERT TO authenticated
WITH CHECK (
  athlete_user_id = (SELECT auth.uid())
  AND status = 'open'
  AND reviewed_by IS NULL
  AND reviewed_at IS NULL
  AND EXISTS (
    SELECT 1 FROM public.training_group_attendance a
    WHERE a.session_id = training_attendance_disputes.session_id
      AND a.athlete_user_id = training_attendance_disputes.athlete_user_id
  )
);

DROP POLICY IF EXISTS training_attendance_disputes_update ON public.training_attendance_disputes;
CREATE POLICY training_attendance_disputes_update
ON public.training_attendance_disputes FOR UPDATE TO authenticated
USING (private.can_manage_training_group_attendance(session_id, athlete_user_id))
WITH CHECK (private.can_manage_training_group_attendance(session_id, athlete_user_id) AND reviewed_by = (SELECT auth.uid()));


-- Preserve custom durations for one-off Coach sessions as well as recurring
-- group sessions. The snapshot trigger fills recurring sessions from the group.
CREATE OR REPLACE FUNCTION public.create_coach_extra_training(
  p_group_id uuid,
  p_session_date date,
  p_start_time time,
  p_duration_minutes integer,
  p_training_type text,
  p_title text,
  p_focus text DEFAULT NULL,
  p_venue text DEFAULT NULL,
  p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_id uuid;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_group_id IS NULL OR p_session_date IS NULL OR p_start_time IS NULL THEN
    RAISE EXCEPTION 'Group, date and start time are required';
  END IF;
  IF p_duration_minutes IS NULL OR p_duration_minutes NOT BETWEEN 15 AND 360 THEN
    RAISE EXCEPTION 'Session duration must be between 15 and 360 minutes';
  END IF;
  IF p_title IS NULL OR length(btrim(p_title)) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'Session title must be between 1 and 120 characters';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.training_groups
    WHERE id = p_group_id AND coach_user_id = v_user
  ) THEN RAISE EXCEPTION 'Coach access required'; END IF;

  INSERT INTO public.training_group_sessions(
    group_id, session_date, start_time, title, status, training_type,
    venue, notes, duration_minutes
  ) VALUES (
    p_group_id, p_session_date, p_start_time, btrim(p_title), 'scheduled',
    coalesce(nullif(btrim(p_training_type), ''), 'other'),
    nullif(btrim(p_venue), ''), nullif(btrim(p_notes), ''), p_duration_minutes
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.create_coach_extra_training(uuid,date,time,integer,text,text,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_coach_extra_training(uuid,date,time,integer,text,text,text,text,text) TO authenticated;


-- A session cannot be finalized until every active group member has an explicit
-- attendance decision. This prevents an unmarked athlete being silently treated
-- as absent just because the UI rendered an empty row as a default.
CREATE OR REPLACE FUNCTION private.validate_training_group_session_completion()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_missing_count integer;
BEGIN
  IF NEW.status = 'completed' AND OLD.status IS DISTINCT FROM 'completed' THEN
    IF NEW.locked IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'Lock attendance before completing the session';
    END IF;
    IF NEW.session_date > (now() AT TIME ZONE 'Asia/Kolkata')::date THEN
      RAISE EXCEPTION 'A future session cannot be completed';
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
      RAISE EXCEPTION 'Mark attendance for every active athlete before completing this session';
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.validate_training_group_session_completion() FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS training_group_session_completion_guard ON public.training_group_sessions;
CREATE TRIGGER training_group_session_completion_guard
BEFORE UPDATE OF status, locked ON public.training_group_sessions
FOR EACH ROW EXECUTE FUNCTION private.validate_training_group_session_completion();

CREATE UNIQUE INDEX IF NOT EXISTS training_attendance_disputes_one_open_per_athlete_session_uidx
  ON public.training_attendance_disputes(session_id, athlete_user_id)
  WHERE status IN ('open','reviewing');


-- Academy-operated training does not require an assigned Coach or a Coach plan.
-- Keep Coach relationships optional: only create Coach links when a Coach was
-- explicitly selected. The Academy remains the canonical group owner.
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
  v_first_session uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_uid) THEN
    RAISE EXCEPTION 'Account approval is required before creating training groups';
  END IF;
  IF p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 2 AND 120
     OR p_start_time IS NULL
     OR p_duration_minutes IS NULL OR p_duration_minutes NOT BETWEEN 15 AND 360
     OR coalesce(array_length(p_recurrence_days, 1), 0) = 0 THEN
    RAISE EXCEPTION 'Enter a group name, at least one training day, a start time and a 15–360 minute duration';
  END IF;

  SELECT p.academy_id INTO v_academy
  FROM public.profiles p
  WHERE p.user_id = v_uid AND p.role = 'academy_admin';

  IF v_academy IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.academies a
    WHERE a.id = v_academy
      AND a.status = 'active'
      AND (
        a.owner_user_id = v_uid
        OR EXISTS (
          SELECT 1 FROM public.academy_memberships am
          WHERE am.academy_id = v_academy
            AND am.user_id = v_uid
            AND am.role = 'academy_admin'
            AND am.status = 'active'
        )
      )
  ) THEN RAISE EXCEPTION 'Active Academy Admin access is required'; END IF;

  -- Coach assignment is explicitly optional. When supplied, it must be an
  -- approved Coach with an active Academy-sponsored seat.
  IF p_coach_user_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.academy_memberships am
      JOIN public.academy_coach_seats cs
        ON cs.academy_id = am.academy_id
       AND cs.coach_user_id = am.user_id
       AND cs.status = 'active'
      WHERE am.academy_id = v_academy
        AND am.user_id = p_coach_user_id
        AND am.role = 'coach'
        AND am.status = 'active'
    ) THEN RAISE EXCEPTION 'Assign only a Coach with an active Academy-sponsored seat'; END IF;
    IF NOT private.user_age_is_approved(p_coach_user_id) THEN
      RAISE EXCEPTION 'Coach account approval is required before assigning this Coach';
    END IF;
  END IF;

  FOREACH v_athlete IN ARRAY coalesce(p_athlete_ids, '{}'::uuid[]) LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.academy_memberships am
      WHERE am.academy_id = v_academy
        AND am.user_id = v_athlete
        AND am.role = 'athlete'
        AND am.status = 'active'
    ) THEN RAISE EXCEPTION 'Every selected athlete must be an active athlete member of this Academy'; END IF;
    IF NOT private.user_age_is_approved(v_athlete) THEN
      RAISE EXCEPTION 'Every selected athlete must complete the required account/guardian approval before joining a training group';
    END IF;
  END LOOP;

  INSERT INTO public.training_groups(
    coach_user_id, academy_id, created_by, name, focus_area,
    recurrence_days, start_time, duration_minutes
  )
  VALUES(
    p_coach_user_id, v_academy, v_uid, btrim(p_name),
    nullif(btrim(coalesce(p_focus, '')), ''),
    coalesce(p_recurrence_days, '{}'::text[]), p_start_time, p_duration_minutes
  )
  RETURNING id INTO v_group;

  IF p_coach_user_id IS NOT NULL THEN
    INSERT INTO public.training_group_coach_assignments(group_id, coach_user_id, assigned_by)
    VALUES(v_group, p_coach_user_id, v_uid);
  END IF;

  FOREACH v_athlete IN ARRAY coalesce(p_athlete_ids, '{}'::uuid[]) LOOP
    INSERT INTO public.training_group_members(group_id, athlete_user_id, status)
    VALUES(v_group, v_athlete, 'active')
    ON CONFLICT (group_id, athlete_user_id)
    DO UPDATE SET status = 'active';

    IF p_coach_user_id IS NOT NULL THEN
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
      SET academy_id = v_academy,
          coach_user_id = p_coach_user_id,
          updated_at = now()
      WHERE user_id = v_athlete;
    ELSE
      -- Keep any separately established Coach relationship unchanged. The
      -- Academy schedule and membership remain usable without that Coach.
      UPDATE public.profiles
      SET academy_id = v_academy, updated_at = now()
      WHERE user_id = v_athlete;
    END IF;
  END LOOP;

  -- Recurring group creation pre-creates many dated rows. Suppress their
  -- per-session insert alerts and send one group-level notification below.
  PERFORM set_config('app.athleten_suppress_session_notifications', 'on', true);
  FOREACH v_day IN ARRAY coalesce(p_recurrence_days, '{}'::text[]) LOOP
    v_day_num := CASE lower(btrim(v_day))
      WHEN 'sun' THEN 0 WHEN 'mon' THEN 1 WHEN 'tue' THEN 2
      WHEN 'wed' THEN 3 WHEN 'thu' THEN 4 WHEN 'fri' THEN 5
      WHEN 'sat' THEN 6 ELSE NULL
    END;
    IF v_day_num IS NULL THEN RAISE EXCEPTION 'Invalid training day: %', v_day; END IF;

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

  -- One notification per recipient is enough; do not push an alert for every
  -- individual row in the recurring eight-week schedule.
  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route, training_group_session_id
  )
  SELECT DISTINCT recipients.user_id,
    'New training group',
    'Your Academy training group "' || btrim(p_name) || '" is ready. Regular sessions: '
      || array_to_string(p_recurrence_days, ', ')
      || ' at ' || to_char(p_start_time, 'HH12:MI AM') || '.',
    'training',
    CASE WHEN v_first_session IS NOT NULL
      THEN '/notifications?trainingGroupSessionId=' || v_first_session::text
      ELSE NULL END,
    v_first_session
  FROM (
    SELECT gm.athlete_user_id AS user_id
    FROM public.training_group_members gm
    WHERE gm.group_id = v_group AND gm.status = 'active'
    UNION
    SELECT p_coach_user_id WHERE p_coach_user_id IS NOT NULL
    UNION
    SELECT a.owner_user_id
    FROM public.academies a
    WHERE a.id = v_academy AND a.owner_user_id IS NOT NULL
    UNION
    SELECT am.user_id
    FROM public.academy_memberships am
    WHERE am.academy_id = v_academy
      AND am.role = 'academy_admin'
      AND am.status = 'active'
  ) recipients
  WHERE recipients.user_id IS NOT NULL
    AND recipients.user_id IS DISTINCT FROM v_uid;

  RETURN v_group;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_create_training_group(text,text,text[],time,integer,uuid,uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.academy_create_training_group(text,text,text[],time,integer,uuid,uuid[]) TO authenticated;

-- A timing override belongs to one scheduled session only. It never changes the
-- weekly training_groups defaults, and the first pre-change time/date is kept
-- for an audit trail when the same session is adjusted more than once.
ALTER TABLE public.training_group_sessions
  ADD COLUMN IF NOT EXISTS timing_original_session_date date,
  ADD COLUMN IF NOT EXISTS timing_original_start_time time,
  ADD COLUMN IF NOT EXISTS timing_change_reason text,
  ADD COLUMN IF NOT EXISTS timing_changed_at timestamptz,
  ADD COLUMN IF NOT EXISTS timing_changed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.academy_update_training_group_session_timing(
  p_session_id uuid,
  p_session_date date,
  p_start_time time,
  p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_session public.training_group_sessions%ROWTYPE;
  v_academy_id uuid;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_uid) THEN
    RAISE EXCEPTION 'Account approval is required before managing training sessions';
  END IF;
  IF p_session_id IS NULL OR p_session_date IS NULL OR p_start_time IS NULL THEN
    RAISE EXCEPTION 'Choose a session, date and start time';
  END IF;
  IF v_reason IS NOT NULL AND char_length(v_reason) > 500 THEN
    RAISE EXCEPTION 'The timing-change reason must be 500 characters or fewer';
  END IF;

  SELECT s.* INTO v_session
  FROM public.training_group_sessions s
  WHERE s.id = p_session_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Training session not found'; END IF;

  SELECT g.academy_id INTO v_academy_id
  FROM public.training_groups g
  WHERE g.id = v_session.group_id;

  IF v_academy_id IS NULL OR NOT (
    EXISTS (
      SELECT 1 FROM public.academies a
      WHERE a.id = v_academy_id AND a.owner_user_id = v_uid
    )
    OR EXISTS (
      SELECT 1 FROM public.academy_memberships am
      WHERE am.academy_id = v_academy_id
        AND am.user_id = v_uid
        AND am.role = 'academy_admin'
        AND am.status = 'active'
    )
  ) THEN RAISE EXCEPTION 'Academy administrator permission required'; END IF;

  IF v_session.status <> 'scheduled' OR v_session.locked THEN
    RAISE EXCEPTION 'Only unlocked scheduled sessions can receive a temporary timing change';
  END IF;
  IF p_session_date < (now() AT TIME ZONE 'Asia/Kolkata')::date
     OR (p_session_date = (now() AT TIME ZONE 'Asia/Kolkata')::date
         AND p_start_time <= (now() AT TIME ZONE 'Asia/Kolkata')::time) THEN
    RAISE EXCEPTION 'A scheduled session cannot be moved to a past date or time';
  END IF;
  IF p_session_date = v_session.session_date AND p_start_time = v_session.start_time THEN
    RAISE EXCEPTION 'The new timing is the same as the current timing';
  END IF;

  UPDATE public.training_group_sessions
  SET timing_original_session_date = coalesce(timing_original_session_date, session_date),
      timing_original_start_time = coalesce(timing_original_start_time, start_time),
      timing_change_reason = v_reason,
      timing_changed_at = now(),
      timing_changed_by = v_uid,
      session_date = p_session_date,
      start_time = p_start_time,
      updated_at = now()
  WHERE id = p_session_id;

  RETURN p_session_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_update_training_group_session_timing(uuid,date,time,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.academy_update_training_group_session_timing(uuid,date,time,text) TO authenticated;

-- Academy administrators may finalize attendance for their own Academy's
-- session without an assigned Coach or Coach subscription.
CREATE OR REPLACE FUNCTION public.academy_complete_training_group_session(
  p_session_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_session public.training_group_sessions%ROWTYPE;
  v_academy_id uuid;
  v_missing integer;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_uid) THEN
    RAISE EXCEPTION 'Account approval is required before completing training sessions';
  END IF;

  SELECT s.* INTO v_session
  FROM public.training_group_sessions s
  WHERE s.id = p_session_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Training session not found'; END IF;

  SELECT g.academy_id INTO v_academy_id
  FROM public.training_groups g WHERE g.id = v_session.group_id;
  IF v_academy_id IS NULL OR NOT (
    EXISTS (SELECT 1 FROM public.academies a WHERE a.id = v_academy_id AND a.owner_user_id = v_uid)
    OR EXISTS (
      SELECT 1 FROM public.academy_memberships am
      WHERE am.academy_id = v_academy_id AND am.user_id = v_uid
        AND am.role = 'academy_admin' AND am.status = 'active'
    )
  ) THEN RAISE EXCEPTION 'Academy administrator permission required'; END IF;

  IF v_session.status = 'cancelled' THEN RAISE EXCEPTION 'Cancelled sessions cannot be completed'; END IF;
  IF v_session.status = 'completed' AND v_session.locked THEN RETURN p_session_id; END IF;
  IF v_session.session_date > (now() AT TIME ZONE 'Asia/Kolkata')::date THEN
    RAISE EXCEPTION 'A future session cannot be completed';
  END IF;

  SELECT count(*) INTO v_missing
  FROM public.training_group_members gm
  WHERE gm.group_id = v_session.group_id
    AND gm.status = 'active'
    AND NOT EXISTS (
      SELECT 1 FROM public.training_group_attendance ga
      WHERE ga.session_id = v_session.id
        AND ga.athlete_user_id = gm.athlete_user_id
    );
  IF v_missing > 0 THEN
    RAISE EXCEPTION 'Mark every active athlete present, late, absent or excused before completing this session';
  END IF;

  UPDATE public.training_group_sessions
  SET status = 'completed',
      locked = true,
      completed_at = coalesce(completed_at, now()),
      updated_at = now()
  WHERE id = p_session_id;

  RETURN p_session_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_complete_training_group_session(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.academy_complete_training_group_session(uuid) TO authenticated;

-- Replace the current schedule-change notifier with an immediate, auditable
-- notification to active athletes, the assigned Coach (if any), the Academy
-- owner/admins and group creator. Existing notification push delivery handles
-- online push tokens; in-app notifications are inserted in this same transaction.
CREATE OR REPLACE FUNCTION public.notify_training_group_session_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_group_name text;
  v_coach uuid;
  v_creator uuid;
  v_academy uuid;
  v_academy_owner uuid;
  v_changed boolean := true;
  v_timing_changed boolean := false;
  v_title text;
  v_body text;
BEGIN
  IF current_setting('app.athleten_suppress_session_notifications', true) = 'on' THEN
    RETURN NEW;
  END IF;
  IF NEW.status = 'cancelled' THEN RETURN NEW; END IF;

  IF TG_OP = 'UPDATE' THEN
    v_timing_changed :=
      NEW.session_date IS DISTINCT FROM OLD.session_date
      OR NEW.start_time IS DISTINCT FROM OLD.start_time;
    v_changed := v_timing_changed
      OR NEW.title IS DISTINCT FROM OLD.title
      OR NEW.venue IS DISTINCT FROM OLD.venue;
  END IF;
  IF NOT v_changed THEN RETURN NEW; END IF;

  SELECT g.name, g.coach_user_id, g.created_by, g.academy_id, a.owner_user_id
  INTO v_group_name, v_coach, v_creator, v_academy, v_academy_owner
  FROM public.training_groups g
  LEFT JOIN public.academies a ON a.id = g.academy_id
  WHERE g.id = NEW.group_id;

  IF TG_OP = 'INSERT' THEN
    v_title := 'New training session';
    v_body := coalesce(nullif(btrim(v_group_name), ''), 'Your training group')
      || ' · ' || to_char(NEW.session_date, 'DD Mon')
      || CASE WHEN NEW.start_time IS NOT NULL THEN ' at ' || to_char(NEW.start_time, 'HH12:MI AM') ELSE '' END
      || '.';
  ELSIF v_timing_changed AND OLD.timing_original_session_date IS NOT NULL
        AND NEW.timing_original_session_date IS NULL THEN
    v_title := 'Original training time restored';
    v_body := coalesce(nullif(btrim(v_group_name), ''), 'Your training group')
      || ': ' || to_char(NEW.session_date, 'DD Mon')
      || CASE WHEN NEW.start_time IS NOT NULL THEN ' at ' || to_char(NEW.start_time, 'HH12:MI AM') ELSE '' END
      || '. The original session timing has been restored.';
  ELSIF v_timing_changed THEN
    v_title := 'Temporary training time changed';
    v_body := coalesce(nullif(btrim(v_group_name), ''), 'Your training group')
      || ': ' || to_char(OLD.session_date, 'DD Mon')
      || CASE WHEN OLD.start_time IS NOT NULL THEN ' ' || to_char(OLD.start_time, 'HH12:MI AM') ELSE '' END
      || ' → ' || to_char(NEW.session_date, 'DD Mon')
      || CASE WHEN NEW.start_time IS NOT NULL THEN ' ' || to_char(NEW.start_time, 'HH12:MI AM') ELSE '' END
      || '. This change applies to this session only.';
    IF NEW.timing_change_reason IS NOT NULL THEN
      v_body := v_body || ' Reason: ' || NEW.timing_change_reason || '.';
    END IF;
  ELSE
    v_title := 'Training session updated';
    v_body := coalesce(nullif(btrim(v_group_name), ''), 'Your training group')
      || ' · ' || to_char(NEW.session_date, 'DD Mon')
      || CASE WHEN NEW.start_time IS NOT NULL THEN ' at ' || to_char(NEW.start_time, 'HH12:MI AM') ELSE '' END
      || '.';
  END IF;

  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route, training_group_session_id
  )
  SELECT DISTINCT recipients.user_id,
    v_title,
    v_body,
    'training',
    '/notifications?trainingGroupSessionId=' || NEW.id::text,
    NEW.id
  FROM (
    SELECT m.athlete_user_id AS user_id
    FROM public.training_group_members m
    WHERE m.group_id = NEW.group_id AND m.status = 'active'
    UNION
    SELECT v_coach WHERE v_coach IS NOT NULL AND TG_OP = 'UPDATE'
    UNION
    SELECT v_creator WHERE v_creator IS NOT NULL AND TG_OP = 'UPDATE'
    UNION
    SELECT v_academy_owner WHERE v_academy_owner IS NOT NULL AND TG_OP = 'UPDATE'
    UNION
    SELECT am.user_id
    FROM public.academy_memberships am
    WHERE am.academy_id = v_academy
      AND am.role = 'academy_admin'
      AND am.status = 'active'
      AND TG_OP = 'UPDATE'
  ) recipients
  WHERE recipients.user_id IS NOT NULL
    AND recipients.user_id IS DISTINCT FROM auth.uid();

  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.notify_training_group_session_change() FROM PUBLIC, anon, authenticated;


CREATE OR REPLACE FUNCTION public.academy_restore_training_group_session_timing(
  p_session_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_session public.training_group_sessions%ROWTYPE;
  v_academy_id uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_uid) THEN
    RAISE EXCEPTION 'Account approval is required before managing training sessions';
  END IF;

  SELECT s.* INTO v_session
  FROM public.training_group_sessions s
  WHERE s.id = p_session_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Training session not found'; END IF;

  SELECT g.academy_id INTO v_academy_id
  FROM public.training_groups g WHERE g.id = v_session.group_id;
  IF v_academy_id IS NULL OR NOT (
    EXISTS (SELECT 1 FROM public.academies a WHERE a.id = v_academy_id AND a.owner_user_id = v_uid)
    OR EXISTS (
      SELECT 1 FROM public.academy_memberships am
      WHERE am.academy_id = v_academy_id AND am.user_id = v_uid
        AND am.role = 'academy_admin' AND am.status = 'active'
    )
  ) THEN RAISE EXCEPTION 'Academy administrator permission required'; END IF;

  IF v_session.status <> 'scheduled' OR v_session.locked THEN
    RAISE EXCEPTION 'Only unlocked scheduled sessions can have their original timing restored';
  END IF;
  IF v_session.timing_original_session_date IS NULL THEN
    RAISE EXCEPTION 'This session has no saved original timing';
  END IF;
  IF v_session.timing_original_session_date < (now() AT TIME ZONE 'Asia/Kolkata')::date
     OR (v_session.timing_original_session_date = (now() AT TIME ZONE 'Asia/Kolkata')::date
         AND v_session.timing_original_start_time <= (now() AT TIME ZONE 'Asia/Kolkata')::time) THEN
    RAISE EXCEPTION 'The original session timing is already in the past and cannot be restored';
  END IF;

  UPDATE public.training_group_sessions
  SET session_date = timing_original_session_date,
      start_time = timing_original_start_time,
      timing_original_session_date = NULL,
      timing_original_start_time = NULL,
      timing_change_reason = NULL,
      timing_changed_at = NULL,
      timing_changed_by = NULL,
      updated_at = now()
  WHERE id = p_session_id;

  RETURN p_session_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_restore_training_group_session_timing(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.academy_restore_training_group_session_timing(uuid) TO authenticated;
