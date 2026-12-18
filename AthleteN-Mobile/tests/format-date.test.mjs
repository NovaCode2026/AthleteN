import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { addDaysToDateIso, formatDateDmy, formatDateTimeDmy, getIndiaDateIso, getIndiaIsoWeek, getIndiaMonthStartDateIso, getIndiaMonthStartTimestampIso, getIndiaYearMonth } from "../src/lib/format-date.mjs";

test("mobile dates use DD-MM-YYYY and validate leap days", () => {
  assert.equal(formatDateDmy("2024-02-29"), "29-02-2024");
  assert.equal(formatDateDmy("2023-02-29"), "Date unavailable");
  assert.equal(formatDateDmy("2026-13-01"), "Date unavailable");
});

test("mobile analytics month boundaries use India time", () => {
  const now = new Date("2026-03-31T20:00:00.000Z");
  assert.equal(getIndiaMonthStartDateIso(now), "2026-04-01");
  assert.equal(getIndiaMonthStartDateIso(now, 1), "2026-03-01");
  assert.equal(getIndiaMonthStartTimestampIso(now), "2026-03-31T18:30:00.000Z");
  assert.equal(getIndiaMonthStartTimestampIso(now, 1), "2026-02-28T18:30:00.000Z");
});

test("mobile timestamps use India time without changing calendar date inputs", () => {
  assert.equal(formatDateDmy("2026-01-01"), "01-01-2026");
  assert.equal(formatDateDmy("2025-12-31T20:00:00.000Z"), "01-01-2026");
  assert.equal(formatDateTimeDmy("2025-12-31T20:00:00.000Z"), "01-01-2026 01:30");
});

test("mobile date-only helpers use India calendar dates across UTC midnight", () => {
  assert.equal(getIndiaDateIso(new Date("2026-12-15T20:00:00.000Z")), "2026-12-16");
  assert.equal(getIndiaDateIso(new Date("2026-12-16T18:29:59.000Z")), "2026-12-16");
  assert.equal(getIndiaDateIso(new Date("2026-12-16T18:30:00.000Z")), "2026-12-17");
  assert.equal(addDaysToDateIso("2024-02-28", 1), "2024-02-29");
  assert.equal(addDaysToDateIso("2024-03-01", -1), "2024-02-29");
  assert.equal(addDaysToDateIso("2026-12-31", 1), "2027-01-01");
  assert.equal(addDaysToDateIso("not-a-date", 1), null);
  assert.equal(getIndiaYearMonth("2026-03-31T20:00:00.000Z"), "2026-04");
  assert.equal(getIndiaIsoWeek("2026-12-15T20:00:00.000Z"), "2026-W51");
  assert.equal(getIndiaIsoWeek("2021-01-03T20:00:00.000Z"), "2021-W01");
});

test("training streaks and quest periods use India calendar helpers", async () => {
  const streak = await readFile(new URL("../src/lib/streak.ts", import.meta.url), "utf8");
  const quests = await readFile(new URL("../src/lib/athlete-quests.ts", import.meta.url), "utf8");
  assert.match(streak, /todayKey\(\)\s*\{\s*return getIndiaDateIso\(\)/);
  assert.match(streak, /addDaysToDateIso\(previous, 1\)/);
  assert.match(quests, /getIndiaDateIso\(date\)/);
  assert.match(quests, /getIndiaIsoWeek\(date\)/);
  assert.match(quests, /getIndiaYearMonth\(date\)/);
  const home = await readFile(new URL("../src/app/home.tsx", import.meta.url), "utf8");
  const widget = await readFile(new URL("../src/widgets/widget-task-handler.tsx", import.meta.url), "utf8");
  assert.match(home, /addDaysToDateIso\(today,\s*-i\)/);
  assert.match(widget, /getIndiaDateIso\(now\)/);
  assert.match(widget, /addDaysToDateIso\(today, -6\)/);
});

test("away planning accepts DMY date input and renders DMY event and travel dates", async () => {
  const source = await readFile(new URL("../src/app/away-mode.tsx", import.meta.url), "utf8");
  assert.match(source, /DateField label="EVENT DATE"[^\n]*placeholder="DD-MM-YYYY"/);
  assert.match(source, /DateField label="DEPARTURE DATE"[^\n]*placeholder="DD-MM-YYYY"/);
  assert.match(source, /DateField label="RETURN DATE"[^\n]*placeholder="DD-MM-YYYY"/);
  assert.match(source, /formatDateDmy\(plan\.event_date\)/);
  assert.match(source, /formatDateDmy\(plan\.departure_date/);
  assert.match(source, /formatDateDmy\(plan\.return_date/);
});
