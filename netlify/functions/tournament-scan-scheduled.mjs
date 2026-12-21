import { createClient } from "@supabase/supabase-js";
import { scanSource } from "./tournament-scan.mjs";

const batchSize = 25;
const FREE_LAUNCH_SCAN_INTERVAL_HOURS = 12;

function createAdminSupabaseClient() {
  const supabaseUrl = process.env.VITE_SUPABASE_URL || process.env.SUPABASE_URL;
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!supabaseUrl || !serviceRoleKey) throw new Error("SUPABASE_SERVER_CONFIG_MISSING");
  return createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });
}

async function getIntervalHours() {
  // The scheduled scanner uses one shared fair-use interval for every account
  // during free launch. Subscription records do not influence scan frequency.
  return FREE_LAUNCH_SCAN_INTERVAL_HOURS;
}

export const config = {
  schedule: "*/30 * * * *"
};

export default async function scheduledHandler() {
  let supabase;
  try { supabase = createAdminSupabaseClient(); }
  catch { return new Response("Tournament scanner is not configured.", { status: 503 }); }

  const { data: scans, error } = await supabase
    .from("tournament_scans")
    .select("id, user_id, source_url, source_hash, next_check_at")
    .lte("next_check_at", new Date().toISOString())
    .order("next_check_at", { ascending: true })
    .limit(batchSize);

  if (error) return new Response("Unable to load due scans.", { status: 503 });

  let checkedCount = 0;
  let skippedCount = 0;
  let failedCount = 0;

  for (const scan of scans ?? []) {
    let intervalHours;
    try {
      intervalHours = await getIntervalHours(supabase, scan.user_id);
    } catch (error) {
      console.error("Scheduled tournament scan entitlement lookup failed:", error);
      failedCount += 1;
      continue;
    }

    // Manual and scheduled workers share a database lease. Overlapping cron
    // invocations therefore cannot scan the same account/source concurrently.
    const { data: claimToken, error: claimError } = await supabase.rpc("claim_tournament_scan_lock", {
      p_user_id: scan.user_id,
      p_source_url: scan.source_url
    });
    if (claimError) {
      console.error("Scheduled tournament scan lock claim failed:", claimError);
      failedCount += 1;
      continue;
    }
    if (!claimToken) {
      skippedCount += 1;
      continue;
    }

    try {
      try {
        const checked = await scanSource(scan.source_url);
        const { error: updateError } = await supabase.from("tournament_scans").update({
          ...checked.extracted,
          source_hash: checked.source_hash,
          status: "checked",
          detected_changes: scan.source_hash && scan.source_hash !== checked.source_hash
            ? "Source or a discovered tournament page changed since the previous check."
            : "No changes detected.",
          last_checked_at: new Date().toISOString(),
          next_check_at: new Date(Date.now() + intervalHours * 60 * 60 * 1000).toISOString()
        }).eq("id", scan.id);
        if (updateError) throw updateError;
        checkedCount += 1;
      } catch (scanError) {
        console.error("Scheduled tournament source check failed:", scanError);
        const { error: updateError } = await supabase.from("tournament_scans").update({
          status: "blocked",
          detected_changes: "Automatic check could not access this source.",
          last_checked_at: new Date().toISOString(),
          next_check_at: new Date(Date.now() + 5 * 60 * 1000).toISOString()
        }).eq("id", scan.id);
        if (updateError) {
          console.error("Scheduled tournament scan failure state could not be saved:", updateError);
          failedCount += 1;
        } else {
          checkedCount += 1;
        }
      }
    } finally {
      const { error: releaseError } = await supabase.rpc("release_tournament_scan_lock", {
        p_user_id: scan.user_id,
        p_source_url: scan.source_url,
        p_claim_token: claimToken
      });
      if (releaseError) console.error("Scheduled tournament scan lock release failed:", releaseError);
    }
  }

  return new Response(
    `Checked ${checkedCount} tournament sources; skipped ${skippedCount} already-running scans; ${failedCount} failed.`
  );
}
