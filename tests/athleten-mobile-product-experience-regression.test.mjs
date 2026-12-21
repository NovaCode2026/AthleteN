import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("Athlete Intelligence is a saved-record analytics destination, separate from AI Coach", () => {
  const tabs = read("../AthleteN-Mobile/src/app/(tabs)/_layout.tsx");
  const intelligence = read("../AthleteN-Mobile/src/app/ai.tsx");
  const coach = read("../AthleteN-Mobile/src/app/ai-coach.tsx");
  const more = read("../AthleteN-Mobile/src/app/explore.tsx");
  const home = read("../AthleteN-Mobile/src/app/home.tsx");

  assert.match(tabs, /\{id:'ai',label:'Intelligence',icon:'chart'/);
  assert.match(intelligence, /Saved training, competition, weight and goal records/);
  assert.match(intelligence, /OPEN AI COACH/);
  assert.match(more, /title: 'Athlete Intelligence'[\s\S]*route: '\/ai'/);
  assert.match(more, /title: 'AI Coach'[\s\S]*route: '\/ai-coach'/);
  assert.match(home, /title="AI COACH"[\s\S]*router\.push\('\/ai-coach'\)/);

  assert.match(coach, /\.netlify\/functions\/ai-coach/);
  assert.match(coach, /Authorization:\s*'Bearer '\s*\+\s*session\.access_token/);
  assert.match(coach, /free-launch phase|FREE_LAUNCH_NOTICE/);
  assert.doesNotMatch(coach, /usage\.limit|Monthly AI limit/);
  assert.doesNotMatch(coach, /function ask\(text:string\)/);
});

test("mobile account access screen offers free AthleteN access and professional account requests", () => {
  const plans = read("../AthleteN-Mobile/src/app/plans.tsx");
  const entitlements = read("../AthleteN-Mobile/src/lib/entitlements.ts");
  assert.match(plans, /Everything is free/);
  assert.match(plans, /\/support\?role=coach/);
  assert.match(plans, /\/support\?role=academy_admin/);
  assert.match(plans, /There are no paid plans, subscriptions or AI monthly allowances/);
  assert.doesNotMatch(plans, /PLAN_PRICING|create-checkout|monthlyPrice|yearlyPrice/);
  assert.match(entitlements, /Number\.MAX_SAFE_INTEGER/);
  assert.match(entitlements, /accountRole === 'coach'/);
  assert.match(entitlements, /accountRole === 'academy_admin'/);
});

test("Coach and Academy role onboarding is admin-reviewed and Academy setup enforces role in the mobile UI", () => {
  const plans = read("../AthleteN-Mobile/src/app/plans.tsx");
  const academy = read("../AthleteN-Mobile/src/app/academy-setup.tsx");
  const roleDraft = read("../supabase/security/role_and_finance_authorization_hardening.sql");
  const policies = read("../supabase/policies.sql");

  assert.match(plans, /\/support\?role=coach/);
  assert.match(plans, /\/support\?role=academy_admin/);
  assert.match(plans, /AthleteN Admin reviews each request/);
  assert.match(plans, /does not immediately grant Coach or Academy permissions/);
  assert.match(academy, /const hasAcademyRole = profile\?\.role === 'academy_admin' \|\| profile\?\.role === 'academy'/);
  assert.match(academy, /An approved Academy Admin role is required/);
  assert.match(roleDraft, /REVIEW DRAFT ONLY — NOT A DEPLOYABLE MIGRATION/);
  assert.match(roleDraft, /revoke all on function public\.switch_my_product_role\(text\) from public, anon, authenticated/i);
  const academyInsertPolicy = policies.match(/create policy "academies owner insert"[\s\S]*?;/)?.[0] || "";
  assert.equal(academyInsertPolicy, "", "Academy workspaces must not be created by direct client inserts");
  assert.match(policies, /revoke insert on public\.academies from public, anon, authenticated/i);
  assert.match(policies, /user_is_approved_academy_admin/i);
  assert.match(policies, /create policy "academies owner update"[\s\S]*?user_is_approved_academy_admin/i);
});

test("Account deletion help links to the published request route and does not claim instant deletion", () => {
  const plans = read("../AthleteN-Mobile/src/app/plans.tsx");
  const deletion = read("../public/data-deletion.html");

  assert.match(plans, /data-deletion\.html/);
  assert.match(plans, /verified request, not an instant delete button/);
  assert.match(deletion, /AthleteN Account and Data Deletion/);
  assert.match(deletion, /AthleteN Account and Data Deletion Request/);
  assert.match(deletion, /Do not email your password/);
});

test("free-launch mobile entitlements are plan-independent and preserve role boundaries", () => {
  const entitlements = read("../AthleteN-Mobile/src/lib/entitlements.ts");
  const coach = read("../AthleteN-Mobile/src/app/ai-coach.tsx");
  const academy = read("../AthleteN-Mobile/src/app/(tabs)/academy.tsx");
  const reports = read("../AthleteN-Mobile/src/app/(tabs)/reports.tsx");

  assert.match(entitlements, /FREE_LAUNCH_MODE = true/);
  assert.equal((entitlements.match(/function getAiRemaining/g) || []).length, 1);
  assert.equal((entitlements.match(/function hasFeature/g) || []).length, 1);
  assert.match(entitlements, /return Number\.MAX_SAFE_INTEGER/);
  assert.match(entitlements, /if \(feature === 'coach_dashboard'\) return isCoach/);
  assert.match(entitlements, /return isCoach \|\| isAcademy/);
  for (const screen of [coach, academy, reports]) {
    assert.match(screen, /EXPO_PUBLIC_ATHLETEN_API_URL/);
    assert.match(screen, /\.netlify\/functions\/ai-coach/);
  }
});
