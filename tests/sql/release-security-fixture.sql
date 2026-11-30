\set ON_ERROR_STOP on
DO $$ BEGIN CREATE ROLE anon NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
$$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated;

CREATE TABLE public.profiles(
  user_id uuid PRIMARY KEY,
  academy_id uuid
);
CREATE TABLE public.academies(
  id uuid PRIMARY KEY,
  owner_user_id uuid NOT NULL
);
CREATE TABLE public.academy_memberships(
  id uuid PRIMARY KEY,
  academy_id uuid NOT NULL REFERENCES public.academies(id),
  user_id uuid NOT NULL,
  role text NOT NULL,
  status text NOT NULL
);
CREATE TABLE public.tournaments(
  id uuid PRIMARY KEY,
  user_id uuid NOT NULL,
  coach_user_id uuid
);
GRANT SELECT ON public.profiles, public.academies, public.academy_memberships TO authenticated;
ALTER TABLE public.tournaments ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Academy staff can view academy competitions"
ON public.tournaments FOR SELECT TO authenticated
USING (EXISTS(
  SELECT 1 FROM public.profiles viewer
  JOIN public.profiles athlete ON athlete.academy_id=viewer.academy_id
  WHERE viewer.user_id=(SELECT auth.uid())
    AND viewer.academy_id IS NOT NULL
    AND athlete.user_id=tournaments.user_id
));
GRANT SELECT ON public.tournaments TO authenticated;
GRANT SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER ON ALL TABLES IN SCHEMA public TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
GRANT INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER ON TABLES TO anon;

INSERT INTO public.academies(id,owner_user_id)
VALUES ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111');
INSERT INTO public.profiles(user_id,academy_id) VALUES
 ('11111111-1111-1111-1111-111111111111','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
 ('22222222-2222-2222-2222-222222222222','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
 ('33333333-3333-3333-3333-333333333333','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
 ('44444444-4444-4444-4444-444444444444','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
INSERT INTO public.academy_memberships(id,academy_id,user_id,role,status) VALUES
 ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111','academy_admin','active'),
 ('aaaaaaaa-0000-0000-0000-000000000002','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','22222222-2222-2222-2222-222222222222','coach','active'),
 ('aaaaaaaa-0000-0000-0000-000000000003','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','33333333-3333-3333-3333-333333333333','athlete','active'),
 ('aaaaaaaa-0000-0000-0000-000000000004','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','44444444-4444-4444-4444-444444444444','coach','revoked');
INSERT INTO public.tournaments(id,user_id,coach_user_id) VALUES
 ('bbbbbbbb-0000-0000-0000-000000000001','33333333-3333-3333-3333-333333333333','22222222-2222-2222-2222-222222222222');
