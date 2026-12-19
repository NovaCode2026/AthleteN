import { randomBytes, createHash } from "node:crypto";
import { createClient } from "@supabase/supabase-js";
import { env, serverSupabase } from "../payment-common.mjs";

function json(error, status) {
  return Response.json({ error }, { status });
}

function userClient(accessToken) {
  const url = env("VITE_SUPABASE_URL") || env("SUPABASE_URL");
  const key = env("VITE_SUPABASE_ANON_KEY") || env("SUPABASE_ANON_KEY");
  if (!url || !key) throw new Error("SUPABASE_PUBLIC_CONFIG_MISSING");
  return createClient(url, key, {
    global: { headers: { Authorization: `Bearer ${accessToken}` } },
    auth: { persistSession: false, autoRefreshToken: false }
  });
}

export default async function handler(request) {
  if (request.method !== "POST") return json("Method not allowed.", 405);

  // Fail closed until the publisher account, age-appropriate ad treatment,
  // consent flow, and policy review have been approved by the responsible adult.
  if (env("ATHLETEN_REWARDED_ADS_ENABLED") !== "true" ||
      env("ATHLETEN_REWARDED_ADS_LIVE_APPROVED") !== "true" ||
      env("ATHLETEN_REWARDED_ADS_MINOR_SAFETY_APPROVED") !== "true" ||
      !env("ADMOB_REWARDED_AD_UNIT_ID")) {
    return json("Rewarded ads are not enabled for this AthleteN environment.", 503);
  }

  const accessToken = request.headers.get("authorization")?.replace(/^Bearer\s+/i, "");
  if (!accessToken) return json("Please sign in again.", 401);

  let client;
  let admin;
  try {
    client = userClient(accessToken);
    admin = serverSupabase();
  } catch {
    return json("AthleteN services are not configured.", 503);
  }

  const { data, error } = await client.auth.getUser(accessToken);
  if (error || !data?.user) return json("Please sign in again.", 401);

  // The admin emergency pause blocks new ad sessions without invalidating
  // already-earned Google SSV callbacks for sessions issued before the pause.
  const { data: adsPaused, error: pauseError } = await admin.rpc("is_rewarded_ads_paused");
  if (pauseError) {
    console.error("Rewarded ad pause state could not be checked:", pauseError);
    return json("Rewarded ads are temporarily unavailable. Please try again later.", 503);
  }
  if (adsPaused === true) {
    return json("Rewarded ads are temporarily paused by AthleteN administrators. Your existing access is not affected.", 503);
  }

  // Eligible teens (13–17) may request rewarded ads only after parent/guardian
  // approval. Adults use the normal age-verification path. Accounts under 13
  // remain ineligible. DOB stays inside AthleteN and is never sent to AdMob.
  // A locked self-entered DOB is not independent identity proof; the live gate
  // remains off until adult-owned policy and age-assurance review is complete.
  const { data: ageRows, error: ageError } = await client.rpc("get_age_verification_status");
  if (ageError) {
    console.error("Rewarded ad age eligibility check failed:", ageError);
    return json("Age eligibility could not be verified. Rewarded ads are unavailable.", 503);
  }
  const ageRecord = Array.isArray(ageRows) ? ageRows[0] : ageRows;
  const dob = typeof ageRecord?.date_of_birth === "string" ? ageRecord.date_of_birth : "";
  const match = dob.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) {
    return json("Age eligibility could not be verified. Rewarded ads are unavailable.", 403);
  }
  const birthDate = new Date(Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3])));
  if (!Number.isFinite(birthDate.getTime()) || birthDate.toISOString().slice(0, 10) !== dob) {
    return json("Age eligibility could not be verified. Rewarded ads are unavailable.", 403);
  }
  const now = new Date();
  let ageYears = now.getUTCFullYear() - birthDate.getUTCFullYear();
  if (now.getUTCMonth() < birthDate.getUTCMonth() ||
      (now.getUTCMonth() === birthDate.getUTCMonth() && now.getUTCDate() < birthDate.getUTCDate())) {
    ageYears -= 1;
  }
  if (ageYears < 13) {
    return json("Rewarded ads are unavailable for accounts under 13. Your existing AthleteN access is not affected.", 403);
  }
  if (ageYears < 18 && ageRecord?.status !== "approved") {
    return json("A parent or guardian must approve this teen account before rewarded ads can be used. Your existing AthleteN access is not affected.", 403);
  }
  if (ageYears < 18 && ageRecord?.rewarded_ads_consent_status !== "approved") {
    return json("A parent or guardian must explicitly allow rewarded ads before this teen account can request an ad. Your existing AthleteN access is not affected.", 403);
  }
  if (ageYears >= 18 && ageRecord?.status !== "not_required") {
    return json("Adult age eligibility could not be verified. Rewarded ads are unavailable.", 403);
  }

  const customData = randomBytes(32).toString("base64url");
  const customDataHash = createHash("sha256").update(customData).digest("hex");
  const expiresAt = new Date(Date.now() + 15 * 60 * 1000).toISOString();

  // The database serializes each user's session claims and enforces the hourly
  // cap in the same transaction as the insert. Do not split this into a count
  // query plus insert: concurrent requests could otherwise exceed the limit.
  const { data: sessionId, error: sessionError } = await admin.rpc("create_reward_ad_session", {
    p_user_id: data.user.id,
    p_custom_data_hash: customDataHash,
    p_expires_at: expiresAt
  });
  if (sessionError) {
    console.error("Reward ad session creation failed:", sessionError);
    return json("Unable to prepare a rewarded ad. Please try again later.", 503);
  }
  if (!sessionId) return json("Too many ad sessions were requested. Try again later.", 429);

  return Response.json({
    provider: "admob",
    customData,
    reward: { key: "ai_message", amount: 2 },
    ageCategory: ageYears < 18 ? "teen" : "adult",
    expiresAt
  });
}
