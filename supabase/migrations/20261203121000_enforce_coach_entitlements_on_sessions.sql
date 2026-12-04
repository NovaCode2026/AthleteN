-- Enforce Coach entitlement on direct session writes and reads, not only dashboard UI.
CREATE OR REPLACE FUNCTION private.enforce_training_session_workspace()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_group record;
BEGIN
  IF v_uid IS NULL AND coalesce(auth.role(),'')='service_role' THEN
    RETURN COALESCE(NEW,OLD);
  END IF;
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;

  SELECT g.coach_user_id,g.academy_id,g.created_by
    INTO v_group
  FROM public.training_groups g
  WHERE g.id=COALESCE(NEW.group_id,OLD.group_id);
  IF NOT FOUND THEN RAISE EXCEPTION 'Training group not found'; END IF;

  IF v_group.coach_user_id=v_uid THEN
    IF NOT private.user_has_coach_workspace(v_uid) THEN
      RAISE EXCEPTION 'Active Coach plan or Academy-sponsored Coach seat required';
    END IF;
    RETURN COALESCE(NEW,OLD);
  END IF;

  IF v_group.academy_id IS NOT NULL AND (
    EXISTS (SELECT 1 FROM public.academies a WHERE a.id=v_group.academy_id AND a.owner_user_id=v_uid)
    OR EXISTS (SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id=v_group.academy_id AND m.user_id=v_uid
        AND m.role='academy_admin' AND m.status='active')
  ) THEN
    RETURN COALESCE(NEW,OLD);
  END IF;

  RAISE EXCEPTION 'Only the assigned Coach or Academy administrator can manage this session';
END;
$function$;
REVOKE ALL ON FUNCTION private.enforce_training_session_workspace() FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS training_session_workspace_guard ON public.training_group_sessions;
CREATE TRIGGER training_session_workspace_guard
BEFORE INSERT OR UPDATE OR DELETE ON public.training_group_sessions
FOR EACH ROW EXECUTE FUNCTION private.enforce_training_session_workspace();

DROP POLICY IF EXISTS training_groups_coach_entitlement_read ON public.training_groups;
CREATE POLICY training_groups_coach_entitlement_read
ON public.training_groups AS RESTRICTIVE
FOR SELECT TO authenticated
USING (
  coach_user_id IS DISTINCT FROM auth.uid()
  OR private.user_has_coach_workspace(auth.uid())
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
  NOT EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id=training_group_sessions.group_id AND g.coach_user_id=auth.uid()
  )
  OR private.user_has_coach_workspace(auth.uid())
  OR EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id=training_group_sessions.group_id
      AND g.academy_id IS NOT NULL
      AND (
        EXISTS (SELECT 1 FROM public.academies a WHERE a.id=g.academy_id AND a.owner_user_id=auth.uid())
        OR EXISTS (SELECT 1 FROM public.academy_memberships m
          WHERE m.academy_id=g.academy_id AND m.user_id=auth.uid()
            AND m.role='academy_admin' AND m.status='active')
      )
  )
);
