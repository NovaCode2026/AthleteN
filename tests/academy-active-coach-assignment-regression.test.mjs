import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { readMigration } from "./helpers/read-migration.mjs";

const migration = readMigration("harden_academy_active_coach_assignment");
const workflow = readFileSync(new URL("../.github/workflows/security-sql-integration.yml", import.meta.url), "utf8");
const assertions = readFileSync(new URL("./sql/academy-management-suite-assertions.sql", import.meta.url), "utf8");

test("active Coach link changes serialize through the athlete profile row", () => {
  assert.match(migration, /FROM public\.profiles p[\s\S]*FOR UPDATE/);
  assert.match(migration, /BEFORE INSERT OR UPDATE ON public\.coach_athlete_links/);
});

test("only active Academy athletes and Coaches/Admins may be linked", () => {
  assert.match(migration, /An active Academy athlete membership is required/);
  assert.match(migration, /An active Academy Coach or Admin membership is required/);
});

test("one active Coach per athlete per Academy is enforced by the database guard", () => {
  assert.match(migration, /Athlete already has an active Coach in this Academy/);
  assert.match(migration, /identity fields are immutable/);
  assert.match(assertions, /A second active Academy Coach assignment was not blocked/);
  assert.match(assertions, /Active Coach link identity fields were mutable/);
});

test("guard is applied and tested in PostgreSQL security CI", () => {
  assert.match(workflow, /harden_academy_active_coach_assignment\.sql/);
  assert.match(workflow, /Apply Academy active Coach assignment guard/);
});
