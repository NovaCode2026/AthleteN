\set ON_ERROR_STOP on
-- Anonymous clients lose every mutation privilege, including TRUNCATE.
DO $$
BEGIN
  IF has_table_privilege('anon','public.tournaments','INSERT')
     OR has_table_privilege('anon','public.tournaments','UPDATE')
     OR has_table_privilege('anon','public.tournaments','DELETE')
     OR has_table_privilege('anon','public.tournaments','TRUNCATE')
     OR has_table_privilege('anon','public.tournaments','REFERENCES')
     OR has_table_privilege('anon','public.tournaments','TRIGGER') THEN
    RAISE EXCEPTION 'anon still has a public-table mutation privilege';
  END IF;
END $$;

-- Active Coach sees their active Academy athlete; revoked membership with a
-- stale profile academy_id does not grant access.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
DO $$ BEGIN
  IF (SELECT count(*) FROM public.tournaments) <> 1 THEN
    RAISE EXCEPTION 'active Coach cannot see active Academy athlete tournament';
  END IF;
END $$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','44444444-4444-4444-4444-444444444444',false);
DO $$ BEGIN
  IF (SELECT count(*) FROM public.tournaments) <> 0 THEN
    RAISE EXCEPTION 'revoked Coach retained tournament access through stale profile pointer';
  END IF;
END $$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
DO $$ BEGIN
  IF (SELECT count(*) FROM public.tournaments) <> 1 THEN
    RAISE EXCEPTION 'Academy owner cannot see active member tournament';
  END IF;
END $$;
RESET ROLE;
