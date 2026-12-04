\set ON_ERROR_STOP on

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000013',false);
DO $academy_schedule$
DECLARE
  v_group uuid;
  v_session_count integer;
BEGIN
  v_group := public.academy_create_training_group(
    'Academy Kyorugi Schedule','Kyorugi',ARRAY['Mon','Wed','Fri']::text[],
    '17:00',90,'00000000-0000-0000-0000-000000000012'::uuid,
    ARRAY['00000000-0000-0000-0000-000000000011']::uuid[]
  );

  IF NOT EXISTS (
    SELECT 1 FROM public.training_groups
    WHERE id=v_group
      AND academy_id='10000000-0000-0000-0000-000000000001'
      AND coach_user_id='00000000-0000-0000-0000-000000000012'
  ) THEN
    RAISE EXCEPTION 'Academy-created group was not recorded as Academy-owned';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.coach_athlete_links
    WHERE coach_user_id='00000000-0000-0000-0000-000000000012'
      AND athlete_user_id='00000000-0000-0000-0000-000000000011'
      AND academy_id='10000000-0000-0000-0000-000000000001'
      AND status='active'
  ) THEN
    RAISE EXCEPTION 'Academy group creation did not establish the canonical Coach-Athlete link';
  END IF;

  IF (SELECT coach_user_id FROM public.profiles WHERE user_id='00000000-0000-0000-0000-000000000011')
      IS DISTINCT FROM '00000000-0000-0000-0000-000000000012'::uuid THEN
    RAISE EXCEPTION 'Athlete profile coach pointer did not follow the Academy assignment';
  END IF;

  SELECT count(*) INTO v_session_count
  FROM public.training_group_sessions
  WHERE group_id=v_group AND status='scheduled';
  IF v_session_count=0 THEN
    RAISE EXCEPTION 'Academy weekly training dates were not generated';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.training_group_members
    WHERE group_id=v_group
      AND athlete_user_id='00000000-0000-0000-0000-000000000011'
      AND status='active'
  ) THEN
    RAISE EXCEPTION 'Academy schedule was not propagated to the selected Athlete';
  END IF;

  PERFORM set_config('test.academy_group_id',v_group::text,false);
END
$academy_schedule$;

-- Coach fallback: a Coach may publish a schedule for a directly connected
-- athlete only when no Academy-owned schedule exists for that athlete.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000012',false);

DO $coach_schedule$
DECLARE
  blocked boolean := false;
  v_group uuid;
BEGIN
  BEGIN
    PERFORM public.create_coach_training_group(
      'Duplicate Coach Schedule','Kyorugi',ARRAY['Mon']::text[],'18:00',90,
      ARRAY['00000000-0000-0000-0000-000000000011']::uuid[]
    );
  EXCEPTION WHEN OTHERS THEN
    IF position('Academy schedule' IN SQLERRM)>0 THEN
      blocked := true;
    ELSE
      RAISE;
    END IF;
  END;
  IF NOT blocked THEN
    RAISE EXCEPTION 'Coach was allowed to create a duplicate where an Academy schedule exists';
  END IF;

  v_group := public.create_coach_training_group(
    'Direct Coach Fallback','Kyorugi',ARRAY['Mon','Wed']::text[],'18:00',90,
    ARRAY['00000000-0000-0000-0000-000000000017']::uuid[]
  );
  IF NOT EXISTS (
    SELECT 1 FROM public.training_groups
    WHERE id=v_group AND academy_id IS NULL AND coach_user_id=auth.uid()
  ) THEN
    RAISE EXCEPTION 'Coach fallback group was not stored as a Coach-owned schedule';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.training_group_members
    WHERE group_id=v_group AND athlete_user_id='00000000-0000-0000-0000-000000000017' AND status='active'
  ) THEN
    RAISE EXCEPTION 'Coach fallback schedule was not connected to its Athlete';
  END IF;
  PERFORM set_config('test.coach_fallback_group_id',v_group::text,false);
END
$coach_schedule$;

