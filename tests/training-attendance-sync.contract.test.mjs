import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync(
  new URL('../supabase/migrations/20261220133000_sync_group_attendance_to_athlete_training_history.sql', import.meta.url),
  'utf8'
);
const edgeCaseMigration = readFileSync(
  new URL('../supabase/migrations/20261220151500_harden_training_attendance_edge_cases.sql', import.meta.url),
  'utf8'
);
const trainingScreen = readFileSync(
  new URL('../AthleteN-Mobile/src/app/training.tsx', import.meta.url),
  'utf8'
);
const coachTrainingScreen = readFileSync(
  new URL('../AthleteN-Mobile/src/app/coach-training.tsx', import.meta.url),
  'utf8'
);
const academyScreen = readFileSync(
  new URL('../AthleteN-Mobile/src/app/(tabs)/academy.tsx', import.meta.url),
  'utf8'
);

test('one completed group session creates at most one canonical athlete training record', () => {
  assert.match(migration, /source_training_group_session_id uuid/);
  assert.match(migration, /CREATE UNIQUE INDEX IF NOT EXISTS training_sessions_group_session_athlete_uidx/);
  assert.match(migration, /a\.status IN \('present','late'\)/);
  assert.match(migration, /s\.status = 'completed'/);
  assert.match(migration, /s\.locked = true/);
  assert.match(migration, /ON CONFLICT \(source_training_group_session_id, user_id\)/);
});

test('scheduled and cancelled sessions never count as completed training', () => {
  assert.match(migration, /s\.status = 'completed'[\s\S]*?s\.locked = true/);
  assert.match(migration, /DELETE FROM public\.training_sessions generated/);
  assert.match(coachTrainingScreen, /status:'completed'/);
  assert.match(coachTrainingScreen, /Session is in the future/);
  assert.match(coachTrainingScreen, /Mark every active athlete/);
  assert.match(migration, /validate_training_group_session_completion/);
  assert.match(migration, /Mark attendance for every active athlete/);
});

test('session and actual attendance durations are snapshotted', () => {
  assert.match(migration, /ADD COLUMN IF NOT EXISTS duration_minutes integer/);
  assert.match(migration, /ADD COLUMN IF NOT EXISTS attended_minutes integer/);
  assert.match(migration, /source_actual_minutes/);
  assert.match(migration, /completed_at timestamptz/);
  assert.match(migration, /coalesce\(s\.completed_at, s\.updated_at\)/);
  assert.match(migration, /status = 'scheduled' AND locked = false/);
  assert.match(migration, /p_duration_minutes/);
  assert.match(coachTrainingScreen, /ACTUAL MINUTES ATTENDED/);
});

test('attendance moves update both the previous and new source sessions', () => {
  assert.match(migration, /v_old_session := OLD\.session_id/);
  assert.match(migration, /v_new_session := NEW\.session_id/);
  assert.match(migration, /sync_training_group_session_training_records\(v_old_session\)/);
  assert.match(migration, /sync_training_group_session_training_records\(v_new_session\)/);
  assert.match(migration, /IF TG_OP <> 'INSERT'[\s\S]*?OLD\.session_id[\s\S]*?IF TG_OP <> 'DELETE'[\s\S]*?NEW\.session_id/);
});

test('attendance changes are audited and locked records cannot be silently edited', () => {
  assert.match(migration, /training_group_attendance_audit/);
  assert.match(migration, /audit_training_group_attendance_change/);
  assert.match(migration, /guard_locked_training_group_attendance/);
  assert.match(migration, /Attendance is locked for this session/);
  assert.match(migration, /source_session_deleted_at timestamptz/);
  assert.match(migration, /historical training entry is retained/);
  assert.match(migration, /generated\.source_completed_at IS NULL/);
});

test('athletes can request a review without editing coach-owned attendance', () => {
  assert.match(migration, /CREATE TABLE IF NOT EXISTS public\.training_attendance_disputes/);
  assert.match(migration, /training_attendance_disputes_insert/);
  assert.match(migration, /training_attendance_disputes_one_open_per_athlete_session_uidx/);
  assert.match(migration, /athlete_user_id = \(SELECT auth\.uid\(\)\)/);
  assert.match(trainingScreen, /training_attendance_disputes/);
  assert.match(trainingScreen, /REPORT AN ATTENDANCE ISSUE/);
  assert.match(coachTrainingScreen, /ATHLETE ATTENDANCE REVIEW REQUESTS/);
  assert.match(coachTrainingScreen, /reviewAttendanceDispute/);
});

