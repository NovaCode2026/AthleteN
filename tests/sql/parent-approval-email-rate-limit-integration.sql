\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS pgcrypto;

DO $$ BEGIN CREATE ROLE anon NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE service_role NOLOGIN BYPASSRLS; EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE SCHEMA IF NOT EXISTS auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE OR REPLACE FUNCTION auth.role()
RETURNS text
LANGUAGE sql STABLE
AS $function$
  SELECT COALESCE(NULLIF(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '')
$function$;
GRANT USAGE ON SCHEMA auth TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.role() TO authenticated, service_role;

\ir ../../supabase/migrations/20261129155240_parent_approval_email_send_rate_limit.sql

INSERT INTO auth.users(id) VALUES
 ('50000000-0000-0000-0000-000000000001'),
 ('50000000-0000-0000-0000-000000000002');

SET ROLE service_role;
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', false);

DO $rate_limit$
DECLARE
  first_claim uuid;
  second_claim uuid;
  other_user_claim uuid;
BEGIN
  first_claim := public.claim_parent_approval_email_send('50000000-0000-0000-0000-000000000001');
  IF first_claim IS NULL THEN
    RAISE EXCEPTION 'First parent approval email send was unexpectedly denied';
  END IF;

  second_claim := public.claim_parent_approval_email_send('50000000-0000-0000-0000-000000000001');
  IF second_claim IS NOT NULL THEN
    RAISE EXCEPTION 'A second parent approval email send bypassed the cooldown';
  END IF;

  other_user_claim := public.claim_parent_approval_email_send('50000000-0000-0000-0000-000000000002');
  IF other_user_claim IS NULL THEN
    RAISE EXCEPTION 'One athlete cooldown incorrectly blocked another athlete';
  END IF;
END
$rate_limit$;

RESET ROLE;
SELECT set_config('request.jwt.claims', '{"role":"authenticated"}', false);
SET ROLE authenticated;
DO $acl$
DECLARE blocked boolean := false;
BEGIN
  BEGIN
    PERFORM public.claim_parent_approval_email_send('50000000-0000-0000-0000-000000000001');
  EXCEPTION WHEN insufficient_privilege THEN
    blocked := true;
  END;
  IF NOT blocked THEN
    RAISE EXCEPTION 'Authenticated user can invoke the service-only parent email limiter';
  END IF;

  blocked := false;
  BEGIN
    PERFORM 1 FROM public.parent_approval_email_send_limits;
  EXCEPTION WHEN insufficient_privilege THEN
    blocked := true;
  END;
  IF NOT blocked THEN
    RAISE EXCEPTION 'Authenticated user can read parent approval email rate-limit state';
  END IF;
END
$acl$;
RESET ROLE;
