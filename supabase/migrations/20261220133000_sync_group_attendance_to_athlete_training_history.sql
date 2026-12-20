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
