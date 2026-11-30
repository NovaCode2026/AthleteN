import test from "node:test";
import assert from "node:assert/strict";
import { readMigration } from "./helpers/read-migration.mjs";
import { readFileSync } from "node:fs";

const migration = readMigration("coach_athlete_schedule_parity_realtime");
const authContext = readFileSync(new URL("../AthleteN-Mobile/src/context/AuthContext.tsx", import.meta.url), "utf8");
const coachTraining = readFileSync(new URL("../AthleteN-Mobile/src/app/coach-training.tsx", import.meta.url), "utf8");
const athleteCalendar = readFileSync(new URL("../AthleteN-Mobile/src/app/(tabs)/calendar.tsx", import.meta.url), "utf8");
const coachDetail = readFileSync(new URL("../AthleteN-Mobile/src/app/coach-athlete-detail.tsx", import.meta.url), "utf8");

test("canonical active Coach link synchronizes the athlete profile pointer", () => {
  assert.match(migration, /sync_profile_coach_from_active_link/);
  assert.match(migration, /coach_user_id=v_active_coach/);
  assert.match(migration, /coach_user_id=NULL/);
});

test("shared academy and Coach schedule tables are in Realtime publication", () => {
  for (const table of ["coach_athlete_links", "academy_memberships", "training_groups", "training_group_members", "training_group_sessions", "training_group_attendance"]) {
    assert.match(migration, new RegExp(table));
    assert.match(authContext, new RegExp(table));
  }
});

test("Coach training and connected athlete screens refresh from Realtime sync version", () => {
  assert.match(coachTraining, /syncVersion/);
  assert.match(coachTraining, /profile\?\.user_id,syncVersion/);
  assert.match(coachDetail, /syncVersion/);
});

test("athlete calendar includes linked Coach/Academy group schedule sessions", () => {
  assert.match(athleteCalendar, /training_group_members/);
  assert.match(athleteCalendar, /training_group_sessions/);
  assert.match(athleteCalendar, /coach_schedule/);
  assert.match(athleteCalendar, /syncVersion/);
});
