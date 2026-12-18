\set ON_ERROR_STOP on

DO $$ BEGIN CREATE ROLE anon NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE SCHEMA auth;
CREATE TABLE auth.users (
  id uuid PRIMARY KEY,
  email text NOT NULL UNIQUE
);
CREATE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

CREATE TABLE public.conversations (
  id uuid PRIMARY KEY,
  kind text NOT NULL,
  created_by uuid NOT NULL REFERENCES auth.users(id),
  only_admins_can_add_members boolean NOT NULL DEFAULT false
);
CREATE TABLE public.conversation_members (
  conversation_id uuid NOT NULL REFERENCES public.conversations(id),
  user_id uuid NOT NULL REFERENCES auth.users(id),
  is_admin boolean NOT NULL DEFAULT false,
  PRIMARY KEY (conversation_id, user_id)
);
CREATE TABLE public.group_member_additions (
  conversation_id uuid NOT NULL,
  user_id uuid NOT NULL,
  PRIMARY KEY (conversation_id, user_id)
);

CREATE FUNCTION public.is_age_approved(p_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$ SELECT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = p_user_id) $$;

-- Minimal delegate fixture: the production inner RPC performs these checks.
CREATE FUNCTION public.add_group_member_by_user(p_conversation_id uuid, p_user_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_user uuid := (SELECT auth.uid()); v_group public.conversations%ROWTYPE; v_is_admin boolean;
BEGIN
  SELECT c.* INTO v_group FROM public.conversations c
  WHERE c.id = p_conversation_id AND c.kind = 'group';
  IF NOT FOUND THEN RAISE EXCEPTION 'Group not found'; END IF;
  SELECT cm.is_admin INTO v_is_admin FROM public.conversation_members cm
  WHERE cm.conversation_id = p_conversation_id AND cm.user_id = v_user;
  IF NOT FOUND THEN RAISE EXCEPTION 'You are not a member of this group'; END IF;
  IF v_group.only_admins_can_add_members AND NOT (v_group.created_by = v_user OR coalesce(v_is_admin, false)) THEN
    RAISE EXCEPTION 'Only group admins can add members';
  END IF;
  INSERT INTO public.group_member_additions(conversation_id, user_id)
  VALUES (p_conversation_id, p_user_id) ON CONFLICT DO NOTHING;
END;
$function$;

INSERT INTO auth.users(id, email) VALUES
  ('10000000-0000-4000-8000-000000000001', 'creator@example.test'),
  ('10000000-0000-4000-8000-000000000002', 'member@example.test'),
  ('10000000-0000-4000-8000-000000000003', 'outsider@example.test'),
  ('10000000-0000-4000-8000-000000000004', 'target@example.test');
INSERT INTO public.conversations(id, kind, created_by, only_admins_can_add_members) VALUES
  ('20000000-0000-4000-8000-000000000001', 'group', '10000000-0000-4000-8000-000000000001', false),
  ('20000000-0000-4000-8000-000000000002', 'group', '10000000-0000-4000-8000-000000000001', true),
  ('20000000-0000-4000-8000-000000000003', 'direct', '10000000-0000-4000-8000-000000000001', false);
INSERT INTO public.conversation_members(conversation_id, user_id, is_admin) VALUES
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', true),
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002', false),
  ('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', true),
  ('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', false);
GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_age_approved(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.add_group_member_by_user(uuid, uuid) TO authenticated;
