import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source=readFileSync(new URL("../netlify/functions/reward-wallet.mjs",import.meta.url),"utf8");

test("reward wallet preserves a zero configured daily or monthly limit",()=>{
  assert.match(source,/Number\(summary\?\.daily_ads_limit \?\? 3\)/);
  assert.match(source,/Number\(summary\?\.monthly_ad_credits_limit \?\? 30\)/);
  assert.doesNotMatch(source,/Number\(summary\?\.daily_ads_limit\) \|\| 3/);
  assert.doesNotMatch(source,/Number\(summary\?\.monthly_ad_credits_limit\) \|\| 30/);
});
