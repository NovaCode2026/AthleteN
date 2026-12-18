\set ON_ERROR_STOP on

CREATE OR REPLACE FUNCTION auth.role()
RETURNS text LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.role', true), '') $$;
GRANT EXECUTE ON FUNCTION auth.role() TO authenticated, service_role;

-- Match the live SECURITY DEFINER implementation before the candidate rewrites
-- the platform-admin check to a permission-specific gate.
CREATE OR REPLACE FUNCTION private.user_age_is_approved(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.age_verifications a
    WHERE a.user_id = p_user_id
      AND (
        a.status='approved'
        OR (
          a.status='not_required'
          AND a.date_of_birth <= (current_date - interval '18 years')::date
        )
      )
  )
  OR (
    p_user_id = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1 FROM private.qa_age_verification_overrides q
      WHERE q.user_id = p_user_id
    )
  )
$function$;

-- Keep the production helper's platform-admin authorization gate so the
-- candidate migration proves scoped roles are permission-checked for direct
-- SECURITY DEFINER calls as well as RLS policy evaluation.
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
      OR target_user_id=(SELECT auth.uid())
    );
$function$;

CREATE OR REPLACE FUNCTION public.is_age_approved(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT CASE
    WHEN p_user_id IS NULL THEN false
    WHEN p_user_id = (SELECT auth.uid())
      OR private.is_platform_admin()
      OR coalesce(auth.role(), '') = 'service_role'
      THEN private.user_age_is_approved(p_user_id)
    ELSE false
  END;
$function$;
