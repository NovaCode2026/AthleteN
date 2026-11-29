-- Serialize manual and scheduled scans for the same account/source. The
-- existing cooldown check is retained for plan policy; this lease closes the
-- race where concurrent requests both pass that check before either scan saves.

CREATE TABLE IF NOT EXISTS public.tournament_scan_locks (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  source_url text NOT NULL CHECK (length(source_url) BETWEEN 1 AND 2048),
  claim_token uuid NOT NULL,
  lease_expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, source_url)
);

ALTER TABLE public.tournament_scan_locks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.tournament_scan_locks FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.tournament_scan_locks TO service_role;

CREATE OR REPLACE FUNCTION public.claim_tournament_scan_lock(
  p_user_id uuid,
  p_source_url text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_now timestamptz := pg_catalog.now();
  v_token uuid := gen_random_uuid();
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;
  IF p_user_id IS NULL
     OR p_source_url IS NULL
     OR length(p_source_url) NOT BETWEEN 1 AND 2048
     OR p_source_url !~ '^https?://' THEN
    RAISE EXCEPTION 'Invalid tournament scan lock details';
  END IF;

  DELETE FROM public.tournament_scan_locks
  WHERE lease_expires_at < v_now - interval '1 day';

  INSERT INTO public.tournament_scan_locks(
    user_id, source_url, claim_token, lease_expires_at, updated_at
  )
  VALUES(
    p_user_id, p_source_url, v_token, v_now + interval '2 minutes', v_now
  )
  ON CONFLICT (user_id, source_url)
  DO UPDATE SET
    claim_token = EXCLUDED.claim_token,
    lease_expires_at = EXCLUDED.lease_expires_at,
    updated_at = EXCLUDED.updated_at
  WHERE public.tournament_scan_locks.lease_expires_at <= v_now
  RETURNING claim_token INTO v_token;

  -- NULL means a different worker still owns an unexpired scan lease.
  RETURN v_token;
END;
$function$;

REVOKE ALL ON FUNCTION public.claim_tournament_scan_lock(uuid,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_tournament_scan_lock(uuid,text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.release_tournament_scan_lock(
  p_user_id uuid,
  p_source_url text,
  p_claim_token uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_deleted integer;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;
  IF p_user_id IS NULL OR p_source_url IS NULL OR p_claim_token IS NULL THEN
    RETURN false;
  END IF;

  DELETE FROM public.tournament_scan_locks
  WHERE user_id = p_user_id
    AND source_url = p_source_url
    AND claim_token = p_claim_token;
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  RETURN v_deleted = 1;
END;
$function$;

REVOKE ALL ON FUNCTION public.release_tournament_scan_lock(uuid,text,uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_tournament_scan_lock(uuid,text,uuid)
  TO service_role;

-- Bound table growth by removing expired leases opportunistically whenever a
-- new claim is attempted. A separate cron is not required for normal cleanup.
CREATE OR REPLACE FUNCTION public.cleanup_expired_tournament_scan_locks()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_deleted integer;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;
  DELETE FROM public.tournament_scan_locks
  WHERE lease_expires_at < pg_catalog.now() - interval '1 day';
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  RETURN v_deleted;
END;
$function$;

REVOKE ALL ON FUNCTION public.cleanup_expired_tournament_scan_locks()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_expired_tournament_scan_locks()
  TO service_role;
