import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const plans = readFileSync('AthleteN-Mobile/src/app/plans.tsx', 'utf8');
const support = readFileSync('AthleteN-Mobile/src/app/support.tsx', 'utf8');

test('free launch offers Coach and Academy account-role requests with admin review', () => {
  assert.match(plans, /\/support\?role=coach/);
  assert.match(plans, /\/support\?role=academy_admin/);
  assert.match(plans, /AthleteN Admin reviews each request/);
  assert.match(plans, /does not immediately grant Coach or Academy permissions/);
  assert.doesNotMatch(plans, /create-checkout|monthlyPrice|yearlyPrice/);
});

test('role-review tickets are prefilled and forced private', () => {
  assert.match(support, /roleRequest=params\.role==='coach'\|\|params\.role==='academy_admin'/);
  assert.match(support, /Coach account role review/);
  assert.match(support, /Academy Admin account role review/);
  assert.match(support, /p_visibility:roleRequest\?'private':visibility/);
});

test('role assignment cannot be performed by the client', () => {
  assert.doesNotMatch(plans, /switch_my_product_role|setProfile\(\{[^}]*role/);
});
