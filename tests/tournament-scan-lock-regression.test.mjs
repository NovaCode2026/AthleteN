import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("manual Tournament Scanner checks account and scan-history query errors without plan gates", () => {
  const source = read("../netlify/functions/tournament-scan.mjs");
  assert.match(source, /if \(profileError\)/);
  assert.match(source, /if \(profileError\)/);
  assert.doesNotMatch(source, /activeSubscriptions|subscriptionError|planIntervals/);
  assert.match(source, /if \(existingError\)/);
  assert.match(source, /createServerSupabaseClient\(\)/);
});

test("manual Tournament Scanner acquires and releases a shared per-source database lease", () => {
  const source = read("../netlify/functions/tournament-scan.mjs");
  assert.match(source, /rpc\("claim_tournament_scan_lock"/);
  assert.match(source, /if \(!scanClaimToken\)/);
  assert.match(source, /try \{\s*let status = "checked"/);
  assert.match(source, /finally \{[\s\S]*?rpc\("release_tournament_scan_lock"/);
});

test("scheduled Tournament Scanner shares the same lease and fair-use interval for all accounts", () => {
  const source = read("../netlify/functions/tournament-scan-scheduled.mjs");
  assert.match(source, /FREE_LAUNCH_SCAN_INTERVAL_HOURS = 12/);
  assert.doesNotMatch(source, /subscriptions|planIntervals|profileError|subscriptionError/);
  assert.match(source, /\.order\("next_check_at", \{ ascending: true \}\)/);
  assert.match(source, /rpc\("claim_tournament_scan_lock"/);
  assert.match(source, /if \(!claimToken\)/);
  assert.match(source, /rpc\("release_tournament_scan_lock"/);
});

test("Tournament Scanner lock SQL is per-user/source, time-bounded, and service-only", () => {
  const migration = read("../supabase/migrations/20261129155230_tournament_scan_single_flight_locks.sql");
  const sql = read("../tests/sql/tournament-scan-lock-integration.sql");
  const workflow = read("../.github/workflows/security-sql-integration.yml");
  assert.match(migration, /PRIMARY KEY \(user_id, source_url\)/);
  assert.match(migration, /lease_expires_at <= v_now/);
  assert.match(migration, /interval '2 minutes'/);
  assert.match(migration, /claim_token = EXCLUDED.claim_token/);
  assert.match(migration, /p_claim_token/);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.claim_tournament_scan_lock\(uuid,text\)[\s\S]*?FROM PUBLIC, anon, authenticated/i);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.claim_tournament_scan_lock\(uuid,text\)[\s\S]*?TO service_role/i);
  assert.match(sql, /Concurrent duplicate scan was allowed/);
  assert.match(sql, /A released scan lock was not reusable/);
  assert.match(sql, /Authenticated user can claim a privileged tournament scan lock/);
  assert.match(workflow, /tournament-scan-lock-integration\.sql/);
});

test("Tournament Scanner pins outbound sockets to the exact validated public DNS address", () => {
  const source = read("../netlify/functions/tournament-scan.mjs");
  assert.match(source, /async function resolvePublicHttpTarget/);
  assert.match(source, /addresses\.some\(\(entry\) => isBlockedIp\(entry\.address\)\)/);
  assert.match(source, /return \{ url, address: selected\.address, family: selected\.family \}/);
  assert.match(source, /function requestPinnedAddress/);
  assert.match(source, /lookup: pinnedLookup/);
  assert.match(source, /requestFunction\(url/);
  assert.match(source, /requestPinnedAddress\([\s\S]*?target\.address[\s\S]*?target\.family/);
  assert.doesNotMatch(source, /response = await fetch\(checkedUrl/);
  assert.match(source, /redirects <= 4/);
  assert.match(source, /new URL\(location, target\.url\)/);
});
