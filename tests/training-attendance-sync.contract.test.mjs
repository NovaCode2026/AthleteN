import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync(
  new URL('../supabase/migrations/20261220133000_sync_group_attendance_to_athlete_training_history.sql', import.meta.url),
  'utf8'
);
const trainingScreen = readFileSync(
  new URL('../AthleteN-Mobile/src/app/training.tsx', import.meta.url),
  'utf8'
);

test('coach and academy attendance creates one canonical athlete training record', () => {
  assert.match(migration, /source_training_group_session_id uuid/);
  assert.match(migration, /CREATE UNIQUE INDEX IF NOT EXISTS training_sessions_group_session_athlete_uidx/);
  assert.match(migration, /attendance\.status IN \('present', 'late'\)/);
  assert.match(migration, /greatest\(1, coalesce\(group_row\.duration_minutes, 1\)\)/);
  assert.match(migration, /ON CONFLICT \(source_training_group_session_id, user_id\)/);
});

test('attendance changes and session schedule edits keep generated records in sync', () => {
  assert.match(migration, /AFTER INSERT OR UPDATE OR DELETE ON public\.training_group_attendance/);
  assert.match(migration, /AFTER UPDATE ON public\.training_group_sessions/);
  assert.match(migration, /AFTER UPDATE ON public\.training_groups/);
  assert.match(migration, /DELETE FROM public\.training_sessions generated/);
  assert.match(migration, /session\.status <> 'cancelled'/);
});

test('athlete training history identifies synced records and protects them from manual deletion', () => {
  assert.match(trainingScreen, /source_training_group_session_id/);
  assert.match(trainingScreen, /source_group_name/);
  assert.match(trainingScreen, /source_start_time/);
  assert.match(trainingScreen, /Attendance-linked record/);
  assert.match(trainingScreen, /!item\.source_training_group_session_id/);
});
