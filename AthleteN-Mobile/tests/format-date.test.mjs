import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { formatDateDmy, formatDateTimeDmy } from "../src/lib/format-date.mjs";

test("mobile dates use DD-MM-YYYY and validate leap days", () => {
  assert.equal(formatDateDmy("2024-02-29"), "29-02-2024");
  assert.equal(formatDateDmy("2023-02-29"), "Date unavailable");
  assert.equal(formatDateDmy("2026-13-01"), "Date unavailable");
});

test("mobile timestamps use India time without changing calendar date inputs", () => {
  assert.equal(formatDateDmy("2026-01-01"), "01-01-2026");
  assert.equal(formatDateDmy("2025-12-31T20:00:00.000Z"), "01-01-2026");
  assert.equal(formatDateTimeDmy("2025-12-31T20:00:00.000Z"), "01-01-2026 01:30");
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
