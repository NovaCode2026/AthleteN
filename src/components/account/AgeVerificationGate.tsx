import { formatDateTimeDmy, getIndiaDateIso } from "../../utils/format-date.mjs";
import DateField from "../DateField";
import { useEffect, useState } from "react";
import { BadgeCheck, Clock3, ShieldCheck } from "lucide-react";
import { requireSupabase } from "../../lib/supabase";
import type { Profile } from "../../types";

type AgeStatus = { date_of_birth: string; parent_email?: string | null; status: "not_required" | "pending" | "approved" | "rejected"; token_expires_at?: string | null; approved_at?: string | null; rewarded_ads_consent_status?: "not_requested" | "pending" | "approved" | "declined"; rewarded_ads_consent_at?: string | null; };
type Props = { profile: Profile; refresh: () => Promise<void>; children: React.ReactNode };

function normalizeDob(value: string) {
  const raw = String(value || "").trim();
  const iso = raw.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  const dmy = raw.match(/^(\d{2})-(\d{2})-(\d{4})$/);
  const year = Number(iso?.[1] || dmy?.[3]);
  const month = Number(iso?.[2] || dmy?.[2]);
  const day = Number(iso?.[3] || dmy?.[1]);
  if (!iso && !dmy) return "";
  const date = new Date(Date.UTC(year, month - 1, day));
  if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) return "";
  const normalized = date.toISOString().slice(0, 10);
  return normalized <= getIndiaDateIso() ? normalized : "";
}
function ageFromDob(value: string) {
  const normalized = normalizeDob(value);
  if (!normalized) return -1;
  const [dobYear, dobMonth, dobDay] = normalized.split("-").map(Number);
  const [todayYear, todayMonth, todayDay] = getIndiaDateIso().split("-").map(Number);
  let age = todayYear - dobYear;
  if (todayMonth < dobMonth || (todayMonth === dobMonth && todayDay < dobDay)) age -= 1;
  return age;
}

export default function AgeVerificationGate({ profile, refresh, children }: Props) {
  const supabase = requireSupabase();
  const [status, setStatus] = useState<AgeStatus | null>(null);
  const [dateOfBirth, setDateOfBirth] = useState(() => normalizeDob(profile.date_of_birth || "") || profile.date_of_birth || "");
  const [parentEmail, setParentEmail] = useState("");
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  async function load() {
    setLoading(true);
    setMessage("");
    const { data, error } = await supabase.rpc("get_age_verification_status");
    if (error) setMessage(error.message || "Age verification status could not be loaded.");
    else {
      const next = (data?.[0] || null) as AgeStatus | null;
      setStatus(next);
      if (next?.date_of_birth) setDateOfBirth(next.date_of_birth);
      if (next?.parent_email) setParentEmail(next.parent_email);
    }
    setLoading(false);
  }

  useEffect(() => { void load(); }, [profile.date_of_birth]);

  async function startApproval() {
    setBusy(true);
    setMessage("");
    try {
      const normalizedDob = normalizeDob(dateOfBirth);
      const age = ageFromDob(normalizedDob);
      if (!normalizedDob || age < 0) throw new Error("Enter a valid date of birth.");
      if (age < 18 && !parentEmail.trim()) throw new Error("A parent or guardian email is required for users under 18.");
      const { data, error } = await supabase.functions.invoke("start-parent-approval", {
        body: { date_of_birth: normalizedDob, parent_email: parentEmail.trim(), full_name: profile.full_name || "your athlete" }
      });
      if (error) throw error;
      if (data?.error) throw new Error(data.error);
      setDateOfBirth(normalizedDob);
      setStatus({ date_of_birth: normalizedDob, parent_email: parentEmail.trim(), status: data?.status || "pending", token_expires_at: data?.expires_at || null });
      await refresh();
      setMessage(age < 18 ? "Approval request sent to the parent/guardian email. You can enter AthleteN after they approve." : "Age verified. Your account is ready.");
    } catch (error) {
      let message = error instanceof Error ? error.message : "Age verification could not be started.";
      const context = error && typeof error === "object" && "context" in error ? (error as { context?: Response }).context : undefined;
      if (context) {
        try {
          const body = await context.clone().json() as { error?: string; message?: string };
          message = body.error || body.message || message;
        } catch {
          // Keep the original error message if the response is not JSON.
        }
      }
      setMessage(message);
    } finally { setBusy(false); }
  }

  if (loading) return <main className="onboarding-page"><section className="auth-card"><div className="skeleton card">Checking account safety...</div></section></main>;
  if (status?.status === "approved" || status?.status === "not_required") return <>{children}</>;

  const dateOfBirthLocked = Boolean(profile.date_of_birth || status?.date_of_birth);
  const age = ageFromDob(dateOfBirth);
  const needsParent = age >= 0 && age < 18;

  return <main className="onboarding-page">
    <section className="auth-card">
      <div className="inline-actions"><ShieldCheck size={24} /><div><span className="eyebrow">Account safety</span><h1>Age verification</h1></div></div>
      {status?.status === "pending" ? <>
        <div className="notice" role="status"><Clock3 size={16} /> Waiting for parent/guardian approval.</div>
        <p>We sent an approval link to the parent/guardian email on file. The athlete account stays locked until approval is completed.</p>
        {status.token_expires_at && <p className="muted">Approval link expires {formatDateTimeDmy(status.token_expires_at)}.</p>}
        <button className="btn primary" onClick={() => void startApproval()} disabled={busy}>{busy ? "Sending..." : "Resend approval email"}</button>
      </> : <>
        <p>Enter your date of birth accurately. AthleteN uses it only to determine whether parent/guardian approval is required.</p>
        <DateField label="Date of birth" value={dateOfBirth} onChange={setDateOfBirth} maxDate={getIndiaDateIso()} readOnly={dateOfBirthLocked} required />{dateOfBirthLocked&&<p className="muted">Date of birth is locked after first submission. Contact support to request a correction.</p>}
        {needsParent && <label className="field"><span>Parent / guardian email</span><input type="email" value={parentEmail} onChange={(e) => setParentEmail(e.target.value)} placeholder="parent@example.com" required /></label>}
        {age >= 18 && <p className="notice" role="status"><BadgeCheck size={16} /> You are 18 or older, so parent/guardian approval is not required.</p>}
        <button className="btn primary" onClick={() => void startApproval()} disabled={busy}>{busy ? "Verifying..." : needsParent ? "Send parent approval request" : "Confirm age and continue"}</button>
      </>}
      {message && <p className="notice" role="alert">{message}</p>}
    </section>
  </main>;
}

