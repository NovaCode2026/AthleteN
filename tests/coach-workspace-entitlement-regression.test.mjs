import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("Coach dashboard derives access from a live Coach subscription or active Academy seat", () => {
  const source = read("../AthleteN-Mobile/src/app/(tabs)/coach.tsx");
  assert.match(source, /\.eq\('plan_id', 'coach'\)/);
  assert.match(source, /\.in\('status', \['active','trialing'\]\)/);
  assert.match(source, /current_period_end\.gt\./);
  assert.match(source, /\.eq\('role', 'coach'\)\.eq\('status', 'active'\)/);
  assert.match(source, /academy_coach_seats/);
  assert.match(source, /\.eq\('status', 'active'\)/);
  assert.match(source, /const hasWorkspace = paid \|\| !!seat/);
  assert.doesNotMatch(source, /profile\.plan_id === 'coach'/);
});

test("Coach without workspace access receives only Plans, Connect Academy and Support actions", () => {
  const source = read("../AthleteN-Mobile/src/app/(tabs)/coach.tsx");
  const gate = source.slice(source.indexOf("if (!coachAccess.loading && !hasCoachWorkspace)"), source.indexOf("return <Screen bottomBar={<CoachNav"));
  assert.match(gate, /router\.push\('\/plans'\)/);
  assert.match(gate, /router\.push\('\/coach-profile'\)/);
  assert.match(gate, /router\.push\('\/support'\)/);
  assert.doesNotMatch(gate, /coach-athletes|coach-training|coach-competition|scanner/);
  assert.match(source, /if \(coachAccess\.failed\)/);
});

test("Coach-owned roster, approval, competition and athlete-profile access are entitlement checked in SQL", () => {
  const migration = read("../supabase/migrations/20261203182000_enforce_coach_entitlements_on_athlete_data.sql");
  assert.match(migration, /private\.user_has_coach_workspace\(auth\.uid\(\)\)/);
  assert.match(migration, /coach_approval_requests_entitlement_restrictive[\s\S]*?AS RESTRICTIVE/);
  assert.match(migration, /tournaments_coach_entitlement_restrictive[\s\S]*?AS RESTRICTIVE/);
  assert.match(migration, /taekwondo_belt_history_coach_entitlement_restrictive[\s\S]*?AS RESTRICTIVE/);
  assert.match(migration, /taekwondo_weight_decisions_coach_entitlement_restrictive[\s\S]*?AS RESTRICTIVE/);
  assert.match(migration, /private\.user_can_manage_athlete/);
});

test("Academy-led training groups remain visible and manageable by Academy admins without a Coach assignment", () => {
  const migration = read("../supabase/migrations/20261203181000_harden_coach_workspace_rls_and_academy_led_training.sql");
  assert.match(migration, /private\.is_academy_admin_for_training_group[\s\S]*?g\.academy_id IS NOT NULL/);
  assert.match(migration, /private\.is_academy_admin_for_training_session[\s\S]*?g\.academy_id IS NOT NULL/);
  assert.match(migration, /private\.can_manage_training_group_attendance[\s\S]*?private\.user_is_academy_admin/);
  assert.match(migration, /p_coach_user_id uuid/);
  assert.match(migration, /IF p_coach_user_id IS NOT NULL THEN/);
  assert.match(migration, /active Academy-sponsored seat required|active Academy-sponsored seat/);
  assert.match(migration, /academy_id, created_by/);
});

test("a personal Coach subscription does not grant blanket Academy athlete access without that Academy's sponsored seat", () => {
  const migration = read("../supabase/migrations/20261203183000_scope_academy_athlete_access_to_sponsored_seat.sql");
  assert.match(migration, /staff_membership\.role = 'academy_admin'/);
  assert.match(migration, /staff_membership\.role = 'coach'/);
  assert.match(migration, /academy_coach_seats seat/);
  assert.match(migration, /seat\.academy_id = staff_membership\.academy_id/);
  assert.match(migration, /seat\.coach_user_id = staff_membership\.user_id/);
  assert.match(migration, /seat\.status = 'active'/);
});

test("Academy owners retain athlete access while Coaches require a seat in the same Academy", () => {
  const migration = read("../supabase/migrations/20261203184000_include_academy_owners_in_coach_athlete_access.sql");
  assert.match(migration, /private\.user_is_academy_admin\(academy\.id\)/);
  assert.match(migration, /coach_membership\.academy_id=academy\.id/);
  assert.match(migration, /seat\.academy_id=coach_membership\.academy_id/);
  assert.match(migration, /seat\.status='active'/);
});

test("remaining Coach-owned plans, attendance, availability and assignment history require a live entitlement", () => {
  const migration = read("../supabase/migrations/20261203185000_extend_coach_entitlements_to_plans_and_availability.sql");
  for (const policy of [
    "academy_coach_attendance_entitlement_restrictive",
    "academy_coach_availability_entitlement_restrictive",
    "training_plans_coach_entitlement_restrictive",
    "training_group_coach_assignments_entitlement_restrictive",
  ]) {
    assert.ok(migration.includes(policy));
  }
  assert.match(migration, /AS RESTRICTIVE FOR ALL TO authenticated/);
  assert.match(migration, /private\.current_user_has_coach_workspace\(\)/);
});
