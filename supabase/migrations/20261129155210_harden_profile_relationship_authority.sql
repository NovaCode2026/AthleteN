-- Candidate security migration: profile relationship pointers must not be
-- writable by ordinary clients, and Academy reads must use membership records
-- as the authorization source of truth. Reconcile migration history and replay
-- on the isolated Supabase staging stack before production.

CREATE OR REPLACE FUNCTION public.guard_profile_relationship_authority()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  -- Trusted SECURITY DEFINER RPCs are owned by postgres. Service-role
  -- maintenance is also allowed. Ordinary authenticated clients are not.
  IF current_user IN ('postgres', 'service_role') THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    -- Connection relationships are established only by approved code-redemption
    -- and Academy workspace RPCs after membership/consent checks.
    NEW.academy_id := NULL;
    NEW.coach_user_id := NULL;
    RETURN NEW;
  END IF;

  IF NEW.academy_id IS DISTINCT FROM OLD.academy_id
     OR NEW.coach_user_id IS DISTINCT FROM OLD.coach_user_id THEN
    RAISE EXCEPTION 'Academy and Coach relationships can only be changed through approved connection workflows'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.guard_profile_relationship_authority()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS guard_profile_relationship_authority ON public.profiles;
CREATE TRIGGER guard_profile_relationship_authority
BEFORE INSERT OR UPDATE ON public.profiles
FOR EACH ROW
EXECUTE FUNCTION public.guard_profile_relationship_authority();

-- profiles.academy_id is a display/cache pointer, not proof of membership.
-- Connected-team reads must be backed by an active athlete membership in the
-- same Academy and an active Coach/Admin membership (or the actual Academy
-- owner). Direct athlete-consented Coach links remain a separate valid path.
CREATE OR REPLACE FUNCTION public.can_view_athlete(target_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND (
      public.is_platform_admin()
      OR (
        public.is_age_approved(auth.uid())
        AND private.user_age_is_approved(target_user_id)
        AND (
          target_user_id = auth.uid()
          OR EXISTS (
            SELECT 1
            FROM public.coach_athlete_links l
            WHERE l.athlete_user_id = target_user_id
              AND l.coach_user_id = auth.uid()
              AND l.status = 'active'
          )
          OR EXISTS (
            SELECT 1
            FROM public.academy_memberships coach_m
            JOIN public.academy_memberships athlete_m
              ON athlete_m.academy_id = coach_m.academy_id
            WHERE coach_m.user_id = auth.uid()
              AND coach_m.status = 'active'
              AND coach_m.role IN ('coach', 'academy_admin')
              AND athlete_m.user_id = target_user_id
              AND athlete_m.role = 'athlete'
              AND athlete_m.status = 'active'
          )
          OR EXISTS (
            SELECT 1
            FROM public.academies a
            JOIN public.academy_memberships athlete_m
              ON athlete_m.academy_id = a.id
            WHERE a.owner_user_id = auth.uid()
              AND athlete_m.user_id = target_user_id
              AND athlete_m.role = 'athlete'
              AND athlete_m.status = 'active'
          )
        )
      )
    );
$function$;

REVOKE ALL ON FUNCTION public.can_view_athlete(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_view_athlete(uuid) TO authenticated;

-- Keep the write/manage authorization helper on the same membership source of
-- truth. Several Coach/team mutation policies call this helper directly.
CREATE OR REPLACE FUNCTION private.user_can_manage_athlete(p_athlete_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND public.is_age_approved(auth.uid())
    AND private.user_age_is_approved(p_athlete_user_id)
    AND (
      EXISTS (
        SELECT 1
        FROM public.coach_athlete_links l
        WHERE l.coach_user_id = auth.uid()
          AND l.athlete_user_id = p_athlete_user_id
          AND l.status = 'active'
      )
      OR EXISTS (
        SELECT 1
        FROM public.academy_memberships coach_m
        JOIN public.academy_memberships athlete_m
          ON athlete_m.academy_id = coach_m.academy_id
        WHERE coach_m.user_id = auth.uid()
          AND coach_m.status = 'active'
          AND coach_m.role IN ('coach', 'academy_admin')
          AND athlete_m.user_id = p_athlete_user_id
          AND athlete_m.role = 'athlete'
          AND athlete_m.status = 'active'
      )
    );
$function$;

REVOKE ALL ON FUNCTION private.user_can_manage_athlete(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.user_can_manage_athlete(uuid) TO authenticated;
