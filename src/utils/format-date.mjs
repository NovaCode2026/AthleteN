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
