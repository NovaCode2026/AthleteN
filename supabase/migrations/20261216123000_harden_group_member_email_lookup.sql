-- Avoid exposing auth.users email registration state to callers who cannot
-- add members to the target group. Authorization must precede the lookup.
CREATE OR REPLACE FUNCTION public.add_group_member_by_email(
  p_conversation_id uuid,
  p_email text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user uuid := (SELECT auth.uid());
  v_group public.conversations%ROWTYPE;
  v_is_admin boolean;
  v_member uuid;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_conversation_id IS NULL OR p_email IS NULL OR length(btrim(p_email)) NOT BETWEEN 3 AND 320 THEN
    RAISE EXCEPTION 'A valid group member invitation is required';
  END IF;

  SELECT c.* INTO v_group
  FROM public.conversations c
  WHERE c.id = p_conversation_id AND c.kind = 'group';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Group member invitation unavailable';
  END IF;

  SELECT cm.is_admin INTO v_is_admin
  FROM public.conversation_members cm
  WHERE cm.conversation_id = p_conversation_id AND cm.user_id = v_user;
  IF NOT FOUND OR (
    v_group.only_admins_can_add_members
    AND NOT (v_group.created_by = v_user OR coalesce(v_is_admin, false))
  ) THEN
    -- Do not let non-members or unauthorized members use this RPC as an
    -- account-existence oracle by varying the submitted email address.
    RAISE EXCEPTION 'Group member invitation unavailable';
  END IF;

  IF NOT public.is_age_approved(v_user) THEN
    RAISE EXCEPTION 'Group member invitation unavailable';
  END IF;

  SELECT u.id INTO v_member
  FROM auth.users u
  WHERE lower(u.email) = lower(btrim(p_email))
  LIMIT 1;
  IF v_member IS NULL THEN
    RAISE EXCEPTION 'Member is unavailable for this invitation';
  END IF;

  PERFORM public.add_group_member_by_user(p_conversation_id, v_member);
END;
$function$;

REVOKE ALL ON FUNCTION public.add_group_member_by_email(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.add_group_member_by_email(uuid, text) TO authenticated;
