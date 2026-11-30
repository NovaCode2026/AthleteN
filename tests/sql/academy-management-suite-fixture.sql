\set ON_ERROR_STOP on

ALTER TABLE public.academy_coach_seats ADD COLUMN IF NOT EXISTS deactivated_at timestamptz;

CREATE TABLE public.coach_athlete_links (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  coach_user_id uuid NOT NULL REFERENCES auth.users(id),
  athlete_user_id uuid NOT NULL REFERENCES auth.users(id),
  academy_id uuid REFERENCES public.academies(id) ON DELETE SET NULL,
  status text NOT NULL CHECK (status IN ('pending','active','suspended','ended')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (coach_user_id,athlete_user_id,academy_id)
);

GRANT SELECT ON public.coach_athlete_links TO authenticated;

CREATE TABLE public.training_groups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  coach_user_id uuid NOT NULL REFERENCES auth.users(id),
  name text NOT NULL,
  focus_area text,
  recurrence_days text[] NOT NULL DEFAULT '{}',
  start_time time,
  duration_minutes integer NOT NULL DEFAULT 90,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.training_groups
  ADD COLUMN IF NOT EXISTS academy_id uuid REFERENCES public.academies(id) ON DELETE SET NULL;

CREATE TABLE public.training_group_members (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  group_id uuid NOT NULL REFERENCES public.training_groups(id) ON DELETE CASCADE,
  athlete_user_id uuid NOT NULL REFERENCES auth.users(id),
  status text NOT NULL DEFAULT 'active',
  UNIQUE(group_id,athlete_user_id)
);

ALTER TABLE public.profiles ADD COLUMN coach_user_id uuid REFERENCES auth.users(id);
CREATE TABLE public.training_group_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  group_id uuid NOT NULL REFERENCES public.training_groups(id) ON DELETE CASCADE,
  session_date date NOT NULL,
  start_time time,
  title text NOT NULL,
  status text NOT NULL DEFAULT 'scheduled',
  training_type text,
  venue text,
  notes text,
  locked boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.training_group_attendance (
  session_id uuid NOT NULL REFERENCES public.training_group_sessions(id) ON DELETE CASCADE,
  athlete_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'present',
  marked_at timestamptz NOT NULL DEFAULT now(),
  note text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(session_id,athlete_user_id)
);
CREATE TABLE public.test_age_approval_flags (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  approved boolean NOT NULL
);
CREATE OR REPLACE FUNCTION public.is_age_approved(p_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $function$
  SELECT coalesce((SELECT f.approved FROM public.test_age_approval_flags f WHERE f.user_id=p_user_id),false);
$function$;
CREATE OR REPLACE FUNCTION private.user_age_is_approved(p_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $function$
  SELECT public.is_age_approved(p_user_id);
$function$;
GRANT EXECUTE ON FUNCTION public.is_age_approved(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION private.user_age_is_approved(uuid) TO authenticated;
CREATE TABLE public.calendar_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id),
  title text NOT NULL,
  event_type text NOT NULL,
  event_date timestamptz NOT NULL
);

CREATE TABLE public.attendance_records (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id),
  academy_id uuid REFERENCES public.academies(id),
  status text NOT NULL,
  attended_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id),
  title text NOT NULL,
  body text NOT NULL DEFAULT '',
  notification_type text NOT NULL,
  action_route text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.notification_preferences (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id),
  training boolean NOT NULL DEFAULT true,
  competitions boolean NOT NULL DEFAULT true,
  messages boolean NOT NULL DEFAULT true,
  coach_academy boolean NOT NULL DEFAULT true,
  achievements boolean NOT NULL DEFAULT true,
  system boolean NOT NULL DEFAULT true
);

INSERT INTO auth.users(id,email,email_confirmed_at) VALUES
 ('00000000-0000-0000-0000-000000000016','guardian@example.test','2026-11-01T00:00:00Z'),
 ('00000000-0000-0000-0000-000000000017','fallback-athlete@example.test','2026-11-01T00:00:00Z'); 
INSERT INTO public.profiles(user_id,role) VALUES
 ('00000000-0000-0000-0000-000000000017','athlete');

INSERT INTO public.academies(id,owner_user_id,name,city,state,country,status,setup_completed)
VALUES ('10000000-0000-0000-0000-000000000001',
        '00000000-0000-0000-0000-000000000013',
        'Suite Test Academy','Noida','Uttar Pradesh','India','active',true);
UPDATE public.profiles
SET academy_id='10000000-0000-0000-0000-000000000001'
WHERE user_id IN (
 '00000000-0000-0000-0000-000000000013',
 '00000000-0000-0000-0000-000000000012',
 '00000000-0000-0000-0000-000000000015'
);

INSERT INTO public.academy_memberships(academy_id,user_id,role,status,joined_at)
VALUES
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000013','academy_admin','active',now()),
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000011','athlete','active',now()),
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000012','coach','active',now()),
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000015','coach','active',now());

INSERT INTO public.test_age_approval_flags(user_id,approved) VALUES
 ('00000000-0000-0000-0000-000000000011',true),
 ('00000000-0000-0000-0000-000000000012',true),
 ('00000000-0000-0000-0000-000000000013',true),
 ('00000000-0000-0000-0000-000000000015',false),
 ('00000000-0000-0000-0000-000000000017',true);
