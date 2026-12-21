import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const checkout = read("../netlify/functions/create-checkout.mjs");
const trialCheckout = read("../netlify/functions/create-trial-checkout.mjs");
const webPlans = read("../src/config/plans.ts");
const mobilePlans = read("../AthleteN-Mobile/src/app/plans.tsx");

test("Free launch keeps legacy billing infrastructure fail-closed", () => {
  assert.match(webPlans, /paidCheckoutEnabled = false/);
  assert.match(checkout, /const FREE_LAUNCH = true/);
  assert.match(checkout, /if \(FREE_LAUNCH\)[\s\S]*?return json\([\s\S]*?, 503\)/);
  assert.match(trialCheckout, /const FREE_LAUNCH = true/);
  assert.match(trialCheckout, /if \(FREE_LAUNCH\)[\s\S]*?return json\([\s\S]*?, 503\)/);
});

test("Free-launch account screens do not submit billing periods or expose checkout", () => {
  assert.match(webPlans, /paidCheckoutEnabled = false/);
  assert.match(webPlans, /export const plans: Plan\\[\\] = \\[([\\s\\S]*?)\\n\\];/);
  assert.doesNotMatch(mobilePlans, /monthlyPrice|yearlyPrice|billingPeriod|create-checkout/);
  assert.match(mobilePlans, /Everything is free\./);
  assert.match(mobilePlans, /There are no paid plans/);
});
