import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const roleMigration = readFileSync(new URL("../supabase/migrations/20261119014928_revoke_unverified_product_role_switch.sql", import.meta.url), "utf8");
const budgetMigration = readFileSync(new URL("../supabase/migrations/20261119014946_athleten_ai_monthly_budget_ledger.sql", import.meta.url), "utf8");
const aiCoach = readFileSync(new URL("../netlify/functions/ai-coach.mjs", import.meta.url), "utf8");

test("unverified product-role switching is revoked from all client roles", () => {
  assert.match(roleMigration, /REVOKE ALL ON FUNCTION public\.switch_my_product_role\(text\) FROM PUBLIC/i);
  assert.match(roleMigration, /REVOKE ALL ON FUNCTION public\.switch_my_product_role\(text\) FROM anon/i);
  assert.match(roleMigration, /REVOKE ALL ON FUNCTION public\.switch_my_product_role\(text\) FROM authenticated/i);
});

test("AI budget ledger functions use a fixed empty search path and server-only grants", () => {
  assert.equal((budgetMigration.match(/SECURITY DEFINER SET search_path=''/gi) || []).length, 3);
  assert.match(budgetMigration, /REVOKE ALL ON FUNCTION public\.reserve_athleten_ai_budget\(date,integer,integer\) FROM public,anon,authenticated/i);
  assert.match(budgetMigration, /GRANT EXECUTE ON FUNCTION public\.reserve_athleten_ai_budget\(date,integer,integer\) TO service_role/i);
  assert.match(budgetMigration, /REVOKE ALL ON TABLE public\.athleten_ai_budget_monthly FROM public,anon,authenticated,service_role/i);
});

test("AI Coach uses a server-only free provider credential and bounds athlete context", () => {
  assert.match(aiCoach, /env\("GROQ_API_KEY"\)/);
  assert.match(aiCoach, /api\.groq\.com\/openai\/v1\/chat\/completions/);
  assert.match(aiCoach, /\.eq\("user_id", userId\)/);
  assert.match(aiCoach, /return settled\.flat\(\)\.slice\(0, 18\)/);
  assert.doesNotMatch(aiCoach, /from\("weight_logs"\)|from\("injuries"\)/);
});

const financeMigration = readFileSync(new URL("../supabase/migrations/20261119015254_finance_role_and_age_authorization_hardening.sql", import.meta.url), "utf8");

test("Coach and Academy finance access requires an approved account and matching product role", () => {
  assert.match(financeMigration, /public\.is_age_approved\(auth\.uid\(\)\)/);
  assert.match(financeMigration, /p\.role='coach'/);
  assert.match(financeMigration, /p\.role='academy_admin'/);
  assert.match(financeMigration, /set search_path=''/);
  assert.match(financeMigration, /REVOKE ALL ON FUNCTION public\.can_manage_finance_account\(uuid\) FROM public,anon/i);
  assert.match(financeMigration, /REVOKE ALL ON FUNCTION public\.get_or_create_my_coach_finance_account\(\) FROM public,anon/i);
});

const ageAccessMigration = readFileSync(new URL("../supabase/migrations/20261119015354_require_two_sided_age_approval_for_connected_athlete_access.sql", import.meta.url), "utf8");
const wellnessAgeMigration = readFileSync(new URL("../supabase/migrations/20261119015408_age_gate_connected_taekwondo_and_wellness_data.sql", import.meta.url), "utf8");

test("connected athlete access requires approval for both coach and athlete", () => {
  assert.match(ageAccessMigration, /public\.is_age_approved\(auth\.uid\(\)\)/);
  assert.match(ageAccessMigration, /private\.user_age_is_approved\(target_user_id\)/);
  assert.match(ageAccessMigration, /private\.user_age_is_approved\(p_athlete_user_id\)/);
  assert.match(ageAccessMigration, /a\.status='not_required' and a\.date_of_birth <=/);
  assert.equal((wellnessAgeMigration.match(/as restrictive for all to authenticated/g) || []).length, 9);
  const helperMigration = readFileSync(new URL("../supabase/migrations/20261119015503_use_authorized_age_gate_helper_for_wellness_rls.sql", import.meta.url), "utf8");
  assert.equal((helperMigration.match(/public\.can_view_athlete\(/g) || []).length, 18);
});
