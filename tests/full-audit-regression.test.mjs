import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("profile Academy and Coach relationship pointers are server-owned", () => {
  const migration = read("../supabase/migrations/20261129155210_harden_profile_relationship_authority.sql");
  const sql = read("../tests/sql/profile-relationship-authority-assertions.sql");
  const workflow = read("../.github/workflows/security-sql-integration.yml");

  assert.match(migration, /current_user IN \('postgres', 'service_role'\)/i);
  assert.match(migration, /NEW\.academy_id := NULL/);
  assert.match(migration, /NEW\.coach_user_id := NULL/);
  assert.match(migration, /NEW\.academy_id IS DISTINCT FROM OLD\.academy_id/);
  assert.match(migration, /NEW\.coach_user_id IS DISTINCT FROM OLD\.coach_user_id/);
  assert.match(migration, /CREATE TRIGGER guard_profile_relationship_authority/i);
  assert.match(migration, /athlete_m\.role = 'athlete'/);
  assert.match(migration, /athlete_m\.status = 'active'/);
  assert.match(migration, /coach_m\.status = 'active'/);
  assert.match(migration, /a\.owner_user_id = auth\.uid\(\)/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION private\.user_can_manage_athlete/);
  assert.match(migration, /athlete_m\.status = 'active'/);
  assert.match(sql, /could rewrite profiles\.academy_id/i);
  assert.match(sql, /gained athlete management access from profiles\.academy_id alone/i);
  assert.match(sql, /Suspended Academy athlete membership retained Coach management access/i);
  assert.match(sql, /could rewrite profiles\.coach_user_id/i);
  assert.match(sql, /profiles\.academy_id alone/i);
  assert.match(sql, /Suspended Academy athlete membership retained Coach data access/i);
  assert.match(workflow, /Apply profile relationship authority migration/);
  assert.match(workflow, /profile-relationship-authority-assertions\.sql/);
});

test("billing status fails closed on errors from any of its database queries", () => {
  const source = read("../netlify/functions/payment-status.mjs");
  assert.match(source, /verificationResult\.error \|\| subscriptionResult\.error \|\| ordersResult\.error/);
  assert.match(source, /if \(queryError\)/);
  assert.match(source, /verificationResult\.data \|\| null/);
  assert.match(source, /subscriptionResult\.data \|\| null/);
  assert.match(source, /ordersResult\.data \|\| \[\]/);
  assert.match(source, /\.order\("updated_at", \{ ascending: false \}\)\s*\.limit\(1\)\s*\.maybeSingle\(\)/);
});

test("mobile AuthContext clears settled timeout handles", () => {
  const source = read("../AthleteN-Mobile/src/context/AuthContext.tsx");
  assert.match(source, /const timeoutId = setTimeout/);
  assert.match(source, /clearTimeout\(timeoutId\)/);
  assert.match(source, /Promise\.resolve\(promise\)\.then/);
});

test("push-token persistence and cleanup are serialized across account changes", () => {
  const source = read("../AthleteN-Mobile/src/lib/push-notifications.ts");
  assert.match(source, /let pushTokenWriteQueue: Promise<void>/);
  assert.match(source, /function serializePushTokenWrite/);
  assert.match(source, /serializePushTokenWrite\(async \(\) => \{/);
  assert.match(source, /if \(generation !== pushRegistrationGeneration\) return false/);
  assert.match(source, /const generation = \+\+pushRegistrationGeneration/);
  assert.match(source, /if \(generation === pushRegistrationGeneration && registeredPushUserId === userId\)/);
});

test("analytics state is invalidated and hidden when the signed-in user changes", () => {
  const source = read("../AthleteN-Mobile/src/app/(tabs)/analytics.tsx");
  assert.match(source, /const activeUserId = useRef<string \| null>\(null\)/);
  assert.match(source, /const requestVersion = useRef\(0\)/);
  assert.match(source, /if \(activeUserId\.current !== uid\)/);
  assert.match(source, /requestId !== requestVersion\.current \|\| activeUserId\.current !== uid/);
  assert.match(source, /dataBelongsToCurrentUser/);
  assert.match(source, /const visibleTraining = dataBelongsToCurrentUser \? training : \[\]/);
});
