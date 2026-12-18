import { useEffect, useMemo, useState } from "react";
import { Activity, Award, BarChart3, CheckCircle2, ChevronRight, Crown, Plus, ShieldCheck, Users, Weight, XCircle } from "lucide-react";
import { supabase } from "../../lib/supabase";
import type { Profile } from "../../types";
import "./coach-academy.css";
import AcademyManagementSuite from "./AcademyManagementSuite";

type Props = { profile: Profile; setToast: (toast: { type: "success" | "error" | "warning"; message: string } | null) => void };
type Athlete = Pick<Profile,"user_id"|"full_name"|"username"|"belt"|"weight_kg"|"competition_weight_category"|"discipline"|"academy_id"|"coach_user_id"> & { id?: string };
type Link = { id:string; coach_user_id:string; athlete_user_id:string; academy_id:string|null; status:string };
type CoachJoinRequest = { id:string; coach_user_id:string; academy_id:string; status:string; created_at:string; coach_name?:string; coach_username?:string };
type Approval = { id:string; athlete_user_id:string; coach_user_id:string; academy_id:string|null; request_type:string; current_value:string|null; requested_value:string; athlete_weight_kg:number|null; notes:string|null; status:string; created_at:string };
type Seat = { id:string; academy_id:string; coach_user_id:string; seat_type:string; activation_fee:number; monthly_fee:number; status:string };
type Academy = { id:string; name:string; city:string|null; state:string|null; country:string|null; owner_user_id:string; status:string };
type Member = { user_id:string; role:string; status:string; joined_at:string; profile?:Profile };
const money=(n:number)=>`₹${Number(n||0).toLocaleString("en-IN")}`;
const initials=(name?:string)=>String(name||"Coach").split(/\s+/).filter(Boolean).slice(0,2).map(x=>x[0]).join("").toUpperCase();
export default function CoachAcademyDashboard({profile,setToast}:Props){
 const [tab,setTab]=useState<"overview"|"athletes"|"approvals"|"academy"|"billing"|"operations">("overview"); const [busy,setBusy]=useState(true); const [saving,setSaving]=useState(false); const [athletes,setAthletes]=useState<Athlete[]>([]); const [links,setLinks]=useState<Link[]>([]); const [approvals,setApprovals]=useState<Approval[]>([]); const [coachJoinRequests,setCoachJoinRequests]=useState<CoachJoinRequest[]>([]); const [seats,setSeats]=useState<Seat[]>([]); const [academy,setAcademy]=useState<Academy|null>(null); const [members,setMembers]=useState<Member[]>([]); const [coachConnectionCode,setCoachConnectionCode]=useState(""); const [newAcademy,setNewAcademy]=useState(""); const [assignmentAthlete,setAssignmentAthlete]=useState(""); const [assignmentCoach,setAssignmentCoach]=useState(""); const [selectedAthlete,setSelectedAthlete]=useState<Athlete|null>(null);
 const userId=profile.user_id||""; const academyId=profile.academy_id||null; const isAcademyAdmin=profile.role==="academy_admin"; const isAcademy=isAcademyAdmin||Boolean(academyId); const planId=profile.plan_id;
 useEffect(()=>{if(!isAcademyAdmin&&(tab==="academy"||tab==="billing"||tab==="operations"))setTab("overview");},[isAcademyAdmin,tab]);
 async function load(){
  if(!userId||!supabase)return;
  setBusy(true);
  try{
   const codeResult=await supabase.rpc("get_my_connection_code");
   setCoachConnectionCode(!codeResult.error&&codeResult.data?.type==="coach"?String(codeResult.data.code||""):"");
   let academyMembers:Member[]=[];
   if(academyId){
    const ac=await supabase.from("academies").select("id,name,city,state,country,owner_user_id,status").eq("id",academyId).single();
    if(!ac.error)setAcademy(ac.data as Academy);
    if(isAcademyAdmin){
     const [sq,mq]=await Promise.all([
      supabase.from("academy_coach_seats").select("*").eq("academy_id",academyId).order("created_at"),
      supabase.from("academy_memberships").select("user_id,role,status,joined_at").eq("academy_id",academyId).eq("status","active")
     ]);
     if(!sq.error)setSeats((sq.data||[]) as Seat[]);
     if(mq.error)throw mq.error;
     const rawMembers=(mq.data||[]) as Member[];
     if(rawMembers.length){
      const ids=rawMembers.map(x=>x.user_id);
      const pq=await supabase.from("profiles").select("user_id,full_name,username,role,academy_id").in("user_id",ids);
      if(pq.error)throw pq.error;
      const map=new Map((pq.data||[]).map((p:Profile)=>[p.user_id,p]));
      academyMembers=rawMembers.map(m=>({...m,profile:map.get(m.user_id)}));
     }
    }else{
     setSeats([]);
    }
    setMembers(academyMembers);
   }else{
    setMembers([]);
    setSeats([]);
    setAcademy(null);
   }
   const academyCoachIds=academyMembers.filter(m=>m.role==="coach"&&m.status==="active").map(m=>m.user_id);
   const academyAthleteIds=academyMembers.filter(m=>m.role==="athlete"&&m.status==="active").map(m=>m.user_id);
   let linkQuery:any;
   if(academyId&&profile.role==="academy_admin"){
    linkQuery=academyCoachIds.length&&academyAthleteIds.length
     ?await supabase.from("coach_athlete_links").select("*").in("coach_user_id",academyCoachIds).in("athlete_user_id",academyAthleteIds).eq("status","active")
     :{data:[],error:null};
   }else{
    linkQuery=await supabase.from("coach_athlete_links").select("*").eq("coach_user_id",userId).eq("status","active");
   }
   if(linkQuery.error)throw linkQuery.error;
   const nextLinks=(linkQuery.data||[]) as Link[];
   setLinks(nextLinks);
   const ids=[...new Set(nextLinks.map(x=>x.athlete_user_id))];
   if(ids.length){
    const q=await supabase.from("profiles").select("user_id,id,full_name,username,belt,weight_kg,competition_weight_category,discipline,academy_id,coach_user_id").in("user_id",ids);
    if(q.error)throw q.error;
    setAthletes((q.data||[]) as Athlete[]);
   }else setAthletes([]);
   const approvalQuery=academyId&&profile.role==="academy_admin"
    ?await supabase.from("coach_approval_requests").select("*").eq("academy_id",academyId).order("created_at",{ascending:false})
    :await supabase.from("coach_approval_requests").select("*").eq("coach_user_id",userId).order("created_at",{ascending:false});
   if(approvalQuery.error)throw approvalQuery.error;
   setApprovals((approvalQuery.data||[]) as Approval[]);
   const joinQuery=academyId&&profile.role==="academy_admin" ? await supabase.from("academy_coach_join_requests").select("*").eq("academy_id",academyId).order("created_at",{ascending:false}) : await supabase.from("academy_coach_join_requests").select("*").eq("coach_user_id",userId).order("created_at",{ascending:false});
   if(joinQuery.error)throw joinQuery.error;
   const joinRows=(joinQuery.data||[]) as CoachJoinRequest[];
   const coachIds=[...new Set(joinRows.map(x=>x.coach_user_id))];
   const coachProfiles=coachIds.length ? await supabase.from("profiles").select("user_id,full_name,username").in("user_id",coachIds) : {data:[],error:null};
   if(coachProfiles.error)throw coachProfiles.error;
   const coachMap=new Map((coachProfiles.data||[]).map((p:any)=>[p.user_id,p]));
   setCoachJoinRequests(joinRows.map(x=>({...x,coach_name:(coachMap.get(x.coach_user_id) as any)?.full_name,coach_username:(coachMap.get(x.coach_user_id) as any)?.username})));
  }catch(e){
   setToast({type:"error",message:e instanceof Error?e.message:"Coach and Academy data could not be loaded."});
  }finally{
   setBusy(false);
  }
 }
 useEffect(()=>{void load();},[userId,academyId,isAcademyAdmin]);
 useEffect(()=>{
  if(!userId||!supabase)return;
  const channel=supabase.channel(`coach-academy-sync-${userId}`);
  const sources=[
   {table:"coach_athlete_links",filter:academyId?`academy_id=eq.${academyId}`:`coach_user_id=eq.${userId}`},
   {table:"coach_athlete_links",filter:academyId?null:`athlete_user_id=eq.${userId}`},
   {table:"academy_memberships",filter:academyId?`academy_id=eq.${academyId}`:`user_id=eq.${userId}`},
   {table:"academy_coach_join_requests",filter:academyId?`academy_id=eq.${academyId}`:`coach_user_id=eq.${userId}`},
   {table:"training_groups",filter:academyId?null:`coach_user_id=eq.${userId}`},
   {table:"training_group_members",filter:academyId?null:`athlete_user_id=eq.${userId}`},
   {table:"training_group_sessions",filter:null},
   {table:"training_group_attendance",filter:null}
  ];
  sources.forEach(source=>channel.on("postgres_changes",{event:"*",schema:"public",table:source.table,...(source.filter?{filter:source.filter}:{})},()=>{void load();}));
  channel.subscribe();
  return()=>{void supabase.removeChannel(channel);};
 },[userId,academyId,isAcademyAdmin]); const pending=approvals.filter(x=>x.status==="pending"); const coachCount=seats.filter(x=>x.status==="active").length; const includedSeatCount=seats.filter(x=>x.status==="active"&&x.seat_type==="included").length; const athleteCount=athletes.length; const weights=athletes.filter(a=>a.weight_kg!=null).map(a=>Number(a.weight_kg)); const averageWeight=weights.length?weights.reduce((s,n)=>s+n,0)/weights.length:0; const athleteMap=useMemo(()=>new Map(athletes.map(a=>[a.user_id,a])),[athletes]);

 async function review(id:string,status:"approved"|"rejected"){setSaving(true);try{const {error}=await supabase.rpc("review_coach_approval",{p_request_id:id,p_status:status,p_notes:null});if(error)throw error;setToast({type:"success",message:`Approval ${status}.`});await load();}catch(e){setToast({type:"error",message:e instanceof Error?e.message:"Approval could not be completed."});}finally{setSaving(false);}}
 async function assignAthleteCoach(){if(!academyId||!assignmentAthlete||!assignmentCoach)return;setSaving(true);try{const {error}=await supabase.rpc("academy_assign_athlete_coach",{p_academy_id:academyId,p_athlete_user_id:assignmentAthlete,p_coach_user_id:assignmentCoach});if(error)throw error;setToast({type:"success",message:"Athlete assigned to Coach."});setAssignmentAthlete("");await load();}catch(e){setToast({type:"error",message:e instanceof Error?e.message:"Athlete assignment failed."});}finally{setSaving(false);}}
 async function reviewCoachJoinRequest(id:string,status:"approved"|"rejected"){setSaving(true);try{const {error}=await supabase.rpc("review_academy_coach_join_request",{p_request_id:id,p_status:status});if(error)throw error;setToast({type:"success",message:status==="approved"?"Coach approved and Academy seat activated.":"Coach request rejected."});await load();}catch(e){setToast({type:"error",message:e instanceof Error?e.message:"Coach request could not be reviewed."});}finally{setSaving(false);}}
 async function createAcademy(){if(!newAcademy.trim())return;setSaving(true);try{const {error}=await supabase.rpc("create_academy_workspace",{p_name:newAcademy.trim(),p_city:null,p_state:null,p_country:"India"});if(error)throw error;setNewAcademy("");setToast({type:"success",message:"Academy created and your coach account is now its primary operator."});await load();}catch(e){setToast({type:"error",message:e instanceof Error?e.message:"Academy could not be created."});}finally{setSaving(false);}}
 if(busy)return <section className="card panel coach-shell"><div className="coach-loading"><Activity className="spin"/><span>Loading your real coaching data…</span></div></section>;
 return <section className="coach-shell"><section className="coach-hero card"><div><span className="pill">{isAcademyAdmin?"Academy Command Center":isAcademy?"Academy Coach":"Individual Coach"}</span><h2>{isAcademyAdmin?(academy?.name||"Your Academy"):"Coach Command Center"}</h2><p>{isAcademyAdmin?"Run the academy, manage coaches, and coach athletes from one workspace.":isAcademy?"Coach your assigned athletes within your Academy.":"Manage your athlete roster now. Your coaching history can move into an Academy later without recreating athlete records."}</p></div><div className="coach-identity"><div className="coach-avatar">{initials(profile.full_name)}</div><div><strong>{profile.full_name||"Coach"}</strong><span>{isAcademyAdmin?"Primary / Operating Coach":isAcademy?"Academy Coach":"Individual Coach"}</span></div></div></section><div className="coach-tabs" role="tablist">{([["overview","Overview",BarChart3],["athletes","Athletes",Users],["approvals","Approvals",ShieldCheck],...(isAcademyAdmin?[["academy","Academy",Crown],["billing","Billing",Award],["operations","Operations",ShieldCheck]]:[])] as const).map(([id,label,Icon])=><button key={id} className={tab===id?"active":""} onClick={()=>setTab(id as typeof tab)}><Icon size={16}/>{label}{id==="approvals"&&pending.length>0?<b>{pending.length}</b>:null}</button>)}</div>
 {tab==="overview"&&<><section className="metrics coach-metrics"><article className="metric card"><div className="metric-icon"><Users size={18}/></div><div><p>Athletes</p><strong>{athleteCount}</strong><small>Active coaching roster</small></div></article><article className="metric card"><div className="metric-icon"><Weight size={18}/></div><div><p>Average weight</p><strong>{averageWeight?`${averageWeight.toFixed(1)} kg`:"—"}</strong><small>From athlete profiles</small></div></article><article className="metric card"><div className="metric-icon"><ShieldCheck size={18}/></div><div><p>Pending approvals</p><strong>{pending.length}</strong><small>Belt or category decisions</small></div></article><article className="metric card"><div className="metric-icon"><Crown size={18}/></div><div><p>{isAcademyAdmin?"Coach seats":"Coach plan"}</p><strong>{isAcademyAdmin?coachCount:isAcademy?"Academy":"₹499"}</strong><small>{isAcademyAdmin?"Active seats":isAcademy?"Academy membership":"per month"}</small></div></article></section><section className="grid two"><article className="card panel coach-feature"><span className="eyebrow">Athlete-first workflow</span><h3>Weight → coach decision → competition category</h3><p>Athletes do not silently change category from a weight entry. The coach reviews the athlete's actual weight and records the competition category decision.</p><button className="btn primary" onClick={()=>setTab("athletes")}>Open roster <ChevronRight size={15}/></button></article><article className="card panel coach-feature"><span className="eyebrow">Governance</span><h3>Coach approvals stay auditable</h3><p>Belt changes and competition-weight-category decisions are recorded with the coach, athlete, academy context, and review status.</p><button className="btn" onClick={()=>setTab("approvals")}>Review approvals <ShieldCheck size={15}/></button></article></section></>}
 {tab==="athletes"&&<section className="card panel"><div className="panel-head"><div><span className="eyebrow">Roster</span><h3>{athleteCount} athlete{athleteCount===1?"":"s"}</h3><p>Only athletes actually linked to this coach are shown.</p></div><div className="coach-link-box"><strong>{coachConnectionCode||"No Coach code available"}</strong><small>Share this code with athletes. Each athlete must redeem it from their own My Team screen to create a connection.</small></div></div>{athletes.length?<div className="coach-athlete-grid">{athletes.map(a=><article className="card coach-athlete-card" key={a.user_id}><div className="coach-athlete-top"><div className="coach-avatar small">{initials(a.full_name)}</div><div><h3>{a.full_name||"Athlete"}</h3><span>@{a.username||"—"}</span></div><span className="tag">{a.discipline||"Taekwondo"}</span></div><div className="coach-athlete-stats"><div><small>Belt</small><strong>{a.belt||"Not set"}</strong></div><div><small>Weight</small><strong>{a.weight_kg!=null?`${a.weight_kg} kg`:"—"}</strong></div><div><small>Competition category</small><strong>{a.competition_weight_category||"Coach decision pending"}</strong></div></div><div className="inline-actions"><button className="btn" type="button" onClick={()=>setSelectedAthlete(a)}>View details</button><button className="plain" onClick={()=>setTab("approvals")}>Approvals <ChevronRight size={14}/></button></div></article>)}</div>:<div className="empty"><strong>No linked athletes yet</strong><span>Ask the athlete to share their AthleteN account code. You can connect only by redeeming the code they share.</span></div>}</section>}
 {tab==="approvals"&&<><section className="card panel"><div className="panel-head"><div><span className="eyebrow">Academy coach onboarding</span><h3>{coachJoinRequests.filter(x=>x.status==="pending").length} Coach requests pending</h3><p>Academy approval is required before membership and a Coach seat become active.</p></div><Crown/></div>{coachJoinRequests.length?<div className="approval-list">{coachJoinRequests.map(r=><article className="approval-card" key={r.id}><div><span className="tag">Coach {r.status}</span><h3>{r.coach_name||r.coach_username||"Coach account"}</h3><p>{r.coach_username ? "@" + r.coach_username + " · " : ""}Requested {new Date(r.created_at).toLocaleDateString("en-IN")}</p></div>{r.status==="pending"&&isAcademyAdmin?<div className="inline-actions"><button className="btn" disabled={saving} onClick={()=>void reviewCoachJoinRequest(r.id,"rejected")}><XCircle size={15}/> Reject</button><button className="btn primary" disabled={saving} onClick={()=>void reviewCoachJoinRequest(r.id,"approved")}><CheckCircle2 size={15}/> Approve &amp; assign seat</button></div>:<span className="tag">{r.status==="pending"?"Awaiting Academy approval":r.status}</span>}</article>)}</div>:<div className="empty"><strong>No Coach join requests</strong><span>Requests submitted using your Academy code will appear here.</span></div>}</section><section className="card panel"><div className="panel-head"><div><span className="eyebrow">Approval center</span><h3>{pending.length} pending</h3><p>Review belt promotions and competition-weight-category decisions.</p></div><ShieldCheck/></div>{pending.length?<div className="approval-list">{pending.map(r=>{const a=athleteMap.get(r.athlete_user_id);return <article className="approval-card" key={r.id}><div><span className="tag">{r.request_type==="belt_change"?"Belt change":"Weight category"}</span><h3>{a?.full_name||"Athlete"}</h3><p>{r.current_value||"Current value not set"} <ChevronRight size={14}/> <strong>{r.requested_value}</strong></p></div>{r.coach_user_id===userId?<div className="inline-actions"><button className="btn" disabled={saving} onClick={()=>void review(r.id,"rejected")}><XCircle size={15}/> Reject</button><button className="btn primary" disabled={saving} onClick={()=>void review(r.id,"approved")}><CheckCircle2 size={15}/> Approve</button></div>:<span className="tag">Assigned Coach review</span>}</article>})}</div>:<div className="empty"><strong>No pending decisions</strong><span>New athlete approval requests will appear here.</span></div>}</section></>}
 {tab==="academy"&&isAcademyAdmin&&<section className="grid two"><article className="card panel"><span className="eyebrow">Organization</span><h3>{academy?.name||"Academy"}</h3><p>{academy?.city||"Location not set"}{academy?.state?`, ${academy.state}`:""}{academy?.country?`, ${academy.country}`:""}</p><div className="academy-kpis"><span><b>{members.filter(m=>m.role==="athlete").length}</b>Athletes</span><span><b>{members.filter(m=>m.role==="coach").length+members.filter(m=>m.role==="academy_admin").length}</b>Coaches</span><span><b>{includedSeatCount}/2</b>Included seats used</span></div></article><article className="card panel"><span className="eyebrow">Academy upgrade</span><h3>Keep the same coach identity</h3><p>Your individual coach account can become the primary operator when an Academy is created. Existing athlete links remain on the same underlying accounts.</p>{isAcademy?<div className="notice">This coach is already linked to the Academy.</div>:<div className="coach-link-box"><input value={newAcademy} onChange={e=>setNewAcademy(e.target.value)} placeholder="Academy name"/><button className="btn primary" disabled={saving||!newAcademy.trim()||planId!=="academy"} onClick={()=>void createAcademy()}><Plus size={15}/> Create</button>{planId!=="academy"&&<small>Switch to the Academy plan before creating an Academy.</small>}</div>}</article>{profile.role==="academy_admin"&&<article className="card panel"><span className="eyebrow">Athlete assignment</span><h3>Assign athletes to Coaches</h3><p>Only active Academy athletes and approved, active Coaches with an Academy seat can be assigned.</p><label className="coach-link-box"><span>Athlete</span><select value={assignmentAthlete} onChange={e=>setAssignmentAthlete(e.target.value)}><option value="">Select athlete</option>{members.filter(m=>m.role==="athlete"&&m.status==="active").map(m=><option key={m.user_id} value={m.user_id}>{m.profile?.full_name||m.profile?.username||"Athlete"}</option>)}</select></label><label className="coach-link-box"><span>Coach</span><select value={assignmentCoach} onChange={e=>setAssignmentCoach(e.target.value)}><option value="">Select Coach</option>{members.filter(m=>m.role==="coach"&&m.status==="active"&&seats.some(s=>s.coach_user_id===m.user_id&&s.status==="active")).map(m=><option key={m.user_id} value={m.user_id}>{m.profile?.full_name||m.profile?.username||"Coach"}</option>)}</select></label><button className="btn primary" disabled={saving||!assignmentAthlete||!assignmentCoach} onClick={()=>void assignAthleteCoach()}>Assign athlete</button></article>}<article className="card panel"><span className="eyebrow">Coach Management</span><h3>Coach workload</h3><p>Academy-wide athlete links and training responsibilities. Changes to athlete-coach relationships remain subject to the athlete’s connection and consent.</p><div className="academy-kpis">{members.filter(m=>m.role==="coach"&&m.status==="active").map(m=><span key={m.user_id}><b>{links.filter(l=>l.coach_user_id===m.user_id).length}</b>{m.profile?.full_name||m.profile?.username||"Coach"} · athletes</span>)}</div></article></section>}
 {tab==="billing"&&isAcademyAdmin&&<section className="card panel"><div className="panel-head"><div><span className="eyebrow">Coach seats</span><h3>2 included · additional seats are paid</h3><p>The first two coach seats are included with the Academy. Additional seats are ₹349 activation + ₹100/month. No payment is claimed here until a real payment provider is connected.</p></div><Award/></div><div className="seat-grid">{seats.length?seats.map((s,i)=><article className="seat-card card" key={s.id}><span className="pill">{s.seat_type==="included"?"Included":"Paid seat"}</span><strong>Coach seat {i+1}</strong><span>{s.status}</span><small>{s.seat_type==="paid"?`${money(s.activation_fee)} activation · ${money(s.monthly_fee)}/month`:"Included with Academy"}</small></article>):<div className="empty"><strong>No coach seats yet</strong><span>Seats appear after the Academy is created.</span></div>}</div></section>}
 {tab==="operations"&&isAcademyAdmin&&<AcademyManagementSuite profile={profile} setToast={setToast}/> }
 {selectedAthlete&&<div className="coach-detail-backdrop" onClick={()=>setSelectedAthlete(null)}><section className="coach-detail-modal card" role="dialog" aria-modal="true" aria-labelledby="coach-athlete-detail-title" onClick={e=>e.stopPropagation()}><div className="panel-head"><div><span className="eyebrow">Athlete profile · Read only</span><h3 id="coach-athlete-detail-title">{selectedAthlete.full_name||"Athlete"}</h3><p>Profile information shared with your coaching account.</p></div><button type="button" className="plain" aria-label="Close athlete details" onClick={()=>setSelectedAthlete(null)}><XCircle size={18}/></button></div><div className="coach-detail-grid"><div><small>Username</small><strong>{selectedAthlete.username?`@${selectedAthlete.username}`:"Not set"}</strong></div><div><small>Discipline</small><strong>{selectedAthlete.discipline||"Taekwondo"}</strong></div><div><small>Current belt</small><strong>{selectedAthlete.belt||"Not set"}</strong></div><div><small>Current weight</small><strong>{selectedAthlete.weight_kg!=null?`${selectedAthlete.weight_kg} kg`:"Not recorded"}</strong></div><div><small>Competition category</small><strong>{selectedAthlete.competition_weight_category||"Coach decision pending"}</strong></div><div><small>Academy</small><strong>{selectedAthlete.academy_id?"Academy linked":"Individual connection"}</strong></div></div><p className="coach-detail-note">This view is read-only. Belt and competition-category changes must be submitted and reviewed through the athlete approval workflow.</p><div className="coach-detail-actions"><button type="button" className="btn primary" onClick={()=>{setSelectedAthlete(null);setTab("approvals");}}>Open approvals</button><button type="button" className="btn" onClick={()=>setSelectedAthlete(null)}>Close</button></div></section></div>}
 </section>;
}
