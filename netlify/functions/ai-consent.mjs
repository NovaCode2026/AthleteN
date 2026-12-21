import { authenticate, env, json, serverSupabase } from "../payment-common.mjs";

const AI_PROVIDER_CONSENT_VERSION = "2026-12-20";

export default async function handler(request) {
  if (request.method !== "POST") return json({ error: "Method not allowed." }, 405);

  const body = await request.json().catch(() => ({}));
  const action = typeof body.action === "string" ? body.action : "";
  if (!["status", "accept", "withdraw"].includes(action)) {
    return json({ error: "Invalid consent action." }, 400);
  }

  let user;
  let supabase;
  try {
    user = await authenticate(request);
    if (!user) return json({ error: "Please sign in to manage AI data-sharing consent." }, 401);
    supabase = serverSupabase();
  } catch (error) {
    console.error("AI consent authentication/configuration failed:", error);
    return json({ error: "AthleteN consent services are not configured." }, 503);
  }

  if (action === "status") {
    const { data, error } = await supabase
      .from("ai_provider_consent_events")
      .select("policy_version,action,created_at")
      .eq("user_id", user.id)
      .order("created_at", { ascending: false })
      .order("id", { ascending: false })
      .limit(1)
      .maybeSingle();
    if (error) {
      console.error("AI consent status lookup failed:", error);
      return json({ error: "Unable to verify your AI data-sharing consent." }, 503);
    }
    const accepted = data?.action === "accepted" && data?.policy_version === AI_PROVIDER_CONSENT_VERSION;
    return json({ accepted, policyVersion: AI_PROVIDER_CONSENT_VERSION, event: data || null });
  }

  const { error } = await supabase.from("ai_provider_consent_events").insert({
    user_id: user.id,
    policy_version: AI_PROVIDER_CONSENT_VERSION,
    action: action === "accept" ? "accepted" : "withdrawn"
  });
  if (error) {
    console.error("AI provider consent update failed:", error);
    return json({ error: "Your consent choice could not be saved. Please try again." }, 503);
  }
  return json({ accepted: action === "accept", policyVersion: AI_PROVIDER_CONSENT_VERSION });
}
