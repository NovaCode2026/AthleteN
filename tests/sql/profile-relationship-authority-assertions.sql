\set ON_ERROR_STOP on

-- A profile Academy pointer alone must never grant connected-team access.
INSERT INTO public.academies(id,owner_user_id,name,status)
VALUES (
  '10000000-0000-0000-0000-000000000010',
  '00000000-0000-0000-0000-000000000005',
  'Relationship Authority Test Academy',
  'active'
);

INSERT INTO public.academy_memberships(academy_id,user_id,role,status)
VALUES
  ('10000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000004','coach','active'),
  ('10000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000005','academy_admin','active');

-- Ordinary account updates cannot forge either relationship pointer.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',false);
DO $client_write_guard$
DECLARE
  academy_blocked boolean := false;
  coach_blocked boolean := false;
BEGIN
  BEGIN
    UPDATE public.profiles
       SET academy_id='10000000-0000-0000-0000-000000000010'
     WHERE user_id=auth.uid();
  EXCEPTION WHEN insufficient_privilege THEN
    academy_blocked := true;
  END;
  IF NOT academy_blocked THEN
    RAISE EXCEPTION 'Authenticated athlete could rewrite profiles.academy_id';
  END IF;

  BEGIN
    UPDATE public.profiles
       SET coach_user_id='00000000-0000-0000-0000-000000000004'
     WHERE user_id=auth.uid();
  EXCEPTION WHEN insufficient_privilege THEN
    coach_blocked := true;
  END;
  IF NOT coach_blocked THEN
    RAISE EXCEPTION 'Authenticated athlete could rewrite profiles.coach_user_id';
  END IF;
END
$client_write_guard$;
RESET ROLE;

-- Simulate a legacy/corrupted profile pointer written by a trusted migration.
-- The authorization helper must still deny access without an active athlete
-- membership, even though the Coach and Academy owner have active roles.
RESET ROLE;
SET ROLE postgres;
UPDATE public.profiles
   SET academy_id='10000000-0000-0000-0000-000000000010'
 WHERE user_id='00000000-0000-0000-0000-000000000006';

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
DO $coach_without_membership$
DECLARE visible_count integer;
BEGIN
  IF public.can_view_athlete('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Coach gained Academy athlete access from profiles.academy_id alone';
  END IF;
  IF private.user_can_manage_athlete('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Coach gained athlete management access from profiles.academy_id alone';
  END IF;
  SELECT count(*) INTO visible_count FROM public.hydration_logs
   WHERE user_id='00000000-0000-0000-0000-000000000006';
  IF visible_count <> 0 THEN
    RAISE EXCEPTION 'Coach read Academy athlete hydration without active athlete membership';
  END IF;
END
$coach_without_membership$;

RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
DO $owner_without_membership$
BEGIN
  IF public.can_view_athlete('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Academy owner gained athlete access without active athlete membership';
  END IF;
END
$owner_without_membership$;
RESET ROLE;

-- Once an actual active athlete membership exists, the correct Academy Coach
-- and owner regain access. Removing that membership immediately revokes it.
SET ROLE postgres;
INSERT INTO public.academy_memberships(academy_id,user_id,role,status)
VALUES (
  '10000000-0000-0000-0000-000000000010',
  '00000000-0000-0000-0000-000000000006',
  'athlete',
  'active'
);

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
DO $coach_with_membership$
DECLARE visible_count integer;
BEGIN
  IF NOT public.can_view_athlete('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Active Academy Coach could not view an active Academy athlete';
  END IF;
  IF NOT private.user_can_manage_athlete('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Active Academy Coach could not manage an active Academy athlete';
  END IF;
  SELECT count(*) INTO visible_count FROM public.hydration_logs
   WHERE user_id='00000000-0000-0000-0000-000000000006';
  IF visible_count <> 1 THEN
    RAISE EXCEPTION 'Active Academy Coach could not read authorized athlete hydration';
  END IF;
END
$coach_with_membership$;

RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
DO $owner_with_membership$
BEGIN
  IF NOT public.can_view_athlete('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Academy owner could not view an active Academy athlete';
  END IF;
END
$owner_with_membership$;
RESET ROLE;

SET ROLE postgres;
UPDATE public.academy_memberships
   SET status='suspended'
 WHERE academy_id='10000000-0000-0000-0000-000000000010'
   AND user_id='00000000-0000-0000-0000-000000000006'
   AND role='athlete';

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
DO $membership_revocation$
BEGIN
  IF public.can_view_athlete('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Suspended Academy athlete membership retained Coach data access';
  END IF;
  IF private.user_can_manage_athlete('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Suspended Academy athlete membership retained Coach management access';
  END IF;
END
$membership_revocation$;
RESET ROLE;
SET ROLE postgres;
