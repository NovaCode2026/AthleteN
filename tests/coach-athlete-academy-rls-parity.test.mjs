import test from 'node:test';
import assert from 'node:assert/strict';
import { readMigration } from './helpers/read-migration.mjs';

const sql=readMigration('coach_athlete_schedule_parity_realtime');

test('shared schedule and relationship tables publish realtime changes',()=>{
 for(const table of ['coach_athlete_links','academy_memberships','training_groups','training_group_members','training_group_sessions','training_group_attendance']) assert.match(sql,new RegExp(table));
});

test('canonical active coach link updates the athlete profile pointer',()=>{
 assert.match(sql,/sync_profile_coach_from_active_link/);
 assert.match(sql,/coach_user_id=v_coach/);
 assert.match(sql,/coach_user_id=NULL/);
 assert.match(sql,/AFTER INSERT OR UPDATE OR DELETE/);
});

test('coach attendance permits self records for linked academy coach profiles',()=>{
 assert.match(sql,/academy_coach_attendance_insert/);
 assert.match(sql,/p\.role='coach'/);
 assert.match(sql,/recorded_by=auth\.uid\(\)/);
});

test('coach availability RLS allows self and authorized academy managers',()=>{
 assert.match(sql,/academy_coach_availability_write/);
 assert.match(sql,/coaches\.manage/);
});

test('notification preferences allow approved academy admin and active member self',()=>{
 assert.match(sql,/academy_notification_preferences_write/);
 assert.match(sql,/user_is_approved_academy_admin/);
});

test('migration does not remove age approval checks from training-group RPCs',()=>{
 assert.doesNotMatch(sql,/DROP FUNCTION.*create_coach_training_group/i);
 assert.doesNotMatch(sql,/is_age_approved\s*\(.*\)\s*then\s*null/i);
});
