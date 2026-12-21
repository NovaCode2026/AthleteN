-- Free-launch access for AI match and monthly reports.
-- Reports remain private to their owner and bound to the owner's approved role.
-- Subscription and per-user monthly AI quotas are intentionally not consulted.
DROP POLICY IF EXISTS "AI reports require active paid entitlement to read"
  ON public.ai_intelligence_reports;
DROP POLICY IF EXISTS "AI reports require active matching paid entitlement"
  ON public.ai_intelligence_reports;
DROP POLICY IF EXISTS "AI reports are readable by their owner during free launch"
  ON public.ai_intelligence_reports;
DROP POLICY IF EXISTS "AI reports can be created by their owner during free launch"
  ON public.ai_intelligence_reports;

CREATE POLICY "AI reports are readable by their owner during free launch"
  ON public.ai_intelligence_reports
  FOR SELECT
  TO authenticated
  USING (
    (SELECT auth.uid()) = user_id
    AND EXISTS (
      SELECT 1
      FROM public.profiles p
      WHERE p.user_id = (SELECT auth.uid())
        AND subject_role = CASE
          WHEN p.role = 'academy' THEN 'academy_admin'
          ELSE p.role
        END
        AND p.role IN ('athlete', 'coach', 'academy_admin', 'academy')
        AND public.is_age_approved(p.user_id)
        AND (
          p.role NOT IN ('academy_admin', 'academy')
          OR (
            p.academy_id IS NOT NULL
            AND EXISTS (
              SELECT 1
              FROM public.academies a
              WHERE a.id = p.academy_id
                AND a.owner_user_id = p.user_id
                AND a.status = 'active'
                AND a.setup_completed = true
                AND a.contact_email_verified_at IS NOT NULL
            )
          )
        )
    )
  );

CREATE POLICY "AI reports can be created by their owner during free launch"
  ON public.ai_intelligence_reports
  FOR INSERT
  TO authenticated
  WITH CHECK (
    (SELECT auth.uid()) = user_id
    AND subject_role IN ('athlete', 'coach', 'academy_admin')
    AND EXISTS (
      SELECT 1
      FROM public.profiles p
      WHERE p.user_id = (SELECT auth.uid())
        AND subject_role = CASE
          WHEN p.role = 'academy' THEN 'academy_admin'
          ELSE p.role
        END
        AND p.role IN ('athlete', 'coach', 'academy_admin', 'academy')
        AND public.is_age_approved(p.user_id)
        AND (
          p.role NOT IN ('academy_admin', 'academy')
          OR (
            p.academy_id IS NOT NULL
            AND EXISTS (
              SELECT 1
              FROM public.academies a
              WHERE a.id = p.academy_id
                AND a.owner_user_id = p.user_id
                AND a.status = 'active'
                AND a.setup_completed = true
                AND a.contact_email_verified_at IS NOT NULL
            )
          )
        )
    )
  );

-- The original owner-only DELETE policy is intentionally preserved.
