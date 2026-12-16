import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

test("group-member email lookup checks caller permissions before reading auth.users", async () => {
  const migration = await readFile(
    new URL("../supabase/migrations/20261216123000_harden_group_member_email_lookup.sql", import.meta.url),
    "utf8",
  );
  const authorizationCheck = migration.indexOf("FROM public.conversation_members cm");
  const emailLookup = migration.indexOf("FROM auth.users u");
  assert.ok(authorizationCheck >= 0 && emailLookup > authorizationCheck);
  assert.match(migration, /RAISE EXCEPTION 'Group member invitation unavailable'/);
  assert.match(migration, /SET search_path = ''/);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.add_group_member_by_email\(uuid, text\) FROM PUBLIC, anon/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.add_group_member_by_email\(uuid, text\) TO authenticated/);
  assert.match(migration, /PERFORM public\.add_group_member_by_user\(p_conversation_id, v_member\)/);
});
