-- PR #76 hardening: Academy tournament reads must rely on active membership,
-- never the mutable profiles.academy_id cache pointer.
DROP POLICY IF EXISTS "Academy staff can view academy competitions" ON public.tournaments;

CREATE POLICY "Academy staff can view academy competitions"
ON public.tournaments
FOR SELECT
TO authenticated
USING (
  EXISTS (
    SELECT 1
    FROM public.academy_memberships viewer_membership
    JOIN public.academy_memberships athlete_membership
      ON athlete_membership.academy_id = viewer_membership.academy_id
    WHERE viewer_membership.user_id = (SELECT auth.uid())
      AND viewer_membership.status = 'active'
      AND viewer_membership.role IN ('coach', 'academy_admin')
      AND athlete_membership.user_id = tournaments.user_id
      AND athlete_membership.status = 'active'
      AND athlete_membership.role = 'athlete'
  )
  OR EXISTS (
    SELECT 1
    FROM public.academy_memberships viewer_membership
    JOIN public.academy_memberships coach_membership
      ON coach_membership.academy_id = viewer_membership.academy_id
    WHERE viewer_membership.user_id = (SELECT auth.uid())
      AND viewer_membership.status = 'active'
      AND viewer_membership.role IN ('coach', 'academy_admin')
      AND coach_membership.user_id = tournaments.coach_user_id
      AND coach_membership.status = 'active'
      AND coach_membership.role IN ('coach', 'academy_admin')
  )
  OR EXISTS (
    SELECT 1
    FROM public.academies a
    JOIN public.academy_memberships athlete_membership
      ON athlete_membership.academy_id = a.id
    WHERE a.owner_user_id = (SELECT auth.uid())
      AND athlete_membership.user_id = tournaments.user_id
      AND athlete_membership.status = 'active'
      AND athlete_membership.role = 'athlete'
  )
  OR EXISTS (
    SELECT 1
    FROM public.academies a
    JOIN public.academy_memberships coach_membership
      ON coach_membership.academy_id = a.id
    WHERE a.owner_user_id = (SELECT auth.uid())
      AND coach_membership.user_id = tournaments.coach_user_id
      AND coach_membership.status = 'active'
      AND coach_membership.role IN ('coach', 'academy_admin')
  )
);
