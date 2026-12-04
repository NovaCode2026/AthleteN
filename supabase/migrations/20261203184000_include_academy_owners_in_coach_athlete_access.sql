-- Preserve Academy owner/admin access while keeping Coach-wide access seat-scoped.
CREATE OR REPLACE FUNCTION private.user_can_manage_athlete(p_athlete_user_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
 SELECT auth.uid() IS NOT NULL
  AND public.is_age_approved(auth.uid())
  AND private.user_age_is_approved(p_athlete_user_id)
  AND (
   EXISTS (
    SELECT 1 FROM public.coach_athlete_links l
    WHERE l.coach_user_id=auth.uid() AND l.athlete_user_id=p_athlete_user_id
      AND l.status='active' AND private.user_has_coach_workspace(auth.uid())
   )
   OR EXISTS (
    SELECT 1
    FROM public.profiles athlete_profile
    JOIN public.academy_memberships athlete_membership
      ON athlete_membership.user_id=p_athlete_user_id
     AND athlete_membership.academy_id=athlete_profile.academy_id
     AND athlete_membership.status='active' AND athlete_membership.role='athlete'
    JOIN public.academies academy
      ON academy.id=athlete_membership.academy_id AND academy.status='active'
    WHERE athlete_profile.user_id=p_athlete_user_id
      AND (
       private.user_is_academy_admin(academy.id)
       OR EXISTS (
        SELECT 1
        FROM public.academy_memberships coach_membership
        JOIN public.academy_coach_seats seat
          ON seat.academy_id=coach_membership.academy_id
         AND seat.coach_user_id=coach_membership.user_id
         AND seat.status='active'
        WHERE coach_membership.academy_id=academy.id
          AND coach_membership.user_id=auth.uid()
          AND coach_membership.role='coach'
          AND coach_membership.status='active'
       )
      )
   )
  );
$function$;
REVOKE ALL ON FUNCTION private.user_can_manage_athlete(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION private.user_can_manage_athlete(uuid) TO authenticated;
