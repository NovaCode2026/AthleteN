-- Free-launch access for AI match and monthly reports.
-- Reports remain private to their owner and bound to the owner's account role.
DROP POLICY IF EXISTS "AI reports require active paid entitlement to read"
  ON public.ai_intelligence_reports;
DROP POLICY IF EXISTS "AI reports require active matching paid entitlement"
  ON public.ai_intelligence_reports;

CREATE POLICY "AI reports are readable by their owner during free launch"
  ON public.ai_intelligence_reports
  FOR SELECT
  TO authenticated
  USING ((SELECT auth.uid()) = user_id);

CREATE POLICY "AI reports can be created by their owner during free launch"
  ON public.ai_intelligence_reports
  FOR INSERT
  TO authenticated
  WITH CHECK (
    (SELECT auth.uid()) = user_id
    AND subject_role IN ('athlete', 'coach', 'academy_admin')
    AND subject_role = (
      SELECT CASE WHEN p.role = 'academy' THEN 'academy_admin' ELSE p.role END
      FROM public.profiles p
      WHERE p.user_id = (SELECT auth.uid())
      LIMIT 1
    )
  );
