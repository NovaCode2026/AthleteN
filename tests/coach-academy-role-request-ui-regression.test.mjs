import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const plans = readFileSync('AthleteN-Mobile/src/app/plans.tsx', 'utf8');
const support = readFileSync('AthleteN-Mobile/src/app/support.tsx', 'utf8');

test('Coach and Academy plans offer a private role-review request before checkout', () => {
  assert.match(plans, /\/support\?role=coach/);
  assert.match(plans, /\/support\?role=academy_admin/);
  assert.match(plans, /REQUEST ROLE REVIEW/);
  assert.match(plans, /approval.*separate.*billing/i);
});

test('role-review tickets are prefilled and forced private', () => {
  assert.match(support, /roleRequest=params\.role==='coach'\|\|params\.role==='academy_admin'/);
  assert.match(support, /Coach account role review/);
  assert.match(support, /Academy Admin account role review/);
  assert.match(support, /p_visibility:roleRequest\?'private':visibility/);
});

test('checkout remains disabled and subscription activation is not client-triggered', () => {
  assert.match(plans, /const PAID_CHECKOUT_ENABLED = false/);
  assert.match(plans, /create-checkout/);
  assert.doesNotMatch(plans, /switch_my_product_role/);
});
