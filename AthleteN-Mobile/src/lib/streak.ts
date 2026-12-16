import { addDaysToDateIso, getIndiaDateIso } from './format-date.mjs';

export type TrainingRow = { session_date: string | null; minutes?: number | null };

export type StreakSummary = {
  current: number;
  longest: number;
  activeDates: string[];
  todayActive: boolean;
  lastActiveDate: string | null;
};

export function todayKey() { return getIndiaDateIso(); }

export function calculateStreak(rows: TrainingRow[], today = new Date()): StreakSummary {
  const active = [...new Set(rows.filter(row => Number(row.minutes) > 0 && row.session_date).map(row => String(row.session_date).slice(0, 10)))].sort();
  const activeSet = new Set(active);
  let longest = 0;
  let run = 0;
  let previous: string | null = null;
  for (const value of active) {
    if (previous && addDaysToDateIso(previous, 1) === value) run += 1;
    else run = 1;
    longest = Math.max(longest, run);
    previous = value;
  }
  const todayDate = getIndiaDateIso(today);
  let cursor = todayDate;
  if (!activeSet.has(cursor)) cursor = addDaysToDateIso(cursor, -1) || cursor;
  let current = 0;
  while (activeSet.has(cursor)) { current += 1; cursor = addDaysToDateIso(cursor, -1) || ''; }
  return { current, longest, activeDates: active, todayActive: activeSet.has(todayDate), lastActiveDate: active.at(-1) || null };
}
