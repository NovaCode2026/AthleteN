import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const runbook = readFileSync(new URL("../supabase/operations/2026-12-04-rls-initplan-policy-remediation.sql", import.meta.url), "utf8");
const assertions = readFileSync(new URL("./sql/rls-initplan-policy-remediation-assertions.sql", import.meta.url), "utf8");

test("RLS performance runbook is guarded against a changed live policy catalog", () => {
  assert.match(runbook, /OPERATIONAL SQL ONLY/);
  assert.match(runbook, /NOT a Supabase migration/);
  assert.match(runbook, /IF actual IS DISTINCT FROM expected THEN/);
  assert.match(runbook, /COLLATE "C"/);
  assert.equal((runbook.match(/^ALTER POLICY /gm) || []).length, 34);
});

test("RLS runbook changes only row-independent auth.uid calls and does not alter privileges", () => {
  assert.equal((runbook.match(/\(select auth\.uid\(\)\)/g) || []).length, 101);
  assert.doesNotMatch(runbook, /\b(?:CREATE|DROP) POLICY\b|\b(?:GRANT|REVOKE)\b/i);
  assert.match(assertions, /Expected zero unwrapped auth\.uid\(\) policy expressions/);
});

test("staging assertion script checks the post-remediation policy catalog", () => {
  assert.match(assertions, /FROM pg_policies/);
  assert.match(assertions, /IF remaining <> 0 THEN/);
});
