CREATE OR REPLACE FUNCTION private.user_can_manage_athlete(p_athlete_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
 SELECT auth.uid() IS NOT NULL
   AND public.is_age_approved(auth.uid())
   AND private.user_age_is_approved(p_athlete_user_id)
   AND (
     EXISTS (
       SELECT 1 FROM public.coach_athlete_links l
       WHERE l.coach_user_id=auth.uid()
         AND l.athlete_user_id=p_athlete_user_id
         AND l.status='active'
         AND private.user_has_coach_workspace(auth.uid())
     )
     OR EXISTS (
       SELECT 1
       FROM public.profiles p
       JOIN public.academy_memberships coach_m
         ON coach_m.academy_id=p.academy_id
        AND coach_m.user_id=auth.uid()
        AND coach_m.status='active'
        AND (
          coach_m.role='academy_admin'
          OR (coach_m.role='coach' AND private.user_has_coach_workspace(auth.uid()))
        )
       JOIN public.academy_memberships athlete_m
         ON athlete_m.academy_id=p.academy_id
        AND athlete_m.user_id=p_athlete_user_id
        AND athlete_m.status='active'
        AND athlete_m.role='athlete'
     )
   );
$function$;

DROP POLICY IF EXISTS coach_approval_requests_entitlement_restrictive ON public.coach_approval_requests;
CREATE POLICY coach_approval_requests_entitlement_restrictive
ON public.coach_approval_requests AS RESTRICTIVE FOR ALL TO authenticated
USING (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR (academy_id IS NOT NULL AND private.user_is_academy_admin(academy_id))
)
WITH CHECK (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR (academy_id IS NOT NULL AND private.user_is_academy_admin(academy_id))
);

DROP POLICY IF EXISTS tournaments_coach_entitlement_restrictive ON public.tournaments;
CREATE POLICY tournaments_coach_entitlement_restrictive
ON public.tournaments AS RESTRICTIVE FOR ALL TO authenticated
USING (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR (user_id IS NOT NULL AND EXISTS (
   SELECT 1 FROM public.profiles p
   JOIN public.academy_memberships m ON m.academy_id=p.academy_id
   WHERE p.user_id=tournaments.user_id AND m.user_id=auth.uid()
     AND m.role='academy_admin' AND m.status='active'
 ))
)
WITH CHECK (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR (user_id IS NOT NULL AND EXISTS (
   SELECT 1 FROM public.profiles p
   JOIN public.academy_memberships m ON m.academy_id=p.academy_id
   WHERE p.user_id=user_id AND m.user_id=auth.uid()
     AND m.role='academy_admin' AND m.status='active'
 ))
);

DROP POLICY IF EXISTS taekwondo_belt_history_coach_entitlement_restrictive ON public.taekwondo_belt_history;
CREATE POLICY taekwondo_belt_history_coach_entitlement_restrictive
ON public.taekwondo_belt_history AS RESTRICTIVE FOR ALL TO authenticated
USING (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR (academy_id IS NOT NULL AND private.user_is_academy_admin(academy_id))
)
WITH CHECK (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR (academy_id IS NOT NULL AND private.user_is_academy_admin(academy_id))
);

DROP POLICY IF EXISTS taekwondo_weight_decisions_coach_entitlement_restrictive ON public.taekwondo_weight_category_decisions;
CREATE POLICY taekwondo_weight_decisions_coach_entitlement_restrictive
ON public.taekwondo_weight_category_decisions AS RESTRICTIVE FOR ALL TO authenticated
USING (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR (academy_id IS NOT NULL AND private.user_is_academy_admin(academy_id))
)
WITH CHECK (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR (academy_id IS NOT NULL AND private.user_is_academy_admin(academy_id))
);

REVOKE ALL ON FUNCTION private.user_can_manage_athlete(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.user_can_manage_athlete(uuid) TO authenticated;
