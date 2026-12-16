import test from "node:test";
import assert from "node:assert/strict";
import { formatDateDmy, formatDateTimeDmy } from "../src/utils/format-date.mjs";
import {
  formatDateDmy as formatMobileDateDmy,
  formatDateTimeDmy as formatMobileDateTimeDmy,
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
