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

// Free-launch policy: no per-user AI allowance or paid feature gates.
// These legacy plan identifiers remain accepted for existing database records only.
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
  student: 'Free (legacy account)',
  pro: 'Free (legacy account)',
  elite: 'Free (legacy account)',
  coach: 'Coach workspace',
  academy: 'Academy workspace',
};

// Pricing is intentionally not exposed during the free-launch phase.
export const PLAN_PRICING: Record<PlanId, {
  monthly: number;
  yearly: number;
  yearlySaving: number;
}> = {
  free: { monthly: 0, yearly: 0, yearlySaving: 0 },
  student: { monthly: 0, yearly: 0, yearlySaving: 0 },
  pro: { monthly: 0, yearly: 0, yearlySaving: 0 },
  elite: { monthly: 0, yearly: 0, yearlySaving: 0 },
  coach: { monthly: 0, yearly: 0, yearlySaving: 0 },
  academy: { monthly: 0, yearly: 0, yearlySaving: 0 },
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

  // Account type is still permissioned by the verified role, never by a paid plan.
  if (feature === 'coach_dashboard') return accountRole === 'coach';
  if (feature === 'coach_athlete_management' || feature === 'coach_training_monitoring' || feature === 'coach_ai_reports') {
    return accountRole === 'coach' || accountRole === 'academy_admin' || accountRole === 'academy';
  }
  if (feature === 'academy_management' || feature === 'academy_analytics') {
    return accountRole === 'academy_admin' || accountRole === 'academy';
  }
  if (feature === 'attendance' || feature === 'weight_verification') {
    return accountRole === 'coach' || accountRole === 'academy_admin' || accountRole === 'academy';
  }

  // All remaining athlete and AI features are included for every signed-in role.
  return true;
}
