import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("parent approval email sends use an atomic per-athlete service-only cooldown", () => {
  const migration = read("../supabase/migrations/20261129155240_parent_approval_email_send_rate_limit.sql");
  const edgeFunction = read("../supabase/functions/start-parent-approval/index.ts");
  const sql = read("../tests/sql/parent-approval-email-rate-limit-integration.sql");
  const workflow = read("../.github/workflows/security-sql-integration.yml");

  assert.match(migration, /user_id uuid PRIMARY KEY/);
  assert.match(migration, /next_allowed_at <= v_now/);
  assert.match(migration, /interval '5 minutes'/);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.claim_parent_approval_email_send\(uuid\)[\s\S]*?FROM PUBLIC, anon, authenticated/i);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.claim_parent_approval_email_send\(uuid\)[\s\S]*?TO service_role/i);
  assert.match(edgeFunction, /claim_parent_approval_email_send/);
  assert.match(edgeFunction, /if \(!sendClaim\)/);
  assert.match(edgeFunction, /wait five minutes/i);
  assert.match(sql, /A second parent approval email send bypassed the cooldown/);
  assert.match(sql, /Authenticated user can invoke the service-only parent email limiter/);
  assert.match(workflow, /parent-approval-email-rate-limit-integration\.sql/);
});

test("parent approval uses the server-verified profile name, not a client-supplied email name", () => {
  const edgeFunction = read("../supabase/functions/start-parent-approval/index.ts");
  assert.match(edgeFunction, /select\('date_of_birth,full_name'\)/);
  assert.match(edgeFunction, /profileRow\.full_name \|\| 'your athlete'/);
  assert.doesNotMatch(edgeFunction, /String\(body\.full_name \|\| 'your athlete'\)/);
});
