-- Coach workspace entitlements and Academy-owned training groups.
-- Keep existing group/session rows intact while allowing an Academy admin to own
-- a group before a Coach is assigned.

CREATE OR REPLACE FUNCTION private.user_has_coach_workspace(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.subscriptions s
    WHERE s.user_id = p_user_id
      AND s.plan_id = 'coach'
      AND s.status IN ('active','trialing')
      AND (s.current_period_end IS NULL OR s.current_period_end > now())
  ) OR EXISTS (
    SELECT 1
    FROM public.academy_memberships m
    JOIN public.academy_coach_seats cs
      ON cs.academy_id = m.academy_id
     AND cs.coach_user_id = m.user_id
     AND cs.status = 'active'
    JOIN public.academies a ON a.id = m.academy_id AND a.status = 'active'
    WHERE m.user_id = p_user_id
      AND m.role = 'coach'
      AND m.status = 'active'
  );
$function$;
REVOKE ALL ON FUNCTION private.user_has_coach_workspace(uuid) FROM PUBLIC, anon, authenticated, service_role;

ALTER TABLE public.training_groups
  ALTER COLUMN coach_user_id DROP NOT NULL,
  ADD COLUMN IF NOT EXISTS academy_id uuid REFERENCES public.academies(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL;

UPDATE public.training_groups g
SET created_by = COALESCE(g.created_by, g.coach_user_id),
    academy_id = COALESCE(g.academy_id, p.academy_id)
FROM public.profiles p
WHERE p.user_id = g.coach_user_id
  AND (g.created_by IS NULL OR g.academy_id IS NULL);

CREATE INDEX IF NOT EXISTS training_groups_academy_idx
  ON public.training_groups(academy_id, active);
CREATE INDEX IF NOT EXISTS training_groups_creator_idx
  ON public.training_groups(created_by);

CREATE OR REPLACE FUNCTION public.ensure_training_group_conversation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_conversation uuid;
  v_creator uuid := COALESCE(NEW.coach_user_id, NEW.created_by, auth.uid());
BEGIN
  IF v_creator IS NULL OR NOT private.user_age_is_approved(v_creator) THEN
    RAISE EXCEPTION 'The responsible Coach or Academy administrator must have account approval before creating a training-group chat';
  END IF;
  IF NEW.coach_user_id IS NOT NULL
     AND NOT private.user_age_is_approved(NEW.coach_user_id) THEN
    RAISE EXCEPTION 'Coach account approval is required before creating a training-group chat';
  END IF;

  NEW.created_by := COALESCE(NEW.created_by, v_creator);
  IF NEW.conversation_id IS NULL THEN
    INSERT INTO public.conversations(kind,name,created_by)
    VALUES('group',NEW.name,v_creator)
    RETURNING id INTO v_conversation;

    INSERT INTO public.conversation_members(conversation_id,user_id)
    VALUES(v_conversation,v_creator)
    ON CONFLICT DO NOTHING;

    IF NEW.coach_user_id IS NOT NULL THEN
      INSERT INTO public.conversation_members(conversation_id,user_id)
      VALUES(v_conversation,NEW.coach_user_id)
      ON CONFLICT DO NOTHING;
    END IF;

    INSERT INTO public.conversation_members(conversation_id,user_id)
    SELECT v_conversation,m.athlete_user_id
    FROM public.training_group_members m
    WHERE m.group_id=NEW.id AND m.status='active'
      AND private.user_age_is_approved(m.athlete_user_id)
    ON CONFLICT DO NOTHING;
    NEW.conversation_id := v_conversation;
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.ensure_training_group_conversation() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.sync_training_group_chat_member()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_conversation uuid; v_coach uuid; v_creator uuid;
BEGIN
  SELECT g.conversation_id,g.coach_user_id,g.created_by
    INTO v_conversation,v_coach,v_creator
  FROM public.training_groups g
  WHERE g.id=COALESCE(NEW.group_id,OLD.group_id);

  IF v_conversation IS NOT NULL AND TG_OP IN ('INSERT','UPDATE') AND NEW.status='active' THEN
    IF (v_coach IS NOT NULL AND NOT private.user_age_is_approved(v_coach))
       OR NOT private.user_age_is_approved(NEW.athlete_user_id) THEN
      RAISE EXCEPTION 'Responsible Coach and athlete account approval is required before joining a training-group chat';
    END IF;
    INSERT INTO public.conversation_members(conversation_id,user_id)
    VALUES(v_conversation,NEW.athlete_user_id) ON CONFLICT DO NOTHING;
  ELSIF v_conversation IS NOT NULL AND TG_OP='UPDATE' AND NEW.status<>'active' THEN
    DELETE FROM public.conversation_members
    WHERE conversation_id=v_conversation AND user_id=NEW.athlete_user_id
      AND user_id IS DISTINCT FROM COALESCE(v_coach,v_creator);
  ELSIF v_conversation IS NOT NULL AND TG_OP='DELETE' THEN
    DELETE FROM public.conversation_members
    WHERE conversation_id=v_conversation AND user_id=OLD.athlete_user_id
      AND user_id IS DISTINCT FROM COALESCE(v_coach,v_creator);
  END IF;
  RETURN COALESCE(NEW,OLD);
END;
$function$;
REVOKE ALL ON FUNCTION public.sync_training_group_chat_member() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.academy_create_training_group(
  p_name text,p_focus text,p_recurrence_days text[],p_start_time time,
  p_duration_minutes integer,p_coach_user_id uuid,p_athlete_ids uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_academy uuid;
  v_group uuid;
  v_day text;
  v_date date;
  v_i integer;
  v_day_num integer;
  v_athlete uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_uid) THEN
    RAISE EXCEPTION 'Account approval is required before creating training groups';
  END IF;
  IF p_name IS NULL OR length(trim(p_name)) NOT BETWEEN 2 AND 100 THEN
    RAISE EXCEPTION 'Group name must be between 2 and 100 characters';
  END IF;
  IF p_duration_minutes IS NULL OR p_duration_minutes NOT BETWEEN 15 AND 360 THEN
    RAISE EXCEPTION 'Duration must be between 15 and 360 minutes';
  END IF;

  SELECT p.academy_id INTO v_academy
  FROM public.profiles p WHERE p.user_id=v_uid AND p.role='academy_admin';
  IF v_academy IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.academies a
    WHERE a.id=v_academy AND a.status='active'
      AND (a.owner_user_id=v_uid OR EXISTS (
        SELECT 1 FROM public.academy_memberships am
        WHERE am.academy_id=v_academy AND am.user_id=v_uid
          AND am.role='academy_admin' AND am.status='active'
      ))
  ) THEN RAISE EXCEPTION 'Active academy administrator access required'; END IF;

  IF p_coach_user_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.academy_memberships am
      WHERE am.academy_id=v_academy AND am.user_id=p_coach_user_id
        AND am.role='coach' AND am.status='active'
    ) THEN RAISE EXCEPTION 'Coach is not an active member of this academy'; END IF;
    IF NOT private.user_age_is_approved(p_coach_user_id) THEN
      RAISE EXCEPTION 'Coach account approval is required before assigning this Coach';
    END IF;
  END IF;

  FOREACH v_athlete IN ARRAY COALESCE(p_athlete_ids,'{}') LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.academy_memberships am
      WHERE am.academy_id=v_academy AND am.user_id=v_athlete
        AND am.role='athlete' AND am.status='active'
    ) THEN RAISE EXCEPTION 'Every selected athlete must be an active academy member'; END IF;
    IF NOT private.user_age_is_approved(v_athlete) THEN
      RAISE EXCEPTION 'Every selected athlete must have account approval before joining a training group';
    END IF;
  END LOOP;

  INSERT INTO public.training_groups(
    coach_user_id,academy_id,created_by,name,focus_area,recurrence_days,start_time,duration_minutes
  ) VALUES(
    p_coach_user_id,v_academy,v_uid,trim(p_name),nullif(trim(p_focus),''),
    COALESCE(p_recurrence_days,'{}'),p_start_time,p_duration_minutes
  ) RETURNING id INTO v_group;

  FOREACH v_athlete IN ARRAY COALESCE(p_athlete_ids,'{}') LOOP
    INSERT INTO public.training_group_members(group_id,athlete_user_id)
    VALUES(v_group,v_athlete) ON CONFLICT DO NOTHING;
  END LOOP;

  FOREACH v_day IN ARRAY COALESCE(p_recurrence_days,'{}') LOOP
    v_day_num := CASE lower(v_day)
      WHEN 'sun' THEN 0 WHEN 'mon' THEN 1 WHEN 'tue' THEN 2
      WHEN 'wed' THEN 3 WHEN 'thu' THEN 4 WHEN 'fri' THEN 5
      WHEN 'sat' THEN 6 ELSE NULL END;
    IF v_day_num IS NOT NULL THEN
      FOR v_i IN 0..55 LOOP
        v_date := current_date + v_i;
        IF extract(dow FROM v_date)::integer=v_day_num THEN
          INSERT INTO public.training_group_sessions(
            group_id,session_date,start_time,title,status,training_type
          ) VALUES(v_group,v_date,p_start_time,trim(p_name),'scheduled','regular');
        END IF;
      END LOOP;
    END IF;
  END LOOP;
  RETURN v_group;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_create_training_group(text,text,text[],time,integer,uuid,uuid[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.academy_create_training_group(text,text,text[],time,integer,uuid,uuid[]) TO authenticated;

-- Prevent direct Coach-owned group creation by accounts without an active
-- Coach subscription or sponsored Academy seat. Academy admin RPCs remain allowed.
CREATE OR REPLACE FUNCTION private.enforce_training_group_workspace()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF TG_OP='DELETE' THEN
    IF OLD.coach_user_id=v_uid AND NOT private.user_has_coach_workspace(v_uid) THEN
      RAISE EXCEPTION 'Active Coach plan or Academy-sponsored Coach seat required';
    END IF;
    RETURN OLD;
  END IF;
  IF NEW.coach_user_id=v_uid AND NEW.academy_id IS NULL
     AND NOT private.user_has_coach_workspace(v_uid) THEN
    RAISE EXCEPTION 'Active Coach plan or Academy-sponsored Coach seat required';
  END IF;
  IF NEW.academy_id IS NOT NULL AND NOT (
    EXISTS (SELECT 1 FROM public.academies a WHERE a.id=NEW.academy_id AND a.owner_user_id=v_uid)
    OR EXISTS (SELECT 1 FROM public.academy_memberships m WHERE m.academy_id=NEW.academy_id AND m.user_id=v_uid AND m.role='academy_admin' AND m.status='active')
  ) AND NEW.coach_user_id=v_uid THEN
    RAISE EXCEPTION 'Academy administrator permission required';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.enforce_training_group_workspace() FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS training_group_workspace_guard ON public.training_groups;
CREATE TRIGGER training_group_workspace_guard
BEFORE INSERT OR UPDATE OR DELETE ON public.training_groups
FOR EACH ROW EXECUTE FUNCTION private.enforce_training_group_workspace();

-- Academy administrators may cancel all sessions for their Academy. Coaches
-- remain limited to their own assigned groups. Notifications are inserted in
-- the same transaction as cancellation and feed the existing push pipeline.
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
          OR EXISTS (SELECT 1 FROM public.academy_memberships am WHERE am.academy_id=g.academy_id AND am.user_id=v_user AND am.role='academy_admin' AND am.status='active')
        ))
      )
    RETURNING s.id,s.group_id,s.session_date,s.title,g.academy_id,g.coach_user_id
  ), notices AS (
    INSERT INTO public.notifications(user_id,title,body,notification_type,training_group_session_id)
    SELECT DISTINCT m.athlete_user_id,
      'Training session cancelled',
      COALESCE(c.title,'Training session')||' on '||to_char(c.session_date,'DD-MM-YYYY')||' was cancelled. '||COALESCE(NULLIF(trim(p_reason),''),''),
      'training',
      c.id
    FROM cancelled c
    JOIN public.training_group_members m ON m.group_id=c.group_id AND m.status='active'
    ON CONFLICT DO NOTHING
    RETURNING id
  )
  SELECT count(*) INTO v_count FROM cancelled;
  RETURN v_count;
END;
$function$;
REVOKE ALL ON FUNCTION public.cancel_coach_training_date(date,uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.cancel_coach_training_date(date,uuid,text) TO authenticated;
