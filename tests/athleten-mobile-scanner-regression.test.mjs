import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { deflateSync } from "node:zlib";
import { assertPublicHttpUrl, decodeEntities, extractDate, extractMeta, extractPdfText, extractRelevantLinks, extractStructuredEvent, isBlockedIp, mergeDetails } from "../netlify/functions/tournament-scan.mjs";
import { eventDatePatterns } from "../netlify/functions/instagram-tournament-scan.mjs";
import { readMigration } from "./helpers/read-migration.mjs";

const root = process.cwd();
const read = (file) => fs.readFileSync(path.join(root, file), "utf8");

test("scanner reads HTML metadata and decodes decimal and hexadecimal entities", () => {
  assert.equal(extractMeta('<meta property="og:title" content="National Taekwondo Open &amp; Cup">', "og:title"), "National Taekwondo Open & Cup");
  assert.equal(extractMeta('<meta name="description" content="Tournament &#8212; Open">', "description"), "Tournament — Open");
  assert.equal(decodeEntities("A&#233; &amp; &#x1F94B;"), "Aé & 🥋");
});

test("scanner normalizes whitespace before comparing facts from multiple pages", () => {
  const merged = mergeDetails([
    { url: "https://example.org/a", extracted: { details: { fields: { venue: "Indoor   Stadium" } } } },
    { url: "https://example.org/b", extracted: { details: { fields: { venue: "Indoor Stadium" } } } }
  ]);
  assert.equal(merged.conflicts.length, 0);
  assert.equal(merged.fields.venue, "Indoor   Stadium");
});

test("scanner extracts selectable text from a basic PDF stream", () => {
  const pdf = Buffer.from("%PDF-1.4\n1 0 obj\n<< /Length 42 >>\nstream\nBT (National Taekwondo Open) Tj ET\nendstream\nendobj\n%%EOF", "latin1");
  assert.match(extractPdfText(pdf), /National Taekwondo Open/);
});

test("scanner extracts selectable text from a Flate-compressed PDF stream", () => {
  const stream = deflateSync(Buffer.from("BT (Taekwondo Championship) Tj ET\n", "latin1"));
  const prefix = Buffer.from("%PDF-1.4\n1 0 obj\n<< /Filter /FlateDecode >>\nstream\n", "latin1");
  const suffix = Buffer.from("\nendstream\nendobj\n%%EOF", "latin1");
  assert.match(extractPdfText(Buffer.concat([prefix, stream, suffix])), /Taekwondo Championship/);
});

test("Today's priorities initializes async collections before first render", () => {
  const screen = read("AthleteN-Mobile/src/app/athlete-command.tsx");
  assert.match(screen, /today:null,plan:null,unread:0,challenges:\[\],checklist:\[\]/);
  assert.match(screen, /data\.challenges\?\.length/);
  assert.match(screen, /data\.checklist\?\.length/);
});

test("home greeting is derived from local time and refreshes on app resume", () => {
  const screen = read("AthleteN-Mobile/src/app/home.tsx");
  assert.match(screen, /function getGreeting\(\)/);
  assert.match(screen, /getHours\(\)/);
  assert.match(screen, /AppState\.addEventListener/);
});

test("scanner reports blocked sources instead of claiming full success and supports refresh", () => {
  const screen = read("AthleteN-Mobile/src/app/scanner.tsx");
  assert.match(screen, /toLowerCase\(\)==='blocked'/);
  assert.doesNotMatch(screen, /Scan complete\. Full tournament intelligence was extracted\./);
  assert.match(screen, /RefreshControl refreshing=\{refreshing\} onRefresh=\{\(\)=>void refreshScans\(\)\}/);
});

test("mobile scanner has whitespace normalization and explicit Instagram URL validation", () => {
  const screen = read("AthleteN-Mobile/src/app/scanner.tsx");
  assert.match(screen, /const clean=/);
  assert.match(screen, /const isInstagram=/);
  assert.match(screen, /const validInstagram=/);
  assert.match(screen, /instagram\\.com/i);
  assert.match(screen, /x\.hostname/);
});

