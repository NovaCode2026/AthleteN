import type { Plan, PlanId } from "../types";

// Billing infrastructure and legacy plan IDs remain for compatibility, but no
// paid plans are offered or displayed during the free-launch phase.
export const paidCheckoutEnabled = false;

const includedFeatures = [
  "Athlete profile and sporting identity",
  "Training logs, goals, medals and competition history",
  "Athlete Journey, calendar and documents",
  "Analytics, progress insights and performance reports",
  "AI Coach and AI-generated reports (subject to provider service limits)",
  "Messaging, attendance and team features where permitted by verified role",
  "Coach workspace for approved coaches",
  "Academy workspace for approved academy administrators"
];

export const plans: Plan[] = [
  {
    id: "free",
    name: "Free",
    price: "Free during the launch phase",
    monthlyPrice: 0,
    yearlyPrice: 0,
    aiLimit: Number.MAX_SAFE_INTEGER,
    audience: "All AthleteN users",
    features: includedFeatures
  }
];

const legacyNames: Record<PlanId, string> = {
  free: "Free",
  student: "Free (legacy account)",
  pro: "Free (legacy account)",
  elite: "Free (legacy account)",
  coach: "Coach workspace",
  academy: "Academy workspace"
};

export function getPlan(id?: string): Plan {
  const planId = (id && id in legacyNames ? id : "free") as PlanId;
  return {
    id: planId,
    name: legacyNames[planId],
    price: "Included during the free-launch phase",
    monthlyPrice: 0,
    yearlyPrice: 0,
    aiLimit: Number.MAX_SAFE_INTEGER,
    audience: "All AthleteN users; professional workspaces require role verification",
    features: includedFeatures
  };
}
