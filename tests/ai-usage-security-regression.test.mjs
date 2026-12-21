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
  assert.match(endpoint, /supabase\.auth\.getUser\(accessToken\)/);
  assert.match(endpoint, /rpc\("is_age_approved", \{ p_user_id: userId \}\)/);
  assert.match(endpoint, /Account approval is required before using AI Coach/);
  assert.match(endpoint, /ai_provider_consent_events/);
  assert.match(endpoint, /serverSupabase\(\)/);
  assert.match(endpoint, /consentEvent\?\.action !== "accepted"/);
  assert.doesNotMatch(endpoint, /body\.providerConsent !== true/);
  assert.match(endpoint, /No subscription or per-user monthly quota during the free-launch phase/);
  assert.doesNotMatch(endpoint, /reserve_ai_usage|reserve_reward_ai_usage|activeSubscription|monthlyLimit/);
});

test("cancelling an unused AI reservation refunds one monthly request", () => {
  assert.match(migration, /tokens_used = 0[\s\S]*created_at >= now\(\) - interval '2 minutes'/i);
  assert.match(migration, /ai_requests_used = greatest\(ai_requests_used - 1, 0\)/i);
  assert.match(migration, /usage_month = date_trunc\('month', v_created_at AT TIME ZONE 'UTC'\)::date/i);
});


test("AI interfaces disclose external provider processing without a separate consent gate", () => {
  assert.doesNotMatch(mobileCoach, /ai-provider-consent|separate consent|providerConsent/);
  assert.doesNotMatch(webCoach, /ai-provider-consent|providerConsent|type="checkbox"/);
  assert.doesNotMatch(mobileReports, /providerConsent|Groq data-sharing notice/);
  assert.doesNotMatch(webReports, /providerConsent|ai-provider-consent/);
  assert.doesNotMatch(academy, /aiConsent|ai-provider-consent/);
  assert.match(mobileCoach, /processed by Groq/);
  assert.match(webCoach, /processed by Groq/);
  assert.match(mobileReports, /processed by Groq/);
  assert.match(webReports, /processed by Groq/);
});

test("AI Coach retains server-side authentication and age or guardian approval", () => {
  assert.match(endpoint, /supabase\.auth\.getUser\(accessToken\)/);
  assert.match(endpoint, /rpc\("is_age_approved", \{ p_user_id: userId \}\)/);
  assert.match(endpoint, /Account approval is required before using AI Coach/);
  assert.doesNotMatch(endpoint, /ai_provider_consent_events|consentEvent/);
});




test("AI provider consent is append-only, authenticated and server-verifiable", () => {
  const consentMigration = readFileSync(new URL("../supabase/migrations/20261221200000_ai_provider_consent_server_enforcement.sql", import.meta.url), "utf8");
  const consentEndpoint = readFileSync(new URL("../supabase/functions/ai-provider-consent/index.ts", import.meta.url), "utf8");
  assert.ok(consentMigration.includes("enable row level security"));
  assert.ok(consentMigration.includes("using (auth.uid() = user_id)"));
  assert.ok(consentMigration.includes("revoke all on table public.ai_provider_consent_events from anon, authenticated"));
  assert.ok(consentMigration.includes("grant select, insert on table public.ai_provider_consent_events to service_role"));
  assert.ok(consentEndpoint.includes("auth.getUser(token)"));
  assert.ok(consentEndpoint.includes("getServiceKey()"));
  assert.ok(consentEndpoint.includes(".insert({"));
  assert.ok(consentEndpoint.includes("POLICY_VERSION"));
});

test("mobile and web policy controls read and write server-side consent instead of local storage", () => {
  const policies = readFileSync(new URL("../AthleteN-Mobile/src/app/policies.tsx", import.meta.url), "utf8");
  assert.ok(policies.includes("ai-provider-consent"));
  assert.ok(policies.includes("action: 'accept'"));
  assert.ok(policies.includes("action: 'withdraw'"));
  assert.doesNotMatch(policies, /AsyncStorage/);
  assert.ok(mobileCoach.includes("ai-provider-consent"));
  assert.doesNotMatch(mobileCoach, /athleten-ai-provider-consent/);
  assert.ok(webCoach.includes("ai-provider-consent"));
});
