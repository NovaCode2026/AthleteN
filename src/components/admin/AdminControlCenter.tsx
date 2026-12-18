import { formatDateTimeDmy, getIndiaDateIso } from "../../utils/format-date.mjs";
import { useEffect, useMemo, useState } from "react";
import { AlertTriangle, Check, ChevronRight, Database, FileCheck2, Megaphone, PauseCircle, RefreshCw, Search, ShieldCheck, Ticket, Users, X } from "lucide-react";
import { supabase } from "../../lib/supabase";
import MobileReleaseControl from "./MobileReleaseControl";
import PlatformAdminExtensions from "./PlatformAdminExtensions";
import { plans } from "../../config/plans";
import { BarChart, Bar, XAxis, YAxis, CartesianGrid, Tooltip, ResponsiveContainer } from "recharts";
import "./AdminControlCenter.css";

type Props = { userId: string; role: string };
type Row = Record<string, unknown>;
type Section = { key: string; label: string; table: string; group: string; deleteAllowed?: boolean; keyColumns?: string[] };
type BillingState = { userId: string; planId: string; aiUsed: string; aiLimit: string; storageUsed: string; usageMonth: string; status: string; currentPeriodEnd: string };
type RewardAdminEvent = { id: string; userId: string; provider: string; transactionId: string | null; amount: number; eventType: string; createdAt: string; expiresAt: string | null };
type RewardAdminAction = { id: string; actorUserId: string | null; action: string; reason: string; createdAt: string };
type RewardAdminOverview = { paused: boolean; pausedAt: string | null; pausedBy: string | null; pauseReason: string | null; earnedToday: number; creditsEarnedThisMonth: number; creditsRedeemedThisMonth: number; recentEvents: RewardAdminEvent[]; recentAdminActions: RewardAdminAction[] };

