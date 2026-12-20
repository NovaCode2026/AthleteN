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