test("dashboard greeting follows the device timezone and supports pull-to-refresh", () => {
  const screen = read("AthleteN-Mobile/src/app/home.tsx");
  assert.match(screen, /function getGreeting\(\)\{const hour=new Date\(\)\.getHours\(\)/);
  assert.match(screen, /RefreshControl refreshing=\{refreshing\} onRefresh=\{\(\)=>void refresh\(\)\}/);
  assert.match(screen, /RefreshButton onPress=\{\(\)=>void refresh\(\)\}/);
  assert.doesNotMatch(screen, /timeZone:'Asia\/Kolkata'/);
});

test("mobile refreshes shared athlete records after realtime changes from web or mobile", () => {
  const auth = read("AthleteN-Mobile/src/context/AuthContext.tsx");
  assert.match(auth, /const ownedTables = \[/);
  assert.match(auth, /setSyncVersion\(\(version\) => version \+ 1\)/);
  assert.match(auth, /filter: `user_id=eq\.\$\{userId\}`/);
  for (const table of [
    "training_sessions", "tournaments", "medals", "weight_logs", "goals",
    "calendar_events", "documents", "competition_checklists",
    "taekwondo_training_logs", "taekwondo_kyorugi_bouts", "taekwondo_poomsae_performances"
  ]) {
    assert.match(auth, new RegExp("'" + table + "'"));
  }
  for (const screenPath of [
    "AthleteN-Mobile/src/app/home.tsx",
    "AthleteN-Mobile/src/app/training.tsx",
    "AthleteN-Mobile/src/app/compete.tsx",
    "AthleteN-Mobile/src/app/medals.tsx",
    "AthleteN-Mobile/src/app/(tabs)/weight.tsx",
    "AthleteN-Mobile/src/app/(tabs)/calendar.tsx",
    "AthleteN-Mobile/src/app/(tabs)/documents.tsx",
    "AthleteN-Mobile/src/app/(tabs)/analytics.tsx",
    "AthleteN-Mobile/src/app/(tabs)/reports.tsx",
    "AthleteN-Mobile/src/app/scanner.tsx"
  ]) {
    assert.match(read(screenPath), /syncVersion/);
  }
});

test("mobile More hub exposes parity entry points for web features", () => {
  const screen = read("AthleteN-Mobile/src/app/explore.tsx");
  for (const label of ["Performance Analytics", "Athlete Intelligence", "Athlete Reports", "Tournament Scanner", "AI Coach", "Support & Safety", "Settings"]) {
    assert.ok(screen.includes(label), label);
  }
});

test("profile uses coach or academy connection code instead of manual names", () => {
  const screen = read("AthleteN-Mobile/src/app/profile.tsx");
  const start = screen.indexOf('<Section title="ATHLETE IDENTITY">');
  const end = screen.indexOf('<Section title="WEIGHT">', start);
  assert.ok(start >= 0 && end > start);
  const identity = screen.slice(start, end);
  assert.match(identity, /Coach \/ Academy connection code \(optional\)/);
  assert.doesNotMatch(identity, /label="Club \/ Academy"|label="Coach"/);
  assert.match(screen, /supabase\.rpc\('connect_athlete_by_code',\{p_code:connectionCode\.trim\(\)\.toUpperCase\(\)\}\)/);
  assert.doesNotMatch(screen, /club:null,coach:null/);
});

test("scanner blocks private and special-use network addresses", async () => {
  for (const address of [
    "0.0.0.0", "10.0.0.1", "100.64.0.1", "127.0.0.1",
    "169.254.169.254", "172.16.0.1", "192.168.1.1",
    "198.18.0.1", "203.0.113.10", "224.0.0.1",
    "::", "::1", "::ffff:127.0.0.1", "fd00::1", "fe80::1"
  ]) assert.equal(isBlockedIp(address), true, address);
  assert.equal(isBlockedIp("8.8.8.8"), false);
  await assert.rejects(assertPublicHttpUrl("http://127.0.0.1/"), /PRIVATE_SOURCE_BLOCKED/);
  await assert.rejects(assertPublicHttpUrl("http://169.254.169.254/latest/meta-data"), /PRIVATE_SOURCE_BLOCKED/);
  await assert.rejects(assertPublicHttpUrl("file:///etc/passwd"), /UNSUPPORTED_SOURCE_URL/);
});

test("scanner parses ISO and Indian day-first numeric dates without US date ambiguity", () => {
  assert.equal(extractDate("2026-10-23"), "2026-10-23");
  assert.equal(extractDate("23/10/2026"), "2026-10-23");
  assert.equal(extractDate("10/11/2026"), "2026-11-10");
  assert.equal(extractDate("31/02/2026"), null);
});

test("scanner extracts structured event details from JSON-LD", () => {
  const html = `<html><head><script type="application/ld+json">{"@context":"https://schema.org","@type":"SportsEvent","name":"National Taekwondo Open","startDate":"2026-11-10T09:00:00+05:30","endDate":"2026-11-11","location":{"@type":"Place","name":"Indoor Stadium","address":{"addressLocality":"Noida","addressRegion":"Uttar Pradesh","addressCountry":"IN"}},"organizer":{"@type":"Organization","name":"Taekwondo Association"},"offers":{"priceCurrency":"INR","price":"1200","url":"https://example.org/register","validThrough":"2026-10-30"}}</script></head></html>`;
  const event = extractStructuredEvent(html);
  assert.equal(event.tournament_name, "National Taekwondo Open");
  assert.equal(event.tournament_date, "2026-11-10T09:00:00+05:30");
  assert.match(event.venue, /Indoor Stadium/);
  assert.match(event.venue, /Noida/);
  assert.equal(event.organizer, "Taekwondo Association");
  assert.equal(event.registration_fee, "INR 1200");
  assert.equal(event.registration_url, "https://example.org/register");
  assert.equal(event.registration_deadline, "2026-10-30");
});

test("Instagram scanner date patterns recognize common tournament date ranges", () => {
  assert.ok(eventDatePatterns.some((pattern) => pattern.test("10-11 November 2026")));
  assert.ok(eventDatePatterns.some((pattern) => pattern.test("November 10th & 11th 2026")));
  assert.ok(eventDatePatterns.some((pattern) => pattern.test("10 November 2026")));
});

test("scanner discovers same-site pages and linked public PDFs without crawling unrelated external pages", () => {
  const html = [
    '<a href="/competition/schedule">Schedule</a>',
    '<a href="https://cdn.example.org/official-notice.pdf">Official notice PDF</a>',
    '<a href="https://other.example.org/random">Random external page</a>'
  ].join("");
  const links = extractRelevantLinks(html, "https://example.org/tournament");
  assert.ok(links.includes("https://example.org/competition/schedule"));
  assert.ok(links.includes("https://cdn.example.org/official-notice.pdf"));
  assert.ok(!links.includes("https://other.example.org/random"));
});

test("web tournament scanner checks the caller's age approval before scanning public sources", () => {
  const scanner = read("netlify/functions/tournament-scan.mjs");
  assert.match(scanner, /get_age_verification_status/);
  assert.match(scanner, /Account approval is required before using Tournament Scanner/);
  assert.match(scanner, /\["approved",\s*"not_required",\s*"qa_verified"\]/);
});


test("web-mobile parity exposes essential and role-specific workflows from mobile More", () => {
  const more = read("AthleteN-Mobile/src/app/explore.tsx");
  const routeFiles = [
    "AthleteN-Mobile/src/app/notification-settings.tsx",
    "AthleteN-Mobile/src/app/navigation-settings.tsx",
    "AthleteN-Mobile/src/app/coach-more.tsx",
    "AthleteN-Mobile/src/app/coach-notifications.tsx",
    "AthleteN-Mobile/src/app/(tabs)/coach.tsx",
    "AthleteN-Mobile/src/app/(tabs)/academy.tsx",
    "AthleteN-Mobile/src/app/academy-settings.tsx",
    "AthleteN-Mobile/src/app/academy-setup.tsx",
    "AthleteN-Mobile/src/app/admin-panel.tsx",
    "AthleteN-Mobile/src/app/admin-operations.tsx",
    "AthleteN-Mobile/src/app/admin-support.tsx",
    "AthleteN-Mobile/src/app/admin-badges.tsx",
    "AthleteN-Mobile/src/app/admin-releases.tsx",
    "AthleteN-Mobile/src/app/(tabs)/analytics.tsx",
    "AthleteN-Mobile/src/app/(tabs)/reports.tsx",
    "AthleteN-Mobile/src/app/(tabs)/messages.tsx",
    "AthleteN-Mobile/src/app/(tabs)/calendar.tsx",
    "AthleteN-Mobile/src/app/(tabs)/attendance.tsx",
    "AthleteN-Mobile/src/app/(tabs)/documents.tsx",
    "AthleteN-Mobile/src/app/(tabs)/medals.tsx",
    "AthleteN-Mobile/src/app/(tabs)/badges.tsx",
    "AthleteN-Mobile/src/app/(tabs)/athlete-journey.tsx",
    "AthleteN-Mobile/src/app/(tabs)/weight.tsx",
    "AthleteN-Mobile/src/app/checklist.tsx",
    "AthleteN-Mobile/src/app/away-mode.tsx",
    "AthleteN-Mobile/src/app/nutrition.tsx",
    "AthleteN-Mobile/src/app/missions.tsx",
    "AthleteN-Mobile/src/app/athlete-passport.tsx",
    "AthleteN-Mobile/src/app/support.tsx",
    "AthleteN-Mobile/src/app/team.tsx",
    "AthleteN-Mobile/src/app/training-session.tsx",
    "AthleteN-Mobile/src/app/competition-mode.tsx",
    "AthleteN-Mobile/src/app/ai-coach.tsx",
    "AthleteN-Mobile/src/app/plans.tsx",
    "AthleteN-Mobile/src/app/rewards.tsx",
    "AthleteN-Mobile/src/app/leaderboard.tsx",
    "AthleteN-Mobile/src/app/scanner.tsx",
    "AthleteN-Mobile/src/app/taekwondo.tsx",
  ];
  for (const file of routeFiles) assert.ok(fs.existsSync(path.join(root, file)), file);
  for (const label of [
    "Notification Preferences",
    "Coach Dashboard",
    "Coach Notifications",
    "Coach More",
    "Academy Management",
    "Academy Settings",
    "Academy Setup",
    "Admin Control Center",
    "Admin Operations",
    "Admin Support",
    "Badge Management",
    "Mobile Release Management",
  ]) assert.ok(more.includes(label), label);
  assert.match(more, /profile\?\.role\s*===\s*'coach'/);
  assert.match(more, /profile\?\.role\s*===\s*'academy_admin'/);
  assert.match(more, /profile\?\.role\s*===\s*'super_admin'/);
});


test("Taekwondo domain tables participate in Realtime for Web-Mobile synchronization", () => {
  const auth = read("AthleteN-Mobile/src/context/AuthContext.tsx");
  const migration = readMigration("enable_taekwondo_realtime_sync");
  const tables = [
    "taekwondo_training_logs",
    "taekwondo_kyorugi_bouts",
    "taekwondo_poomsae_performances",
    "student_verifications",
    "subscription_usage",
    "athlete_seasons",
    "competition_journals",
    "fight_iq_entries",
    "technique_progress",
    "athlete_challenges",
    "personal_records",
    "athlete_milestones",
    "athlete_timeline_events",
  ];
  for (const table of tables) {
    assert.ok(auth.includes("'" + table + "'"), "mobile account sync subscribes to " + table);
    assert.ok(migration.includes("'" + table + "'"), "Realtime publication includes " + table);
    assert.match(migration, /alter publication supabase_realtime add table/);
  }
  const taekwondo = read("AthleteN-Mobile/src/app/taekwondo.tsx");
  assert.match(taekwondo, /\[session,discipline,syncVersion\]/);
});


test("screens backed by Realtime-owned records reload when shared records change", () => {
  for (const file of [
    "AthleteN-Mobile/src/app/taekwondo.tsx",
    "AthleteN-Mobile/src/app/badges.tsx",
    "AthleteN-Mobile/src/app/athlete-passport.tsx",
    "AthleteN-Mobile/src/app/(tabs)/athlete-journey.tsx",
    "AthleteN-Mobile/src/app/plans.tsx",
  ]) {
    assert.match(read(file), /syncVersion/, file + " must refresh from the shared account sync version");
  }
});
