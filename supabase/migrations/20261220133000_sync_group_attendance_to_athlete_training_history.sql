-- Synchronize verified Coach/Academy attendance into the athlete's canonical
-- training history. One source session creates at most one generated record per
-- athlete; manual training logs remain independent.

ALTER TABLE public.training_sessions
  ADD COLUMN IF NOT EXISTS source_training_group_session_id uuid
    REFERENCES public.training_group_sessions(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS source_attendance_status text
    CHECK (source_attendance_status IS NULL OR source_attendance_status IN ('present','late')),
  ADD COLUMN IF NOT EXISTS source_start_time time,
  ADD COLUMN IF NOT EXISTS source_group_name text,
  ADD COLUMN IF NOT EXISTS source_academy_id uuid
    REFERENCES public.academies(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS source_coach_user_id uuid
    REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE UNIQUE INDEX IF NOT EXISTS training_sessions_group_session_athlete_uidx
  ON public.training_sessions(source_training_group_session_id, user_id)
  WHERE source_training_group_session_id IS NOT NULL;

CREATE OR REPLACE FUNCTION private.sync_training_group_session_training_records(
  p_session_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF p_session_id IS NULL THEN
    RETURN;
  END IF;

  INSERT INTO public.training_sessions (
    user_id,
    title,
    session_date,
    minutes,
    intensity,
    notes,
    source_training_group_session_id,
    source_attendance_status,
    source_start_time,
    source_group_name,
    source_academy_id,
    source_coach_user_id
  )
  SELECT
    attendance.athlete_user_id,
    session.title,
    session.session_date,
    greatest(1, coalesce(group_row.duration_minutes, 1)),
    'Group attendance: ' || attendance.status,
    concat(
      'Automatically synced from ',
      CASE WHEN group_row.academy_id IS NOT NULL THEN 'Academy' ELSE 'Coach' END,
      ' training attendance.',
      CASE WHEN session.start_time IS NOT NULL
        THEN ' Scheduled start: ' || to_char(session.start_time, 'HH24:MI') || '.'
        ELSE '' END
    ),
    session.id,
    attendance.status,
    session.start_time,
    group_row.name,
    group_row.academy_id,
    group_row.coach_user_id
  FROM public.training_group_attendance attendance
  JOIN public.training_group_sessions session
    ON session.id = attendance.session_id
  JOIN public.training_groups group_row
    ON group_row.id = session.group_id
  WHERE session.id = p_session_id
    AND session.status <> 'cancelled'
    AND attendance.status IN ('present', 'late')
  ON CONFLICT (source_training_group_session_id, user_id)
    WHERE source_training_group_session_id IS NOT NULL
  DO UPDATE SET
    title = EXCLUDED.title,
    session_date = EXCLUDED.session_date,
    minutes = EXCLUDED.minutes,
    intensity = EXCLUDED.intensity,
    notes = EXCLUDED.notes,
    source_attendance_status = EXCLUDED.source_attendance_status,
    source_start_time = EXCLUDED.source_start_time,
    source_group_name = EXCLUDED.source_group_name,
    source_academy_id = EXCLUDED.source_academy_id,
    source_coach_user_id = EXCLUDED.source_coach_user_id,
    updated_at = now();

  DELETE FROM public.training_sessions generated
  WHERE generated.source_training_group_session_id = p_session_id
    AND NOT EXISTS (
      SELECT 1
      FROM public.training_group_attendance attendance
      JOIN public.training_group_sessions session
        ON session.id = attendance.session_id
      WHERE attendance.session_id = p_session_id
        AND attendance.athlete_user_id = generated.user_id
        AND attendance.status IN ('present', 'late')
        AND session.status <> 'cancelled'
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sync_training_group_attendance_to_training_history()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_session_id uuid;
  v_group_id uuid;
  v_session record;
BEGIN
  IF TG_TABLE_NAME = 'training_group_attendance' THEN
    v_session_id := CASE WHEN TG_OP = 'DELETE' THEN OLD.session_id ELSE NEW.session_id END;
    PERFORM private.sync_training_group_session_training_records(v_session_id);
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  ELSIF TG_TABLE_NAME = 'training_group_sessions' THEN
    v_session_id := CASE WHEN TG_OP = 'DELETE' THEN OLD.id ELSE NEW.id END;
    PERFORM private.sync_training_group_session_training_records(v_session_id);
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  ELSIF TG_TABLE_NAME = 'training_groups' THEN
    v_group_id := CASE WHEN TG_OP = 'DELETE' THEN OLD.id ELSE NEW.id END;
    FOR v_session IN
      SELECT id FROM public.training_group_sessions WHERE group_id = v_group_id
    LOOP
      PERFORM private.sync_training_group_session_training_records(v_session.id);
    END LOOP;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;
  RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS training_group_attendance_sync_training_history
  ON public.training_group_attendance;
CREATE TRIGGER training_group_attendance_sync_training_history
AFTER INSERT OR UPDATE OR DELETE ON public.training_group_attendance
FOR EACH ROW
EXECUTE FUNCTION public.sync_training_group_attendance_to_training_history();

DROP TRIGGER IF EXISTS training_group_session_sync_training_history
  ON public.training_group_sessions;
CREATE TRIGGER training_group_session_sync_training_history
AFTER UPDATE ON public.training_group_sessions
FOR EACH ROW
EXECUTE FUNCTION public.sync_training_group_attendance_to_training_history();

DROP TRIGGER IF EXISTS training_group_sync_training_history
  ON public.training_groups;
CREATE TRIGGER training_group_sync_training_history
AFTER UPDATE ON public.training_groups
FOR EACH ROW
EXECUTE FUNCTION public.sync_training_group_attendance_to_training_history();

REVOKE ALL ON FUNCTION private.sync_training_group_session_training_records(uuid)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.sync_training_group_attendance_to_training_history()
  FROM PUBLIC, anon, authenticated;

-- Backfill previously marked attendance so the athlete history is consistent
-- immediately after this migration is applied.
DO $backfill$
DECLARE
  v_session record;
BEGIN
  FOR v_session IN
    SELECT DISTINCT session_id
    FROM public.training_group_attendance
    WHERE status IN ('present', 'late')
  LOOP
    PERFORM private.sync_training_group_session_training_records(v_session.session_id);
  END LOOP;
END;
$backfill$;
