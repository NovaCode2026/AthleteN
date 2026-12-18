-- The active web and Android clients address recipients by profile ID or
-- username. Keep email-based direct messaging closed to client roles because
-- it exposes auth.users registration state and enables unsolicited probing.
REVOKE ALL ON FUNCTION public.create_direct_conversation(text)
  FROM PUBLIC, anon, authenticated;
