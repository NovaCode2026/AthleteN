import { createClient } from "@supabase/supabase-js";

const AI_PROVIDER_CONSENT_VERSION = "2026-12-20";

function json(payload, status = 200) {
  return Response.json(payload, { status });
}

export default async function handler(request) {
  if (request.method !== "POST") return json({ error: "Method not allowed." }, 405);

  const body = await request.json().catch(() => ({}));
  const action = typeof body.action === "string" ? body.action : "";
  if (!["status", "accept", "withdraw"].includes(action)) {
    return json({ error: "Invalid consent action." }, 400);
  }

  const accessToken = request.headers.get("authorization")?.replace(/^Bearer\\s+/i, "");
  if (!accessToken) return json({ error: "Please sign in to manage AI data-sharing consent." }, 401);

  const supabaseUrl = process.env.VITE_SUPABASE_URL || process.env.SUPABASE_URL;
  const supabaseAnonKey = process.env.VITE_SUPABASE_ANON_KEY || process.env.SUPABASE_ANON_KEY;
  if (!supabaseUrl || !supabaseAnonKey) return json({ error: "AthleteN consent services are not configured." }, 503);

  const supabase = createClient(supabaseUrl, supabaseAnonKey, {
    global: { headers: { Authorization: `Bearer ${accessToken}` } },
    auth: { persistSession: false, autoRefreshToken: false }
  });
  const { data: userData, error: userError } = await supabase.auth.getUser(accessToken);
  if (userError || !userData?.user) return json({ error: "Please sign in again before managing consent." }, 401);

  if (action === "status") {
    const { data, error } = await supabase
      .from("ai_provider_consent_events")
      .select("policy_version,action,created_at")
      .eq("user_id", userData.user.id)
      .order("created_at", { ascending: false })
      .order("id", { ascending: false })
      .limit(1)
      .maybeSingle();
    if (error) return json({ error: "Unable to verify your AI data-sharing consent." }, 503);
    const accepted = data?.action === "accepted" && data?.policy_version === AI_PROVIDER_CONSENT_VERSION;
    return json({ accepted, policyVersion: AI_PROVIDER_CONSENT_VERSION, event: data || null });
  }

  const { error } = await supabase.rpc("record_ai_provider_consent", {
    p_policy_version: AI_PROVIDER_CONSENT_VERSION,
    p_action: action === "accept" ? "accepted" : "withdrawn"
  });
  if (error) {
    console.error("AI provider consent update failed:", error);
    return json({ error: "Your consent choice could not be saved. Please try again." }, 503);
  }
  return json({ accepted: action === "accept", policyVersion: AI_PROVIDER_CONSENT_VERSION });
}
