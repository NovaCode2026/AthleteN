-- PR #76: serialize Academy athlete-Coach assignments and enforce one active link per Academy.
-- Candidate migration only. Replay in isolated staging after migration-history reconciliation.

CREATE OR REPLACE FUNCTION public.guard_academy_active_coach_assignment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_profile_user uuid;
BEGIN
  IF TG_OP = 'UPDATE' AND (
    NEW.athlete_user_id IS DISTINCT FROM OLD.athlete_user_id
    OR NEW.coach_user_id IS DISTINCT FROM OLD.coach_user_id
    OR NEW.academy_id IS DISTINCT FROM OLD.academy_id
  ) THEN
    RAISE EXCEPTION 'Coach-athlete link identity fields are immutable; use the Academy assignment workflow';
  END IF;

  IF NEW.status <> 'active' OR NEW.academy_id IS NULL THEN
    RETURN NEW;
  END IF;

  -- Serialize all active-link changes for this athlete using their profile row.
  SELECT p.user_id INTO v_profile_user
  FROM public.profiles p
  WHERE p.user_id = NEW.athlete_user_id
  FOR UPDATE;

  IF v_profile_user IS NULL THEN
    RAISE EXCEPTION 'Athlete profile not found';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.academy_memberships m
    WHERE m.academy_id = NEW.academy_id
      AND m.user_id = NEW.athlete_user_id
      AND m.role = 'athlete'
      AND m.status = 'active'
  ) THEN
    RAISE EXCEPTION 'An active Academy athlete membership is required for this Coach link';
  END IF;

  IF NOT (
    EXISTS (
      SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id = NEW.academy_id
        AND m.user_id = NEW.coach_user_id
        AND m.role = 'coach'
        AND m.status = 'active'
    )
    OR EXISTS (
      SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id = NEW.academy_id
        AND m.user_id = NEW.coach_user_id
        AND m.role = 'academy_admin'
        AND m.status = 'active'
    )
    OR EXISTS (
      SELECT 1 FROM public.academies a
      WHERE a.id = NEW.academy_id
        AND a.owner_user_id = NEW.coach_user_id
    )
  ) THEN
    RAISE EXCEPTION 'An active Academy Coach or Admin membership is required for this Coach link';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.coach_athlete_links l
    WHERE l.academy_id = NEW.academy_id
      AND l.athlete_user_id = NEW.athlete_user_id
      AND l.status = 'active'
      AND l.id IS DISTINCT FROM NEW.id
  ) THEN
    RAISE EXCEPTION 'Athlete already has an active Coach in this Academy';
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.guard_academy_active_coach_assignment()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS academy_active_coach_assignment_guard
  ON public.coach_athlete_links;

CREATE TRIGGER academy_active_coach_assignment_guard
  BEFORE INSERT OR UPDATE ON public.coach_athlete_links
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_academy_active_coach_assignment();

COMMENT ON FUNCTION public.guard_academy_active_coach_assignment() IS
  'Locks the athlete profile and enforces active Academy membership, valid Coach membership and one active Coach link per Academy athlete.';
