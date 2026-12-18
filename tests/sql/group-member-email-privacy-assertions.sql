\set ON_ERROR_STOP on

SET ROLE authenticated;

DO $function$
DECLARE
  v_existing_email_error text;
  v_unknown_email_error text;
BEGIN
  -- Outsiders must see the same response for known and unknown emails.
  PERFORM set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000003', true);
  BEGIN
    PERFORM public.add_group_member_by_email('20000000-0000-4000-8000-000000000001', 'target@example.test');
  EXCEPTION WHEN OTHERS THEN v_existing_email_error := SQLERRM;
  END;
  BEGIN
    PERFORM public.add_group_member_by_email('20000000-0000-4000-8000-000000000001', 'missing@example.test');
  EXCEPTION WHEN OTHERS THEN v_unknown_email_error := SQLERRM;
  END;
  IF v_existing_email_error IS DISTINCT FROM 'Group member invitation unavailable'
     OR v_unknown_email_error IS DISTINCT FROM v_existing_email_error THEN
    RAISE EXCEPTION 'Outsider email lookup leaked account state: existing=%, unknown=%', v_existing_email_error, v_unknown_email_error;
  END IF;

  -- A non-admin member cannot use an admin-only group to enumerate accounts.
  PERFORM set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000002', true);
  BEGIN
    PERFORM public.add_group_member_by_email('20000000-0000-4000-8000-000000000002', 'target@example.test');
  EXCEPTION WHEN OTHERS THEN v_existing_email_error := SQLERRM;
  END;
  BEGIN
    PERFORM public.add_group_member_by_email('20000000-0000-4000-8000-000000000002', 'missing@example.test');
  EXCEPTION WHEN OTHERS THEN v_unknown_email_error := SQLERRM;
  END;
  IF v_existing_email_error IS DISTINCT FROM 'Group member invitation unavailable'
     OR v_unknown_email_error IS DISTINCT FROM v_existing_email_error THEN
    RAISE EXCEPTION 'Non-admin email lookup leaked account state: existing=%, unknown=%', v_existing_email_error, v_unknown_email_error;
  END IF;

  -- An authorized group member can still add an existing account.
  PERFORM set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000002', true);
  PERFORM public.add_group_member_by_email('20000000-0000-4000-8000-000000000001', 'target@example.test');

  -- Unknown emails are generic after group authorization as well.
  BEGIN
    PERFORM public.add_group_member_by_email('20000000-0000-4000-8000-000000000001', 'missing@example.test');
  EXCEPTION WHEN OTHERS THEN v_unknown_email_error := SQLERRM;
  END;
  IF v_unknown_email_error IS DISTINCT FROM 'Member is unavailable for this invitation' THEN
    RAISE EXCEPTION 'Unknown email returned an unexpected response: %', v_unknown_email_error;
  END IF;
END;
$function$;

RESET ROLE;
DO $function$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.group_member_additions
    WHERE conversation_id='20000000-0000-4000-8000-000000000001'
      AND user_id='10000000-0000-4000-8000-000000000004'
  ) THEN RAISE EXCEPTION 'Authorized group member could not add a valid account'; END IF;
  IF has_function_privilege('anon', 'public.add_group_member_by_email(uuid,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Anonymous must not execute add_group_member_by_email';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.add_group_member_by_email(uuid,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Authenticated users must retain the group invitation RPC';
  END IF;
END;
$function$;
