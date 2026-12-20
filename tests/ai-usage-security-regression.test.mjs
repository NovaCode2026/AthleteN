import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync(new URL("../supabase/migrations/20261116043000_server_only_ai_usage_metering.sql", import.meta.url), "utf8");
const endpoint = readFileSync(new URL("../netlify/functions/ai-coach.mjs", import.meta.url), "utf8");
const mobileCoach = readFileSync(new URL("../AthleteN-Mobile/src/app/ai-coach.tsx", import.meta.url), "utf8");
const mobileReports = readFileSync(new URL("../AthleteN-Mobile/src/app/(tabs)/reports.tsx", import.meta.url), "utf8");
const academy = readFileSync(new URL("../AthleteN-Mobile/src/app/(tabs)/academy.tsx", import.meta.url), "utf8");
const webCoach = readFileSync(new URL("../src/components/ai/AiCoachReliable.tsx", import.meta.url), "utf8");
const webReports = readFileSync(new URL("../src/components/reports/IntelligenceReportsPage.tsx", import.meta.url), "utf8");

test("AI quota reservation and cancellation are server-role-only", () => {
  assert.match(migration, /SECURITY DEFINER[\s\S]*IF coalesce\(auth\.role\(\), ''\) <> 'service_role'/i);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.reserve_ai_usage\(uuid, text, text, integer\)\s+FROM PUBLIC, anon, authenticated/i);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.reserve_ai_usage\(uuid, text, text, integer\)\s+TO service_role/i);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.cancel_ai_usage\(uuid, uuid\)\s+FROM PUBLIC, anon, authenticated/i);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.cancel_ai_usage\(uuid, uuid\)\s+TO service_role/i);
});

test("authenticated clients cannot insert or modify AI usage ledger rows", () => {
  assert.match(migration, /REVOKE INSERT, UPDATE, DELETE ON TABLE public\.ai_usage_events\s+FROM anon, authenticated/i);
  assert.match(migration, /DROP POLICY IF EXISTS ai_usage_insert_reservation ON public\.ai_usage_events/i);
  assert.match(migration, /DROP POLICY IF EXISTS ai_usage_update_reservation ON public\.ai_usage_events/i);
});

test("AI Coach uses authenticated Groq access without subscription or monthly per-user quotas", () => {
  assert.match(endpoint, /env\("GROQ_API_KEY"\)/);
  assert.match(endpoint, /api\.groq\.com\/openai\/v1\/chat\/completions/);
  assert.match(endpoint, /supabase\.auth\.getUser\(accessToken\)/);\n  assert.match(endpoint, /rpc\("is_age_approved", \{ p_user_id: userId \}\)/);\n  assert.match(endpoint, /Account approval is required before using AI Coach/);
  assert.match(endpoint, /body\.providerConsent !== true/);
  assert.match(endpoint, /No subscription or per-user monthly quota during the free-launch phase/);
  assert.doesNotMatch(endpoint, /reserve_ai_usage|reserve_reward_ai_usage|activeSubscription|monthlyLimit/);
});

test("cancelling an unused AI reservation refunds one monthly request", () => {
  assert.match(migration, /tokens_used = 0[\s\S]*created_at >= now\(\) - interval '2 minutes'/i);
  assert.match(migration, /ai_requests_used = greatest\(ai_requests_used - 1, 0\)/i);
  assert.match(migration, /usage_month = date_trunc\('month', v_created_at AT TIME ZONE 'UTC'\)::date/i);
});


test("all AI clients send explicit Groq consent only after a user confirmation", () => {
  assert.match(mobileCoach, /providerConsent:true/);
  assert.match(mobileReports, /providerConsent:true/);
  assert.match(academy, /providerConsent:true/);
  assert.match(webCoach, /providerConsent: true/);
  assert.match(webReports, /providerConsent: true/);
  assert.match(mobileCoach, /Review and accept how AI Coach uses your records/);
  assert.match(webCoach, /Review and accept how AI Coach uses your records/);
});
