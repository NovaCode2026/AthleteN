-- Enforce the hourly rewarded-ad session cap atomically. The previous
-- count-then-insert endpoint check could be passed by concurrent requests.

CREATE OR REPLACE FUNCTION public.create_reward_ad_session(
  p_user_id uuid,
  p_custom_data_hash text,
  p_expires_at timestamptz
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_now timestamptz := pg_catalog.now();
  v_session_count integer;
  v_session_id uuid;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;

  IF p_user_id IS NULL
     OR p_custom_data_hash IS NULL
     OR p_custom_data_hash !~ '^[0-9a-f]{64}$'
     OR p_expires_at IS NULL
     OR p_expires_at <= v_now
     OR p_expires_at > v_now + interval '20 minutes' THEN
    RAISE EXCEPTION 'Invalid rewarded-ad session details';
  END IF;

  -- All session creators for one account serialize on the same transaction
  -- lock. Under READ COMMITTED the following count sees the previous commit.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_user_id::text, 741203)
  );

  SELECT count(*)::integer
    INTO v_session_count
  FROM public.reward_ad_sessions s
  WHERE s.user_id = p_user_id
    AND s.created_at >= v_now - interval '1 hour';

  IF v_session_count >= 5 THEN
    RETURN NULL;
  END IF;

  INSERT INTO public.reward_ad_sessions(
    user_id, provider, custom_data_hash, expires_at
  )
  VALUES (
    p_user_id, 'admob', p_custom_data_hash, p_expires_at
  )
  RETURNING id INTO v_session_id;

  RETURN v_session_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_reward_ad_session(uuid,text,timestamptz)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_reward_ad_session(uuid,text,timestamptz)
  TO service_role;
