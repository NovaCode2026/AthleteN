export type PlanId = 'free' | 'student' | 'pro' | 'elite' | 'coach' | 'academy';

export type FeatureKey =
  | 'basic_athlete'
  | 'ai_training_insights'
  | 'ai_performance_summaries'
  | 'detailed_progress'
  | 'advanced_analytics'
  | 'competition_analysis'
  | 'export_reports'
  | 'coach_dashboard'
  | 'coach_athlete_management'
  | 'coach_training_monitoring'
  | 'coach_ai_reports'
  | 'academy_management'
  | 'academy_analytics'
  | 'athlete_journey'
  | 'calendar'
  | 'weight_tracking'
  | 'messaging'
  | 'documents'
  | 'attendance'
  | 'weight_verification'
  | 'ai_match_reports'
  | 'ai_monthly_reports';

export const AI_LIMITS: Record<PlanId, number> = {
  free: Number.MAX_SAFE_INTEGER,
  student: Number.MAX_SAFE_INTEGER,
  pro: Number.MAX_SAFE_INTEGER,
  elite: Number.MAX_SAFE_INTEGER,
  coach: Number.MAX_SAFE_INTEGER,
  academy: Number.MAX_SAFE_INTEGER,
};

export const PLAN_NAMES: Record<PlanId, string> = {
  free: 'Free',
  student: 'Student (legacy)',
  pro: 'Pro',
  elite: 'Elite',
  coach: 'Coach',
  academy: 'Academy',
};

export const PLAN_PRICING: Record<PlanId, {
  monthly: number;
  yearly: number;
  yearlySaving: number;
}> = {
  free: { monthly: 0, yearly: 0, yearlySaving: 0 },
  student: { monthly: 99, yearly: 999, yearlySaving: 189 },
  pro: { monthly: 99, yearly: 999, yearlySaving: 189 },
  elite: { monthly: 199, yearly: 1999, yearlySaving: 389 },
  coach: { monthly: 499, yearly: 4999, yearlySaving: 989 },
  academy: { monthly: 799, yearly: 7999, yearlySaving: 1589 },
};

export function getAiLimit(_plan: string | null | undefined): number {
  return Number.MAX_SAFE_INTEGER;
}

export function getAiRemaining(_plan: string | null | undefined, _used: number): number {
  return Number.MAX_SAFE_INTEGER;
}

export function hasFeature(
  _plan: string | null | undefined,
  feature: FeatureKey,
  role?: string | null,
): boolean {
  const accountRole = role || 'athlete';
  if (feature === 'coach_dashboard') return accountRole === 'coach';
  if (['coach_athlete_management', 'coach_training_monitoring', 'coach_ai_reports'].includes(feature)) {
    return accountRole === 'coach' || accountRole === 'academy_admin' || accountRole === 'academy';
  }
  if (feature === 'academy_management' || feature === 'academy_analytics') {
    return accountRole === 'academy_admin' || accountRole === 'academy';
  }
  if (feature === 'attendance' || feature === 'weight_verification') {
    return accountRole === 'coach' || accountRole === 'academy_admin';
  }
  return true;
}

export function getAiRemaining(plan: string | null | undefined, used: number): number {
  return Math.max(0, getAiLimit(plan) - Math.max(0, used || 0));
}

export function hasFeature(
  plan: string | null | undefined,
  feature: FeatureKey,
  role?: string | null,
): boolean {
  const p = (plan || 'free') as PlanId;

  if (feature === 'basic_athlete') return true;

  const access: Record<FeatureKey, PlanId[]> = {
    basic_athlete: ['free', 'student', 'pro', 'elite', 'coach', 'academy'],
    ai_training_insights: ['student', 'pro', 'elite', 'coach', 'academy'],
    ai_performance_summaries: ['student', 'pro', 'elite', 'coach', 'academy'],
    detailed_progress: ['student', 'pro', 'elite', 'coach', 'academy'],
    advanced_analytics: ['pro', 'elite', 'coach', 'academy'],
    competition_analysis: ['pro', 'elite', 'coach', 'academy'],
    export_reports: ['elite', 'coach', 'academy'],
    coach_dashboard: ['coach'],
    coach_athlete_management: ['coach', 'academy'],
    coach_training_monitoring: ['coach', 'academy'],
    coach_ai_reports: ['coach', 'academy'],
    academy_management: ['academy'],
    academy_analytics: ['academy'],
    athlete_journey: ['free','student','pro','elite','coach','academy'],
    calendar: ['free','student','pro','elite','coach','academy'],
    weight_tracking: ['free','student','pro','elite','coach','academy'],
    messaging: ['student','pro','elite','coach','academy'],
    documents: ['student','pro','elite','coach','academy'],
    attendance: ['coach','academy'],
    weight_verification: ['coach','academy'],
    ai_match_reports: ['student','pro','elite','coach','academy'],
    ai_monthly_reports: ['student','pro','elite','coach','academy'],
  };

  if (!access[feature]?.includes(p)) return false;

  if (['student','pro','elite'].includes(p) && role && role !== 'athlete') return false;
  if (p === 'coach' && role && role !== 'coach') return false;
  if (p === 'academy' && role && role !== 'academy_admin') return false;

  if (feature.startsWith('coach_') && role && role !== 'coach' && role !== 'academy_admin') {
    return false;
  }
  if (feature.startsWith('academy_') && role && role !== 'academy_admin') {
    return false;
  }

  return true;
}
