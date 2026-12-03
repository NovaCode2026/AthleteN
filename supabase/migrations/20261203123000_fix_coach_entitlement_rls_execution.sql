-- RLS expressions execute as the requesting role. Expose only a no-argument
-- helper bound to auth.uid(), never an arbitrary user-id entitlement lookup.
CREATE OR REPLACE FUNCTION private.current_user_has_coach_workspace()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT private.user_has_coach_workspace(auth.uid());
$function$;
GRANT USAGE ON SCHEMA private TO authenticated;
GRANT EXECUTE ON FUNCTION private.current_user_has_coach_workspace() TO authenticated;

DROP POLICY IF EXISTS training_groups_coach_entitlement_read ON public.training_groups;
CREATE POLICY training_groups_coach_entitlement_read
ON public.training_groups AS RESTRICTIVE
FOR SELECT TO authenticated
USING (
  coach_user_id IS DISTINCT FROM auth.uid()
  OR private.current_user_has_coach_workspace()
  OR (academy_id IS NOT NULL AND (
    EXISTS (SELECT 1 FROM public.academies a WHERE a.id=training_groups.academy_id AND a.owner_user_id=auth.uid())
    OR EXISTS (SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id=training_groups.academy_id AND m.user_id=auth.uid()
        AND m.role='academy_admin' AND m.status='active')
  ))
);

DROP POLICY IF EXISTS training_group_sessions_coach_entitlement_read ON public.training_group_sessions;
CREATE POLICY training_group_sessions_coach_entitlement_read
ON public.training_group_sessions AS RESTRICTIVE
FOR SELECT TO authenticated
USING (
  NOT EXISTS (SELECT 1 FROM public.training_groups g
    WHERE g.id=training_group_sessions.group_id AND g.coach_user_id=auth.uid())
  OR private.current_user_has_coach_workspace()
  OR EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id=training_group_sessions.group_id AND g.academy_id IS NOT NULL
      AND (
        EXISTS (SELECT 1 FROM public.academies a WHERE a.id=g.academy_id AND a.owner_user_id=auth.uid())
        OR EXISTS (SELECT 1 FROM public.academy_memberships m
          WHERE m.academy_id=g.academy_id AND m.user_id=auth.uid()
            AND m.role='academy_admin' AND m.status='active')
      )
  )
);