-- An unapproved Coach remains blocked. The schedule migration must not weaken
-- the account/guardian approval requirement.
DO $age_guard$
DECLARE blocked boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000015',false);
  BEGIN
    PERFORM public.create_coach_training_group(
      'Unapproved Coach Schedule','Kyorugi',ARRAY['Tue']::text[],'18:00',90,
      ARRAY['00000000-0000-0000-0000-000000000017']::uuid[]
    );
  EXCEPTION WHEN OTHERS THEN
    IF position('Coach account approval is required' IN SQLERRM)>0 THEN
      blocked := true;
    ELSE
      RAISE;
    END IF;
  END;
  IF NOT blocked THEN
    RAISE EXCEPTION 'Unapproved Coach was allowed to create a schedule';
  END IF;
END
$age_guard$;

-- Academy schedule creation atomically writes the canonical Coach-Athlete link,
-- updates the profile pointer, and materializes the shared group calendar.


-- Coach and Athlete both see the same Academy-owned schedule through their
-- authorized group access; no duplicate schedule copies are created.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000012',false);
DO $coach_visibility$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.training_groups
    WHERE id=current_setting('test.academy_group_id')::uuid
      AND academy_id='10000000-0000-0000-0000-000000000001'
  ) THEN
    RAISE EXCEPTION 'Assigned Coach cannot see the Academy-owned group';
  END IF;
END
$coach_visibility$;

SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000011',false);
DO $athlete_visibility$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.training_group_sessions
    WHERE group_id=current_setting('test.academy_group_id')::uuid
      AND status='scheduled'
  ) THEN
    RAISE EXCEPTION 'Selected Athlete cannot see Academy-published sessions';
  END IF;
END
$athlete_visibility$;

-- Academy owners remain able to save their own operations rows and preferences
-- even when their membership row is absent; this is a narrowly scoped owner rule.
RESET ROLE;
DELETE FROM public.academy_memberships
WHERE academy_id='10000000-0000-0000-0000-000000000001'
  AND user_id='00000000-0000-0000-0000-000000000013';

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000013',false);
DO $academy_owner_ops$
BEGIN
  INSERT INTO public.academy_coach_attendance(
    academy_id,coach_user_id,attendance_date,status,recorded_by
  )
  VALUES(
    '10000000-0000-0000-0000-000000000001',auth.uid(),current_date,'present',auth.uid()
  )
  ON CONFLICT (academy_id,coach_user_id,attendance_date)
  DO UPDATE SET status=EXCLUDED.status,recorded_by=auth.uid();

  INSERT INTO public.academy_coach_availability(
    academy_id,coach_user_id,weekday,starts_at,ends_at,availability_type
  )
  VALUES(
    '10000000-0000-0000-0000-000000000001',auth.uid(),1,'16:00','19:00','available'
  )
  ON CONFLICT (academy_id,coach_user_id,weekday,starts_at,ends_at)
  DO UPDATE SET availability_type=EXCLUDED.availability_type;

  INSERT INTO public.academy_notification_preferences(
    academy_id,user_id,announcements,fees,transfers,seat_updates,reports,staff_updates
  )
  VALUES(
    '10000000-0000-0000-0000-000000000001',auth.uid(),false,true,true,true,true,true
  )
  ON CONFLICT (academy_id,user_id)
  DO UPDATE SET announcements=EXCLUDED.announcements,updated_at=now();

  IF NOT EXISTS (
    SELECT 1 FROM public.academy_coach_attendance
    WHERE academy_id='10000000-0000-0000-0000-000000000001'
      AND coach_user_id=auth.uid() AND attendance_date=current_date
  ) THEN
    RAISE EXCEPTION 'Academy owner attendance row did not persist';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.academy_coach_availability
    WHERE academy_id='10000000-0000-0000-0000-000000000001'
      AND coach_user_id=auth.uid() AND weekday=1
  ) THEN
    RAISE EXCEPTION 'Academy owner availability row did not persist';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.academy_notification_preferences
    WHERE academy_id='10000000-0000-0000-0000-000000000001'
      AND user_id=auth.uid() AND announcements=false
  ) THEN
    RAISE EXCEPTION 'Academy owner notification preferences did not persist';
  END IF;
END
$academy_owner_ops$;

RESET ROLE;
