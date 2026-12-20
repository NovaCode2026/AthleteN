-- Run in isolated staging after the RLS init-plan operations script.
-- Confirms no public policy expression still evaluates auth.uid() without a scalar SELECT.
DO $assert$
DECLARE
  remaining integer;
BEGIN
  SELECT count(*) INTO remaining
  FROM pg_policies
  WHERE schemaname = 'public'
    AND regexp_replace(
      coalesce(qual, '') || ' ' || coalesce(with_check, ''),
      'select\s+auth\.uid\s*\(\)',
      '',
      'gi'
    ) ~* 'auth\.uid\s*\(';

  IF remaining <> 0 THEN
    RAISE EXCEPTION
      'Expected zero unwrapped auth.uid() policy expressions; found %.',
      remaining;
  END IF;
END
$assert$;