const sections: Section[] = [
  ["profiles", "Users / Profiles", "profiles", "People"], ["academies", "Academies", "academies", "People"], ["academyMemberships", "Academy Memberships", "academy_memberships", "People"], ["academyCoachSeats", "Academy Coach Seats", "academy_coach_seats", "People"], ["coachAthleteLinks", "Coach-Athlete Links", "coach_athlete_links", "People"], ["coachApprovals", "Coach Approval Requests", "coach_approval_requests", "People"],
  ["training", "Training Sessions", "training_sessions", "Athlete data"], ["trainingPlans", "Training Plans", "training_plans", "Athlete data"], ["attendance", "Attendance", "attendance_records", "Athlete data"],
  ["tournaments", "Tournaments", "tournaments", "Competition"], ["matches", "Matches", "matches", "Competition"], ["medals", "Medals", "medals", "Competition"], ["certificates", "Certificates", "certificates", "Athlete data"],
  ["documents", "Documents", "documents", "Athlete data"], ["weights", "Weight Logs", "weight_logs", "Athlete data"], ["calendar", "Calendar", "calendar_events", "Athlete data"], ["notifications", "Notifications", "notifications", "Operations", false],
  ["checklist", "Competition Checklist", "competition_checklists", "Competition"], ["injuries", "Injuries", "injuries", "Athlete data"], ["goals", "Goals", "goals", "Athlete data"], ["kyorugiBouts", "Kyorugi Bouts", "kyorugi_bouts", "Athlete data"], ["kyorugiMetrics", "Kyorugi Training Metrics", "kyorugi_training_metrics", "Athlete data"], ["poomsaePerformances", "Poomsae Performances", "poomsae_performances", "Athlete data"], ["poomsaeMetrics", "Poomsae Training Metrics", "poomsae_training_metrics", "Athlete data"], ["beltHistory", "Taekwondo Belt History", "taekwondo_belt_history", "Athlete data"], ["tkdBouts", "Taekwondo Kyorugi Bouts", "taekwondo_kyorugi_bouts", "Athlete data"], ["tkdPoomsae", "Taekwondo Poomsae Performances", "taekwondo_poomsae_performances", "Athlete data"], ["tkdTraining", "Taekwondo Training Logs", "taekwondo_training_logs", "Athlete data"], ["weightDecisions", "Weight Category Decisions", "taekwondo_weight_category_decisions", "Athlete data"], ["feedback", "Feedback", "feedback_items", "Operations"],
  ["verifications", "Student Verification", "student_verifications", "Trust & safety"], ["ageVerifications", "Age Verifications", "age_verifications", "Trust & safety"], ["roadmap", "Roadmap", "roadmap_items", "Product"], ["roadmapVotes", "Roadmap Votes", "roadmap_votes", "Product"], ["tournamentScans", "Tournament Scans", "tournament_scans", "Competition"],
  ["referrals", "Referrals", "referrals", "Growth"], ["badges", "Athlete Badges", "athlete_badges", "Growth"], ["aiUsage", "AI Usage", "ai_usage_events", "Usage & billing"], ["subscriptions", "Subscriptions", "subscriptions", "Usage & billing"],
  ["subscriptionUsage", "Subscription Usage", "subscription_usage", "Usage & billing"], ["accountEntitlements", "Account Entitlements", "account_entitlements", "Usage & billing", true, ["user_id"]], ["paymentOrders", "Payment Orders", "payment_orders", "Usage & billing"], ["paymentEvents", "Payment Events", "payment_events", "Usage & billing"], ["support", "Support Tickets", "support_tickets", "Operations", false], ["conversations", "Conversations", "conversations", "Messaging"], ["conversationMembers", "Conversation Members", "conversation_members", "Messaging", true, ["conversation_id","user_id"]], ["messages", "Messages", "messages", "Messaging"], ["messageReports", "Message Reports", "message_reports", "Messaging"], ["userBlocks", "User Blocks", "user_blocks", "Messaging", true, ["blocker_user_id","blocked_user_id"]], ["announcements", "Announcements", "announcements", "Operations"],
  ["featureFlags", "Feature Flags", "feature_flags", "System"], ["reservedUsernames", "Reserved Usernames", "reserved_usernames", "System", true, ["username"]], ["auditLogs", "Audit Logs", "audit_logs", "System", false],
].map(([key, label, table, group, deleteAllowed = true, keyColumns]) => ({ key, label, table, group, deleteAllowed, keyColumns }));
const groups = ["People", "Athlete data", "Competition", "Trust & safety", "Operations", "Messaging", "Usage & billing", "Product", "Growth", "System"];
const usageKeys = new Set(["subscriptionUsage", "subscriptions", "profiles"]);
const text = (v: unknown) => v === null || v === undefined ? "" : String(v);
const shown = (v: unknown) => v === null || v === undefined || v === "" ? "—" : typeof v === "object" ? JSON.stringify(v) : String(v);
const blankBilling = (): BillingState => ({ userId: "", planId: "free", aiUsed: "0", aiLimit: "0", storageUsed: "0", usageMonth: `${getIndiaDateIso().slice(0, 7)}-01`, status: "active", currentPeriodEnd: "" });
const editorLabel = (key: string) => key.replace(/_/g, " ").replace(/\b\w/g, c => c.toUpperCase());
const readOnlyEditorKeys = new Set(["id", "created_at", "updated_at"]);
const rowKeyColumns = (s: Section) => s.keyColumns || ["id"];
const rowHasKey = (s: Section, row: Row | null) => Boolean(row && rowKeyColumns(s).every((key) => text(row[key])));
const isDateEditorKey = (key: string) => /(^|_)(date|dob|birth|started|ended|expires|published|scheduled|period_end)($|_)/i.test(key);
const isLongEditorKey = (key: string) => /(^|_)(description|body|message|notes|reason|comment|bio|achievements)($|_)/i.test(key);
const isNumericEditorKey = (key: string) => /(^|_)(age|weight|height|score|placing|rank|amount|count|limit|used|points|duration|reps|rounds)($|_)/i.test(key);
const arrayEditorText = (value: unknown) => Array.isArray(value) ? value.map(v => String(v ?? "")).join("\n") : "";
const objectEditorText = (value: unknown) => value && typeof value === "object" && !Array.isArray(value) ? Object.entries(value as Record<string, unknown>).map(([k, v]) => `${k}=${v ?? ""}`).join("\n") : "";
const parseObjectEditorText = (value: string) => Object.fromEntries(value.split("\n").map(line => line.trim()).filter(Boolean).map(line => { const i = line.indexOf("="); return i < 0 ? [line, ""] : [line.slice(0, i).trim(), line.slice(i + 1).trim()]; }));

