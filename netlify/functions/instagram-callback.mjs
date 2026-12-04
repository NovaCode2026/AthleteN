import { createClient } from "@supabase/supabase-js";

const APP_ORIGIN = "https://athleten.netlify.app";

function env(name) {
  return Netlify.env.get(name);
}

function redirect(path, params = {}) {
  const url = new URL(path, APP_ORIGIN);
  for (const [key, value] of Object.entries(params)) {
    if (value != null && value !== "") url.searchParams.set(key, value);
  }
  return Response.redirect(url.toString(), 302);
}

function getServerSupabase() {
  const url = env("SUPABASE_URL") || env("VITE_SUPABASE_URL");
  const key = env("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) throw new Error("SUPABASE_SERVER_CONFIG_MISSING");
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

async function exchangeCode(code, redirectUri) {
  const appId = env("INSTAGRAM_APP_ID");
  const appSecret = env("INSTAGRAM_APP_SECRET");
  if (!appId || !appSecret) throw new Error("INSTAGRAM_SERVER_CONFIG_MISSING");

  const body = new URLSearchParams({ client_id: appId, client_secret: appSecret, grant_type: "authorization_code", redirect_uri: redirectUri, code });
  const response = await fetch("https://api.instagram.com/oauth/access_token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" }, body });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok || !payload.access_token || !payload.user_id) { console.error("Instagram token exchange failed", response.status, payload); throw new Error("INSTAGRAM_TOKEN_EXCHANGE_FAILED"); }
  return payload;
}

async function exchangeForLongLivedToken(shortLivedToken) {
  const appSecret = env("INSTAGRAM_APP_SECRET");
  if (!appSecret) throw new Error("INSTAGRAM_SERVER_CONFIG_MISSING");
  const url = new URL("https://graph.instagram.com/access_token");
  url.searchParams.set("grant_type", "ig_exchange_token");
  url.searchParams.set("client_secret", appSecret);
  url.searchParams.set("access_token", shortLivedToken);
  const response = await fetch(url);
  const payload = await response.json().catch(() => ({}));
  if (!response.ok || !payload.access_token) { console.error("Instagram long-lived token exchange failed", response.status, payload); throw new Error("INSTAGRAM_LONG_LIVED_TOKEN_EXCHANGE_FAILED"); }
  return payload;
}

async function getInstagramProfile(accessToken) {
  const url = new URL("https://graph.instagram.com/me");
  url.searchParams.set("fields", "user_id,username");
  url.searchParams.set("access_token", accessToken);
  const response = await fetch(url);
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) { console.error("Instagram profile lookup failed", response.status, payload); return {}; }
  return payload;
}

export default async function handler(request) {
  if (request.method !== "GET") return redirect("/", { instagram: "error", reason: "method" });
  const url = new URL(request.url);
  const code = url.searchParams.get("code");
  const state = url.searchParams.get("state");
  const error = url.searchParams.get("error");
  const errorDescription = url.searchParams.get("error_description");
  if (error) { console.error("Instagram authorization denied", error, errorDescription || ""); return redirect("/", { instagram: "denied" }); }
  if (!code || !state) return redirect("/", { instagram: "error", reason: "missing_state" });

  const redirectUri = env("INSTAGRAM_REDIRECT_URI") || "https://athleten.netlify.app/.netlify/functions/instagram-callback";
  try {
    const supabase = getServerSupabase();
    // Consume the CSRF state atomically. A SELECT followed by DELETE permits
    // two concurrent callbacks to observe the same still-valid state.
    const { data: oauthState, error: stateError } = await supabase
      .from("instagram_oauth_states")
      .delete()
      .eq("state", state)
      .gt("expires_at", new Date().toISOString())
      .select("state,user_id,expires_at")
      .maybeSingle();
    if (stateError || !oauthState) return redirect("/", { instagram: "error", reason: "invalid_state" });
    const shortToken = await exchangeCode(code, redirectUri);
    const longToken = await exchangeForLongLivedToken(shortToken.access_token);
    const profile = await getInstagramProfile(longToken.access_token);
    const username = profile.username || null;
    const instagramUserId = String(profile.user_id || shortToken.user_id);
    const scopes = Array.isArray(shortToken.permissions) ? shortToken.permissions : ["instagram_business_basic", "instagram_business_manage_comments", "instagram_business_manage_messages"];
    const expiresIn = Number(longToken.expires_in) || 60 * 24 * 60 * 60;
    const now = new Date();
    const { error: saveError } = await supabase.from("instagram_connections").upsert({ user_id: oauthState.user_id, instagram_user_id: instagramUserId, username, access_token: longToken.access_token, token_expires_at: new Date(now.getTime() + expiresIn * 1000).toISOString(), scopes, status: "active", connected_at: now.toISOString(), updated_at: now.toISOString() }, { onConflict: "user_id" });
    if (saveError) { console.error("Instagram connection save failed", saveError); return redirect("/", { instagram: "error", reason: "save_failed" }); }
    return redirect("/", { instagram: "connected" });
  } catch (error) { console.error("instagram-callback", error); return redirect("/", { instagram: "error", reason: "callback_failed" }); }
}
