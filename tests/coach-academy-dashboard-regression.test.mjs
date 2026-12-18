import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const dashboard = read("../src/components/coach/CoachAcademyDashboard.tsx");
const styles = read("../src/components/coach/coach-academy.css");

test("Coach roster View details opens a read-only athlete profile dialog", () => {
  assert.match(dashboard, /setSelectedAthlete\(a\)/);
  assert.match(dashboard, /role="dialog"/);
  assert.match(dashboard, /aria-modal="true"/);
  assert.match(dashboard, /Athlete profile · Read only/);
  assert.match(dashboard, /Current belt/);
  assert.match(dashboard, /Current weight/);
  assert.match(dashboard, /Competition category/);
  assert.match(dashboard, /This view is read-only/);
});

test("Coach athlete detail dialog can be closed and routes approval work to the approval tab", () => {
  assert.match(dashboard, /aria-label="Close athlete details"/);
  assert.match(dashboard, /setSelectedAthlete\(null\)/);
  assert.match(dashboard, /setTab\("approvals"\)/);
});

test("Academy included-seat KPI counts active included seats only", () => {
  assert.match(dashboard, /includedSeatCount=seats\.filter\(x=>x\.status==="active"&&x\.seat_type==="included"\)\.length/);
  assert.match(dashboard, /\{includedSeatCount\}\/2/);
  assert.doesNotMatch(dashboard, /\{coachCount\}\/2\}\s*Included seats used/);
});

test("Coach athlete detail dialog has responsive layout and modal layering", () => {
  assert.match(styles, /\.coach-detail-backdrop\{[^}]*position:fixed/);
  assert.match(styles, /\.coach-detail-modal\{[^}]*max-height/);
  assert.match(styles, /\.coach-detail-grid\{[^}]*grid-template-columns:repeat\(2/);
  assert.match(styles, /@media\(max-width:560px\)\{\.coach-detail-backdrop/);
});

test("Academy management tabs and coach-request decisions are restricted to academy admins", () => {
  assert.match(dashboard, /const isAcademyAdmin=profile\.role==="academy_admin"/);
  assert.match(dashboard, /\.\.\.\(isAcademyAdmin\?\[\["academy"/);
  assert.match(dashboard, /r\.status==="pending"&&isAcademyAdmin/);
  assert.match(dashboard, /tab==="academy"&&isAcademyAdmin/);
  assert.match(dashboard, /tab==="billing"&&isAcademyAdmin/);
  assert.match(dashboard, /tab==="operations"&&isAcademyAdmin/);
});

test("Academy coaches do not fetch academy-wide seats or member profiles", () => {
  assert.match(dashboard, /if\(isAcademyAdmin\)\{\s*const \[sq,mq\]=await Promise\.all/);
  assert.match(dashboard, /select\("user_id,full_name,username,role,academy_id"\)/);
  assert.match(dashboard, /setSeats\(\[\]\);\s*\}\s*setMembers\(academyMembers\)/);
});