test('training history identifies synced records, includes them in workload, and protects them from manual deletion', () => {
  assert.match(trainingScreen, /source_training_group_session_id/);
  assert.match(trainingScreen, /source_group_name/);
  assert.match(trainingScreen, /source_start_time/);
  assert.match(trainingScreen, /Attendance-linked record/);
  assert.match(trainingScreen, /!item\.source_training_group_session_id/);
  assert.match(trainingScreen, /items\.filter\(x=>String\(x\.session_date\)/);
});

test('Academy training groups work without a Coach or Coach subscription', () => {
  assert.match(migration, /Coach assignment is explicitly optional/);
  assert.match(migration, /IF p_coach_user_id IS NOT NULL THEN/);
  assert.match(migration, /Keep any separately established Coach relationship unchanged/);
  assert.match(academyScreen, /Academy-led · no Coach assigned/);
  assert.match(academyScreen, /without assigning a Coach/);
  assert.match(academyScreen, /COACH · OPTIONAL/);
});

test('Academy administrators can mark and finalize attendance without a Coach', () => {
  assert.match(migration, /academy_complete_training_group_session/);
  assert.match(migration, /Academy administrator permission required/);
  assert.match(academyScreen, /Academy administrators can mark attendance and complete sessions directly/);
  assert.match(academyScreen, /setAcademyAttendanceStatus/);
  assert.match(academyScreen, /Attendance can be recorded on or after the training date/);
  assert.match(academyScreen, /COMPLETE SESSION & SYNC TRAINING HISTORY/);
});

test('temporary timing changes affect one session and notify all affected users', () => {
  assert.match(migration, /academy_update_training_group_session_timing/);
  assert.match(migration, /academy_restore_training_group_session_timing/);
  assert.match(migration, /original session timing is already in the past/);
  assert.match(migration, /timing_original_session_date/);
  assert.match(migration, /timing_original_start_time/);
  assert.match(migration, /Only unlocked scheduled sessions can receive a temporary timing change/);
  assert.match(migration, /Temporary training time changed/);
  assert.match(migration, /Original training time restored/);
  assert.match(migration, /This change applies to this session only/);
  assert.match(migration, /SELECT m\.athlete_user_id AS user_id/);
  assert.match(migration, /SELECT v_coach WHERE v_coach IS NOT NULL/);
  assert.match(migration, /SELECT v_academy_owner WHERE v_academy_owner IS NOT NULL/);
  assert.match(academyScreen, /CHANGE THIS SESSION ONLY/);
  assert.match(academyScreen, /SAVE & NOTIFY USERS/);
  assert.match(academyScreen, /RESTORE ORIGINAL TIMING/);
  assert.match(academyScreen, /restoreTemporaryTimingChange/);
  assert.match(academyScreen, /weekly group schedule is unchanged/);
});


test('attendance writes serialize with session completion and empty rosters cannot be finalized', () => {
  assert.match(edgeCaseMigration, /ORDER BY s\.id\s+FOR UPDATE/);
  assert.match(edgeCaseMigration, /Attendance is locked for this session/);
  assert.ok(edgeCaseMigration.includes("Attendance cannot be recorded before the training date"));
  assert.ok(edgeCaseMigration.includes("NEW.locked IS TRUE AND OLD.locked IS DISTINCT FROM TRUE"));
  assert.match(edgeCaseMigration, /v_active_count = 0/);
  assert.match(edgeCaseMigration, /A training session needs at least one active athlete/);
  assert.match(edgeCaseMigration, /Completed sessions cannot be reopened, unlocked or edited/);
  assert.match(edgeCaseMigration, /BEFORE UPDATE ON public\.training_group_sessions/);
  assert.match(migration, /CREATE TRIGGER training_group_attendance_lock_guard/);
  assert.match(migration, /BEFORE INSERT OR UPDATE OR DELETE ON public\.training_group_attendance/);
  assert.match(edgeCaseMigration, /Mark attendance for every active athlete/);
  assert.match(academyScreen, /Add at least one active athlete to this training group/);
  assert.match(academyScreen, /attendanceAthletes\.length>0/);
});

test('recurring Coach group creation also batches notifications to one per athlete', () => {
  assert.match(edgeCaseMigration, /CREATE OR REPLACE FUNCTION public\.create_coach_training_group/);
  assert.match(edgeCaseMigration, /set_config\('app\.athleten_suppress_session_notifications', 'on', true\)/);
  assert.match(edgeCaseMigration, /set_config\('app\.athleten_suppress_session_notifications', 'off', true\)/);
  assert.match(edgeCaseMigration, /Your Coach created/);
  assert.match(edgeCaseMigration, /SELECT DISTINCT gm\.athlete_user_id/);
});

test('recurring Academy group creation sends one group-level notification, not one alert per session', () => {
  assert.match(migration, /set_config\('app\.athleten_suppress_session_notifications', 'on', true\)/);
  assert.match(migration, /set_config\('app\.athleten_suppress_session_notifications', 'off', true\)/);
  assert.match(migration, /current_setting\('app\.athleten_suppress_session_notifications', true\)/);
  assert.match(migration, /'New training group'/);
  assert.match(migration, /SELECT DISTINCT recipients\.user_id/);
  assert.match(migration, /training_group_session_id/);
});

test('future and locked Academy attendance screens are explicitly read-only', () => {
  assert.match(academyScreen, /UPCOMING · ATTENDANCE NOT OPEN/);
  assert.match(academyScreen, /LOCKED · ATTENDANCE READ-ONLY/);
  assert.match(academyScreen, /CANCELLED · READ-ONLY/);
  assert.ok(academyScreen.includes("s.status==='cancelled'?'CANCELLED':s.locked?'LOCKED'"));
  assert.match(academyScreen, /attendanceSession\.session_date>getIndiaDateIso\(\)/);
  assert.match(academyScreen, /attendanceSession\.session_date<=getIndiaDateIso\(\)/);
  assert.match(academyScreen, /attendance opens on the scheduled date/);
  assert.match(academyScreen, /value\.toUpperCase\(\)/);
  assert.match(academyScreen, /attendanceAthletes\.filter\(\(athlete:any\)/);
});
