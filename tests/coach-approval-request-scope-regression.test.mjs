import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync(new URL(
  "../supabase/migrations/20261218140000_scope_coach_approval_requests_to_active_links.sql",
  import.meta.url,
), "utf8");

test("athlete approval requests require an active link to the exact Coach and Academy", () => {
  assert.match(migration, /\(SELECT auth\.uid\(\)\) = coach_approval_requests\.athlete_user_id/);
  assert.match(migration, /link\.athlete_user_id = coach_approval_requests\.athlete_user_id/);
  assert.match(migration, /link\.coach_user_id = coach_approval_requests\.coach_user_id/);
  assert.match(migration, /link\.status = 'active'/);
  assert.match(migration, /link\.academy_id IS NOT DISTINCT FROM coach_approval_requests\.academy_id/);
  assert.doesNotMatch(migration, /p\.coach_user_id\s*=\s*p\.coach_user_id/);
  assert.doesNotMatch(migration, /p\.academy_id\s*=\s*p\.academy_id/);
});
