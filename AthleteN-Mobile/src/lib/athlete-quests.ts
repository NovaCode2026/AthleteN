import { getIndiaDateIso, getIndiaIsoWeek, getIndiaYearMonth } from './format-date.mjs';

export type QuestCadence = 'daily' | 'weekly' | 'monthly';

export type AthleteQuest = {
  key: string;
  cadence: QuestCadence;
  title: string;
  description: string;
};

export const ATHLETE_QUESTS: AthleteQuest[] = [
  {
    key: 'daily-plan-check',
    cadence: 'daily',
    title: 'Review today’s plan',
    description: 'Choose a realistic priority for the day. Rest and recovery days count.',
  },
  {
    key: 'daily-reflection',
    cadence: 'daily',
    title: 'Capture one takeaway',
    description: 'Note one thing you learned from practice, competition or recovery.',
  },
  {
    key: 'weekly-goal-review',
    cadence: 'weekly',
    title: 'Review a personal goal',
    description: 'Check whether one goal still fits your priorities and adjust it if needed.',
  },
  {
    key: 'weekly-readiness-check',
    cadence: 'weekly',
    title: 'Check your readiness',
    description: 'Review your event checklist or organise one part of your athlete records.',
  },
  {
    key: 'monthly-season-review',
    cadence: 'monthly',
    title: 'Reflect on your month',
    description: 'Record one highlight and one lesson from the month.',
  },
];

export function getQuestPeriodKey(cadence: QuestCadence, date = new Date()) {
  if (cadence === 'daily') return getIndiaDateIso(date);
  if (cadence === 'weekly') return getIndiaIsoWeek(date);
  return getIndiaYearMonth(date);
}
