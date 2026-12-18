-- Academy-controlled Coach onboarding and seat allocation.
CREATE TABLE IF NOT EXISTS public.academy_coach_join_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  academy_id uuid NOT NULL REFERENCES public.academies(id) ON DELETE CASCADE,
  coach_user_id uuid NOT NULL REFERENCES public.profiles(user_id) ON DELETE CASCADE,
  connection_code_id uuid NOT NULL REFERENCES public.connection_codes(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected','cancelled')),
  reviewed_by uuid REFERENCES public.profiles(user_id) ON DELETE SET NULL,
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS academy_coach_join_requests_one_pending
  ON public.academy_coach_join_requests(academy_id,coach_user_id) WHERE status='pending';
CREATE INDEX IF NOT EXISTS academy_coach_join_requests_academy_status_created
  ON public.academy_coach_join_requests(academy_id,status,created_at DESC);
ALTER TABLE public.academy_coach_join_requests ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS academy_coach_join_requests_read_participants ON public.academy_coach_join_requests;
CREATE POLICY academy_coach_join_requests_read_participants
  ON public.academy_coach_join_requests FOR SELECT TO authenticated
  USING (coach_user_id=auth.uid() OR private.user_is_approved_academy_admin(academy_id));
GRANT SELECT ON public.academy_coach_join_requests TO authenticated;

CREATE OR REPLACE FUNCTION public.connect_coach_to_academy_by_code(p_code text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_role text;
  v_code public.connection_codes%ROWTYPE;
  v_academy_name text;
  v_request_id uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT p.role INTO v_role FROM public.profiles p WHERE p.user_id=v_uid;
  IF v_role IS DISTINCT FROM 'coach' THEN RAISE EXCEPTION 'Only Coach accounts can request Academy membership'; END IF;
  IF NOT public.is_age_approved(v_uid) THEN RAISE EXCEPTION 'Account approval is required before joining an Academy'; END IF;
  IF p_code IS NULL OR length(btrim(p_code)) NOT BETWEEN 4 AND 30 THEN RAISE EXCEPTION 'A valid Academy connection code is required'; END IF;

  SELECT cc.* INTO v_code FROM public.connection_codes cc
  WHERE cc.active=true AND lower(btrim(cc.code))=lower(btrim(p_code))
    AND cc.owner_type='academy' AND cc.academy_id IS NOT NULL
  LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'Academy connection code not found'; END IF;
  IF NOT private.user_age_is_approved(v_code.owner_user_id) THEN
    RAISE EXCEPTION 'The account that issued this Academy code is not approved';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles ap JOIN public.academies a ON a.id=v_code.academy_id
    WHERE ap.user_id=v_code.owner_user_id AND ap.role='academy_admin'
      AND ap.academy_id=v_code.academy_id
      AND (a.owner_user_id=v_code.owner_user_id OR EXISTS (
        SELECT 1 FROM public.academy_memberships am
        WHERE am.academy_id=v_code.academy_id AND am.user_id=v_code.owner_user_id
          AND am.role='academy_admin' AND am.status='active'))
  ) THEN RAISE EXCEPTION 'This Academy connection code is no longer valid'; END IF;

  IF EXISTS (SELECT 1 FROM public.academy_coach_seats s
    WHERE s.academy_id=v_code.academy_id AND s.coach_user_id=v_uid AND s.status='active')
    AND EXISTS (SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id=v_code.academy_id AND m.user_id=v_uid
        AND m.role='coach' AND m.status='active') THEN
    SELECT a.name INTO v_academy_name FROM public.academies a WHERE a.id=v_code.academy_id;
    RETURN jsonb_build_object('status','already_connected','academy_id',v_code.academy_id,
      'academy_name',coalesce(v_academy_name,'Academy'));
  END IF;

  -- Legacy direct joins without an allocated seat are converted back to a pending request.
  UPDATE public.academy_memberships SET status='invited',updated_at=now()
  WHERE academy_id=v_code.academy_id AND user_id=v_uid AND role='coach' AND status='active';
  UPDATE public.profiles SET academy_id=NULL,academy=NULL,updated_at=now()
  WHERE user_id=v_uid AND academy_id=v_code.academy_id;

  SELECT a.name INTO v_academy_name FROM public.academies a WHERE a.id=v_code.academy_id;
  INSERT INTO public.academy_coach_join_requests(academy_id,coach_user_id,connection_code_id,status)
  VALUES(v_code.academy_id,v_uid,v_code.id,'pending')
  ON CONFLICT (academy_id,coach_user_id) WHERE status='pending'
  DO UPDATE SET connection_code_id=EXCLUDED.connection_code_id,updated_at=now()
  RETURNING id INTO v_request_id;

  INSERT INTO public.notifications(user_id,title,body,notification_type)
  SELECT DISTINCT m.user_id,'Coach connection request',
    'A Coach has requested to join '||coalesce(v_academy_name,'your Academy')||'. Review the request in Academy approvals.',
    'academy'
  FROM public.academy_memberships m
  WHERE m.academy_id=v_code.academy_id AND m.role='academy_admin' AND m.status='active'
  ON CONFLICT DO NOTHING;

  RETURN jsonb_build_object('status','pending','request_id',v_request_id,
    'academy_id',v_code.academy_id,'academy_name',coalesce(v_academy_name,'Academy'));
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_academy_coach_join_request(
  p_request_id uuid, p_status text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_uid uuid:=auth.uid();
  v_request public.academy_coach_join_requests%ROWTYPE;
  v_academy_name text;
  v_active_seats integer;
  v_seat_id uuid;
BEGIN
  IF v_uid IS NULL OR p_status NOT IN ('approved','rejected') THEN
    RAISE EXCEPTION 'Valid Academy approval action required';
  END IF;
  SELECT * INTO v_request FROM public.academy_coach_join_requests
  WHERE id=p_request_id AND status='pending' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Pending Coach request not found'; END IF;
  IF NOT private.user_is_approved_academy_admin(v_request.academy_id) THEN
    RAISE EXCEPTION 'Only an approved administrator of this Academy can review Coach requests';
  END IF;
  IF NOT private.user_age_is_approved(v_request.coach_user_id) THEN
    RAISE EXCEPTION 'Coach account approval is required before Academy activation';
  END IF;
  SELECT name INTO v_academy_name FROM public.academies WHERE id=v_request.academy_id;

  IF p_status='rejected' THEN
    UPDATE public.academy_coach_join_requests SET status='rejected',reviewed_by=v_uid,
      reviewed_at=now(),updated_at=now() WHERE id=p_request_id;
    INSERT INTO public.notifications(user_id,title,body,notification_type)
    VALUES(v_request.coach_user_id,'Academy request declined',
      'Your request to join '||coalesce(v_academy_name,'the Academy')||' was declined.','academy');
    RETURN jsonb_build_object('status','rejected');
  END IF;

  -- Serialize seat allocation per Academy to prevent two approvals taking the same last seat.
  PERFORM 1 FROM public.academies WHERE id=v_request.academy_id FOR UPDATE;
  SELECT count(*) INTO v_active_seats FROM public.academy_coach_seats
  WHERE academy_id=v_request.academy_id AND status='active';
  IF v_active_seats>=2 AND NOT EXISTS (
    SELECT 1 FROM public.academy_coach_seats
    WHERE academy_id=v_request.academy_id AND coach_user_id=v_request.coach_user_id AND status='active'
  ) THEN
    RAISE EXCEPTION 'No included Coach seats are available. Activate an additional seat before approving this Coach.';
  END IF;

  UPDATE public.academy_memberships SET status='left',updated_at=now()
  WHERE user_id=v_request.coach_user_id AND role='coach' AND status='active'
    AND academy_id<>v_request.academy_id;
  INSERT INTO public.academy_memberships(academy_id,user_id,role,status,joined_at)
  VALUES(v_request.academy_id,v_request.coach_user_id,'coach','active',now())
  ON CONFLICT(academy_id,user_id) DO UPDATE SET role='coach',status='active',
    joined_at=coalesce(public.academy_memberships.joined_at,now()),updated_at=now();

  INSERT INTO public.academy_coach_seats(academy_id,coach_user_id,seat_type,activation_fee,monthly_fee,status)
  VALUES(v_request.academy_id,v_request.coach_user_id,'included',0,0,'active')
  ON CONFLICT(academy_id,coach_user_id) DO UPDATE SET status='active',
    deactivated_at=NULL,updated_at=now()
  RETURNING id INTO v_seat_id;

  UPDATE public.profiles SET academy_id=v_request.academy_id,academy=coalesce(v_academy_name,academy),
    updated_at=now() WHERE user_id=v_request.coach_user_id;
  UPDATE public.academy_coach_join_requests SET status='approved',reviewed_by=v_uid,
    reviewed_at=now(),updated_at=now() WHERE id=p_request_id;

  INSERT INTO public.notifications(user_id,title,body,notification_type)
  VALUES(v_request.coach_user_id,'Academy connection approved',
    'Your request to join '||coalesce(v_academy_name,'the Academy')||' was approved. Your Coach seat is now active.','academy');
  RETURN jsonb_build_object('status','approved','seat_id',v_seat_id,'academy_id',v_request.academy_id);
END;
$function$;

REVOKE ALL ON FUNCTION public.connect_coach_to_academy_by_code(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.connect_coach_to_academy_by_code(text) TO authenticated;
REVOKE ALL ON FUNCTION public.review_academy_coach_join_request(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.review_academy_coach_join_request(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.academy_assign_athlete_coach(
  p_academy_id uuid, p_athlete_user_id uuid, p_coach_user_id uuid
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_link_id uuid;
  v_academy_name text;
  v_athlete_name text;
BEGIN
  IF auth.uid() IS NULL OR NOT private.user_is_approved_academy_admin(p_academy_id) THEN
    RAISE EXCEPTION 'Only an approved administrator of this Academy may assign athletes';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.academy_memberships m
    WHERE m.academy_id=p_academy_id AND m.user_id=p_athlete_user_id
      AND m.role='athlete' AND m.status='active'
  ) THEN RAISE EXCEPTION 'Athlete must be an active member of this Academy'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.academy_memberships m
    JOIN public.academy_coach_seats s
      ON s.academy_id=m.academy_id AND s.coach_user_id=m.user_id AND s.status='active'
    JOIN public.profiles p ON p.user_id=m.user_id AND p.role='coach'
    WHERE m.academy_id=p_academy_id AND m.user_id=p_coach_user_id
      AND m.role='coach' AND m.status='active'
  ) THEN RAISE EXCEPTION 'Target Coach must have an active Academy membership and seat'; END IF;
  IF NOT private.user_age_is_approved(p_athlete_user_id)
     OR NOT private.user_age_is_approved(p_coach_user_id) THEN
    RAISE EXCEPTION 'Athlete and Coach account approval is required';
  END IF;

  UPDATE public.coach_athlete_links SET status='ended',updated_at=now()
  WHERE academy_id=p_academy_id AND athlete_user_id=p_athlete_user_id
    AND status='active' AND coach_user_id<>p_coach_user_id;
  INSERT INTO public.coach_athlete_links(coach_user_id,athlete_user_id,academy_id,status)
  VALUES(p_coach_user_id,p_athlete_user_id,p_academy_id,'active')
  ON CONFLICT(coach_user_id,athlete_user_id,academy_id)
  DO UPDATE SET status='active',updated_at=now()
  RETURNING id INTO v_link_id;

  UPDATE public.profiles
  SET coach_user_id=p_coach_user_id,
      coach=(SELECT p.full_name FROM public.profiles p WHERE p.user_id=p_coach_user_id),
      updated_at=now()
  WHERE user_id=p_athlete_user_id AND academy_id=p_academy_id;

  SELECT name INTO v_academy_name FROM public.academies WHERE id=p_academy_id;
  SELECT full_name INTO v_athlete_name FROM public.profiles WHERE user_id=p_athlete_user_id;
  INSERT INTO public.notifications(user_id,title,body,notification_type)
  VALUES
    (p_coach_user_id,'Athlete assigned',''||coalesce(v_athlete_name,'An athlete')||' has been assigned to you at '||coalesce(v_academy_name,'your Academy')||'.','academy'),
    (p_athlete_user_id,'Coach assigned','Your Academy assigned you to a Coach.','academy');
  RETURN v_link_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_assign_athlete_coach(uuid,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.academy_assign_athlete_coach(uuid,uuid,uuid) TO authenticated;
