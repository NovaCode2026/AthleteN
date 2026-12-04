-- Enforce Coach workspace entitlements with restrictive RLS policies.
-- Existing permissive "entitlement guard" policies cannot restrict access because
-- permissive policies are OR-combined. These restrictive policies are AND-combined.
CREATE OR REPLACE FUNCTION private.is_academy_admin_for_training_group(p_group_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.training_groups g
      WHERE g.id = p_group_id
        AND g.academy_id IS NOT NULL
        AND (
          EXISTS (SELECT 1 FROM public.academies a WHERE a.id = g.academy_id AND a.owner_user_id = auth.uid())
          OR private.user_is_academy_admin(g.academy_id)
        )
    );
$function$;

CREATE OR REPLACE FUNCTION private.is_academy_admin_for_training_session(p_session_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.training_group_sessions s
      JOIN public.training_groups g ON g.id = s.group_id
      WHERE s.id = p_session_id
        AND g.academy_id IS NOT NULL
        AND (
          EXISTS (SELECT 1 FROM public.academies a WHERE a.id = g.academy_id AND a.owner_user_id = auth.uid())
          OR private.user_is_academy_admin(g.academy_id)
        )
    );
$function$;

CREATE OR REPLACE FUNCTION private.can_manage_training_group_attendance(p_session_id uuid, p_athlete_user_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND p_athlete_user_id IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.training_group_sessions s
      JOIN public.training_groups g ON g.id = s.group_id
      JOIN public.training_group_members m
        ON m.group_id = g.id
       AND m.athlete_user_id = p_athlete_user_id
       AND m.status = 'active'
      WHERE s.id = p_session_id
        AND (
          (g.coach_user_id = auth.uid() AND private.current_user_has_coach_workspace())
          OR (
            g.academy_id IS NOT NULL
            AND (
              EXISTS (SELECT 1 FROM public.academies a WHERE a.id = g.academy_id AND a.owner_user_id = auth.uid())
              OR private.user_is_academy_admin(g.academy_id)
            )
          )
        )
    );
$function$;

DROP POLICY IF EXISTS training_groups_coach_workspace_restrictive ON public.training_groups;
CREATE POLICY training_groups_coach_workspace_restrictive
ON public.training_groups AS RESTRICTIVE FOR ALL TO authenticated
USING (
  coach_user_id IS DISTINCT FROM auth.uid()
  OR private.current_user_has_coach_workspace()
  OR (
    academy_id IS NOT NULL AND (
      EXISTS (SELECT 1 FROM public.academies a WHERE a.id = academy_id AND a.owner_user_id = auth.uid())
      OR private.user_is_academy_admin(academy_id)
    )
  )
)
WITH CHECK (
  coach_user_id IS DISTINCT FROM auth.uid()
  OR private.current_user_has_coach_workspace()
  OR (
    academy_id IS NOT NULL AND (
      EXISTS (SELECT 1 FROM public.academies a WHERE a.id = academy_id AND a.owner_user_id = auth.uid())
      OR private.user_is_academy_admin(academy_id)
    )
  )
);

DROP POLICY IF EXISTS training_group_sessions_coach_workspace_restrictive ON public.training_group_sessions;
CREATE POLICY training_group_sessions_coach_workspace_restrictive
ON public.training_group_sessions AS RESTRICTIVE FOR ALL TO authenticated
USING (
  NOT EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id = group_id AND g.coach_user_id = auth.uid()
  )
  OR private.current_user_has_coach_workspace()
  OR EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id = group_id AND g.academy_id IS NOT NULL
      AND (
        EXISTS (SELECT 1 FROM public.academies a WHERE a.id = g.academy_id AND a.owner_user_id = auth.uid())
        OR private.user_is_academy_admin(g.academy_id)
      )
  )
)
WITH CHECK (
  NOT EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id = group_id AND g.coach_user_id = auth.uid()
  )
  OR private.current_user_has_coach_workspace()
  OR EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id = group_id AND g.academy_id IS NOT NULL
      AND (
        EXISTS (SELECT 1 FROM public.academies a WHERE a.id = g.academy_id AND a.owner_user_id = auth.uid())
        OR private.user_is_academy_admin(g.academy_id)
      )
  )
);

