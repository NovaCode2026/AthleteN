import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { readMigration } from "./helpers/read-migration.mjs";

const migration = readMigration("coach_athlete_schedule_precedence_and_rls");
const authContext = readFileSync(new URL("../AthleteN-Mobile/src/context/AuthContext.tsx", import.meta.url), "utf8");
const athleteHome = readFileSync(new URL("../AthleteN-Mobile/src/app/home.tsx", import.meta.url), "utf8");
const athleteCalendar = readFileSync(new URL("../AthleteN-Mobile/src/app/(tabs)/calendar.tsx", import.meta.url), "utf8");
const coachTraining = readFileSync(new URL("../AthleteN-Mobile/src/app/coach-training.tsx", import.meta.url), "utf8");
const coachAthleteDetail = readFileSync(new URL("../AthleteN-Mobile/src/app/coach-athlete-detail.tsx", import.meta.url), "utf8");
const academyOps = readFileSync(new URL("../AthleteN-Mobile/src/app/academy-operations.tsx", import.meta.url), "utf8");
const academyHome = readFileSync(new URL("../AthleteN-Mobile/src/app/(tabs)/academy.tsx", import.meta.url), "utf8");
const webCoachAcademy = readFileSync(new URL("../src/components/coach/CoachAcademyDashboard.tsx", import.meta.url), "utf8");
const webAcademyOperations = readFileSync(new URL("../src/components/coach/AcademyManagementSuite.tsx", import.meta.url), "utf8");

test("Academy schedules have an explicit canonical owner and Coach fallback is nullable", () => {
  assert.match(migration, /ADD COLUMN IF NOT EXISTS academy_id uuid REFERENCES public\.academies/);
  assert.match(migration, /VALUES\(\s*v_uid, NULL,/);
  assert.match(migration, /VALUES\(\s*p_coach_user_id, v_academy,/);
});

test("Academy assignment creates the canonical Coach-Athlete relationship and profile pointer", () => {
  assert.match(migration, /INSERT INTO public\.coach_athlete_links\([\s\S]*?coach_user_id, athlete_user_id, academy_id, status/);
  assert.match(migration, /UPDATE public\.profiles[\s\S]*?SET coach_user_id = p_coach_user_id,[\s\S]*?academy_id = v_academy/);
  assert.match(migration, /INSERT INTO public\.training_group_members/);
});

test("Coach fallback cannot create a competing schedule where Academy already owns one", () => {
  assert.match(migration, /academy_group\.academy_id = l\.academy_id/);
  assert.match(migration, /This athlete already has an active Academy schedule/);
  assert.match(migration, /Every selected athlete must be actively connected to this Coach/);
});

test("age and guardian approval checks remain mandatory for Coach and Athlete group creation", () => {
  assert.match(migration, /public\.is_age_approved\(v_uid\)/);
  assert.match(migration, /private\.user_age_is_approved\(p_coach_user_id\)/);
  assert.match(migration, /private\.user_age_is_approved\(v_athlete\)/);
  assert.match(migration, /public\.is_age_approved\(v_uid\)/);
  assert.match(coachTraining, /Complete the required age\/guardian approval/);
  assert.match(academyHome, /required age\/guardian approval/);
});

test("Academy owner can save own Coach operations and notification preferences without self-granting staff privileges", () => {
  assert.match(migration, /CREATE POLICY academy_coach_attendance_insert[\s\S]*?private\.user_is_approved_academy_admin\(academy_id\)/);
  assert.match(migration, /CREATE POLICY academy_coach_availability_write[\s\S]*?private\.user_is_approved_academy_admin\(academy_id\)/);
  assert.match(migration, /CREATE POLICY academy_notification_preferences_write[\s\S]*?private\.user_is_approved_academy_admin\(academy_id\)/);
  assert.match(academyOps, /activeCoachMembers=members\.filter\(x=>x\.role==='coach'&&x\.status==='active'\)/);
  assert.match(academyOps, /SELECT AN ACTIVE ACADEMY COACH/);
});

test("Academy RLS visibility uses the canonical Academy id stored on a group", () => {
  assert.match(migration, /coalesce\(g\.academy_id, coach_profile\.academy_id\)/);
  assert.match(migration, /is_academy_admin_for_training_group/);
  assert.match(migration, /is_academy_admin_for_training_session/);
});

test("all shared Coach-Athlete schedule and attendance tables are enabled for Realtime", () => {
  for (const table of [
    "coach_athlete_links",
    "training_groups",
    "training_group_members",
    "training_group_sessions",
    "training_group_attendance"
  ]) {
    assert.match(migration, new RegExp("'" + table + "'"));
    assert.match(authContext, new RegExp("table: '" + table + "'"));
  }
  assert.match(authContext, /'academy_memberships'/);
  assert.match(authContext, /table: 'training_groups', filter: null/);
  assert.match(authContext, /table: 'training_group_members', filter: null/);
  assert.match(authContext, /table: 'training_group_sessions', filter: null/);
  assert.match(authContext, /table: 'training_group_attendance', filter: null/);
});

test("Athlete home and calendar prefer Academy schedules and fall back to Coach schedules", () => {
  assert.match(athleteHome, /UPCOMING COACH SCHEDULE/);
  assert.match(athleteHome, /academyGroups\.length\?academyGroups:visibleGroups\.filter/);
  assert.match(athleteCalendar, /academyGroups\.length\?academyGroups:visibleGroups\.filter/);
  assert.match(coachTraining, /ACADEMY-CONTROLLED SCHEDULE/);
  assert.match(coachAthleteDetail, /SHARED TRAINING SCHEDULE/);
  assert.match(coachAthleteDetail, /attendance_status/);
  assert.match(coachAthleteDetail, /syncVersion/);
  assert.match(academyHome, /ACADEMY-CONTROLLED/);
});

test("web Academy and Coach workspaces refresh shared links, schedules and attendance", () => {
  assert.match(webCoachAcademy, /training_group_attendance/);
  assert.match(webCoachAcademy, /training_group_sessions/);
  assert.match(webAcademyOperations, /academy-operations-sync-/);
  for (const table of [
    "academy_memberships",
    "coach_athlete_links",
    "academy_coach_attendance",
    "academy_coach_availability",
    "academy_notification_preferences",
    "training_groups",
    "training_group_members",
    "training_group_sessions",
    "training_group_attendance"
  ]) {
    assert.ok(webAcademyOperations.includes('table:"' + table + '"') || webCoachAcademy.includes('table:"' + table + '"'), "Missing web Realtime source: " + table);
  }
  assert.match(authContext, /academy_fee_invoices/);
  assert.match(authContext, /academy_athlete_transfer_requests/);
  assert.match(authContext, /academy_staff_assignments/);
});
