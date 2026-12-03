-- Close remaining direct Coach-owned write/read paths after subscription or
-- sponsored-seat access is revoked. Academy administrators retain oversight.
DROP POLICY IF EXISTS academy_coach_attendance_entitlement_restrictive ON public.academy_coach_attendance;
CREATE POLICY academy_coach_attendance_entitlement_restrictive
ON public.academy_coach_attendance AS RESTRICTIVE FOR ALL TO authenticated
USING (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR private.user_is_academy_admin(academy_id)
)
WITH CHECK (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR private.user_is_academy_admin(academy_id)
);

DROP POLICY IF EXISTS academy_coach_availability_entitlement_restrictive ON public.academy_coach_availability;
CREATE POLICY academy_coach_availability_entitlement_restrictive
ON public.academy_coach_availability AS RESTRICTIVE FOR ALL TO authenticated
USING (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR private.user_is_academy_admin(academy_id)
)
WITH CHECK (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR private.user_is_academy_admin(academy_id)
);

DROP POLICY IF EXISTS training_plans_coach_entitlement_restrictive ON public.training_plans;
CREATE POLICY training_plans_coach_entitlement_restrictive
ON public.training_plans AS RESTRICTIVE FOR ALL TO authenticated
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

DROP POLICY IF EXISTS training_group_coach_assignments_entitlement_restrictive ON public.training_group_coach_assignments;
CREATE POLICY training_group_coach_assignments_entitlement_restrictive
ON public.training_group_coach_assignments AS RESTRICTIVE FOR ALL TO authenticated
USING (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR EXISTS (
  SELECT 1 FROM public.training_groups g
  WHERE g.id=group_id AND g.academy_id IS NOT NULL
    AND private.user_is_academy_admin(g.academy_id)
 )
)
WITH CHECK (
 coach_user_id IS DISTINCT FROM auth.uid()
 OR private.current_user_has_coach_workspace()
 OR EXISTS (
  SELECT 1 FROM public.training_groups g
  WHERE g.id=group_id AND g.academy_id IS NOT NULL
    AND private.user_is_academy_admin(g.academy_id)
 )
);
