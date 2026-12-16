import { formatDateDmy, formatDateTimeDmy } from "./utils/format-date.mjs";
import DateField from "./components/DateField";
import { useEffect, useMemo, useState } from "react";
import { createRoot } from "react-dom/client";
import { Activity, BadgeCheck, Bell, Calendar, CalendarCheck, CheckCircle2, CreditCard, FileText, FolderLock, MessageCircle, Download, ExternalLink, Gauge, Gift, HeartPulse, LogOut, Medal, Plus, RefreshCw, ScanLine, Shield, Sparkles, Star, Target, Trash2, Trophy, Upload, User, Weight } from "lucide-react";
import { LineChart, Line, XAxis, YAxis, CartesianGrid, Tooltip, ResponsiveContainer } from "recharts";
import { AuthProvider, useAuth } from "./hooks/useAuth";
import { isSupabaseConfigured, supabase, supabaseConfig } from "./lib/supabase";
import { createSignedFileUrl, deletePrivateFile, deleteRow, insertRow, listRows, updateRow, uploadPrivateFile, upsertRow, type Resource } from "./services/database";
import { plans, getPlan, paidCheckoutEnabled } from "./config/plans";
import { calculateReadiness } from "./utils/readiness";
import type { PlanId, ChecklistItem, CloudData, DocumentRecord, FeedbackItem, Goal, Medal as MedalRecord, AiUsageEvent, Profile, RoadmapItem, RoadmapVote, Subscription, SubscriptionUsage, TournamentScan, TrainingSession, Tournament, UsageSummary, VerificationRequest, WeightLog, KyorugiBout, PoomsaePerformance, TaekwondoTrainingLog } from "./types";
import AthleteCommandCenter from "./components/dashboard/AthleteCommandCenter";
import AdminControlCenter from "./components/admin/AdminControlCenter";
import MessageReportsPanel from "./components/admin/MessageReportsPanel";
import MessagingPage from "./components/messaging/MessagingPage";
import { AttendancePage, AnalyticsPage, BadgesPage, JourneyPage, NutritionPage, MissionsPage, AthletePassportPage, SupportTicketsPage, TeamConnectionPage, TrainingSessionPage, CompetitionModePage } from "./components/parity/MobileParityPages";
import { NotificationsPage, NotificationSettingsPage, SettingsPage, NavigationSettingsPage } from "./components/parity/NotificationPages";
import InstagramOrganizerScanner from "./components/instagram/InstagramOrganizerScanner";
import AgeVerificationGate, { ParentApprovalPage } from "./components/account/AgeVerificationGate";
import ProfileIdentityCard from "./components/profile/ProfileIdentityCard";
import TaekwondoHub from "./components/taekwondo/TaekwondoHub";
import { CoachDashboard, AcademyDashboard } from "./components/roles/RoleDashboards";
import IntelligenceReportsPage from "./components/reports/IntelligenceReportsPage";
import AiCoachReliable from "./components/ai/AiCoachReliable";
import { registerDesktopNotifications, showDesktopNotification } from "./lib/desktopNotifications";
import "./styles/main.css";
import CalendarPage from "./components/parity/CalendarPage";
import DailyLeaderboardPage from "./components/leaderboard/DailyLeaderboardPage";
import RewardsCentrePage from "./components/rewards/RewardsCentrePage";
import AwayModePage from "./components/away/AwayModePage";

type PageId = "dashboard" | "profile" | "plans" | "verification" | "tournaments" | "training" | "medals" | "documents" | "weight" | "calendar" | "checklist" | "scanner" | "ai" | "feedback" | "roadmap" | "messages" | "taekwondo" | "admin" | "attendance" | "analytics" | "reports" | "badges" | "journey" | "notifications" | "notification-settings" | "settings" | "navigation-settings" | "nutrition" | "missions" | "athlete-passport" | "support" | "team" | "training-session" | "competition-mode" | "leaderboard" | "rewards" | "away-mode";
type ToastState = { type: "success" | "error" | "warning"; message: string } | null;
type AdminRole = "support_admin" | "admin" | "super_admin";
type AuthMode = "login" | "register" | "forgot" | "reset";
const adminRoles = new Set<AdminRole>(["support_admin", "admin", "super_admin"]);
const nav: Array<[PageId, string, typeof Activity]> = [["dashboard", "Dashboard", Activity],["taekwondo", "Taekwondo", Activity],["leaderboard", "Daily Leaderboard", Trophy],["rewards", "Rewards Centre", Gift],["messages", "Messages", MessageCircle],["profile", "Profile", User],["plans", "Plans", CreditCard],["verification", "Verification", BadgeCheck],["tournaments", "Tournaments", Trophy],["training", "Training", Calendar],["calendar", "Calendar", Calendar],["medals", "Medals", Medal],["documents", "Documents", FolderLock],["weight", "Weight", Weight],["checklist", "Checklist", CheckCircle2],["scanner", "Scanner", ScanLine],["ai", "AI Coach", Sparkles],["feedback", "Feedback", HeartPulse],["roadmap", "Roadmap", Target],["attendance", "Attendance", CalendarCheck],["analytics", "Analytics", Activity],["reports", "Reports", FileText],["badges", "Badges", Star],["journey", "Journey", Trophy],["notifications", "Notifications", Bell],["nutrition", "Nutrition", HeartPulse],["missions", "Missions", Target],["away-mode", "Away Mode", CalendarCheck],["athlete-passport", "Athlete Passport", Shield],["support", "Support", MessageCircle],["team", "Team & Academy", User],["training-session", "Training Session", Calendar],["competition-mode", "Competition Mode", Trophy],["admin", "Admin", Gauge]];
function navSection(id: PageId): string { if (id === "dashboard" || id === "taekwondo") return "WORKSPACE"; if (["profile","training","training-session","calendar","tournaments","medals","weight","checklist","competition-mode","away-mode"].includes(id)) return "ATHLETE"; if (["ai","scanner","messages"].includes(id)) return "TOOLS"; if (["analytics","reports","badges","journey","attendance","documents","verification","athlete-passport"].includes(id)) return "PROGRESS"; if (["plans","roadmap","feedback","notifications","notification-settings","nutrition","missions","support","team","leaderboard","rewards"].includes(id)) return "COMMUNITY"; return "ADMINISTRATION"; }

function isAdminProfile(profile: Profile) { return adminRoles.has(profile.role as AdminRole); }
function isPasswordResetRoute() { return window.location.pathname === "/reset-password"; }
function isAuthCallbackRoute() { return window.location.pathname === "/auth/callback"; }
const pageRoutes: Record<string, PageId> = { "/": "dashboard", "/profile": "profile", "/plans": "plans", "/verification": "verification", "/tournaments": "tournaments", "/training": "training", "/medals": "medals", "/documents": "documents", "/weight": "weight", "/calendar": "calendar", "/checklist": "checklist", "/scanner": "scanner", "/ai": "ai", "/feedback": "feedback", "/roadmap": "roadmap", "/messages": "messages", "/taekwondo": "taekwondo", "/admin": "admin", "/attendance": "attendance", "/analytics": "analytics", "/reports": "reports", "/badges": "badges", "/journey": "journey", "/notifications": "notifications", "/notification-settings": "notification-settings", "/settings": "settings", "/navigation-settings": "navigation-settings", "/nutrition": "nutrition", "/missions": "missions", "/athlete-passport": "athlete-passport", "/support": "support", "/team": "team", "/training-session": "training-session", "/competition-mode": "competition-mode", "/away-mode": "away-mode", "/leaderboard": "leaderboard", "/rewards": "rewards" };
function pageFromPath(): PageId { return pageRoutes[window.location.pathname] || "dashboard"; }
function sanitizeProfileValues(values: Partial<Profile>) { const safeValues: Partial<Profile> = {}; const allowedKeys: Array<keyof Profile> = ["full_name","username","date_of_birth","gender","sport","discipline","profile_image_path","weight_kg","height_cm","belt","academy","coach","emergency_contact","achievements"]; for (const key of allowedKeys) if (values[key] !== undefined) safeValues[key] = values[key] as never; if (!safeValues.full_name?.trim()) throw new Error("Full name is required to complete onboarding."); safeValues.full_name = safeValues.full_name.trim(); if (safeValues.username !== undefined) { const username = String(safeValues.username).trim().toLowerCase(); if (username && !/^[a-z0-9][a-z0-9_.-]{2,29}$/.test(username)) throw new Error("Username must be 3–30 characters and use lowercase letters, numbers, dots, underscores, or hyphens."); safeValues.username = username || undefined; } return safeValues; }
function Field({ label, ...props }: React.InputHTMLAttributes<HTMLInputElement> & { label: string }) { return <label className="field"><span>{label}{props.required ? " *" : ""}</span><input {...props} /></label>; }
function SelectField({ label, children, ...props }: React.SelectHTMLAttributes<HTMLSelectElement> & { label: string }) { return <label className="field"><span>{label}{props.required ? " *" : ""}</span><select {...props}>{children}</select></label>; }
function Toast({ toast, onClear }: { toast: ToastState; onClear: () => void }) { useEffect(() => { if (!toast || toast.type !== "error") return; const timer = window.setTimeout(onClear, 10000); return () => window.clearTimeout(timer); }, [toast, onClear]); if (!toast || toast.type !== "error") return null; return <div className="toast error" role="alert">{toast.message}</div>; }
const ATHLETEN_POLICY_VERSION = "2026-10-12";

