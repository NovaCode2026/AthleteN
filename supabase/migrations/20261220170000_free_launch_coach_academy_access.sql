-- Free-launch Coach and Academy workspaces.
-- Prevent direct authenticated self-enrolment into privileged product roles.
-- Coach and Academy role assignment stays in the private Admin-reviewed flow.
REVOKE ALL ON FUNCTION public.switch_my_product_role(text)
  FROM PUBLIC, anon, authenticated;
-- Preserve administrator-controlled role assignment, academy ownership, active
-- membership/seat checks, age gates and existing row-level security.
CREATE OR REPLACE FUNCTION private.user_has_coach_workspace(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles p
    WHERE p.user_id = p_user_id
      AND p.role = 'coach'
  ) OR EXISTS (
    SELECT 1
    FROM public.academy_memberships m
    JOIN public.academy_coach_seats cs
      ON cs.academy_id = m.academy_id
     AND cs.coach_user_id = m.user_id
     AND cs.status = 'active'
    JOIN public.academies a
      ON a.id = m.academy_id
     AND a.status = 'active'
    WHERE m.user_id = p_user_id
      AND m.role = 'coach'
      AND m.status = 'active'
  );
$function$;

REVOKE ALL ON FUNCTION private.user_has_coach_workspace(uuid)
  FROM PUBLIC, anon, authenticated, service_role;

-- Keep training-group trigger authorization aligned with role-based Coach access.
-- The trigger continues to require the verified Coach role or an active Academy
-- Coach seat; the failure message no longer refers to a paid plan.
CREATE OR REPLACE FUNCTION private.enforce_training_group_workspace()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF TG_OP = 'DELETE' THEN
    IF OLD.coach_user_id = v_uid AND NOT private.user_has_coach_workspace(v_uid) THEN
      RAISE EXCEPTION 'A verified Coach role or active Academy Coach seat is required';
    END IF;
    RETURN OLD;
  END IF;
  IF NEW.coach_user_id = v_uid AND NEW.academy_id IS NULL
     AND NOT private.user_has_coach_workspace(v_uid) THEN
    RAISE EXCEPTION 'A verified Coach role or active Academy Coach seat is required';
  END IF;
  IF NEW.academy_id IS NOT NULL AND NOT (
    EXISTS (SELECT 1 FROM public.academies a WHERE a.id = NEW.academy_id AND a.owner_user_id = v_uid)
    OR EXISTS (
      SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id = NEW.academy_id
        AND m.user_id = v_uid
        AND m.role = 'academy_admin'
        AND m.status = 'active'
    )
  ) AND NEW.coach_user_id = v_uid THEN
    RAISE EXCEPTION 'Academy administrator permission required';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.enforce_training_group_workspace()
  FROM PUBLIC, anon, authenticated, service_role;

-- Legacy clients may still call create_academy. Delegate to the hardened
-- workspace RPC; it verifies the pre-approved Academy Admin role and creates
-- the workspace atomically. No subscription is required during free launch.
CREATE OR REPLACE FUNCTION public.create_academy(
  p_name text,
  p_city text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_country text DEFAULT 'India'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  RETURN public.create_academy_workspace(p_name, p_city, p_state, p_country);
END;
$function$;

REVOKE ALL ON FUNCTION public.create_academy(text, text, text, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_academy(text, text, text, text)
  TO authenticated;
