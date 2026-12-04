-- PR #76: harden Academy coach-attendance attribution and record identity.
-- Candidate migration only; apply after migration-history reconciliation and staging replay.

CREATE OR REPLACE FUNCTION public.guard_academy_coach_attendance_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := (SELECT auth.uid());
BEGIN
  -- Trusted server-side maintenance may operate without an authenticated actor.
  IF v_actor IS NULL THEN
    IF TG_OP = 'UPDATE' THEN
      NEW.updated_at := now();
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Attendance record identity and creation time are immutable';
    END IF;

    IF (NEW.academy_id IS DISTINCT FROM OLD.academy_id
        OR NEW.coach_user_id IS DISTINCT FROM OLD.coach_user_id
        OR NEW.attendance_date IS DISTINCT FROM OLD.attendance_date)
       AND NOT (
         private.user_has_academy_permission(OLD.academy_id, 'attendance.manage')
         AND private.user_has_academy_permission(NEW.academy_id, 'attendance.manage')
       ) THEN
      RAISE EXCEPTION 'Attendance record identity can only be changed by an authorized Academy manager';
    END IF;

    NEW.updated_at := now();
  END IF;

  -- Never trust client-supplied attribution. Record the authenticated actor.
  NEW.recorded_by := v_actor;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.guard_academy_coach_attendance_audit()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS academy_coach_attendance_audit_guard
  ON public.academy_coach_attendance;

CREATE TRIGGER academy_coach_attendance_audit_guard
  BEFORE INSERT OR UPDATE ON public.academy_coach_attendance
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_academy_coach_attendance_audit();

COMMENT ON FUNCTION public.guard_academy_coach_attendance_audit() IS
  'For authenticated writes, stamps recorded_by with auth.uid() and restricts attendance-record identity changes to Academy attendance managers.';
