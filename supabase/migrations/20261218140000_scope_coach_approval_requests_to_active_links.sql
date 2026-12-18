-- Only allow an athlete to create a Coach decision request for an active,
-- explicitly established Coach–athlete link. Qualify the outer row columns to
-- avoid PostgreSQL resolving them to same-named columns in a subquery.
DROP POLICY IF EXISTS "athletes can request approval"
  ON public.coach_approval_requests;

CREATE POLICY "athletes can request approval"
  ON public.coach_approval_requests
  FOR INSERT
  TO authenticated
  WITH CHECK (
    (SELECT auth.uid()) = coach_approval_requests.athlete_user_id
    AND EXISTS (
      SELECT 1
      FROM public.coach_athlete_links AS link
      WHERE link.athlete_user_id = coach_approval_requests.athlete_user_id
        AND link.coach_user_id = coach_approval_requests.coach_user_id
        AND link.status = 'active'
        AND link.academy_id IS NOT DISTINCT FROM coach_approval_requests.academy_id
    )
  );