DROP POLICY IF EXISTS training_group_members_coach_workspace_restrictive ON public.training_group_members;
CREATE POLICY training_group_members_coach_workspace_restrictive
ON public.training_group_members AS RESTRICTIVE FOR ALL TO authenticated
USING (
  NOT EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id = group_id AND g.coach_user_id = auth.uid()
  )
  OR private.current_user_has_coach_workspace()
  OR EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id = group_id AND g.academy_id IS NOT NULL
      AND (
        EXISTS (SELECT 1 FROM public.academies a WHERE a.id = g.academy_id AND a.owner_user_id = auth.uid())
        OR private.user_is_academy_admin(g.academy_id)
      )
  )
)
WITH CHECK (
  NOT EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id = group_id AND g.coach_user_id = auth.uid()
  )
  OR private.current_user_has_coach_workspace()
  OR EXISTS (
    SELECT 1 FROM public.training_groups g
    WHERE g.id = group_id AND g.academy_id IS NOT NULL
      AND (
        EXISTS (SELECT 1 FROM public.academies a WHERE a.id = g.academy_id AND a.owner_user_id = auth.uid())
        OR private.user_is_academy_admin(g.academy_id)
      )
  )
);

DROP POLICY IF EXISTS training_group_attendance_coach_workspace_restrictive ON public.training_group_attendance;
CREATE POLICY training_group_attendance_coach_workspace_restrictive
ON public.training_group_attendance AS RESTRICTIVE FOR ALL TO authenticated
USING (
  NOT EXISTS (
    SELECT 1 FROM public.training_group_sessions s
    JOIN public.training_groups g ON g.id = s.group_id
    WHERE s.id = session_id AND g.coach_user_id = auth.uid()
  )
  OR private.current_user_has_coach_workspace()
  OR EXISTS (
    SELECT 1 FROM public.training_group_sessions s
    JOIN public.training_groups g ON g.id = s.group_id
    WHERE s.id = session_id AND g.academy_id IS NOT NULL
      AND (
        EXISTS (SELECT 1 FROM public.academies a WHERE a.id = g.academy_id AND a.owner_user_id = auth.uid())
        OR private.user_is_academy_admin(g.academy_id)
      )
  )
)
WITH CHECK (
  NOT EXISTS (
    SELECT 1 FROM public.training_group_sessions s
    JOIN public.training_groups g ON g.id = s.group_id
    WHERE s.id = session_id AND g.coach_user_id = auth.uid()
  )
  OR private.current_user_has_coach_workspace()
  OR EXISTS (
    SELECT 1 FROM public.training_group_sessions s
    JOIN public.training_groups g ON g.id = s.group_id
    WHERE s.id = session_id AND g.academy_id IS NOT NULL
      AND (
        EXISTS (SELECT 1 FROM public.academies a WHERE a.id = g.academy_id AND a.owner_user_id = auth.uid())
        OR private.user_is_academy_admin(g.academy_id)
      )
  )
);

