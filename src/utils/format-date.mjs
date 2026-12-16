const DATE_ONLY_PATTERN = /^(\d{4})-(\d{2})-(\d{2})$/;
const IST = "Asia/Kolkata";

function dateOnlyParts(value) {
  if (typeof value !== "string") return null;
  const match = DATE_ONLY_PATTERN.exec(value);
  if (!match) return null;
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const leapYear = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
  const daysInMonth = [31, leapYear ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  return year > 0 && month >= 1 && month <= 12 && day >= 1 && day <= daysInMonth[month - 1]
    ? { year: match[1], month: match[2], day: match[3] }
    : null;
}

export function parseDmyDateInput(value) {
  if (typeof value !== "string") return null;
  const match = /^(\d{2})-(\d{2})-(\d{4})$/.exec(value);
  if (!match) return null;
  const parts = dateOnlyParts(`${match[3]}-${match[2]}-${match[1]}`);
  return parts ? `${parts.year}-${parts.month}-${parts.day}` : null;
}

export function formatDmyDateInput(value) {
  const digits = String(value || "").replace(/\D/g, "").slice(0, 8);
  if (digits.length <= 2) return digits;
  if (digits.length <= 4) return `${digits.slice(0, 2)}-${digits.slice(2)}`;
  return `${digits.slice(0, 2)}-${digits.slice(2, 4)}-${digits.slice(4)}`;
}

export function getIndiaDateIso(value = new Date()) {
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return "";
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: IST,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(date);
  const values = Object.fromEntries(parts.map(({ type, value: part }) => [type, part]));
  return `${values.year}-${values.month}-${values.day}`;
}

export function getIndiaYearMonth(value = new Date()) {
  return getIndiaDateIso(value).slice(0, 7);
}

export function getIndiaIsoWeek(value = new Date()) {
  const parts = dateOnlyParts(getIndiaDateIso(value));
  if (!parts) return "";
  const date = new Date(Date.UTC(Number(parts.year), Number(parts.month) - 1, Number(parts.day)));
  const day = date.getUTCDay() || 7;
  date.setUTCDate(date.getUTCDate() + 4 - day);
  const year = date.getUTCFullYear();
  const yearStart = Date.UTC(year, 0, 1);
  const week = Math.ceil((((date.getTime() - yearStart) / 86400000) + 1) / 7);
  return `${year}-W${String(week).padStart(2, "0")}`;
}

export function getIndiaMonthStartDateIso(value = new Date(), monthsBack = 0) {
  const parts = dateOnlyParts(getIndiaDateIso(value));
  if (!parts || !Number.isInteger(monthsBack)) return "";
  const date = new Date(0);
  date.setUTCHours(0, 0, 0, 0);
  date.setUTCFullYear(Number(parts.year), Number(parts.month) - 1 - monthsBack, 1);
  return `${String(date.getUTCFullYear()).padStart(4, "0")}-${String(date.getUTCMonth() + 1).padStart(2, "0")}-01`;
}

export function getIndiaMonthStartTimestampIso(value = new Date(), monthsBack = 0) {
  const monthStart = dateOnlyParts(getIndiaMonthStartDateIso(value, monthsBack));
  if (!monthStart) return "";
  const utcMidnight = Date.UTC(Number(monthStart.year), Number(monthStart.month) - 1, 1);
  return new Date(utcMidnight - 330 * 60 * 1000).toISOString();
}

export function addDaysToDateIso(value, days) {
  const parts = dateOnlyParts(value);
  if (!parts || !Number.isInteger(days)) return null;
  const date = new Date(0);
  date.setUTCHours(0, 0, 0, 0);
  date.setUTCFullYear(Number(parts.year), Number(parts.month) - 1, Number(parts.day) + days);
  const year = String(date.getUTCFullYear()).padStart(4, "0");
  const month = String(date.getUTCMonth() + 1).padStart(2, "0");
  const day = String(date.getUTCDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

function partsFor(value) {
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return null;
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: IST,
    day: "2-digit",
    month: "2-digit",
    year: "numeric",
  }).formatToParts(date);
  return Object.fromEntries(parts.map(({ type, value: part }) => [type, part]));
}

export function formatDateDmy(value, fallback = "Date unavailable") {
  if (value == null || value === "") return fallback;
  const parts = typeof value === "string" && DATE_ONLY_PATTERN.test(value)
    ? dateOnlyParts(value)
    : partsFor(value);
  return parts ? `${parts.day}-${parts.month}-${parts.year}` : fallback;
}

export function formatDateTimeDmy(value, fallback = "Date unavailable") {
  if (value == null || value === "") return fallback;
  const parts = partsFor(value);
  if (!parts) return fallback;
  const timeParts = new Intl.DateTimeFormat("en-GB", {
    timeZone: IST,
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
  }).formatToParts(value instanceof Date ? value : new Date(value));
  const time = Object.fromEntries(timeParts.map(({ type, value: part }) => [type, part]));
  return `${parts.day}-${parts.month}-${parts.year} ${time.hour}:${time.minute}`;
}
