-- Notify every affected participant: group athletes, assigned Coach and Academy admins.
CREATE OR REPLACE FUNCTION public.cancel_coach_training_date(
  p_date date,p_group_id uuid DEFAULT NULL,p_reason text DEFAULT 'Academy holiday'
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_user uuid:=auth.uid(); v_count integer;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_user) THEN
    RAISE EXCEPTION 'Account approval is required before managing training sessions';
  END IF;
  IF p_date IS NULL THEN RAISE EXCEPTION 'Training date is required'; END IF;

  WITH cancelled AS (
    UPDATE public.training_group_sessions s
    SET status='cancelled',notes=NULLIF(trim(p_reason),''),updated_at=now()
    FROM public.training_groups g
    WHERE s.group_id=g.id AND s.session_date=p_date AND s.status<>'cancelled'
      AND (p_group_id IS NULL OR s.group_id=p_group_id)
      AND (
        g.coach_user_id=v_user
        OR (g.academy_id IS NOT NULL AND (
          EXISTS (SELECT 1 FROM public.academies a WHERE a.id=g.academy_id AND a.owner_user_id=v_user)
          OR EXISTS (SELECT 1 FROM public.academy_memberships am
            WHERE am.academy_id=g.academy_id AND am.user_id=v_user
              AND am.role='academy_admin' AND am.status='active')
        ))
      )
    RETURNING s.id,s.group_id,s.session_date,s.title,g.academy_id,g.coach_user_id
  ), recipients AS (
    SELECT c.id AS session_id,c.group_id,c.session_date,c.title,m.athlete_user_id AS user_id
    FROM cancelled c JOIN public.training_group_members m
      ON m.group_id=c.group_id AND m.status='active'
    UNION
    SELECT c.id,c.group_id,c.session_date,c.title,c.coach_user_id
    FROM cancelled c WHERE c.coach_user_id IS NOT NULL
    UNION
    SELECT c.id,c.group_id,c.session_date,c.title,am.user_id
    FROM cancelled c JOIN public.academy_memberships am
      ON am.academy_id=c.academy_id AND am.role='academy_admin' AND am.status='active'
  ), notices AS (
    INSERT INTO public.notifications(user_id,title,body,notification_type,training_group_session_id)
    SELECT DISTINCT r.user_id,
      'Training session cancelled',
      COALESCE(r.title,'Training session')||' on '||to_char(r.session_date,'DD-MM-YYYY')
        ||' was cancelled. '||COALESCE(NULLIF(trim(p_reason),''),''),
      'training',r.session_id
    FROM recipients r
    WHERE r.user_id IS NOT NULL AND r.user_id<>v_user
    ON CONFLICT DO NOTHING
    RETURNING id
  )
  SELECT count(*) INTO v_count FROM cancelled;
  RETURN v_count;
END;
$function$;
REVOKE ALL ON FUNCTION public.cancel_coach_training_date(date,uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.cancel_coach_training_date(date,uuid,text) TO authenticated;