INSERT INTO public.academy_coach_seats(academy_id,coach_user_id,seat_type,activation_fee,monthly_fee,status)
VALUES
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000013','included',0,0,'active'),
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000012','included',0,0,'active');

INSERT INTO public.coach_athlete_links(coach_user_id,athlete_user_id,academy_id,status)
VALUES ('00000000-0000-0000-0000-000000000012',
        '00000000-0000-0000-0000-000000000011',
        '10000000-0000-0000-0000-000000000001','active'),
       ('00000000-0000-0000-0000-000000000012',
        '00000000-0000-0000-0000-000000000017',
        NULL,'active');

INSERT INTO public.training_groups(coach_user_id,name,active)
VALUES ('00000000-0000-0000-0000-000000000012','Kyorugi Group',true);
INSERT INTO public.training_group_members(group_id,athlete_user_id,status)
SELECT id,'00000000-0000-0000-0000-000000000011','active'
FROM public.training_groups WHERE name='Kyorugi Group';
CREATE OR REPLACE FUNCTION private.is_training_group_coach(p_group_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $function$
  SELECT EXISTS(SELECT 1 FROM public.training_groups g WHERE g.id=p_group_id AND g.coach_user_id=auth.uid());
$function$;
CREATE OR REPLACE FUNCTION private.is_active_training_group_member(p_group_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $function$
  SELECT EXISTS(SELECT 1 FROM public.training_group_members m WHERE m.group_id=p_group_id AND m.athlete_user_id=auth.uid() AND m.status='active');
$function$;

CREATE OR REPLACE FUNCTION private.is_academy_admin_for_training_group(p_group_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $function$
  SELECT EXISTS(
    SELECT 1 FROM public.training_groups g
    JOIN public.academy_memberships m ON m.academy_id=g.academy_id
    WHERE g.id=p_group_id AND m.user_id=auth.uid()
      AND m.role='academy_admin' AND m.status='active'
  );
$function$;
CREATE OR REPLACE FUNCTION private.is_academy_admin_for_training_session(p_session_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $function$
  SELECT EXISTS(
    SELECT 1 FROM public.training_group_sessions s
    JOIN public.training_groups g ON g.id=s.group_id
    JOIN public.academy_memberships m ON m.academy_id=g.academy_id
    WHERE s.id=p_session_id AND m.user_id=auth.uid()
      AND m.role='academy_admin' AND m.status='active'
  );
$function$;

ALTER TABLE public.training_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_group_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_group_sessions ENABLE ROW LEVEL SECURITY;
CREATE POLICY test_training_groups_read ON public.training_groups
  FOR SELECT TO authenticated
  USING (coach_user_id=auth.uid() OR private.is_active_training_group_member(id));
CREATE POLICY test_training_groups_academy_read ON public.training_groups
  FOR SELECT TO authenticated
  USING (private.is_academy_admin_for_training_group(id));
CREATE POLICY test_training_groups_coach_write ON public.training_groups
  FOR ALL TO authenticated
  USING (coach_user_id=auth.uid())
  WITH CHECK (coach_user_id=auth.uid());
CREATE POLICY test_training_group_members_read ON public.training_group_members
  FOR SELECT TO authenticated
  USING (athlete_user_id=auth.uid() OR private.is_training_group_coach(group_id));
CREATE POLICY test_training_group_members_academy_read ON public.training_group_members
  FOR SELECT TO authenticated
  USING (private.is_academy_admin_for_training_group(group_id));
CREATE POLICY test_training_group_members_coach_write ON public.training_group_members
  FOR ALL TO authenticated
  USING (private.is_training_group_coach(group_id))
  WITH CHECK (private.is_training_group_coach(group_id));
CREATE POLICY test_training_group_sessions_read ON public.training_group_sessions
  FOR SELECT TO authenticated
  USING (private.is_training_group_coach(group_id) OR private.is_active_training_group_member(group_id));
CREATE POLICY test_training_group_sessions_academy_read ON public.training_group_sessions
  FOR SELECT TO authenticated
  USING (private.is_academy_admin_for_training_session(id));
CREATE POLICY test_training_group_sessions_coach_write ON public.training_group_sessions
  FOR ALL TO authenticated
  USING (private.is_training_group_coach(group_id))
  WITH CHECK (private.is_training_group_coach(group_id));

GRANT EXECUTE ON FUNCTION private.is_training_group_coach(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION private.is_active_training_group_member(uuid) TO authenticated;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.training_groups,public.training_group_members,public.training_group_sessions TO authenticated;

INSERT INTO public.attendance_records(user_id,academy_id,status,attended_at)
VALUES ('00000000-0000-0000-0000-000000000011',
        '10000000-0000-0000-0000-000000000001','present',now()-interval '2 days');

INSERT INTO public.calendar_events(user_id,title,event_type,event_date)
VALUES
 ('00000000-0000-0000-0000-000000000011','Competition','competition',now()+interval '3 days'),
 ('00000000-0000-0000-0000-000000000011','Private health event','medical',now()+interval '4 days'),
 ('00000000-0000-0000-0000-000000000011','Recovery day','recovery',now()+interval '5 days');

INSERT INTO public.notification_preferences(user_id)
SELECT id FROM auth.users;
GRANT SELECT ON public.notifications TO authenticated;
