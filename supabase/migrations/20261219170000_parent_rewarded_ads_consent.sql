-- Step 1: collect a distinct parent/guardian decision for teen rewarded ads.
-- This does not enable ads; it records consent only. Live publisher approval remains separate.
ALTER TABLE public.age_verifications
  ADD COLUMN IF NOT EXISTS rewarded_ads_consent_status text NOT NULL DEFAULT 'not_requested',
  ADD COLUMN IF NOT EXISTS rewarded_ads_consent_at timestamptz,
  ADD COLUMN IF NOT EXISTS rewarded_ads_consent_version text;

ALTER TABLE public.age_verifications
  DROP CONSTRAINT IF EXISTS age_verifications_rewarded_ads_consent_status_check;

ALTER TABLE public.age_verifications
  ADD CONSTRAINT age_verifications_rewarded_ads_consent_status_check
  CHECK (rewarded_ads_consent_status IN ('not_requested', 'pending', 'approved', 'declined'));

-- The status RPC exposes only the non-secret consent state; token hashes remain server-only.
DROP FUNCTION IF EXISTS public.get_age_verification_status();

CREATE FUNCTION public.get_age_verification_status()
RETURNS TABLE(
  date_of_birth date,
  parent_email text,
  status text,
  token_expires_at timestamptz,
  approved_at timestamptz,
  rewarded_ads_consent_status text,
  rewarded_ads_consent_at timestamptz
)
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = ''
AS $$
  SELECT a.date_of_birth,
         a.parent_email,
         a.status,
         a.token_expires_at,
         a.approved_at,
         a.rewarded_ads_consent_status,
         a.rewarded_ads_consent_at
  FROM public.age_verifications AS a
  WHERE a.user_id = (SELECT auth.uid());
$$;

REVOKE ALL ON FUNCTION public.get_age_verification_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_age_verification_status() TO authenticated;
