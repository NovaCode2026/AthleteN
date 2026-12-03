-- A personal Coach subscription grants an independent workspace, not blanket
-- access to every athlete in an Academy they happen to be connected to.
-- Academy-wide athlete access requires Academy Admin authority or an active
-- sponsored Coach seat in that exact Academy.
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
          AND private.user_has_coach_workspace(auth.uid())
      )
      OR EXISTS (
        SELECT 1
        FROM public.profiles athlete_profile
        JOIN public.academy_memberships staff_membership
          ON staff_membership.academy_id = athlete_profile.academy_id
         AND staff_membership.user_id = auth.uid()
         AND staff_membership.status = 'active'
        JOIN public.academies academy
          ON academy.id = staff_membership.academy_id
         AND academy.status = 'active'
        JOIN public.academy_memberships athlete_membership
          ON athlete_membership.academy_id = staff_membership.academy_id
         AND athlete_membership.user_id = p_athlete_user_id
         AND athlete_membership.status = 'active'
         AND athlete_membership.role = 'athlete'
        WHERE athlete_profile.user_id = p_athlete_user_id
          AND (
            staff_membership.role = 'academy_admin'
            OR (
              staff_membership.role = 'coach'
              AND EXISTS (
                SELECT 1
                FROM public.academy_coach_seats seat
                WHERE seat.academy_id = staff_membership.academy_id
                  AND seat.coach_user_id = staff_membership.user_id
                  AND seat.status = 'active'
              )
            )
          )
      )
    );
$function$;

REVOKE ALL ON FUNCTION private.user_can_manage_athlete(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.user_can_manage_athlete(uuid) TO authenticated;
