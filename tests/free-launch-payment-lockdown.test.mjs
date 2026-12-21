import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const webPlans = readFileSync(new URL("../src/config/plans.ts", import.meta.url), "utf8");
const webApp = readFileSync(new URL("../src/App.tsx", import.meta.url), "utf8");
const webCheckout = readFileSync(new URL("../netlify/functions/create-checkout.mjs", import.meta.url), "utf8");
const webTrialCheckout = readFileSync(new URL("../netlify/functions/create-trial-checkout.mjs", import.meta.url), "utf8");
const mobilePlans = readFileSync(new URL("../AthleteN-Mobile/src/app/plans.tsx", import.meta.url), "utf8");
const roleMigration = readFileSync(new URL("../supabase/migrations/20261220170000_free_launch_coach_academy_access.sql", import.meta.url), "utf8");
const reportMigration = readFileSync(new URL("../supabase/migrations/20261220160000_free_launch_ai_reports.sql", import.meta.url), "utf8");
const finalReportMigration = readFileSync(new URL("../supabase/migrations/20261220190000_free_launch_ai_report_access.sql", import.meta.url), "utf8");
const financeMigration = readFileSync(new URL("../supabase/migrations/20261220180000_free_launch_finance_role_security.sql", import.meta.url), "utf8");
const mobileReports = readFileSync(new URL("../AthleteN-Mobile/src/app/(tabs)/reports.tsx", import.meta.url), "utf8");
const webReports = readFileSync(new URL("../src/components/reports/IntelligenceReportsPage.tsx", import.meta.url), "utf8");

test("web and mobile access screens present free launch and only Coach or Academy account requests", () => {
  assert.match(webApp, /Everything is free\./);
  assert.match(webApp, /Request Coach account/);
  assert.match(webApp, /Request Academy account/);
  assert.match(mobilePlans, /Everything is free\./);
  assert.match(mobilePlans, /\/support\?role=coach/);
  assert.match(mobilePlans, /\/support\?role=academy_admin/);
  assert.doesNotMatch(mobilePlans, /create-checkout|monthlyPrice|yearlyPrice|PAID_CHECKOUT_ENABLED/);
  assert.match(roleMigration, /p\.role = 'coach'/);
  assert.match(roleMigration, /create_academy_workspace/);
  assert.match(roleMigration, /REVOKE ALL ON FUNCTION public\.switch_my_product_role\(text\)[\s\S]*?FROM PUBLIC, anon, authenticated/i);
  assert.doesNotMatch(roleMigration, /public\.subscriptions|Active Coach plan/);
  assert.match(financeMigration, /public\.is_age_approved\(auth\.uid\(\)\)/);
  assert.match(financeMigration, /p\.role = 'coach'/);
  assert.match(financeMigration, /owner_type = 'academy'/);
  assert.match(financeMigration, /public\.can_manage_finance_account\(account_id\)/);
  assert.match(reportMigration, /AI reports are readable by their owner during free launch/);
  assert.match(reportMigration, /public\.is_age_approved\(p\.user_id\)/);
  assert.match(reportMigration, /contact_email_verified_at is not null/i);
  assert.match(finalReportMigration, /public\.is_age_approved\(p\.user_id\)/);
  assert.match(finalReportMigration, /contact_email_verified_at IS NOT NULL/i);
  assert.match(finalReportMigration, /subject_role = CASE/);
  assert.match(reportMigration, /subject_role = CASE/);
  assert.match(reportMigration, /subject_role IN/);
  assert.match(mobileReports, /processed by Groq, an external AI provider/);
  assert.match(webReports, /processed by Groq, an external AI provider/);
  assert.doesNotMatch(mobileReports, /hasReportPlan|paid plan|plan_id/);
  assert.doesNotMatch(webReports, /paidPlanForRole|paid plan/);
});

test("web subscription and trial API endpoints fail closed during Free launch", () => {
  assert.match(webPlans, /export const paidCheckoutEnabled = false/);
  assert.match(webCheckout, /const FREE_LAUNCH = true/);
  assert.match(webCheckout, /if \(FREE_LAUNCH\)[\s\S]*?return json\([\s\S]*?, 503\)/);
  assert.match(webTrialCheckout, /const FREE_LAUNCH = true/);
  assert.match(webTrialCheckout, /if \(FREE_LAUNCH\)[\s\S]*?return json\([\s\S]*?, 503\)/);
});



test("free launch exposes only the Free catalogue and keeps mobile entitlements role-based", () => {
  const mobileEntitlements = readFileSync(new URL("../AthleteN-Mobile/src/lib/entitlements.ts", import.meta.url), "utf8");
  const catalogue = webPlans.match(/export const plans: Plan\[\] = \[([\s\S]*?)\n\];/)?.[1] || "";
  const visiblePlanIds = [...catalogue.matchAll(/\bid\s*:\s*"([^"]+)"/g)].map((match) => match[1]);
  assert.deepEqual(visiblePlanIds, ["free"]);
  assert.match(webPlans, /paidCheckoutEnabled = false/);
  assert.match(mobileEntitlements, /Number\.MAX_SAFE_INTEGER/);
  assert.match(mobileEntitlements, /accountRole === 'coach'/);
  assert.match(mobileEntitlements, /accountRole === 'academy_admin'/);
  assert.equal([...mobileEntitlements.matchAll(/export function getAiRemaining/g)].length, 1);
  assert.equal([...mobileEntitlements.matchAll(/export function hasFeature/g)].length, 1);
});
