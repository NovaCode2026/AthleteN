-- AthleteN Coach–Athlete schedule parity and live synchronization.
-- Candidate migration: staging replay and migration-history reconciliation required before production.

-- Realtime publication must include the shared relationship and schedule source tables.
DO $$
DECLARE
  v_table text;
BEGIN
  FOREACH v_table IN ARRAY ARRAY[
    'coach_athlete_links',
    'academy_memberships',
    'training_groups',
    'training_group_members',
    'training_group_sessions',
    'training_group_attendance'
  ] LOOP
    IF to_regclass('public.' || v_table) IS NOT NULL
       AND NOT EXISTS (
         SELECT 1 FROM pg_publication_tables
         WHERE pubname='supabase_realtime'
           AND schemaname='public'
           AND tablename=v_table
       ) THEN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I',v_table);
    END IF;
  END LOOP;
END $$;

-- Keep the athlete profile's legacy coach pointer in step with the canonical link.
-- coach_athlete_links is the relationship source of truth; group schedule records
-- are shared records, not duplicated coach/athlete copies.
CREATE OR REPLACE FUNCTION public.sync_profile_coach_from_active_link()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_athlete uuid;
  v_active_coach uuid;
  v_active_academy uuid;
BEGIN
  v_athlete := COALESCE(NEW.athlete_user_id, OLD.athlete_user_id);

  SELECT l.coach_user_id, l.academy_id
    INTO v_active_coach, v_active_academy
  FROM public.coach_athlete_links l
  WHERE l.athlete_user_id=v_athlete
    AND l.status='active'
  ORDER BY (l.academy_id IS NOT NULL) DESC, l.updated_at DESC, l.created_at DESC
  LIMIT 1;

  IF v_active_coach IS NOT NULL THEN
    UPDATE public.profiles p
    SET coach_user_id=v_active_coach,
        academy_id=COALESCE(v_active_academy,p.academy_id),
        updated_at=now()
    WHERE p.user_id=v_athlete
      AND (p.coach_user_id IS DISTINCT FROM v_active_coach
        OR (v_active_academy IS NOT NULL AND p.academy_id IS DISTINCT FROM v_active_academy));
  ELSE
    UPDATE public.profiles p
    SET coach_user_id=NULL,
        updated_at=now()
    WHERE p.user_id=v_athlete
      AND p.coach_user_id IS NOT NULL;
  END IF;

  RETURN COALESCE(NEW,OLD);
END;
$function$;

REVOKE ALL ON FUNCTION public.sync_profile_coach_from_active_link() FROM PUBLIC,anon,authenticated;

DROP TRIGGER IF EXISTS coach_link_profile_sync ON public.coach_athlete_links;
CREATE TRIGGER coach_link_profile_sync
AFTER INSERT OR UPDATE OF status,coach_user_id,academy_id OR DELETE
ON public.coach_athlete_links
FOR EACH ROW
EXECUTE FUNCTION public.sync_profile_coach_from_active_link();

COMMENT ON FUNCTION public.sync_profile_coach_from_active_link() IS
'Maintains profiles.coach_user_id from canonical active Coach–athlete links. Academy-linked schedule rows remain shared and are not copied.';