function VerificationCallback() {
  const auth = useAuth();
  const params = new URLSearchParams(window.location.search);
  const errorDescription = params.get("error_description") || params.get("error");
  const [callbackMessage, setCallbackMessage] = useState("");
  const [readyToContinue, setReadyToContinue] = useState(false);

  useEffect(() => {
    if (!auth.user || errorDescription) return;
    let cancelled = false;
    const complete = async () => {
      const pendingVersion = window.sessionStorage.getItem("athleten_policy_acceptance");
      if (pendingVersion) {
        // The accepted policy version is also stored in OAuth user metadata.
        // Do not let a slow audit-table request strand a successfully signed-in
        // user on the callback page; make a short best-effort write instead.
        let timeoutId: number | undefined;
        try {
          const write = requireSupabase().from("policy_acceptances").upsert({
            user_id: auth.user!.id,
            terms_version: pendingVersion,
            privacy_version: pendingVersion,
            accepted_at: new Date().toISOString(),
            source: "web_google_signup",
          }, { onConflict: "user_id" });
          const timedWrite = Promise.race([
            write,
            new Promise<never>((_, reject) => {
              timeoutId = window.setTimeout(() => reject(new Error("Policy acceptance write timed out")), 3000);
            }),
          ]);
          const { error } = await timedWrite;
          if (error) throw error;
          window.sessionStorage.removeItem("athleten_policy_acceptance");
        } catch (error) {
          console.warn("AthleteN policy acceptance audit write did not complete during OAuth callback:", error);
        } finally {
          if (timeoutId !== undefined) window.clearTimeout(timeoutId);
        }
      }
      if (!cancelled) {
        const target = params.get("next") === "reset-password" ? "/reset-password" : auth.emailVerified ? "/" : "/onboarding";
        // Use a full navigation so the app shell always mounts on the target route.
        window.location.replace(target);
        // Keep a manual recovery action visible if the browser blocks navigation.
        window.setTimeout(() => { if (!cancelled) setReadyToContinue(true); }, 1800);
      }
    };
    void complete().catch((error) => {
      console.error("AthleteN OAuth callback could not finish:", error);
      if (!cancelled) {
        setCallbackMessage("Your account is signed in, but automatic navigation did not finish. Continue to your dashboard.");
        setReadyToContinue(true);
      }
    });
    return () => { cancelled = true; };
  }, [auth.user?.id, auth.emailVerified, errorDescription]);

  if (errorDescription) return <main className="auth-page"><section className="auth-card"><span className="eyebrow">AthleteN verification</span><h1>Verification link could not be used</h1><p>The link may be expired, already used, or malformed. Return to login and request a new verification email if needed.</p><p className="notice" role="alert">{errorDescription.includes("expired") ? "This verification link has expired." : "Email verification could not be completed."}</p><a className="btn primary" href="/login">Return to login</a></section></main>;
  if (callbackMessage) return <main className="auth-page"><section className="auth-card"><span className="eyebrow">AthleteN account</span><h1>Sign-in complete</h1><p className="notice" role="status">{callbackMessage}</p><a className="btn primary" href="/">Continue to dashboard</a></section></main>;
  return <main className="auth-page"><section className="auth-card"><span className="eyebrow">AthleteN verification</span><h1>{auth.emailVerified ? "Email verified" : "Finishing sign-in..."}</h1><p>{auth.emailVerified ? "Your email is verified. Redirecting you to your AthleteN dashboard." : "Please wait while AthleteN confirms your sign-in session."}</p>{readyToContinue && <a className="btn primary" href="/">Continue to dashboard</a>}</section></main>;
}
function AuthScreen({ initialMode }: { initialMode?: AuthMode }) {
  const auth = useAuth();
  const [mode, setMode] = useState<AuthMode>(initialMode || (isPasswordResetRoute() ? "reset" : "login"));
  const [form, setForm] = useState({ email: "", password: "", confirmPassword: "", name: "" });
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);
  const [policiesAccepted, setPoliciesAccepted] = useState(false);

  async function submit(event: React.FormEvent) {
    event.preventDefault();
    setMessage("");
    if (mode === "register" && !policiesAccepted) {
      setMessage("Please review and accept the Privacy Policy and Terms of Service before creating an account.");
      return;
    }
    if ((mode === "register" || mode === "reset") && form.password.length < 8) {
      setMessage("Use a password with at least 8 characters.");
      return;
    }
    if (mode === "reset" && form.password !== form.confirmPassword) {
      setMessage("The new passwords do not match.");
      return;
    }
    setBusy(true);
    try {
      if (mode === "register") {
        await auth.signUp({
          email: form.email,
          password: form.password,
          metadata: {
            full_name: form.name,
            athleten_terms_accepted_version: ATHLETEN_POLICY_VERSION,
            athleten_privacy_accepted_version: ATHLETEN_POLICY_VERSION,
            athleten_policies_accepted_at: new Date().toISOString(),
          },
        });
        setMessage("Check your email for the AthleteN verification link. After verifying, you will return here automatically.");
      } else if (mode === "forgot") {
        await auth.resetPassword(form.email);
        setMessage("Password reset email sent.");
      } else if (mode === "reset") {
        await auth.updatePassword(form.password);
        setMessage("Password updated. You can continue to AthleteN.");
        window.history.replaceState(null, "", "/");
        setMode("login");
      } else {
        await auth.signIn({ email: form.email, password: form.password });
      }
    } catch (error) {
      setMessage(error instanceof Error ? error.message : "Authentication failed.");
    } finally {
      setBusy(false);
    }
  }

  async function resendVerification() {
    if (!form.email.trim()) { setMessage("Enter your email address first."); return; }
    setBusy(true);
    try {
      await auth.resendVerification(form.email);
      setMessage("A new AthleteN verification email has been sent.");
    } catch (error) {
      setMessage(error instanceof Error ? error.message : "Verification email could not be resent.");
    } finally {
      setBusy(false);
    }
  }

  async function signInWithGoogle() {
    setMessage("");
    if (mode === "register" && !policiesAccepted) {
      setMessage("Please accept the Privacy Policy and Terms of Service before continuing with Google sign-up.");
      return;
    }
    if (mode === "register") window.sessionStorage.setItem("athleten_policy_acceptance", ATHLETEN_POLICY_VERSION);
    setBusy(true);
    try {
      await auth.signInWithGoogle();
      setMessage("Redirecting to Google sign-in...");
    } catch (error) {
      window.sessionStorage.removeItem("athleten_policy_acceptance");
      setMessage(error instanceof Error ? error.message : "Google sign-in could not be started.");
      setBusy(false);
    }
  }

  if (!auth.configured) {
    const configurationIssues = supabaseConfig.missing.concat(supabaseConfig.invalid);
    return <main className="auth-page"><section className="auth-card"><h1>AthleteN</h1><p>Supabase is not configured. Add the required public Vite variables to run the cloud app.</p>{configurationIssues.length > 0 && <p className="notice" role="status">Missing or invalid: {configurationIssues.join(", ")}</p>}</section></main>;
  }

  return <main className="auth-page"><section className="auth-card">
    <span className="eyebrow">Nova Code</span>
    <h1>AthleteN</h1>
    <p>Secure cloud command center for training, tournaments, documents, medals, goals, verification, plans, and AI coaching.</p>
    {mode !== "reset" && <><button type="button" className="btn oauth-btn" onClick={() => void signInWithGoogle()} disabled={busy || (mode === "register" && !policiesAccepted)}>Continue with Google</button>
    <div className="oauth-divider"><span>or use email</span></div></>}
    <form onSubmit={submit}>
      {mode === "register" && <Field label="Name" value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} required />}
      {mode !== "reset" && <Field label="Email" type="email" value={form.email} onChange={(e) => setForm({ ...form, email: e.target.value })} required />}
      {mode !== "forgot" && <Field label={mode === "reset" ? "New password" : "Password"} type="password" minLength={8} value={form.password} onChange={(e) => setForm({ ...form, password: e.target.value })} required />}
      {mode === "reset" && <Field label="Confirm new password" type="password" minLength={8} value={form.confirmPassword} onChange={(e) => setForm({ ...form, confirmPassword: e.target.value })} required />}
      {mode === "register" && <label className="remember" style={{ alignItems: "flex-start", gap: 10 }}>
        <input type="checkbox" checked={policiesAccepted} onChange={(e) => setPoliciesAccepted(e.target.checked)} required />
        <span>I have reviewed and accept the AthleteN <a href="/privacy-policy.html" target="_blank" rel="noreferrer">Privacy Policy</a> and <a href="/terms-of-service.html" target="_blank" rel="noreferrer">Terms of Service</a>.</span>
      </label>}
      <button className="btn primary" disabled={busy || (mode === "register" && !policiesAccepted)}>{busy ? "Please wait..." : mode === "register" ? "Create account" : mode === "forgot" ? "Send reset email" : mode === "reset" ? "Update password" : "Log in"}</button>
    </form>
    {message && <p className="notice" role="status">{message}</p>}
    <div className="auth-links">
      <button type="button" onClick={() => { setMessage(""); setMode("login"); setPoliciesAccepted(false); }}>Login</button>
      <button type="button" onClick={() => { setMessage(""); setMode("register"); setPoliciesAccepted(false); }}>Register</button>
      <button type="button" onClick={() => { setMessage(""); setMode("forgot"); setPoliciesAccepted(false); }}>Forgot password</button>
      {mode === "register" && <button type="button" onClick={resendVerification} disabled={busy}>Resend verification</button>}
      {mode === "reset" && <button type="button" onClick={() => { setMessage(""); setForm({ ...form, password: "", confirmPassword: "" }); setMode("login"); }}>Back to login</button>}
    </div>
    <p style={{ marginTop: 22, textAlign: "center", color: "#9fb2ca", fontSize: 13 }}>
      On the go? <a href="/mobile-app" style={{ color: "#58dfc3", fontWeight: 700 }}>Explore the AthleteN mobile app</a>
    </p>
  </section></main>;
}
function Stat({ icon: Icon, label, value, note }: { icon: typeof Activity; label: string; value: string | number; note: string }) { return <article className="metric card"><div className="metric-icon"><Icon size={18} /></div><div><p>{label}</p><strong>{value}</strong><small>{note}</small></div></article>; }
function DataTable<T extends { id?: string }>({ rows, columns, empty }: { rows: T[]; empty: string; columns: Array<{ key: string; label: string; render?: (row: T) => React.ReactNode }> }) { if (!rows.length) return <div className="empty"><strong>{empty}</strong><p>Add a record with the action above.</p></div>; return <div className="table-wrap"><table><thead><tr>{columns.map((col) => <th key={col.key}>{col.label}</th>)}</tr></thead><tbody>{rows.map((row, index) => <tr key={row.id ?? index}>{columns.map((col) => { const value = (row as Record<string, unknown>)[col.key]; const dateField = /(?:date|_at|_end)$/i.test(col.key); const displayValue = dateField && value != null && value !== "" ? col.key.endsWith("_at") || col.key.endsWith("_end") ? formatDateTimeDmy(value as string | number) : formatDateDmy(value as string | number) : String(value ?? ""); return <td key={col.key}>{col.render ? col.render(row) : displayValue}</td>; })}</tr>)}</tbody></table></div>; }
function useCloudData(userId: string | undefined, setToast: (toast: ToastState) => void) { const [data, setData] = useState<CloudData>({ profile: {}, tournaments: [], training: [], medals: [], weights: [], goals: [], checklist: [], documents: [], notifications: [], feedback: [], verifications: [], roadmap: [], roadmapVotes: [], tournamentScans: [], aiUsage: [], subscriptions: [], subscriptionUsage: [] }); const [hasProfile, setHasProfile] = useState(false); const [loading, setLoading] = useState(true); async function refresh() { if (!userId || !isSupabaseConfigured) return; setLoading(true); const dataErrors: string[] = []; async function loadUserRows<T>(resource: Resource, options: { order?: string; ascending?: boolean } = {}) { try { return await listRows<T>(resource, userId, options); } catch (error) { dataErrors.push(error instanceof Error ? error.message : `Unable to load ${resource}.`); return [] as T[]; } } try { const profiles = await listRows<Profile>("profile", userId); const savedProfile = profiles[0]; const profileComplete = Boolean(savedProfile?.full_name?.trim()); const profile = savedProfile || { user_id: userId, plan_id: "free", role: "athlete" }; const [tournaments, training, medals, weights, goals, checklist, documents, notifications, feedback, verifications, roadmapRows, roadmapVotes, tournamentScans, aiUsage, subscriptions, subscriptionUsage, kyorugiBouts, poomsaePerformances, taekwondoTraining] = await Promise.all([loadUserRows<Tournament>("tournaments", { order: "starts_at", ascending: true }), loadUserRows<TrainingSession>("training", { order: "session_date", ascending: false }), loadUserRows<MedalRecord>("medals", { order: "awarded_at", ascending: false }), loadUserRows<WeightLog>("weights", { order: "logged_at", ascending: true }), loadUserRows<Goal>("goals", { order: "target_date", ascending: true }), loadUserRows<ChecklistItem>("checklist"), loadUserRows<DocumentRecord>("documents", { order: "created_at" }), loadUserRows<{ id?: string; title: string; body?: string; read_at?: string }>("notifications", { order: "created_at" }), loadUserRows<FeedbackItem>("feedback", { order: "created_at" }), loadUserRows<VerificationRequest>("verifications", { order: "created_at" }), listRows<RoadmapItem>("roadmap", undefined, { order: "votes", publicRows: true }).catch((error) => { dataErrors.push(error instanceof Error ? error.message : "Unable to load roadmap."); return [] as RoadmapItem[]; }), loadUserRows<RoadmapVote>("roadmapVotes", { order: "created_at" }), loadUserRows<TournamentScan>("tournamentScans", { order: "last_checked_at", ascending: false }), loadUserRows<AiUsageEvent>("aiUsage", { order: "created_at", ascending: false }), loadUserRows<Subscription>("subscriptions", { order: "created_at", ascending: false }), loadUserRows<SubscriptionUsage>("subscriptionUsage", { order: "usage_month", ascending: false }), loadUserRows<KyorugiBout>("kyorugiBouts", { order: "event_date", ascending: false }), loadUserRows<PoomsaePerformance>("poomsaePerformances", { order: "event_date", ascending: false }), loadUserRows<TaekwondoTrainingLog>("taekwondoTraining", { order: "session_date", ascending: false })]); setHasProfile(profileComplete); setData({ profile, tournaments, training, medals, weights, goals, checklist, documents, notifications, feedback, verifications, roadmap: roadmapRows.map((item) => ({ ...item, user_has_voted: roadmapVotes.some((vote) => vote.roadmap_item_id === item.id) })), roadmapVotes, tournamentScans, aiUsage, subscriptions, subscriptionUsage, kyorugiBouts, poomsaePerformances, taekwondoTraining }); if (dataErrors.length > 0) setToast({ type: "warning", message: dataErrors.slice(0, 2).join(" ") }); } catch (error) { setHasProfile(false); setToast({ type: "error", message: error instanceof Error ? error.message : "Unable to load profile." }); } finally { setLoading(false); } } useEffect(() => { void refresh(); }, [userId]); return { data, loading, refresh, hasProfile }; }
function FeaturePage({ title, actions, children }: { title: string; actions?: React.ReactNode; children: React.ReactNode }) { return <><div className="page-head"><div><p className="eyebrow">AthleteN V2</p><h2>{title}</h2></div>{actions}</div>{children}</>; }
function documentStatus(expiresAt?: string) { if (!expiresAt) return { label: "Valid", tone: "success" }; const today = new Date(); const expiry = new Date(`${expiresAt}T00:00:00`); const days = Math.ceil((expiry.getTime() - today.getTime()) / 86400000); if (days < 0) return { label: "Expired", tone: "error" }; if (days <= 30) return { label: "Expiring soon", tone: "warning" }; return { label: "Valid", tone: "success" }; }
function Dashboard({ data, usage, openForm }: { data: CloudData; usage: UsageSummary; openForm: (resource: Resource) => void }) { const role=data.profile.role; const planId=data.profile.plan_id; if(role==="coach"||planId==="coach") return <CoachDashboard profile={data.profile} userId={data.profile.user_id} setToast={()=>undefined}/>; if(role==="academy_admin"||planId==="academy") return <AcademyDashboard profile={data.profile} userId={data.profile.user_id} setToast={()=>undefined}/>; return <AthleteCommandCenter data={data} usage={usage} onCreate={openForm}/>; }
function PlansPage({ profile, userId, onToast }: { profile: Profile; userId: string; onSaved: () => Promise<void>; onToast: (toast: ToastState) => void }) {
  const [studentStatus, setStudentStatus] = useState<string>("not_submitted");
  const [studentLoading, setStudentLoading] = useState(false);
  const [busyPlan, setBusyPlan] = useState<string | null>(null);
  const [billingPeriod, setBillingPeriod] = useState<"monthly" | "yearly">("yearly");
  const SUBSCRIPTION_CANCELLATION_ENABLED = false; // Enable only after production migration verification.
  const [activeSubscriptions, setActiveSubscriptions] = useState<Array<{
    id: string; plan_id: string; provider?: string | null; status: string;
    current_period_end?: string | null; cancel_at_period_end?: boolean;
  }>>([]);
  const [cancelBusy, setCancelBusy] = useState<string | null>(null);
  const role = String(profile.role || "athlete");
  const currentPlan = String(profile.plan_id || "free");
  useEffect(() => {
    if (role !== "athlete" || !userId || !supabase) return;
    let alive = true;
    const refreshStatus = async () => {
      setStudentLoading(true);
      const { data, error } = await supabase.from("student_verifications").select("status,reviewed_at,created_at")
        .eq("user_id", userId).order("created_at", { ascending: false }).limit(1).maybeSingle();
      if (!alive) return;
      if (error) onToast({ type: "error", message: "Student verification status could not be loaded." });
      else setStudentStatus(String(data?.status || "not_submitted"));
      setStudentLoading(false);
    };
    void refreshStatus();
    const channel = supabase.channel("plan-student-verification-" + userId)
      .on("postgres_changes", { event: "*", schema: "public", table: "student_verifications", filter: "user_id=eq." + userId }, () => { void refreshStatus(); })
      .subscribe();
    return () => { alive = false; void supabase.removeChannel(channel); };
  }, [role, userId]);
  useEffect(() => {
    if (!supabase || !userId) return;
    let alive = true;
    const loadSubscriptions = async () => {
      const { data, error } = await supabase.from("subscriptions")
        .select("id,plan_id,provider,status,current_period_end")
        .eq("user_id", userId)
        .in("status", ["active", "trialing", "past_due"])
        .order("created_at", { ascending: false });
      if (!alive) return;
      if (error) {
        onToast({ type: "warning", message: "Subscription information could not be loaded." });
        return;
      }
      setActiveSubscriptions(data || []);
    };
    void loadSubscriptions();
    const channel = supabase.channel("plan-subscriptions-" + userId)
      .on("postgres_changes", { event: "*", schema: "public", table: "subscriptions", filter: "user_id=eq." + userId }, () => {
        void loadSubscriptions();
      })
      .subscribe();
    return () => { alive = false; void supabase.removeChannel(channel); };
  }, [userId]);

  async function scheduleCancellation(subscriptionId: string) {
    if (!supabase || !userId) return;
    if (!window.confirm("Schedule cancellation at the end of the current billing period? Your paid access remains active until that date.")) return;
    setCancelBusy(subscriptionId);
    try {
      const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
      const token = sessionData.session?.access_token;
      if (sessionError || !token) throw new Error("Your session expired. Sign in again.");
      const response = await fetch("/.netlify/functions/cancel-subscription", {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: "Bearer " + token },
        body: JSON.stringify({ subscriptionId })
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(payload.error || "Cancellation could not be scheduled.");
      if (payload.syncPending) {
        onToast({ type: "warning", message: payload.message || "The provider accepted the cancellation. AthleteN is waiting for its webhook to synchronize the status." });
      } else {
        onToast({ type: "success", message: payload.message || "Cancellation scheduled at the end of your billing period." });
      }
      const { data, error } = await supabase.from("subscriptions")
        .select("id,plan_id,provider,status,current_period_end")
        .eq("user_id", userId)
        .in("status", ["active", "trialing", "past_due"])
        .order("created_at", { ascending: false });
      if (!error) setActiveSubscriptions(data || []);
    } catch (error) {
      onToast({ type: "error", message: error instanceof Error ? error.message : "Cancellation could not be scheduled." });
    } finally {
      setCancelBusy(null);
    }
  }

  function openPage(path: string) {
    window.history.pushState(null, "", path);
    window.dispatchEvent(new PopStateEvent("popstate"));
  }
  async function startCheckout(planId: string) {
    if (!paidCheckoutEnabled) { onToast({ type: "warning", message: "Paid checkout and the seven-day no-charge trial are not enabled yet. The Free plan remains available." }); return; }
    if (planId === "student") { onToast({ type: "warning", message: "Student is a legacy plan and is not available for new purchases." }); return; }
    if (!supabase || !userId) { onToast({ type: "error", message: "Sign in before requesting a subscription." }); return; }
    if (planId === "student" && studentStatus !== "approved") { openPage("/verification"); return; }
    const requiredRole = ["pro", "elite"].includes(planId) ? "athlete" : planId === "coach" ? "coach" : "academy_admin";
    if (role !== requiredRole) {
      onToast({ type: "warning", message: planId === "coach"
        ? "Coach plan requires an existing verified Coach account. Sign in with your Coach account or contact AthleteN Admin for account verification."
        : planId === "academy"
          ? "Academy plan requires an existing verified Academy Admin account. Complete Academy account verification first."
          : "This plan is available only to Athlete accounts." });
      return;
    }
    setBusyPlan(planId);
    try {
      const { data: sessionData } = await supabase.auth.getSession();
      const token = sessionData.session?.access_token;
      if (!token) throw new Error("Your session expired. Sign in again.");
      const { data: authData, error: authError } = await supabase.auth.getUser();
      if (authError || !authData.user) throw new Error("Your sign-in could not be verified. Sign in again.");
      if (planId === "coach" && !authData.user.email_confirmed_at) {
        throw new Error("Verify your AthleteN account email first. Your existing Coach role is checked again by the server.");
      }
      if (planId === "academy") {
        let academyQuery = supabase.from("academies")
          .select("id,status,setup_completed,contact_email_verified_at")
          .eq("owner_user_id", userId)
          .eq("status", "active")
          .eq("setup_completed", true)
          .not("contact_email_verified_at", "is", null);
        if (profile.academy_id) academyQuery = academyQuery.eq("id", profile.academy_id);
        const { data: academy, error: academyError } = await academyQuery.limit(1).maybeSingle();
        if (academyError) throw new Error("Academy verification could not be checked. Please try again.");
        if (!authData.user.email_confirmed_at || !academy) {
          throw new Error("Complete the existing Academy setup and verify its contact email before continuing to payment.");
        }
      }
      const response = await fetch("/.netlify/functions/create-checkout", {
        method: "POST", headers: { "Content-Type": "application/json", Authorization: "Bearer " + token },
        body: JSON.stringify({ planId, billingPeriod })
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(payload.error || "Checkout could not be started.");
      if (payload.checkoutUrl) window.location.assign(payload.checkoutUrl);
      else throw new Error("The recurring subscription provider did not return a checkout link.");
    } catch (error) {
      onToast({ type: "error", message: error instanceof Error ? error.message : "Checkout could not be started." });
    } finally { setBusyPlan(null); }
  }
  const visiblePlans = currentPlan === "student" ? [...plans, getPlan("student")] : plans;
  const statusLabel = studentStatus === "approved" ? "Approved" : studentStatus === "pending" ? "Pending admin approval" : studentStatus === "rejected" ? "Rejected · resubmit proof" : "Verification required";
  return <FeaturePage title="Plans and billing">
    <section className="card panel billing-note">
      <CreditCard />
      <div>
        <p className="eyebrow">Your membership</p>
        <h3>{getPlan(currentPlan).name} plan</h3>
        <p>Choose the plan for your account type. Coach and Academy workspaces continue to require the existing verified account roles. Historical Student subscriptions remain supported but are no longer sold.</p>
      </div>
      <span className="status-chip success">{currentPlan === "free" ? "Free plan" : "Current plan"}</span>
    </section>
    <section className="card panel" aria-label="Active subscriptions">
      <h3>Active subscriptions</h3>
      {activeSubscriptions.length === 0
        ? <p>No active paid subscriptions are recorded for this account.</p>
        : <div className="grid">
          {activeSubscriptions.map((subscription) => {
            const providerManaged = ["stripe", "razorpay"].includes(String(subscription.provider || ""));
            const periodEnd = subscription.current_period_end
              ? formatDateDmy(subscription.current_period_end)
              : "Not available";
            return <article className="card panel" key={subscription.id}>
              <div className="plan-card-head">
                <strong>{getPlan(subscription.plan_id).name}</strong>
                <span className="status-chip">{subscription.status}</span>
              </div>
              <p>Provider: {subscription.provider || "manual"}</p>
              <p>Access through: {periodEnd}</p>
              {SUBSCRIPTION_CANCELLATION_ENABLED && subscription.cancel_at_period_end
                ? <p className="notice" role="status">Cancellation is scheduled. Your access remains available through the current period.</p>
                : SUBSCRIPTION_CANCELLATION_ENABLED && providerManaged && subscription.current_period_end
                  ? <button className="btn danger" type="button" disabled={cancelBusy === subscription.id} onClick={() => void scheduleCancellation(subscription.id)}>
                    {cancelBusy === subscription.id ? "Scheduling…" : "Cancel at period end"}
                  </button>
                  : <p className="notice">Self-service cancellation is unavailable for this subscription. Contact AthleteN support.</p>}
            </article>;
          })}
        </div>}
    </section>
    <section className="card panel" aria-label="Billing period">
      <p className="eyebrow">Billing period</p>
      <div className="inline-actions" role="group" aria-label="Choose monthly or yearly billing">
        <button className={billingPeriod === "monthly" ? "btn primary" : "btn"} type="button" aria-pressed={billingPeriod === "monthly"} onClick={() => setBillingPeriod("monthly")}>Monthly</button>
        <button className={billingPeriod === "yearly" ? "btn primary" : "btn"} type="button" aria-pressed={billingPeriod === "yearly"} onClick={() => setBillingPeriod("yearly")}>Yearly</button>
      </div>
      <p className="notice">Yearly plans are billed once per year. Paid checkout is still disabled while release gates are open.</p>
    </section>
    <section className="plan-grid" aria-label="AthleteN plans">
      {visiblePlans.map((plan) => {
        const isFree = plan.id === "free";
        const isCurrent = currentPlan === plan.id;
        const studentNeedsApproval = plan.id === "student" && studentStatus !== "approved";
        return <div key={plan.id} style={{ display: "contents" }}><article className={`card plan-card ${isCurrent ? "active" : ""}`}>
          <div className="plan-card-head">
            <span className="pill">{plan.audience}</span>
            {isCurrent && <span className="status-chip success">Current plan</span>}
          </div>
          <h3>{plan.name}</h3>
          <div className="plan-price"><strong>{plan.monthlyPrice == null || plan.yearlyPrice == null
            ? plan.price
            : `₹${(billingPeriod === "yearly" ? plan.yearlyPrice : plan.monthlyPrice).toLocaleString("en-IN")}/${billingPeriod === "yearly" ? "year" : "month"}`}</strong></div>
          <p className="plan-ai">{plan.aiLimit.toLocaleString("en-IN")} AI Coach requests per month</p>
          <ul>{plan.features.map((feature) => <li key={feature}>{feature}</li>)}</ul>
          {plan.id === "student" && <p className="notice" role="status">{studentLoading ? "Checking verification…" : statusLabel}</p>}
          {isFree ? <button className="btn primary" type="button" disabled>Free plan included</button> :
            <button className="btn primary" type="button" disabled={isCurrent || !!busyPlan || isFree || plan.id === "student" || !paidCheckoutEnabled}
              onClick={() => void startCheckout(plan.id)}>
              {isCurrent ? "Current plan" : plan.id === "student" ? "Legacy plan · no new purchases" : !paidCheckoutEnabled ? "Paid launch pending" : plan.id === "coach" ? "Verify Coach & continue" : plan.id === "academy" ? "Verify Academy & continue" : "Continue to checkout"}
            </button>}
        </article>{isFree && <section className="card panel plan-card"><p className="eyebrow">FREE PLAN LIMITS</p><h3>What Free is missing</h3><div className="grid two"><div><h4>AI Match Reports</h4><p>Structured review of supplied match result, score and observations.</p></div><div><h4>AI Monthly Reports</h4><p>Monthly summaries for Athletes, Coaches and Academies using their permitted AthleteN records.</p></div></div><p className="notice">Included with paid plans only.</p></section>}</div>;
      })}
    </section>
    <section className="card panel"><h3>Launch and billing status</h3><p>The Free plan is available. Paid checkout remains disabled until monthly and yearly billing, provider plan IDs, webhook reconciliation, refunds and financial cost controls pass end-to-end tests.</p><p className="notice">The planned seven-day no-charge trial is not active. The legacy ₹9 trial endpoint remains server-gated.</p></section>
  </FeaturePage>;
}
function VerificationPage({ rows, openForm, profile }: { rows: VerificationRequest[]; openForm: (resource: Resource) => void; profile: Profile }) {
  if (profile.role !== "athlete") return <FeaturePage title="Student verification"><section className="card panel"><h3>Athlete account required</h3><p>Student verification is only for Athlete accounts. Coaches and Academies must continue through their existing verification workflows.</p></section></FeaturePage>;
  return <FeaturePage title="Student verification" actions={<button className="btn primary" onClick={() => openForm("verifications")}><Plus size={16} /> Submit proof</button>}><section className="card panel"><h3>Student plan approval</h3><p>Upload a school ID, fee receipt, or bonafide certificate. An Admin reviews the submission. Once approved, the Student plan becomes eligible for checkout.</p><DataTable rows={rows} empty="No verification requests submitted" columns={[{ key: "document_type", label: "Proof type" },{ key: "status", label: "Status" },{ key: "reviewer_notes", label: "Reviewer notes" }]} /></section></FeaturePage>;
}
function AiCoach({ usage, accessToken, setToast }: { usage: UsageSummary; accessToken?: string; setToast: (toast: ToastState) => void }) { const [topic,setTopic]=useState("Training Coach"); const [prompt,setPrompt]=useState(""); const [answer,setAnswer]=useState(""); const [loading,setLoading]=useState(false); const remaining=Math.max(0,usage.limit-usage.used); async function ask(){ if(!prompt.trim()){setToast({type:"warning",message:"Enter a training question before asking AI Coach."});return;} if(!usage.limit){setToast({type:"error",message:"AI Coach is not available on the Free plan. Upgrade to an eligible plan to use AI."});return;} if(remaining<=0){setToast({type:"error",message:"Monthly AI limit reached for your current plan."});return;} if(!accessToken){setToast({type:"error",message:"Please sign in again before using AI Coach."});return;} setLoading(true);setAnswer("");try{const response=await fetch("/.netlify/functions/ai-coach",{method:"POST",headers:{"Content-Type":"application/json",Authorization:`Bearer ${accessToken}`},body:JSON.stringify({topic,prompt})});const payload=await response.json() as {answer?:string;error?:string};if(!response.ok)throw new Error(payload.error||"AI request failed.");setAnswer(payload.answer??"");}catch(error){setToast({type:"error",message:error instanceof Error?error.message:"AI request failed."});}finally{setLoading(false);}} return <FeaturePage title="Secure AI Coach"><section className="card panel ai-panel"><div className="usage-bar"><span>Monthly AI usage</span><strong>{usage.used}/{usage.limit}</strong><i style={{width:`${usage.limit?Math.min(100,(usage.used/usage.limit)*100):0}%`}} /></div>{!usage.limit&&<p className="notice" role="status">Free plan includes zero AI access. AI requests are also blocked on the server before OpenAI is called.</p>}<select value={topic} onChange={(e)=>setTopic(e.target.value)} aria-label="AI coaching topic">{["Training Coach","Tournament Preparation","Match Analysis","Nutrition Advice","Recovery Advice","Goal Suggestions","Performance Reports","Motivational Feedback"].map((item)=><option key={item}>{item}</option>)}</select><textarea value={prompt} onChange={(e)=>setPrompt(e.target.value)} placeholder="Describe your goal, recent training, opponent, recovery issue, or tournament situation." /><button className="btn primary" onClick={ask} disabled={loading||remaining<=0||!usage.limit}>{loading?"Thinking...":"Ask AI Coach"}</button>{answer&&<div className="answer">{answer}</div>}</section></FeaturePage>; }
function DocumentsPage({ rows, openForm, openDocument, removeDocument }: { rows: DocumentRecord[]; openForm: (resource: Resource) => void; openDocument: (document: DocumentRecord) => Promise<void>; removeDocument: (document: DocumentRecord) => Promise<void> }) { return <FeaturePage title="Secure Documents" actions={<button className="btn primary" onClick={()=>openForm("documents")}><Upload size={16}/> Add document</button>}><section className="card panel"><p>Upload private athlete documents to Supabase Storage. Files are stored under your user folder and protected by Storage RLS.</p><DataTable rows={rows} empty="No documents yet" columns={[{key:"title",label:"Document"},{key:"document_type",label:"Type"},{key:"issued_at",label:"Issued"},{key:"expires_at",label:"Expiry"},{key:"status",label:"Status",render:(row)=>{const status=documentStatus(row.expires_at);return <span className={`status-chip ${status.tone}`}>{status.label}</span>;}},{key:"actions",label:"",render:(row)=><div className="inline-actions"><button className="plain" onClick={()=>void openDocument(row)} disabled={!row.file_path}><Download size={14}/> Open</button><button className="plain danger" onClick={()=>void removeDocument(row)}><Trash2 size={14}/> Delete</button></div>}]} /></section></FeaturePage>; }
function RoadmapPage({ rows, vote, isAdmin, openForm, updateStatus, removeItem }: { rows: RoadmapItem[]; vote: (item: RoadmapItem)=>Promise<void>; isAdmin: boolean; openForm:(resource:Resource)=>void; updateStatus:(item:RoadmapItem,status:string)=>Promise<void>; removeItem:(item:RoadmapItem)=>Promise<void> }) { return <FeaturePage title="Public roadmap" actions={isAdmin?<button className="btn primary" onClick={()=>openForm("roadmap")}><Plus size={16}/> Add roadmap item</button>:undefined}><section className="card panel"><p>Votes are stored in Supabase. Each authenticated user can vote once per feature; totals are maintained by the database. Admin-only controls are protected by RLS.</p><DataTable rows={rows} empty="Roadmap is being prepared" columns={[{key:"title",label:"Feature"},{key:"status",label:"Status",render:(row)=>isAdmin?<select value={row.status||"planned"} onChange={(event)=>void updateStatus(row,event.target.value)} aria-label={`Update ${row.title} status`}>{["research","planned","in-progress","released"].map((status)=><option key={status} value={status}>{status}</option>)}</select>:row.status},{key:"votes",label:"Votes"},{key:"vote",label:"",render:(row)=><div className="inline-actions"><button className="btn" disabled={row.user_has_voted} onClick={()=>void vote(row)}>{row.user_has_voted?"Voted":"Vote"}</button>{isAdmin&&<button className="plain danger" onClick={()=>void removeItem(row)}>Delete</button>}</div>}]} /></section></FeaturePage>; }
function AdminPage({ data }: { data: CloudData }) { return <><AdminControlCenter userId={data.profile.user_id || "unknown"} role={data.profile.role || "athlete"} /><MessageReportsPanel /></>; }
function OnboardingPage({ profile, saveProfile }: { profile: Profile; saveProfile: (values: Partial<Profile>)=>Promise<void> }) { const [values,setValues]=useState<Partial<Profile>>({full_name:profile.full_name||"",username:profile.username||"",date_of_birth:profile.date_of_birth||"",gender:profile.gender||"",sport:profile.sport||"",discipline:profile.discipline}); const [saving,setSaving]=useState(false); const [error,setError]=useState(""); async function submit(event:React.FormEvent){event.preventDefault();setError("");if(!values.full_name?.trim()||!values.date_of_birth||!values.gender||values.sport!=="taekwondo"||!values.discipline){setError("Name, DOB, gender, Taekwondo and discipline are required.");return;}setSaving(true);try{await saveProfile(values);}catch(saveError){setError(saveError instanceof Error?saveError.message:"Profile could not be saved. Please try again.");}finally{setSaving(false);}} return <main className="onboarding-page"><section className="auth-card"><span className="eyebrow">First setup</span><h1>Set up your Taekwondo profile</h1><p>Taekwondo is currently the implemented sport. Choose your discipline explicitly so Kyorugi and Poomsae data never get mixed. Connect a Coach or Academy after setup with their official connection code.</p><form onSubmit={submit}><Field label="Name" value={values.full_name||""} onChange={(event)=>setValues({...values,full_name:event.target.value})} required/><Field label="Username" value={String(values.username||"")} onChange={(event)=>setValues({...values,username:event.target.value.toLowerCase()})} maxLength={30} required/><DateField label="Date of birth" value={String(values.date_of_birth||"")} onChange={(date)=>setValues({...values,date_of_birth:date})} maxDate={new Date().toISOString().slice(0,10)} readOnly={Boolean(profile.date_of_birth)} required/>{profile.date_of_birth&&<p className="notice">Date of birth is locked after first submission. Contact support to request a correction.</p>}<SelectField label="Gender" value={values.gender||""} onChange={(event)=>setValues({...values,gender:event.target.value})} required><option value="">Select</option><option value="male">Male</option><option value="female">Female</option><option value="other">Other</option><option value="prefer_not_to_say">Prefer not to say</option></SelectField><SelectField label="Sport" value={values.sport||""} onChange={(event)=>setValues({...values,sport:event.target.value as "taekwondo",discipline:undefined})} required><option value="">Choose your sport</option><option value="taekwondo">Taekwondo</option></SelectField>{values.sport==="taekwondo"&&<SelectField label="Discipline" value={values.discipline||""} onChange={(event)=>setValues({...values,discipline:event.target.value as "kyorugi"|"poomsae"})} required><option value="">Choose your discipline</option><option value="kyorugi">Kyorugi · Sparring</option><option value="poomsae">Poomsae · Forms</option></SelectField>}<button className="btn primary" disabled={saving}>{saving?"Saving…":"Save and continue"}</button></form>{error&&<p className="notice" role="alert">{error}</p>}</section></main>; }
function AppShell() { const auth=useAuth(); const userId=auth.user?.id; const [page,setPage]=useState<PageId>(()=>pageFromPath()); useEffect(()=>{window.scrollTo({top:0,left:0,behavior:"auto"});const main=document.querySelector("main");if(main)main.scrollTo({top:0,left:0,behavior:"auto"});},[page]); const [toast,setToast]=useState<ToastState>(null); const {data,loading,refresh,hasProfile}=useCloudData(auth.user?.id,setToast); const [form,setForm]=useState<{resource:Resource;values:Record<string,string|number|boolean>}|null>(null); const [navPreference,setNavPreference]=useState<string[]>([]); const isAdmin=isAdminProfile(data.profile); const roleWorkspace=data.profile.role === "coach" || data.profile.plan_id === "coach" ? "coach" : data.profile.role === "academy_admin" || data.profile.plan_id === "academy" ? "academy" : "athlete"; const visibleNav=useMemo(()=>{ const base=nav.filter(([id])=>id!=="admin"||isAdmin); const roleFiltered=roleWorkspace==="coach"||roleWorkspace==="academy"?base.filter(([id])=>["dashboard","taekwondo","messages","profile","plans","reports","notifications","notification-settings","leaderboard","rewards"].includes(id)):base; const map:Record<string,PageId>={index:"dashboard",training:"training",ai:"ai",compete:"tournaments",profile:"profile",explore:"taekwondo",calendar:"calendar",journey:"journey",weight:"weight",messages:"messages",documents:"documents",attendance:"attendance",analytics:"analytics",reports:"reports",coach:"dashboard","verification-review":"verification",academy:"dashboard",badges:"badges",rewards:"rewards"}; const preferred=navPreference.map(x=>map[x]).filter((x):x is PageId=>Boolean(x)); const rank=(id:PageId)=>{const i=preferred.indexOf(id);return i<0?999:i}; return [...roleFiltered].sort((a,b)=>rank(a[0])-rank(b[0])); },[isAdmin,roleWorkspace,navPreference]); useEffect(()=>{if(loading)return;if(!hasProfile&&window.location.pathname!=="/onboarding")window.history.replaceState(null,"","/onboarding");else if(hasProfile&&window.location.pathname==="/onboarding")window.history.replaceState(null,"","/");},[loading,hasProfile]); useEffect(()=>{const syncPath=()=>setPage(pageFromPath());window.addEventListener("popstate",syncPath);return()=>window.removeEventListener("popstate",syncPath);},[]); useEffect(()=>{if(!userId)return;const loadPrefs=async()=>{const {data}=await supabase.rpc("get_my_navigation_preferences");if(Array.isArray(data))setNavPreference(data)};void loadPrefs();const ch=supabase.channel("web-nav-preferences-"+userId).on("postgres_changes",{event:"*",schema:"public",table:"user_navigation_preferences",filter:"user_id=eq."+userId},()=>{void loadPrefs()}).subscribe();return()=>{void supabase.removeChannel(ch)};},[userId]); useEffect(()=>{if(!userId||!supabase||!isSupabaseConfigured)return undefined;void registerDesktopNotifications();const channel=supabase.channel(`athleten-${userId}`).on("postgres_changes",{event:"*",schema:"public",table:"profiles",filter:`user_id=eq.${userId}`},()=>{void refresh();}).on("postgres_changes",{event:"*",schema:"public",table:"age_verifications",filter:`user_id=eq.${userId}`},()=>{void refresh();}).on("postgres_changes",{event:"INSERT",schema:"public",table:"notifications",filter:`user_id=eq.${userId}`},(payload)=>{const row=payload.new as {title?:string;body?:string;id?:string;message_id?:string|null;announcement_id?:string|null;attendance_record_id?:string|null;training_group_session_id?:string|null;action_route?:string|null};if(row.message_id)void supabase.rpc("mark_messages_delivered",{p_message_ids:[row.message_id]});const route=typeof row.attendance_record_id==="string"&&row.attendance_record_id?"/notifications?attendanceRecordId="+encodeURIComponent(row.attendance_record_id):typeof row.announcement_id==="string"&&row.announcement_id?"/notifications?announcementId="+encodeURIComponent(row.announcement_id):typeof row.training_group_session_id==="string"&&row.training_group_session_id?"/notifications?trainingGroupSessionId="+encodeURIComponent(row.training_group_session_id):typeof row.action_route==="string"&&row.action_route.startsWith("/")&&!row.action_route.startsWith("//")?row.action_route:"/notifications";void showDesktopNotification({title:row.title||"AthleteN notification",body:row.body||"You have a new notification in AthleteN.",tag:`athleten-${row.id||Date.now()}`,url:route});}).subscribe();return()=>{void supabase.removeChannel(channel);};},[userId]); const current=useMemo(()=>visibleNav.find(([id])=>id===page),[page,visibleNav]); const pageTitle=current?.[1]||(page==="admin"?"Admin Panel":"Dashboard"); const plan=getPlan(data.profile.plan_id||"free"); const usage:UsageSummary={used:data.aiUsage.length,limit:plan.aiLimit,plan}; async function save(resource:Resource,values:Record<string,string|number|boolean>,options:{rethrow?:boolean}={}){try{const user_id=auth.user?.id;if(!user_id&&resource!=="roadmap")throw new Error("You must be logged in.");if(resource==="training"&&(!values.title||!values.session_date||!values.minutes))throw new Error("Training title, date, and minutes are required.");if(resource==="tournaments"&&!values.name)throw new Error("Tournament name is required.");if(resource==="medals"&&(!values.event_name||!values.medal_type))throw new Error("Event and medal type are required.");if(resource==="weights"&&(!values.logged_at||!values.weight_kg))throw new Error("Weight date and value are required.");if(resource==="documents"&&(!values.title||!values.document_type||!values.file_path))throw new Error("Document name, type, and file are required.");if(resource==="verifications"&&(!values.document_type||!values.file_path))throw new Error("Proof type and proof file are required.");if(resource==="feedback"&&!values.title)throw new Error("Feedback title is required.");if(resource==="checklist"&&(!values.item||!values.category))throw new Error("Checklist item and category are required.");if(resource==="calendar"&&(!values.title||!values.event_type||!values.event_date))throw new Error("Calendar title, type, and date are required.");if(resource==="roadmap"&&(!isAdmin||!values.title))throw new Error(isAdmin?"Roadmap title is required.":"Admin access required.");if(resource==="profile"){if(data.profile.date_of_birth && values.date_of_birth!==undefined && String(values.date_of_birth)!==String(data.profile.date_of_birth))throw new Error("Date of birth is locked after first submission. Contact support to request a correction.");const safeValues=sanitizeProfileValues(values as Partial<Profile>);await upsertRow("profile",{...safeValues,user_id},{onConflict:"user_id"});}else if(resource==="roadmap")await insertRow(resource,values);else await insertRow(resource,resource==="feedback"?{...values,visibility:values.visibility||"public",user_id}:{...values,user_id});setToast({type:"success",message:"Saved securely in Supabase."});setForm(null);try{await refresh();}catch{setToast({type:"warning",message:"Saved profile, but some dashboard data could not be refreshed."});}}catch(error){setToast({type:"error",message:error instanceof Error?error.message:"Save failed."});if(options.rethrow)throw error;}} async function openDocument(document:DocumentRecord){if(!document.file_path){setToast({type:"warning",message:"This document has metadata but no uploaded file yet."});return;}try{const signedUrl=await createSignedFileUrl("documents",document.file_path);window.open(signedUrl,"_blank","noopener,noreferrer");}catch(error){setToast({type:"error",message:error instanceof Error?error.message:"Unable to open document."});}} async function removeDocument(document:DocumentRecord){try{if(document.file_path)await deletePrivateFile("documents",document.file_path);await remove("documents",document.id);}catch(error){setToast({type:"error",message:error instanceof Error?error.message:"Unable to delete document."});}} async function voteRoadmap(item:RoadmapItem){if(!item.id||!auth.user?.id){setToast({type:"error",message:"Please sign in before voting."});return;}try{await insertRow("roadmapVotes",{roadmap_item_id:item.id,user_id:auth.user.id});setToast({type:"success",message:"Vote recorded."});await refresh();}catch(error){const message=error instanceof Error?error.message:"";setToast({type:"warning",message:message.toLowerCase().includes("duplicate")?"You have already voted for this feature.":"Vote could not be recorded."});}} async function saveProfile(values:Partial<Profile>){await save("profile",values as Record<string,string|number|boolean>,{rethrow:true});} async function remove(resource:Resource,id?:string){if(!id)return;try{await deleteRow(resource,id,auth.user?.id);setToast({type:"success",message:"Deleted."});await refresh();}catch(error){setToast({type:"error",message:error instanceof Error?error.message:"Delete failed."});}} function navigate(id:PageId){setPage(id);window.history.pushState(null,"",id==="dashboard"?"/":`/${id}`);} async function updateRoadmapStatus(item:RoadmapItem,status:string){if(!item.id||!isAdmin)return;try{await updateRow("roadmap",item.id,{status});setToast({type:"success",message:"Roadmap status updated."});await refresh();}catch(error){setToast({type:"error",message:error instanceof Error?error.message:"Roadmap status could not be updated."});}} async function removeRoadmapItem(item:RoadmapItem){if(!item.id||!isAdmin)return;try{await deleteRow("roadmap",item.id);setToast({type:"success",message:"Roadmap item deleted."});await refresh();}catch(error){setToast({type:"error",message:error instanceof Error?error.message:"Roadmap item could not be deleted."});}} function openForm(resource:Resource){setForm({resource,values:{}});} let content:React.ReactNode=null; if(loading)content=<div className="skeleton card">Join the future</div>; else if(!hasProfile)return <OnboardingPage profile={data.profile} saveProfile={saveProfile}/>; else if(page==="dashboard") { const role = data.profile.role; const planId = data.profile.plan_id; if(role === "coach" || planId === "coach") content=<CoachDashboard profile={data.profile} userId={userId} setToast={setToast}/>; else if(role === "academy_admin" || planId === "academy") content=<AcademyDashboard profile={data.profile} userId={userId} setToast={setToast}/>; else content=<Dashboard data={data} usage={usage} openForm={openForm}/>; } else if(page==="taekwondo")content=<TaekwondoHub profile={data.profile} kyorugiBouts={data.kyorugiBouts||[]} poomsaePerformances={data.poomsaePerformances||[]} taekwondoTraining={data.taekwondoTraining||[]} setToast={setToast} refresh={refresh}/>; else if(page==="profile")content=<FeaturePage title="Athlete Profile" actions={<button className="btn primary" onClick={()=>openForm("profile")}><User size={16}/> Edit profile</button>}><ProfileIdentityCard profile={data.profile} userId={userId} onSaved={refresh} onToast={setToast}/><section className="card panel profile-grid"><div><h3>Profile details</h3><p><strong>Username:</strong> {data.profile.username?`@${data.profile.username}`:"Not set"}</p><p>{data.profile.belt||"Belt not set"} · {data.profile.academy||"Academy not set"}</p><p>Coach: {data.profile.coach||"Not set"}</p><p>Emergency: {data.profile.emergency_contact||"Not set"}</p></div></section></FeaturePage>; else if(page==="plans")content=<PlansPage profile={data.profile} userId={userId} onSaved={refresh} onToast={setToast}/>; else if(page==="verification")content=<VerificationPage rows={data.verifications} openForm={openForm} profile={data.profile}/>; else if(page==="tournaments")content=<FeaturePage title="Tournaments" actions={<button className="btn primary" onClick={()=>openForm("tournaments")}><Plus size={16}/> Add</button>}><DataTable rows={data.tournaments} empty="No tournaments yet" columns={[{key:"name",label:"Tournament"},{key:"starts_at",label:"Date"},{key:"location",label:"Location"},{key:"status",label:"Status"},{key:"remove",label:"",render:(row)=><button className="plain danger" onClick={()=>remove("tournaments",row.id)}>Delete</button>}]}/></FeaturePage>; else if(page==="training")content=<FeaturePage title="Training Sessions" actions={<button className="btn primary" onClick={()=>openForm("training")}><Plus size={16}/> Log</button>}><DataTable rows={data.training} empty="No training sessions yet" columns={[{key:"title",label:"Session"},{key:"session_date",label:"Date"},{key:"minutes",label:"Minutes"},{key:"intensity",label:"Intensity"}]}/></FeaturePage>; else if(page==="medals")content=<FeaturePage title="Medals" actions={<button className="btn primary" onClick={()=>openForm("medals")}><Plus size={16}/> Add</button>}><DataTable rows={data.medals} empty="No medals yet" columns={[{key:"event_name",label:"Event"},{key:"medal_type",label:"Medal"},{key:"category",label:"Category"},{key:"awarded_at",label:"Date"}]}/></FeaturePage>; else if(page==="documents")content=<DocumentsPage rows={data.documents} openForm={openForm} openDocument={openDocument} removeDocument={removeDocument}/>; else if(page==="weight")content=<FeaturePage title="Weight Tracker" actions={<button className="btn primary" onClick={()=>openForm("weights")}><Plus size={16}/> Log</button>}><section className="card panel"><ResponsiveContainer width="100%" height={320}><LineChart data={data.weights}><CartesianGrid strokeDasharray="3 3" stroke="#25405f"/><XAxis dataKey="logged_at"/><YAxis/><Tooltip/><Line type="monotone" dataKey="weight_kg" stroke="#52ddac" strokeWidth={3}/></LineChart></ResponsiveContainer></section></FeaturePage>; else if(page==="calendar")content=<CalendarPage/>; else if(page==="checklist")content=<FeaturePage title="Competition Checklist" actions={<button className="btn primary" onClick={()=>openForm("checklist")}><Plus size={16}/> Add</button>}><section className="card checklist">{data.checklist.map((item)=><label key={item.id||item.item}><input type="checkbox" checked={Boolean(item.completed)} readOnly/> {item.item}<span>{item.category}</span></label>)}</section></FeaturePage>; else if(page==="scanner")content=<InstagramOrganizerScanner accessToken={auth.session?.access_token} setToast={setToast}/>; else if(page==="ai")content=<AiCoachReliable usage={usage} accessToken={auth.session?.access_token} setToast={setToast}/>; else if(page==="feedback")content=<FeaturePage title="Feedback portal" actions={<button className="btn primary" onClick={()=>openForm("feedback")}><Plus size={16}/> Submit feedback</button>}><DataTable rows={data.feedback} empty="No feedback yet" columns={[{key:"title",label:"Title"},{key:"status",label:"Status"},{key:"priority",label:"Priority"}]}/></FeaturePage>; else if(page==="roadmap")content=<RoadmapPage rows={data.roadmap} vote={voteRoadmap} isAdmin={isAdmin} openForm={openForm} updateStatus={updateRoadmapStatus} removeItem={removeRoadmapItem}/>; else if(page==="messages")content=<MessagingPage/>; else if(page==="attendance")content=<AttendancePage setToast={setToast}/>; else if(page==="analytics")content=<AnalyticsPage/>; else if(page==="reports")content=<IntelligenceReportsPage setToast={setToast} profile={data.profile}/>; else if(page==="badges")content=<BadgesPage setToast={setToast}/>; else if(page==="journey")content=<JourneyPage setToast={setToast}/>; else if(page==="notifications")content=<NotificationsPage setToast={setToast}/>; else if(page==="notification-settings")content=<NotificationSettingsPage setToast={setToast}/>; else if(page==="settings")content=<SettingsPage/>; else if(page==="navigation-settings")content=<NavigationSettingsPage setToast={setToast}/>; else if(page==="nutrition")content=<NutritionPage setToast={setToast}/>; else if(page==="missions")content=<MissionsPage setToast={setToast}/>;else if(page==="away-mode")content=<AwayModePage setToast={setToast}/>; else if(page==="athlete-passport")content=<AthletePassportPage setToast={setToast}/>; else if(page==="support")content=<SupportTicketsPage setToast={setToast}/>; else if(page==="team")content=<TeamConnectionPage setToast={setToast}/>; else if(page==="training-session")content=<TrainingSessionPage setToast={setToast}/>; else if(page==="competition-mode")content=<CompetitionModePage setToast={setToast}/>; else if(page==="leaderboard")content=<DailyLeaderboardPage/>; else if(page==="rewards")content=<RewardsCentrePage/>; else if(page==="admin")content=isAdmin?<AdminPage data={data}/>:<FeaturePage title="Access denied"><section className="card panel"><h3>Admin access required</h3><p>Your account is not authorized to view admin operations.</p><button className="btn" onClick={()=>navigate("dashboard")}>Back to dashboard</button></section></FeaturePage>; return <div className="app-shell"><aside className="sidebar"><div className="brand"><Shield/><span>AthleteN</span></div><p className="edition">Taekwondo Edition V2</p><nav>{visibleNav.map(([id,label,Icon],index)=>{const group=navSection(id);const previous=index?navSection(visibleNav[index-1][0]):null;return <div className="nav-entry" key={id}>{group!==previous&&<span className="nav-group-title">{group}</span>}<button className={id===page?"active":""} onClick={()=>navigate(id)}><Icon size={17}/> {label}</button></div>;})}</nav><button className="logout" onClick={auth.signOut}><LogOut size={16}/> Logout</button></aside><main><header><div><p className="eyebrow">Nova Code Cloud</p><h1>{pageTitle}</h1></div><button className={"icon-btn"+(data.notifications.some(item=>!item.read_at)?" has-alerts":"")} aria-label={data.notifications.some(item=>!item.read_at)?`Open notifications, ${data.notifications.filter(item=>!item.read_at).length} unread`:"Open notifications"} title="Open notifications" onClick={()=>{window.history.pushState({}, "", "/notifications");window.dispatchEvent(new PopStateEvent("popstate"));}}><Bell size={18}/><i aria-hidden="true"/></button></header>{!auth.emailVerified&&<div className="card panel verify-banner"><BadgeCheck/><span>Please verify your email to unlock full account trust features.</span></div>}<AgeVerificationGate profile={data.profile} refresh={refresh}>{content}</AgeVerificationGate><footer>Copyright © 2026 Nova Code</footer></main><Toast toast={toast} onClear={() => setToast(null)}/>{form&&<RecordModal form={form} setForm={setForm} save={save} profile={data.profile} userId={auth.user?.id} setToast={setToast}/>}</div>; }
type RecordModalProps = { form:{resource:Resource;values:Record<string,string|number|boolean>}; setForm:React.Dispatch<React.SetStateAction<{resource:Resource;values:Record<string,string|number|boolean>}|null>>; save:(resource:Resource,values:Record<string,string|number|boolean>,options?:{rethrow?:boolean})=>Promise<void>; profile:Profile; userId?:string; setToast:(toast:ToastState)=>void; };
function RecordModal({ form, setForm, save, profile, userId, setToast }: RecordModalProps) { const [values,setValues]=useState<Record<string,string|number|boolean>>(form.resource==="profile"?profile as Record<string,string|number|boolean>:{}); const requiredFields=new Set(form.resource==="profile"?["full_name","sport","discipline"]:form.resource==="tournaments"?["name"]:form.resource==="training"?["title","session_date","minutes"]:form.resource==="medals"?["event_name","medal_type"]:form.resource==="weights"?["logged_at","weight_kg"]:form.resource==="checklist"?["item","category"]:form.resource==="feedback"?["title"]:form.resource==="roadmap"?["title"]:form.resource==="verifications"?["document_type"]:form.resource==="documents"?["title","document_type"]:form.resource==="calendar"?["title","event_type","event_date"]:[]); const [file,setFile]=useState<File|null>(null); const [saving,setSaving]=useState(false); const fields:Array<[string,string,string?,string[]?]>=(({profile:[["full_name","Name"],["username","Username"],["date_of_birth","Date of birth","date"],["sport","1 · Sport","select",["taekwondo"]],["discipline","2 · Taekwondo discipline","select",["kyorugi","poomsae"]],["weight_kg","Weight","number"],["height_cm","Height","number"],["belt","Belt"],["emergency_contact","Emergency contact"]],tournaments:[["name","Tournament"],["starts_at","Date","date"],["location","Location"],["status","Status"],["opponent_notes","Opponent notes"],["match_notes","Match notes"]],training:[["title","Session"],["session_date","Date","date"],["minutes","Minutes","number"],["intensity","Intensity"]],medals:[["event_name","Event"],["medal_type","Medal"],["category","Category"],["awarded_at","Date","date"]],documents:[["title","Document name"],["document_type","Type"],["issued_at","Issue date","date"],["expires_at","Expiry date","date"],["notes","Notes"]],weights:[["logged_at","Date","date"],["weight_kg","Weight","number"],["target_weight_kg","Target","number"]],calendar:[["title","Event"],["event_date","Date"],["event_type","Type"],["reminder_at","Reminder","datetime-local"]],checklist:[["item","Item"],["category","Category"]],feedback:[["title","Title"],["details","Details"],["priority","Priority","select",["low","normal","high"]],["visibility","Visibility","select",["public","private"]]],roadmap:[["title","Feature"],["description","Description"],["status","Status","select",["research","planned","in-progress","released"]]],verifications:[["document_type","Proof type","select",["school_id","fee_receipt","bonafide"]]]}) as Partial<Record<Resource,Array<[string,string,string?,string[]?]>>>)[form.resource]||[]; async function submit(event:React.FormEvent){event.preventDefault();setSaving(true);let uploadedPath:string|undefined;try{const payload={...values};if(form.resource==="profile"&&(payload.sport!=="taekwondo"||!["kyorugi","poomsae"].includes(String(payload.discipline))))throw new Error("Choose Taekwondo first, then choose Kyorugi or Poomsae.");if(form.resource==="verifications"||form.resource==="documents"){if(!file)throw new Error(form.resource==="verifications"?"Choose a proof file before submitting.":"Choose a document file before saving.");if(!userId)throw new Error("Please sign in again before uploading.");const extension=file.name.includes(".")?file.name.split(".").pop()?.toLowerCase():undefined;const allowedExtensions=["pdf","png","jpg","jpeg","webp"];if(!extension||!allowedExtensions.includes(extension))throw new Error("Choose a PDF, PNG, JPG, JPEG, or WEBP file.");const safeName=`${crypto.randomUUID()}.${extension}`;const bucket=form.resource==="verifications"?"verification-proofs":"documents";uploadedPath=await uploadPrivateFile(bucket,`${userId}/${safeName}`,file);payload.file_path=uploadedPath;}if(form.resource==="verifications"){if(!payload.document_type)throw new Error("Choose the proof type.");payload.status="pending";}if(form.resource==="training"&&Number(payload.minutes)<=0)throw new Error("Training minutes must be greater than zero.");if(form.resource==="weights"&&Number(payload.weight_kg)<=0)throw new Error("Weight must be greater than zero.");await save(form.resource,payload,{rethrow:true});}catch(error){if(uploadedPath)await deletePrivateFile(form.resource==="verifications"?"verification-proofs":"documents",uploadedPath).catch(()=>undefined);setToast({type:"error",message:error instanceof Error?error.message:"Save failed."});}finally{setSaving(false);}} return <div className="modal-backdrop"><form className="modal" onSubmit={(event)=>{void submit(event);}}><button type="button" className="close" onClick={()=>setForm(null)} aria-label="Close">x</button><h2>{form.resource}</h2>{fields.filter(([name])=>!(form.resource==="profile"&&name==="discipline"&&values.sport!=="taekwondo")).map(([name,label,type="text",options])=>options?<SelectField key={name} label={label} value={String(values[name]||"")} required={requiredFields.has(name)} onChange={(event)=>setValues({...values,[name]:event.target.value,...(form.resource==="profile"&&name==="sport"?{discipline:""}:{})})}><option value="">Choose</option>{options.map((option)=><option key={option} value={option}>{option==="taekwondo"?"Taekwondo":option==="kyorugi"?"Kyorugi · Sparring":option==="poomsae"?"Poomsae · Forms":option}</option>)}</SelectField>:<Field key={name} label={label} required={requiredFields.has(name)} type={type} value={String(values[name]||"")} readOnly={form.resource==="profile"&&name==="date_of_birth"&&Boolean(profile.date_of_birth)} onChange={(event)=>setValues({...values,[name]:type==="number"?Number(event.target.value):event.target.value})}/>)} {(form.resource==="documents"||form.resource==="verifications")&&<label className="field"><span>{form.resource==="verifications"?"Proof file":"Upload file"}</span><input type="file" accept=".pdf,.png,.jpg,.jpeg,.webp" required onChange={(event)=>setFile(event.target.files?.[0]||null)}/></label>}{form.resource==="profile"&&<p className="notice">Coach and Academy connections use official codes. Open Team & Academy to connect; verified names appear in your profile automatically.</p>}<button className="btn primary" disabled={saving}>{saving?"Saving...":"Save"}</button></form></div>; }
function ProtectedApp(){const auth=useAuth();if(auth.loading)return <main className="auth-page"><section className="auth-card">Join the future</section></main>;if(window.location.pathname==="/parent-approval")return <ParentApprovalPage/>;if(isAuthCallbackRoute())return <VerificationCallback/>;if(isPasswordResetRoute()||new URLSearchParams(window.location.search).get("next")==="reset-password")return <AuthScreen initialMode="reset"/>;if(auth.profileBootstrapError)return <main className="auth-page"><section className="auth-card"><span className="eyebrow">AthleteN security</span><h1>Account setup could not be completed</h1><p>Your secure profile could not be initialized, so AthleteN has stopped before loading account data.</p><p className="notice" role="alert">{auth.profileBootstrapError}</p><button className="btn primary" onClick={()=>window.location.reload()}>Retry</button></section></main>;return auth.user?<AppShell/>:<AuthScreen/>;}
createRoot(document.getElementById("root") as HTMLElement).render(<AuthProvider><ProtectedApp/></AuthProvider>);
