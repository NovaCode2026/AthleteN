import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../netlify/functions/ai-coach.mjs", import.meta.url), "utf8");

test("AthleteN AI Coach protects teen athletes from weight-cutting and restrictive nutrition advice", () => {
  assert.match(source, /including for teen athletes/i);
  assert.match(source, /Never recommend weight cutting, dehydration, fasting, restrictive eating, calorie deficits/i);
  assert.match(source, /do not praise or compare bodies or appearance/i);
  assert.match(source, /regular balanced meals, hydration, adequate recovery/i);
  assert.match(source, /parent\/guardian and qualified sports dietitian/i);
  assert.match(source, /parent\/guardian and qualified healthcare professional/i);
});

test("AthleteN AI Coach has a supportive escalation path for self-harm or immediate danger", () => {
  assert.match(source, /self-harm or immediate danger/i);
  assert.match(source, /trusted adult immediately/i);
  assert.match(source, /local emergency services if danger is imminent/i);
});