export default function AdminControlCenter({ userId, role }: Props) {
  const [selected, setSelected] = useState("profiles"); const [rows, setRows] = useState<Row[]>([]); const [summaries, setSummaries] = useState<{ key: string; label: string; count: number }[]>([]);
  const [loading, setLoading] = useState(false); const [summaryLoading, setSummaryLoading] = useState(true); const [error, setError] = useState(""); const [notice, setNotice] = useState("");
  const [query, setQuery] = useState(""); const [group, setGroup] = useState("All"); const [selectedRow, setSelectedRow] = useState<Row | null>(null); const [editorDraft, setEditorDraft] = useState<Row>({}); const [editorBusy, setEditorBusy] = useState(false);
  const [billing, setBilling] = useState<BillingState>(blankBilling()); const [verificationBusy, setVerificationBusy] = useState<string | null>(null); const [announcementOpen, setAnnouncementOpen] = useState(false); const [createOpen, setCreateOpen] = useState(false); const [createJson, setCreateJson] = useState("{}"); const [announcement, setAnnouncement] = useState({ title: "", body: "", audience: "all" });
  const [adminPermissions, setAdminPermissions] = useState<string[]>([]);
  const [adminPermissionLoaded, setAdminPermissionLoaded] = useState(false);
  useEffect(() => {
    let active = true;
    setAdminPermissionLoaded(false);
    if (!supabase || !["support_admin","admin","super_admin"].includes(role)) {
      setAdminPermissions([]);
      setAdminPermissionLoaded(true);
      return () => { active = false; };
    }
    void supabase.rpc("get_my_platform_admin_permissions").then(({ data, error: permissionError }) => {
      if (!active) return;
      if (permissionError) { setAdminPermissions([]); setError(permissionError.message); }
      else setAdminPermissions(Array.isArray(data?.permissions) ? data.permissions : []);
    }).finally(() => { if (active) setAdminPermissionLoaded(true); });
    return () => { active = false; };
  }, [role, userId]);
  const [rewardAdmin, setRewardAdmin] = useState<RewardAdminOverview | null>(null); const [rewardAdminBusy, setRewardAdminBusy] = useState(false); const [rewardAdminError, setRewardAdminError] = useState(""); const [rewardPauseBusy, setRewardPauseBusy] = useState(false);
  const isSuperAdmin = role === "super_admin";
  const canManage = adminPermissionLoaded && (isSuperAdmin || adminPermissions.includes("*"));
  const isOwner = isSuperAdmin;
  const canReviewVerification = adminPermissionLoaded && (isSuperAdmin || adminPermissions.includes("*") || adminPermissions.includes("verification.review"));
  const section = sections.find(s => s.key === selected) ?? sections[0];
  async function loadRewardAdmin() {
    if (!canManage || !supabase) return;
    setRewardAdminBusy(true); setRewardAdminError("");
    try {
      const { data, error: overviewError } = await supabase.rpc("get_reward_admin_overview");
      if (overviewError) throw overviewError;
      setRewardAdmin(data as RewardAdminOverview);
    } catch (cause) {
      setRewardAdminError(cause instanceof Error ? cause.message : "Reward operations overview is unavailable.");
    } finally { setRewardAdminBusy(false); }
  }
  useEffect(() => { if (canManage) void loadRewardAdmin(); }, [canManage]);
  async function pauseRewardAds() {
    if (!canManage || !supabase || rewardPauseBusy || rewardAdmin?.paused) return;
    const reason = window.prompt("Reason for pausing new rewarded-ad sessions (minimum 5 characters):");
    if (reason === null) return;
    if (reason.trim().length < 5) { setRewardAdminError("Enter a pause reason of at least five characters."); return; }
    if (!window.confirm("Pause all new rewarded-ad sessions? This cannot be reversed from the admin console. Already-earned Google reward callbacks will still be processed.")) return;
    setRewardPauseBusy(true); setRewardAdminError("");
    try {
      const { error: pauseError } = await supabase.rpc("pause_rewarded_ads", { p_reason: reason.trim() });
      if (pauseError) throw pauseError;
      setNotice("New rewarded-ad sessions are paused. Already-earned Google callbacks remain valid.");
      await loadRewardAdmin();
    } catch (cause) {
      setRewardAdminError(cause instanceof Error ? cause.message : "Rewarded ads could not be paused.");
    } finally { setRewardPauseBusy(false); }
  }
  const ageVerificationReadOnly = selected === "ageVerifications";
  const serverMeteredReadOnly = selected === "aiUsage";
  const studentVerificationReadOnly = selected === "verifications";
  const financialStateReadOnly = ["subscriptions","subscriptionUsage","accountEntitlements","paymentOrders","paymentEvents"].includes(selected);
  const canEditCurrentSection = canManage && !ageVerificationReadOnly && !studentVerificationReadOnly && !serverMeteredReadOnly && !financialStateReadOnly;
  const canCreateCurrentSection = isOwner && !ageVerificationReadOnly && !studentVerificationReadOnly && !serverMeteredReadOnly && !financialStateReadOnly;

  async function loadSummaries() { if (!canManage || !supabase) { setSummaryLoading(false); return; } setSummaryLoading(true); try { const r = await Promise.all(sections.map(async s => { const { count, error: e } = await supabase.from(s.table).select("*", { count: "exact", head: true }); if (e) throw new Error(`${s.label}: ${e.message}`); return { key: s.key, label: s.label, count: count ?? 0 }; })); setSummaries(r); } catch (e) { setError(e instanceof Error ? e.message : "Some admin resource counts could not be loaded."); } finally { setSummaryLoading(false); } }
  async function load() {
    if (!canManage || !supabase) return;
    setLoading(true); setError(""); setSelectedRow(null);
    try {
      if (studentVerificationReadOnly) {
        setRows([]);
        setNotice("Student proof requests are managed in the dedicated audited verification queue above.");
        return;
      }
      const result = ageVerificationReadOnly
        ? await supabase.rpc("get_age_verification_admin_queue")
        : await supabase.from(section.table).select("*").limit(100);
      if (result.error) throw result.error;
      setRows((result.data ?? []) as Row[]);
    } catch (e) {
      setRows([]);
      setError(e instanceof Error ? e.message : `Unable to load ${section.label}.`);
    } finally { setLoading(false); }
  }
  useEffect(() => { void loadSummaries(); }, [canManage]); useEffect(() => { if (!canManage || !supabase) return; void load(); if (studentVerificationReadOnly || ageVerificationReadOnly) return; const ch = supabase.channel(`admin-${section.table}`).on("postgres_changes", { event: "*", schema: "public", table: section.table }, () => { void load(); void loadSummaries(); }).subscribe(); return () => { void supabase.removeChannel(ch); }; }, [section.table, canManage, studentVerificationReadOnly, ageVerificationReadOnly]);
  const filtered = useMemo(() => { const n = query.trim().toLowerCase(); return n ? rows.filter(r => JSON.stringify(r).toLowerCase().includes(n)) : rows; }, [rows, query]);
  const columns = useMemo(() => { const keys = new Set<string>(); filtered.slice(0, 30).forEach(r => Object.keys(r).forEach(k => keys.add(k))); return [...keys].filter(k => k !== "id").slice(0, 9); }, [filtered]);
  const total = summaries.reduce((a, b) => a + b.count, 0), users = summaries.find(s => s.key === "profiles")?.count ?? 0, tickets = summaries.find(s => s.key === "support")?.count ?? 0;
  const resourceGroupCounts=useMemo(()=>groups.map(name=>({group:name,records:summaries.filter(item=>sections.find(section=>section.key===item.key)?.group===name).reduce((sum,item)=>sum+item.count,0)})),[summaries]);

  async function reviewStudentVerification(row: Row, status: "approved" | "rejected") {
    if (!canReviewVerification || !supabase || !userId || !text(row.id)) return;
    const reason = window.prompt("Record the evidence-based reason for this decision (5–500 characters):");
    if (reason === null) return;
    if (reason.trim().length < 5 || reason.trim().length > 500) { setError("Enter a decision reason between 5 and 500 characters."); return; }
    const id = text(row.id);
    setVerificationBusy(id);
    setError(""); setNotice("");
    try {
      const { error: reviewError } = await supabase.rpc("admin_review_student_verification", {
        p_request_id: id, p_status: status, p_reason: reason.trim()
      });
      if (reviewError) throw reviewError;
      setNotice(status === "approved"
        ? "Student proof approved. The decision was recorded in the platform audit log."
        : "Student proof rejected with feedback recorded for the athlete.");
      await load();
      await loadSummaries();
    } catch (error) {
      setError(error instanceof Error ? error.message : "Student verification could not be reviewed.");
    } finally { setVerificationBusy(null); }
  }
  async function loadBilling(uid: string) { if (!supabase || !uid) return; const [{ data: p, error: pe }, { data: u, error: ue }, { data: sub, error: se }] = await Promise.all([supabase.from("profiles").select("plan_id").eq("user_id", uid).maybeSingle(), supabase.from("subscription_usage").select("*").eq("user_id", uid).order("usage_month", { ascending: false }).limit(1).maybeSingle(), supabase.from("subscriptions").select("*").eq("user_id", uid).order("created_at", { ascending: false }).limit(1).maybeSingle()]); if (pe || ue || se) { setError((pe || ue || se)?.message ?? "Unable to load billing data."); return; } const planId = text(p?.plan_id) || text(sub?.plan_id) || "free"; setBilling({ userId: uid, planId, aiUsed: text(u?.ai_requests_used) || "0", aiLimit: text(u?.ai_requests_limit) || String(plans.find(x => x.id === planId)?.aiLimit ?? 0), storageUsed: text(u?.storage_mb_used) || "0", usageMonth: text(u?.usage_month) || `${getIndiaDateIso().slice(0, 7)}-01`, status: text(sub?.status) || "active", currentPeriodEnd: text(sub?.current_period_end).slice(0, 16) }); }
  async function openRow(r: Row) { setSelectedRow(r); setEditorDraft({ ...r }); const uid = text(r.user_id); if (uid && usageKeys.has(selected)) await loadBilling(uid); }
  async function createRecord() { if (!canCreateCurrentSection || !supabase) return; setEditorBusy(true); setError(""); try { const parsed = JSON.parse(createJson) as Row; if (!parsed || Array.isArray(parsed) || typeof parsed !== "object") throw new Error("Record must be a JSON object."); delete parsed.id; delete parsed.created_at; delete parsed.updated_at; const { error: e } = await supabase.from(section.table).insert(parsed); if (e) throw e; setCreateOpen(false); setCreateJson("{}"); setNotice(`${section.label} record created successfully.`); await load(); await loadSummaries(); } catch (e) { setError(e instanceof Error ? e.message : "Record could not be created. Check required fields and JSON format."); } finally { setEditorBusy(false); } }
  async function saveEditor() { if (!canEditCurrentSection || !supabase || !rowHasKey(section, selectedRow)) return; setEditorBusy(true); setError(""); try { const value: Row = { ...editorDraft }; for (const key of rowKeyColumns(section)) delete value[key]; delete value.id; let query = supabase.from(section.table).update(value); for (const key of rowKeyColumns(section)) query = query.eq(key, text(selectedRow?.[key])); const { error: e } = await query; if (e) throw e; setNotice("Record saved successfully."); await load(); await loadSummaries(); } catch (e) { setError(e instanceof Error ? e.message : "Record could not be saved."); } finally { setEditorBusy(false); } }
  async function remove() { if (!canEditCurrentSection || !isSuperAdmin || !supabase || !rowHasKey(section, selectedRow) || !window.confirm("Delete this record?")) return; let query = supabase.from(section.table).delete(); for (const key of rowKeyColumns(section)) query = query.eq(key, text(selectedRow?.[key])); const { error: e } = await query; if (e) setError(e.message); else { setNotice("Record deleted."); await load(); await loadSummaries(); } }
  async function publishAnnouncement() { if (!canManage || !supabase || !announcement.title.trim() || !announcement.body.trim()) return; const { error: e } = await supabase.from("announcements").insert({ title: announcement.title.trim(), body: announcement.body.trim(), audience: announcement.audience, published_at: new Date().toISOString(), created_by: userId }); if (e) setError(e.message); else { setAnnouncement({ title: "", body: "", audience: "all" }); setAnnouncementOpen(false); setNotice("Announcement published."); await loadSummaries(); } }
  const resourceGroups = group === "All" ? groups : [group];

  return <section className="admin-control-center" aria-label="Admin control center">
    <div className="admin-hero"><div className="admin-hero-copy"><div className="admin-kicker"><ShieldCheck size={16} /> Secure administration</div><h2>Command Center</h2><p>One place to operate AthleteN: users, athlete data, verification, support, billing, product controls and audit history.</p><div className="admin-identity"><span className="admin-avatar">{role.slice(0, 2).toUpperCase()}</span><span><b>{role}</b><small>Signed in administrator</small></span></div></div><div className="admin-hero-actions"><div className="admin-live"><span /> Realtime connected</div><button className="btn" onClick={() => { void load(); void loadSummaries(); }} disabled={loading || summaryLoading}><RefreshCw size={15} /> {loading || summaryLoading ? "Refreshing..." : "Refresh all"}</button>{canManage&&<button type="button" className="btn primary" aria-controls="admin-announcement-panel" aria-expanded={announcementOpen} onClick={()=>setAnnouncementOpen(v=>!v)}><Megaphone size={15}/> Announcement</button>}{canCreateCurrentSection&&<button type="button" className="btn" aria-controls="admin-create-panel" aria-expanded={createOpen} onClick={()=>{setCreateJson("{}");setCreateOpen(v=>!v);}}>+ New record</button>}</div></div>
    {isSuperAdmin && <MobileReleaseControl role={role} userId={userId} />}
    {!adminPermissionLoaded&&<p className="admin-section-label">Loading administrator permission scope…</p>}
    <PlatformAdminExtensions userId={userId} role={role} />
    {canManage && <>
    <div className="admin-stats"><article><span><Users size={17}/></span><div><small>Users</small><strong>{summaryLoading?"…":users}</strong><em>Profiles in platform</em></div></article><article><span><Database size={17}/></span><div><small>Total records</small><strong>{summaryLoading?"…":total}</strong><em>Across admin resources</em></div></article><article><span><FileCheck2 size={17}/></span><div><small>Plan & usage</small><strong>Ready</strong><em>Admin billing editor</em></div></article><article><span><Ticket size={17}/></span><div><small>Support tickets</small><strong>{summaryLoading?"…":tickets}</strong><em>All ticket records</em></div></article></div>
    <section className="admin-analytics card"><div><span className="admin-section-label">Platform analytics</span><h3>Records by operational area</h3><p>Live counts from the admin resource summaries.</p></div>{summaryLoading?<p>Loading analytics…</p>:<ResponsiveContainer width="100%" height={220}><BarChart data={resourceGroupCounts}><CartesianGrid strokeDasharray="3 3" stroke="#263f5a"/><XAxis dataKey="group" tick={{fill:"#9eb3c9",fontSize:10}} interval={0} angle={-18} textAnchor="end" height={55}/><YAxis allowDecimals={false} tick={{fill:"#9eb3c9",fontSize:10}}/><Tooltip contentStyle={{background:"#0b1b2d",border:"1px solid #294663",borderRadius:12}}/><Bar dataKey="records" name="Records" fill="#49d7ff" radius={[6,6,0,0]}/></BarChart></ResponsiveContainer>}</section>
    {canManage&&<section className="admin-reward-ops card" aria-label="Rewarded ad operations">
       <div className="admin-reward-ops-head"><div><span className="admin-section-label">Growth · Safety · Audit</span><h3>Rewarded Ad Operations</h3><p>Server-owned reward activity and emergency controls. Live ad activation is not available from this console.</p></div><div className="inline-actions"><span className={rewardAdmin?.paused?"admin-reward-status paused":"admin-reward-status"}>{rewardAdminBusy?"Checking…":rewardAdmin?(rewardAdmin.paused?"Paused":"Not paused"):"Unavailable"}</span><button type="button" className="btn" onClick={()=>void loadRewardAdmin()} disabled={rewardAdminBusy}><RefreshCw size={14}/> Refresh</button></div></div>
       {rewardAdminError&&<div className="admin-alert error" role="alert"><AlertTriangle size={16}/><span>{rewardAdminError}</span><button type="button" onClick={()=>setRewardAdminError("")}><X size={14}/></button></div>}
       <div className="admin-reward-stats"><article><span>Verified ads today</span><strong>{rewardAdmin?.earnedToday??"—"}</strong></article><article><span>Credits earned this month</span><strong>{rewardAdmin?.creditsEarnedThisMonth??"—"}</strong></article><article><span>Credits redeemed this month</span><strong>{rewardAdmin?.creditsRedeemedThisMonth??"—"}</strong></article></div>
       <div className="admin-reward-control"><div><strong><PauseCircle size={16}/> Emergency pause</strong><p>{rewardAdmin?.paused?("Paused "+(rewardAdmin.pausedAt?formatDateTimeDmy(rewardAdmin.pausedAt):"")+". "+(rewardAdmin.pauseReason||"")):"Pausing blocks new ad sessions. Previously earned, valid Google callbacks are still accepted."}</p></div><button type="button" className="btn danger" onClick={()=>void pauseRewardAds()} disabled={!rewardAdmin||rewardAdmin.paused||rewardPauseBusy}>{rewardPauseBusy?"Pausing…":rewardAdmin?.paused?"Paused":"Pause new ad sessions"}</button></div>
       <div className="admin-reward-audit"><h4>Recent reward ledger events</h4>{rewardAdmin?.recentEvents?.length?<div className="admin-table-shell"><table><thead><tr><th>Time</th><th>User ID</th><th>Provider</th><th>Event</th><th>Amount</th><th>Transaction</th></tr></thead><tbody>{rewardAdmin.recentEvents.map(event=><tr key={event.id}><td>{formatDateTimeDmy(event.createdAt)}</td><td><code>{event.userId}</code></td><td>{event.provider}</td><td>{event.eventType}</td><td>{event.amount>0?"+":""}{event.amount}</td><td><code>{event.transactionId?event.transactionId.slice(0,14)+"…":"—"}</code></td></tr>)}</tbody></table></div>:<p className="admin-reward-empty">{rewardAdminBusy?"Loading reward events…":"No reward events recorded yet."}</p>}</div>
       <div className="admin-reward-audit"><h4>Admin safety audit</h4>{rewardAdmin?.recentAdminActions?.length?<div className="admin-table-shell"><table><thead><tr><th>Time</th><th>Administrator</th><th>Action</th><th>Reason</th></tr></thead><tbody>{rewardAdmin.recentAdminActions.map(action=><tr key={action.id}><td>{formatDateTimeDmy(action.createdAt)}</td><td><code>{action.actorUserId||"—"}</code></td><td>{action.action}</td><td>{action.reason}</td></tr>)}</tbody></table></div>:<p className="admin-reward-empty">No administrative reward actions recorded.</p>}</div>
       <p className="admin-reward-footnote">The browser cannot read or edit reward ledger tables directly. All displayed data comes from an admin-checked database function. Resuming ads requires a separate adult-owned release review.</p>
     </section>}
     {announcementOpen&&canManage&&<div id="admin-announcement-panel" className="admin-compose"><div><div><Megaphone size={18}/><h3>Publish announcement</h3></div><button className="icon-btn" onClick={()=>setAnnouncementOpen(false)}><X size={17}/></button></div><div className="admin-form-grid"><label>Title<input value={announcement.title} onChange={e=>setAnnouncement({...announcement,title:e.target.value})}/></label><label>Audience<select value={announcement.audience} onChange={e=>setAnnouncement({...announcement,audience:e.target.value})}><option value="all">Everyone</option><option value="athletes">Athletes</option><option value="coaches">Coaches</option><option value="academies">Academies</option><option value="admins">Admins</option></select></label></div><label>Message<textarea value={announcement.body} onChange={e=>setAnnouncement({...announcement,body:e.target.value})} rows={4}/></label><div className="inline-actions"><button className="btn primary" onClick={()=>void publishAnnouncement()} disabled={!announcement.title.trim()||!announcement.body.trim()}>Publish now</button></div></div>}
    {createOpen&&canCreateCurrentSection&&<div id="admin-create-panel" className="admin-compose"><div><div><Database size={18}/><h3>Create record in {section.label}</h3></div><button type="button" className="icon-btn" aria-label="Close create record panel" onClick={()=>setCreateOpen(false)}><X size={17}/></button></div><p>Owner mode: enter a valid JSON object matching this resource. Database-generated IDs and timestamps are added automatically.</p><textarea rows={10} value={createJson} onChange={e=>setCreateJson(e.target.value)} spellCheck={false} aria-label={`JSON for new ${section.label} record`} /><div className="inline-actions"><button type="button" className="btn primary" onClick={()=>void createRecord()} disabled={editorBusy}>{editorBusy?"Creating...":"Create record"}</button></div></div>}
    <div className="admin-toolbar"><div className="admin-search"><Search size={16}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder={`Search ${section.label.toLowerCase()}...`}/></div><select value={group} onChange={e=>setGroup(e.target.value)}><option>All</option>{groups.map(g=><option key={g}>{g}</option>)}</select><span className="admin-result-count">{filtered.length} shown · {rows.length} loaded</span></div>
    <div className="admin-workspace"><aside className="admin-resource-nav"><div className="admin-nav-title">Resources</div>{resourceGroups.map(g=><div key={g} className="admin-nav-group"><span>{g}</span>{sections.filter(s=>s.group===g).map(s=><button key={s.key} type="button" aria-label={`Admin resource: ${s.label}`} data-testid={`admin-resource-${s.key}`} className={s.key===selected?"active":""} onClick={()=>{setSelected(s.key);setQuery("");setSelectedRow(null);}}><span>{s.label}</span><b>{summaries.find(x=>x.key===s.key)?.count??"—"}</b><ChevronRight size={14}/></button>)}</div>)}</aside>
      <div className="admin-content"><div className="admin-section-head"><div><span className="admin-section-label">{section.group}</span><h3>{section.label}</h3><p>{isOwner?"Owner mode: full create, edit, delete, billing, system and product controls.":canManage?"Administrative controls are enabled for your role.":"Read-only view."}</p></div><div className="admin-permission"><span className={canManage?"ok":"limited"}>{canManage?"Manage":"Read only"}</span><small>{isOwner?"Owner / Super administrator":role}</small></div></div>
      {ageVerificationReadOnly&&<div className="admin-alert"><ShieldCheck size={17}/><span>Age-verification records are view-only here. DOB and guardian details are not exposed in this list; approval decisions must use the dedicated guardian workflow.</span></div>}
      {studentVerificationReadOnly&&<div className="admin-alert"><ShieldCheck size={17}/><span>Student proof decisions use the audited review queue above. This resource list is read-only and does not expose private proof paths.</span></div>}
      {error&&<div className="admin-alert error"><AlertTriangle size={17}/><span>{error}</span><button onClick={()=>setError("")}><X size={15}/></button></div>}{notice&&<div className="admin-alert success"><Check size={17}/><span>{notice}</span><button onClick={()=>setNotice("")}><X size={15}/></button></div>}
      {usageKeys.has(selected)&&<div className="admin-compose" style={{marginBottom:16}}><div><div><Database size={18}/><h3>Plan & usage visibility</h3></div><span className="admin-section-label">Provider-controlled subscription snapshot</span></div><div className="admin-detail-list"><div><span>Account</span><strong>{billing.userId||"Select a profile or subscription record below to load its snapshot"}</strong></div><div><span>Plan</span><strong>{billing.planId}</strong></div><div><span>Subscription state</span><strong>{billing.status}</strong></div><div><span>AI usage</span><strong>{billing.aiUsed} / {billing.aiLimit}</strong></div><div><span>Storage used</span><strong>{billing.storageUsed} MB</strong></div><div><span>Usage period</span><strong>{billing.usageMonth}</strong></div><div><span>Current period end</span><strong>{billing.currentPeriodEnd||"—"}</strong></div></div><p>Read-only. Payment activation, refunds, subscription state and entitlement changes are not manually editable here. Verified provider events remain authoritative.</p></div>}
      {loading?<div className="admin-loading"><span/><span/><span/></div>:filtered.length?<div className="admin-table-shell"><table><thead><tr><th>Record</th>{columns.map(k=><th key={k}>{k.replace(/_/g," ")}</th>)}<th>Open</th></tr></thead><tbody>{filtered.map((r,i)=><tr key={rowKeyColumns(section).map((key) => text(r[key])).join(":") || i}><td><strong>{text(r.id).slice(0,8)||"record"}</strong></td>{columns.map(k=><td key={k}>{shown(r[k]).slice(0,120)}</td>)}<td><div className="inline-actions"><button className="btn" onClick={()=>void openRow(r)}>Open</button>{section.key === "verifications" && text(r.status) === "pending" && canReviewVerification && <><button className="btn primary" disabled={verificationBusy===text(r.id)} onClick={()=>void reviewStudentVerification(r,"approved")}>{verificationBusy===text(r.id)?"Saving…":"Approve"}</button><button className="btn danger" disabled={verificationBusy===text(r.id)} onClick={()=>void reviewStudentVerification(r,"rejected")}>Reject</button></>}</div></td></tr>)}</tbody></table></div>:<div className="empty"><strong>No records found.</strong><p>Try another search or refresh.</p></div>}
      {selectedRow&&<div className="admin-compose" style={{marginTop:16}}>
        <div><div><Database size={18}/><h3>Record editor</h3></div><button className="icon-btn" onClick={()=>setSelectedRow(null)}><X size={17}/></button></div>
        <p>{serverMeteredReadOnly ? "AI usage records are server-metered and read-only. Token counts, costs and usage events cannot be edited or deleted from the admin console." : financialStateReadOnly ? "Payment, subscription and entitlement records are read-only. Provider/webhook events remain authoritative." : ageVerificationReadOnly ? "Age-verification records are sensitive and read-only. Approval must use the guardian verification workflow." : "Edit this record using structured controls. Primary-key fields and timestamps are protected."}</p>
        <div className="admin-form-grid">
          {Object.entries(editorDraft).map(([key,value]) => {
            const readOnly = !canEditCurrentSection || readOnlyEditorKeys.has(key) || (key === "user_id" && selected === "profiles") || (selected === "profiles" && ["role","plan_id","verified_athlete"].includes(key));
            const label = editorLabel(key);
            if (key === "role") return <label key={key}>{label}<select value={text(value)} onChange={e=>setEditorDraft(d=>({...d,[key]:e.target.value}))} disabled={readOnly}><option value="athlete">Athlete</option><option value="coach">Coach</option><option value="academy">Academy</option><option value="admin">Admin</option><option value="super_admin">Super Admin</option></select></label>;
            if (key === "plan_id") return <label key={key}>{label}<select value={text(value)||"free"} onChange={e=>setEditorDraft(d=>({...d,[key]:e.target.value}))} disabled={readOnly}>{plans.map(p=><option key={p.id} value={p.id}>{p.name} ({p.id})</option>)}</select></label>;
            if (typeof value === "boolean") return <label key={key} style={{display:"flex",alignItems:"center",gap:10}}><input type="checkbox" checked={value} onChange={e=>setEditorDraft(d=>({...d,[key]:e.target.checked}))} disabled={readOnly}/><span>{label}</span></label>;
            if (Array.isArray(value)) return <label key={key}>{label}<textarea rows={4} value={arrayEditorText(value)} onChange={e=>setEditorDraft(d=>({...d,[key]:e.target.value.split("\n").map(v=>v.trim()).filter(Boolean)}))} disabled={readOnly} placeholder="One item per line"/></label>;
            if (value && typeof value === "object") return <label key={key}>{label}<textarea rows={4} value={objectEditorText(value)} onChange={e=>setEditorDraft(d=>({...d,[key]:parseObjectEditorText(e.target.value)}))} disabled={readOnly} placeholder="One field per line: key=value"/></label>;
            if (isLongEditorKey(key)) return <label key={key}>{label}<textarea rows={4} value={text(value)} onChange={e=>setEditorDraft(d=>({...d,[key]:e.target.value}))} disabled={readOnly}/></label>;
            if (isDateEditorKey(key)) return <label key={key}>{label}<input type={key.includes("at")||key.includes("time")||key.includes("period_end")?"datetime-local":"date"} value={text(value).slice(0,key.includes("at")||key.includes("time")||key.includes("period_end")?16:10)} onChange={e=>setEditorDraft(d=>({...d,[key]:e.target.value||null}))} disabled={readOnly}/></label>;
            if (typeof value === "number" || (value === null && isNumericEditorKey(key))) return <label key={key}>{label}<input type="number" value={text(value)} onChange={e=>setEditorDraft(d=>({...d,[key]:e.target.value===""?null:Number(e.target.value)}))} disabled={readOnly}/></label>;
            return <label key={key}>{label}<input value={text(value)} onChange={e=>setEditorDraft(d=>({...d,[key]:e.target.value===""?null:e.target.value}))} disabled={readOnly}/></label>;
          })}
        </div>
        <div className="inline-actions"><button className="btn primary" onClick={()=>void saveEditor()} disabled={!canEditCurrentSection||editorBusy}>{editorBusy?"Saving...":"Save record"}</button>{canEditCurrentSection&&isSuperAdmin&&<button className="btn" onClick={()=>void remove()}>Delete</button>}</div>
      </div>}
      </div></div>
    </>}
  </section>;
}
