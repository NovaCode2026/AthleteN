import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration=readFileSync(new URL("../supabase/migrations/20261130101500_harden_academy_tournament_read_membership.sql",import.meta.url),"utf8");

test("Academy tournament reads use active memberships instead of profiles.academy_id",()=>{
  assert.match(migration,/DROP POLICY IF EXISTS "Academy staff can view academy competitions"/);
  assert.match(migration,/viewer_membership\.user_id = \(SELECT auth\.uid\(\)\)/);
  assert.match(migration,/viewer_membership\.status = 'active'/);
  assert.match(migration,/viewer_membership\.role IN \('coach', 'academy_admin'\)/);
  assert.match(migration,/athlete_membership\.status = 'active'/);
  assert.match(migration,/athlete_membership\.role = 'athlete'/);
  assert.match(migration,/a\.owner_user_id = \(SELECT auth\.uid\(\)\)/);
  assert.doesNotMatch(migration,/profiles\.academy_id/);
});
