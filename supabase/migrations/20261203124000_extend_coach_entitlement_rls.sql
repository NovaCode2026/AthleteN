-- Apply the Coach entitlement boundary to related roster and attendance data.
DROP POLICY IF EXISTS training_group_members_coach_entitlement_guard ON public.training_group_members;
CREATE POLICY training_group_members_coach_entitlement_guard
ON public.training_group_members AS RESTRICTIVE
FOR ALL TO authenticated
USING (
  NOT EXISTS (SELECT 1 FROM public.training_groups g
    WHERE g.id=training_group_members.group_id AND g.coach_user_id=auth.uid())
  OR private.current_user_has_coach_workspace()
  OR EXISTS (SELECT 1 FROM public.training_groups g
    WHERE g.id=training_group_members.group_id AND g.academy_id IS NOT NULL
      AND (EXISTS (SELECT 1 FROM public.academies a WHERE a.id=g.academy_id AND a.owner_user_id=auth.uid())
        OR EXISTS (SELECT 1 FROM public.academy_memberships m
          WHERE m.academy_id=g.academy_id AND m.user_id=auth.uid()
            AND m.role='academy_admin' AND m.status='active')))
)
WITH CHECK (
  NOT EXISTS (SELECT 1 FROM public.training_groups g
    WHERE g.id=training_group_members.group_id AND g.coach_user_id=auth.uid())
  OR private.current_user_has_coach_workspace()
  OR EXISTS (SELECT 1 FROM public.training_groups g
    WHERE g.id=training_group_members.group_id AND g.academy_id IS NOT NULL
      AND (EXISTS (SELECT 1 FROM public.academies a WHERE a.id=g.academy_id AND a.owner_user_id=auth.uid())
        OR EXISTS (SELECT 1 FROM public.academy_memberships m
          WHERE m.academy_id=g.academy_id AND m.user_id=auth.uid()
            AND m.role='academy_admin' AND m.status='active')))
);

DROP POLICY IF EXISTS training_group_attendance_coach_entitlement_guard ON public.training_group_attendance;
CREATE POLICY training_group_attendance_coach_entitlement_guard
ON public.training_group_attendance AS RESTRICTIVE
FOR ALL TO authenticated
USING (
  NOT EXISTS (SELECT 1 FROM public.training_group_sessions s
    JOIN public.training_groups g ON g.id=s.group_id
    WHERE s.id=training_group_attendance.session_id AND g.coach_user_id=auth.uid())
  OR private.current_user_has_coach_workspace()
  OR EXISTS (SELECT 1 FROM public.training_group_sessions s
    JOIN public.training_groups g ON g.id=s.group_id
    WHERE s.id=training_group_attendance.session_id AND g.academy_id IS NOT NULL
      AND (EXISTS (SELECT 1 FROM public.academies a WHERE a.id=g.academy_id AND a.owner_user_id=auth.uid())
        OR EXISTS (SELECT 1 FROM public.academy_memberships m
          WHERE m.academy_id=g.academy_id AND m.user_id=auth.uid()
            AND m.role='academy_admin' AND m.status='active')))
)
WITH CHECK (
  NOT EXISTS (SELECT 1 FROM public.training_group_sessions s
    JOIN public.training_groups g ON g.id=s.group_id
    WHERE s.id=training_group_attendance.session_id AND g.coach_user_id=auth.uid())
  OR private.current_user_has_coach_workspace()
  OR EXISTS (SELECT 1 FROM public.training_group_sessions s
    JOIN public.training_groups g ON g.id=s.group_id
    WHERE s.id=training_group_attendance.session_id AND g.academy_id IS NOT NULL
      AND (EXISTS (SELECT 1 FROM public.academies a WHERE a.id=g.academy_id AND a.owner_user_id=auth.uid())
        OR EXISTS (SELECT 1 FROM public.academy_memberships m
          WHERE m.academy_id=g.academy_id AND m.user_id=auth.uid()
            AND m.role='academy_admin' AND m.status='active')))
);

DROP POLICY IF EXISTS coach_athlete_links_coach_entitlement_guard ON public.coach_athlete_links;
CREATE POLICY coach_athlete_links_coach_entitlement_guard
ON public.coach_athlete_links AS RESTRICTIVE
FOR ALL TO authenticated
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