export function ParentApprovalPage() {
  const supabase = requireSupabase();
  const token = new URLSearchParams(window.location.search).get("token") || "";
  const validToken = /^[a-f0-9]{64}$/.test(token);
  const [state, setState] = useState<"ready" | "submitting" | "approved" | "error">(validToken ? "ready" : "error");
  const [message, setMessage] = useState(validToken ? "" : "This approval link is missing or invalid.");
  const [rewardedAdsConsent, setRewardedAdsConsent] = useState<"approved" | "declined" | null>(null);

  async function confirmApproval() {
    if (!validToken || state !== "ready") return;
    if (!rewardedAdsConsent) {
      setMessage("Choose whether to allow or decline rewarded ads before submitting.");
      return;
    }
    setState("submitting");
    setMessage("");
    try {
      const { data, error } = await supabase.functions.invoke("approve-parent", { body: { token, rewarded_ads_consent: rewardedAdsConsent } });
      if (error || data?.error) {
        setState("error");
        setMessage(error?.message || data?.error || "This approval link could not be used.");
        return;
      }
      setState("approved");
      setMessage(data?.message || "Parent/guardian approval recorded.");
    } catch (error) {
      setState("error");
      setMessage(error instanceof Error ? error.message : "This approval link could not be used.");
    }
  }

  return <main className="auth-page"><section className="auth-card">
    <span className="eyebrow">AthleteN</span>
    <h1>{state === "submitting" ? "Recording approval..." : state === "approved" ? "Account approved" : state === "ready" ? "Review approval request" : "Approval link unavailable"}</h1>
    {state === "ready" && <>
      <p>Only continue if you are the athlete's parent or lawful guardian and expected this request. Confirming approves the AthleteN account. You must also make a separate decision about rewarded ads.</p>
      <div className="notice"><strong>Rewarded ads for teens</strong><p>If allowed, the teen may voluntarily watch a rewarded ad in the Rewards Centre to earn two bonus AI Coach messages after the ad is verified. Ads are not required to use AthleteN. Teen ad requests are configured for non-personalised, age-appropriate advertising. AthleteN does not send athlete health, injury, weight, school, or training records to the ad provider.</p></div>
      <fieldset className="field" style={{ border: 0, padding: 0, margin: "18px 0" }}>
        <legend>Do you allow this teen to use rewarded ads?</legend>
        <label className="field"><span><input type="radio" name="rewarded-ads-consent" checked={rewardedAdsConsent === "approved"} onChange={() => setRewardedAdsConsent("approved")} /> Allow rewarded ads</span></label>
        <label className="field"><span><input type="radio" name="rewarded-ads-consent" checked={rewardedAdsConsent === "declined"} onChange={() => setRewardedAdsConsent("declined")} /> Decline rewarded ads</span></label>
      </fieldset>
      <button className="btn primary" type="button" onClick={() => void confirmApproval()} disabled={!rewardedAdsConsent}>Confirm account approval and consent choice</button>
      <p className="muted">Your ad decision is separate from account approval. Declining ads does not prevent the athlete from using AthleteN.</p>
      <p className="muted">If you are not the parent or lawful guardian, close this page. No change will be made.</p>
    </>}
    {state === "submitting" && <p role="status">Please wait while the approval is recorded.</p>}
    {state !== "ready" && <p>{message}</p>}
    {state === "approved" && <p className="notice" role="status">{rewardedAdsConsent === "approved" ? "The athlete account is approved and rewarded-ad consent is recorded." : "The athlete account is approved. Rewarded ads remain unavailable because you declined them."} The athlete can now sign in and continue to AthleteN.</p>}
    {state === "error" && <p className="notice" role="alert">Ask the athlete to resend the parent/guardian approval email if this link has expired or is unavailable.</p>}
  </section></main>;
}
