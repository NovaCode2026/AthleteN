import test from "node:test";
import assert from "node:assert/strict";
import { addDaysToDateIso, formatDateDmy, formatDateTimeDmy, formatDmyDateInput, getIndiaDateIso, getIndiaIsoWeek, getIndiaMonthStartDateIso, getIndiaMonthStartTimestampIso, getIndiaYearMonth, parseDmyDateInput } from "../src/utils/format-date.mjs";
import {
  addDaysToDateIso as addMobileDaysToDateIso,
  formatDateDmy as formatMobileDateDmy,
  formatDateTimeDmy as formatMobileDateTimeDmy,
  getIndiaDateIso as getMobileIndiaDateIso,
  getIndiaIsoWeek as getMobileIndiaIsoWeek,
  getIndiaMonthStartDateIso as getMobileIndiaMonthStartDateIso,
  getIndiaMonthStartTimestampIso as getMobileIndiaMonthStartTimestampIso,
  getIndiaYearMonth as getMobileIndiaYearMonth,
} from "../AthleteN-Mobile/src/lib/format-date.mjs";

for (const [name, formatDate, formatDateTime] of [
  ["web", formatDateDmy, formatDateTimeDmy],
  ["Android", formatMobileDateDmy, formatMobileDateTimeDmy],
]) {
  test(`${name} date formatting uses DD-MM-YYYY and validates leap days`, () => {
    assert.equal(formatDate("2024-02-29"), "29-02-2024");
    assert.equal(formatDate("2023-02-29"), "Date unavailable");
    assert.equal(formatDate("2026-13-01"), "Date unavailable");
  });

  test(`${name} date formatting keeps calendar dates stable and timestamps in India time`, () => {
    assert.equal(formatDate("2026-01-01"), "01-01-2026");
    assert.equal(formatDate("2025-12-31T20:00:00.000Z"), "01-01-2026");
    assert.equal(formatDateTime("2025-12-31T20:00:00.000Z"), "01-01-2026 01:30");
  });
}

for (const [name, today, addDays, isoWeek, yearMonth] of [
  ["web", getIndiaDateIso, addDaysToDateIso, getIndiaIsoWeek, getIndiaYearMonth],
  ["Android", getMobileIndiaDateIso, addMobileDaysToDateIso, getMobileIndiaIsoWeek, getMobileIndiaYearMonth],
]) {
  test(`${name} date-only helpers use India calendar dates across UTC midnight`, () => {
    assert.equal(today(new Date("2026-12-15T20:00:00.000Z")), "2026-12-16");
    assert.equal(today(new Date("2026-12-16T18:29:59.000Z")), "2026-12-16");
    assert.equal(today(new Date("2026-12-16T18:30:00.000Z")), "2026-12-17");
    assert.equal(addDays("2024-02-28", 1), "2024-02-29");
    assert.equal(addDays("2024-03-01", -1), "2024-02-29");
    assert.equal(addDays("2026-12-31", 1), "2027-01-01");
    assert.equal(addDays("not-a-date", 1), null);
    assert.equal(yearMonth("2026-03-31T20:00:00.000Z"), "2026-04");
    assert.equal(isoWeek("2026-12-15T20:00:00.000Z"), "2026-W51");
    assert.equal(isoWeek("2021-01-03T20:00:00.000Z"), "2021-W01");
  });
}

test("web date input auto-formats DMY and returns only valid canonical dates", () => {
  assert.equal(formatDmyDateInput("29022024"), "29-02-2024");
  assert.equal(formatDmyDateInput("2902"), "29-02");
  assert.equal(parseDmyDateInput("29-02-2024"), "2024-02-29");
  assert.equal(parseDmyDateInput("29-02-2023"), null);
  assert.equal(parseDmyDateInput("31-04-2026"), null);
  assert.equal(parseDmyDateInput("2026-04-30"), null);
});

for (const [name, monthStart, monthTimestamp] of [["web", getIndiaMonthStartDateIso, getIndiaMonthStartTimestampIso], ["Android", getMobileIndiaMonthStartDateIso, getMobileIndiaMonthStartTimestampIso]]) {
  test(`${name} analytics month boundaries use India time`, () => {
    const now = new Date("2026-03-31T20:00:00.000Z");
    assert.equal(monthStart(now), "2026-04-01");
    assert.equal(monthStart(now, 1), "2026-03-01");
    assert.equal(monthTimestamp(now), "2026-03-31T18:30:00.000Z");
    assert.equal(monthTimestamp(now, 1), "2026-02-28T18:30:00.000Z");
  });
}
