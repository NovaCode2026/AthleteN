-- Throttle parent/guardian approval email sends per athlete. The claim and
-- cooldown update are atomic so parallel requests cannot send multiple emails
-- or invalidate each other's one-time approval links.

CREATE TABLE IF NOT EXISTS public.parent_approval_email_send_limits (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  claim_token uuid NOT NULL,
  next_allowed_at timestamptz NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.parent_approval_email_send_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.parent_approval_email_send_limits
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.parent_approval_email_send_limits
  TO service_role;

CREATE OR REPLACE FUNCTION public.claim_parent_approval_email_send(p_user_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_now timestamptz := pg_catalog.now();
  v_claim_token uuid;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'User ID is required';
  END IF;

  INSERT INTO public.parent_approval_email_send_limits(
    user_id, claim_token, next_allowed_at, updated_at
  )
  VALUES(
    p_user_id, gen_random_uuid(), v_now + interval '5 minutes', v_now
  )
  ON CONFLICT (user_id)
  DO UPDATE SET
    claim_token = EXCLUDED.claim_token,
    next_allowed_at = EXCLUDED.next_allowed_at,
    updated_at = EXCLUDED.updated_at
  WHERE public.parent_approval_email_send_limits.next_allowed_at <= v_now
  RETURNING claim_token INTO v_claim_token;

  RETURN v_claim_token;
END;
$function$;

REVOKE ALL ON FUNCTION public.claim_parent_approval_email_send(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_parent_approval_email_send(uuid)
  TO service_role;
