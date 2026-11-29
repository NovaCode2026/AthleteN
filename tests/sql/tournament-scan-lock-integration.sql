\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS pgcrypto;

DO $$ BEGIN CREATE ROLE anon NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE service_role NOLOGIN BYPASSRLS; EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE SCHEMA IF NOT EXISTS auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE OR REPLACE FUNCTION auth.role()
RETURNS text
LANGUAGE sql
STABLE
AS $function$
  SELECT COALESCE(NULLIF(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '')
$function$;
GRANT USAGE ON SCHEMA auth TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.role() TO authenticated, service_role;

\ir ../../supabase/migrations/20261129155230_tournament_scan_single_flight_locks.sql

INSERT INTO auth.users(id) VALUES
 ('40000000-0000-0000-0000-000000000001'),
 ('40000000-0000-0000-0000-000000000002');

SET ROLE service_role;
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', false);

DO $claim$
DECLARE
  first_token uuid;
  duplicate_token uuid;
  second_source_token uuid;
  other_user_token uuid;
  released boolean;
BEGIN
  first_token := public.claim_tournament_scan_lock(
    '40000000-0000-0000-0000-000000000001',
    'https://example.org/taekwondo-open'
  );
  IF first_token IS NULL THEN
    RAISE EXCEPTION 'First worker could not claim the scan';
  END IF;

  duplicate_token := public.claim_tournament_scan_lock(
    '40000000-0000-0000-0000-000000000001',
    'https://example.org/taekwondo-open'
  );
  IF duplicate_token IS NOT NULL THEN
    RAISE EXCEPTION 'Concurrent duplicate scan was allowed while first lease was active';
  END IF;

  second_source_token := public.claim_tournament_scan_lock(
    '40000000-0000-0000-0000-000000000001',
    'https://example.org/other-open'
  );
  IF second_source_token IS NULL THEN
    RAISE EXCEPTION 'A different source for the same user was incorrectly blocked';
  END IF;

  other_user_token := public.claim_tournament_scan_lock(
    '40000000-0000-0000-0000-000000000002',
    'https://example.org/taekwondo-open'
  );
  IF other_user_token IS NULL THEN
    RAISE EXCEPTION 'A different user was incorrectly blocked for the same source';
  END IF;

  released := public.release_tournament_scan_lock(
    '40000000-0000-0000-0000-000000000001',
    'https://example.org/taekwondo-open',
    second_source_token
  );
  IF released THEN
    RAISE EXCEPTION 'A different source claim token released the first source lock';
  END IF;

  released := public.release_tournament_scan_lock(
    '40000000-0000-0000-0000-000000000001',
    'https://example.org/taekwondo-open',
    first_token
  );
  IF NOT released THEN
    RAISE EXCEPTION 'The owning scan worker could not release its lock';
  END IF;

  duplicate_token := public.claim_tournament_scan_lock(
    '40000000-0000-0000-0000-000000000001',
    'https://example.org/taekwondo-open'
  );
  IF duplicate_token IS NULL THEN
    RAISE EXCEPTION 'A released scan lock was not reusable';
  END IF;
END
$claim$;

RESET ROLE;
SELECT set_config('request.jwt.claims', '{"role":"authenticated"}', false);
SET ROLE authenticated;
DO $acl$
DECLARE blocked boolean := false;
BEGIN
  BEGIN
    PERFORM public.claim_tournament_scan_lock(
      '40000000-0000-0000-0000-000000000001',
      'https://example.org/taekwondo-open'
    );
  EXCEPTION WHEN insufficient_privilege THEN
    blocked := true;
  END;
  IF NOT blocked THEN
    RAISE EXCEPTION 'Authenticated user can claim a privileged tournament scan lock';
  END IF;

  blocked := false;
  BEGIN
    PERFORM 1 FROM public.tournament_scan_locks;
  EXCEPTION WHEN insufficient_privilege THEN
    blocked := true;
  END;
  IF NOT blocked THEN
    RAISE EXCEPTION 'Authenticated user can read the internal tournament scan lock table';
  END IF;
END
$acl$;
RESET ROLE;
