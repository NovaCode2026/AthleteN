import test from "node:test";
import assert from "node:assert/strict";
import { readMigration } from "./helpers/read-migration.mjs";

const migration = readMigration("harden_academy_coach_attendance_audit");

test("coach attendance audit attribution is server-stamped, never client-trusted", () => {
  assert.match(migration, /NEW\.recorded_by := v_actor/);
  assert.match(migration, /BEFORE INSERT OR UPDATE ON public\.academy_coach_attendance/);
  assert.match(migration, /auth\.uid\(\)/);
  assert.match(migration, /guard_academy_coach_attendance_audit/);
});

test("attendance identity fields cannot be changed without Academy attendance permission", () => {
  assert.match(migration, /NEW\.academy_id IS DISTINCT FROM OLD\.academy_id/);
  assert.match(migration, /NEW\.coach_user_id IS DISTINCT FROM OLD\.coach_user_id/);
  assert.match(migration, /NEW\.attendance_date IS DISTINCT FROM OLD\.attendance_date/);
  assert.match(migration, /private\.user_has_academy_permission\(OLD\.academy_id, 'attendance\.manage'\)/);
  assert.match(migration, /Attendance record identity can only be changed by an authorized Academy manager/);
});

test("record id and creation timestamp are immutable and update timestamp is server-controlled", () => {
  assert.match(migration, /NEW\.id IS DISTINCT FROM OLD\.id/);
  assert.match(migration, /NEW\.created_at IS DISTINCT FROM OLD\.created_at/);
  assert.match(migration, /NEW\.updated_at := now\(\)/);
});

test("trusted server maintenance without auth context is allowed without overwriting attribution", () => {
  assert.match(migration, /IF v_actor IS NULL THEN/);
  assert.match(migration, /RETURN NEW/);
});
