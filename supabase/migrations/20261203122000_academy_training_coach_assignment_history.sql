-- Preserve every Coach assignment change for Academy-owned training groups.
CREATE TABLE IF NOT EXISTS public.training_group_coach_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  group_id uuid NOT NULL REFERENCES public.training_groups(id) ON DELETE CASCADE,
  coach_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  assigned_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  assigned_at timestamptz NOT NULL DEFAULT now(),
  ended_at timestamptz,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','ended'))
);
CREATE UNIQUE INDEX IF NOT EXISTS training_group_one_active_coach_assignment
  ON public.training_group_coach_assignments(group_id) WHERE status='active';
CREATE INDEX IF NOT EXISTS training_group_assignment_history_idx
  ON public.training_group_coach_assignments(group_id,assigned_at DESC);
ALTER TABLE public.training_group_coach_assignments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.training_group_coach_assignments FROM anon;
GRANT SELECT ON public.training_group_coach_assignments TO authenticated;
DROP POLICY IF EXISTS training_group_assignment_history_read ON public.training_group_coach_assignments;
CREATE POLICY training_group_assignment_history_read
ON public.training_group_coach_assignments FOR SELECT TO authenticated
USING (
  EXISTS (SELECT 1 FROM public.training_groups g WHERE g.id=group_id AND (
    g.coach_user_id=auth.uid()
    OR g.created_by=auth.uid()
    OR (g.academy_id IS NOT NULL AND (
      EXISTS (SELECT 1 FROM public.academies a WHERE a.id=g.academy_id AND a.owner_user_id=auth.uid())
      OR EXISTS (SELECT 1 FROM public.academy_memberships m WHERE m.academy_id=g.academy_id AND m.user_id=auth.uid() AND m.role IN ('coach','academy_admin') AND m.status='active')
    ))
  ))
);

INSERT INTO public.training_group_coach_assignments(group_id,coach_user_id,assigned_by,assigned_at,status)
SELECT g.id,g.coach_user_id,COALESCE(g.created_by,g.coach_user_id),g.created_at,'active'
FROM public.training_groups g
WHERE g.coach_user_id IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.training_group_coach_assignments a WHERE a.group_id=g.id AND a.status='active');

CREATE OR REPLACE FUNCTION public.academy_assign_training_group_coach(
  p_group_id uuid,p_coach_user_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_uid uuid:=auth.uid();
  v_group public.training_groups%ROWTYPE;
  v_old uuid;
  v_assignment uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_uid) THEN RAISE EXCEPTION 'Account approval is required before managing training groups'; END IF;
  SELECT * INTO v_group FROM public.training_groups WHERE id=p_group_id FOR UPDATE;
  IF NOT FOUND OR v_group.academy_id IS NULL THEN RAISE EXCEPTION 'Academy training group not found'; END IF;
  IF NOT (
    EXISTS (SELECT 1 FROM public.academies a WHERE a.id=v_group.academy_id AND a.owner_user_id=v_uid)
    OR EXISTS (SELECT 1 FROM public.academy_memberships m WHERE m.academy_id=v_group.academy_id AND m.user_id=v_uid AND m.role='academy_admin' AND m.status='active')
  ) THEN RAISE EXCEPTION 'Academy administrator permission required'; END IF;

  IF p_coach_user_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.academy_memberships m
      JOIN public.academy_coach_seats s ON s.academy_id=m.academy_id AND s.coach_user_id=m.user_id AND s.status='active'
      WHERE m.academy_id=v_group.academy_id AND m.user_id=p_coach_user_id
        AND m.role='coach' AND m.status='active'
    ) THEN RAISE EXCEPTION 'Assign only a Coach with an active Academy-sponsored seat'; END IF;
    IF NOT private.user_age_is_approved(p_coach_user_id) THEN RAISE EXCEPTION 'Coach account approval is required before assignment'; END IF;
  END IF;

  v_old:=v_group.coach_user_id;
  IF v_old IS NOT DISTINCT FROM p_coach_user_id THEN RETURN NULL; END IF;

  UPDATE public.training_group_coach_assignments
  SET status='ended',ended_at=now()
  WHERE group_id=p_group_id AND status='active';

  UPDATE public.training_groups
  SET coach_user_id=p_coach_user_id,updated_at=now()
  WHERE id=p_group_id;

  IF p_coach_user_id IS NOT NULL THEN
    INSERT INTO public.training_group_coach_assignments(group_id,coach_user_id,assigned_by)
    VALUES(p_group_id,p_coach_user_id,v_uid)
    RETURNING id INTO v_assignment;
    IF v_group.conversation_id IS NOT NULL THEN
      INSERT INTO public.conversation_members(conversation_id,user_id)
      VALUES(v_group.conversation_id,p_coach_user_id) ON CONFLICT DO NOTHING;
    END IF;
  END IF;

  IF v_old IS NOT NULL AND v_group.conversation_id IS NOT NULL
     AND v_old IS DISTINCT FROM v_group.created_by THEN
    DELETE FROM public.conversation_members
    WHERE conversation_id=v_group.conversation_id AND user_id=v_old;
  END IF;

  INSERT INTO public.notifications(user_id,title,body,notification_type)
  SELECT DISTINCT m.athlete_user_id,'Training Coach updated',
    'The Coach assignment for '||v_group.name||' has changed. Check your training schedule.',
    'training'
  FROM public.training_group_members m
  WHERE m.group_id=p_group_id AND m.status='active';

  IF p_coach_user_id IS NOT NULL THEN
    INSERT INTO public.notifications(user_id,title,body,notification_type)
    VALUES(p_coach_user_id,'Training group assigned','You have been assigned to '||v_group.name||'.','training');
  END IF;
  RETURN v_assignment;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_assign_training_group_coach(uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.academy_assign_training_group_coach(uuid,uuid) TO authenticated;