-- Require a sponsored seat before an Academy assigns a Coach during group creation.
CREATE OR REPLACE FUNCTION public.academy_create_training_group(
  p_name text, p_focus text, p_recurrence_days text[], p_start_time time without time zone,
  p_duration_minutes integer, p_coach_user_id uuid, p_athlete_ids uuid[]
)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_academy uuid;
  v_group uuid;
  v_day text;
  v_date date;
  v_i integer;
  v_day_num integer;
  v_athlete uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_uid) THEN RAISE EXCEPTION 'Account approval is required before creating training groups'; END IF;
  IF p_name IS NULL OR length(trim(p_name)) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'Group name must be between 2 and 100 characters'; END IF;
  IF p_duration_minutes IS NULL OR p_duration_minutes NOT BETWEEN 15 AND 360 THEN RAISE EXCEPTION 'Duration must be between 15 and 360 minutes'; END IF;

  SELECT p.academy_id INTO v_academy
  FROM public.profiles p WHERE p.user_id = v_uid AND p.role = 'academy_admin';

  IF v_academy IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.academies a
    WHERE a.id = v_academy AND a.status = 'active'
      AND (a.owner_user_id = v_uid OR EXISTS (
        SELECT 1 FROM public.academy_memberships am
        WHERE am.academy_id = v_academy AND am.user_id = v_uid
          AND am.role = 'academy_admin' AND am.status = 'active'
      ))
  ) THEN RAISE EXCEPTION 'Active academy administrator access required'; END IF;

  IF p_coach_user_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.academy_memberships am
      JOIN public.academy_coach_seats cs
        ON cs.academy_id = am.academy_id AND cs.coach_user_id = am.user_id AND cs.status = 'active'
      WHERE am.academy_id = v_academy AND am.user_id = p_coach_user_id
        AND am.role = 'coach' AND am.status = 'active'
    ) THEN RAISE EXCEPTION 'Assign only a Coach with an active Academy-sponsored seat'; END IF;
    IF NOT private.user_age_is_approved(p_coach_user_id) THEN RAISE EXCEPTION 'Coach account approval is required before assigning this Coach'; END IF;
  END IF;

  FOREACH v_athlete IN ARRAY COALESCE(p_athlete_ids, '{}') LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.academy_memberships am
      WHERE am.academy_id = v_academy AND am.user_id = v_athlete
        AND am.role = 'athlete' AND am.status = 'active'
    ) THEN RAISE EXCEPTION 'Every selected athlete must be an active academy member'; END IF;
    IF NOT private.user_age_is_approved(v_athlete) THEN RAISE EXCEPTION 'Every selected athlete must have account approval before joining a training group'; END IF;
  END LOOP;

  INSERT INTO public.training_groups(
    coach_user_id, academy_id, created_by, name, focus_area, recurrence_days,
    start_time, duration_minutes
  )
  VALUES (
    p_coach_user_id, v_academy, v_uid, trim(p_name), nullif(trim(p_focus), ''),
    COALESCE(p_recurrence_days, '{}'), p_start_time, p_duration_minutes
  ) RETURNING id INTO v_group;

  FOREACH v_athlete IN ARRAY COALESCE(p_athlete_ids, '{}') LOOP
    INSERT INTO public.training_group_members(group_id, athlete_user_id)
    VALUES (v_group, v_athlete) ON CONFLICT DO NOTHING;
  END LOOP;

  FOREACH v_day IN ARRAY COALESCE(p_recurrence_days, '{}') LOOP
    v_day_num := CASE lower(v_day)
      WHEN 'sun' THEN 0 WHEN 'mon' THEN 1 WHEN 'tue' THEN 2
      WHEN 'wed' THEN 3 WHEN 'thu' THEN 4 WHEN 'fri' THEN 5
      WHEN 'sat' THEN 6 ELSE NULL END;
    IF v_day_num IS NOT NULL THEN
      FOR v_i IN 0..55 LOOP
        v_date := current_date + v_i;
        IF extract(dow FROM v_date)::integer = v_day_num THEN
          INSERT INTO public.training_group_sessions(group_id, session_date, start_time, title, status, training_type)
          VALUES (v_group, v_date, p_start_time, trim(p_name), 'scheduled', 'regular');
        END IF;
      END LOOP;
    END IF;
  END LOOP;
  RETURN v_group;
END;
$function$;

REVOKE ALL ON FUNCTION public.academy_create_training_group(text,text,text[],time without time zone,integer,uuid,uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.academy_create_training_group(text,text,text[],time without time zone,integer,uuid,uuid[]) TO authenticated;

REVOKE ALL ON FUNCTION private.is_academy_admin_for_training_group(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.is_academy_admin_for_training_session(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.can_manage_training_group_attendance(uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_academy_admin_for_training_group(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION private.is_academy_admin_for_training_session(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION private.can_manage_training_group_attendance(uuid,uuid) TO authenticated;
