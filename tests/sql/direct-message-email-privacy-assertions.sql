\set ON_ERROR_STOP on

DO $function$
BEGIN
  IF has_function_privilege('anon', 'public.create_direct_conversation(text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Anonymous users must not execute email-based direct messaging';
  END IF;
  IF has_function_privilege('authenticated', 'public.create_direct_conversation(text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Authenticated clients must not execute email-based direct messaging';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.create_direct_conversation(text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Service role execution must be preserved';
  END IF;
END;
$function$;
