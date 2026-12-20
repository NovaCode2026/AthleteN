// @ts-nocheck
import { addDaysToDateIso, formatDateDmy, getIndiaDateIso } from "../../lib/format-date.mjs";
import { useEffect, useState } from 'react';
import { DeviceEventEmitter } from 'react-native';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { useRouter } from 'expo-router';
import { ActivityIndicator, Modal, Pressable, ScrollView, Text, TextInput, View } from 'react-native';
import { Icon as AppIcon } from '@/components/mobile-ui';
import { Screen, Card, Button, Field, c, RefreshButton } from '@/components/mobile-ui';
import { useAuth } from '@/context/AuthContext';
import { supabase } from '@/lib/supabase';
import { getAiLimit } from '@/lib/entitlements';
import PlanSection from '@/components/plan-section';
import { ACADEMY_NAV_KEY, ACADEMY_NAV_DEFAULT, ACADEMY_NAV_AVAILABLE } from '@/lib/academy-navigation';
import { DateField } from '@/components/date-field';

type Tab='Dashboard'|'People'|'Coaches'|'Training'|'Attendance'|'Events'|'Calendar'|'Intelligence'|'Achievements'|'Approvals'|'Communication'|'Documents'|'Finance';
type Member={user_id:string;role:string;status:string;full_name?:string|null;belt?:string|null;discipline?:string|null;username?:string|null;weight_kg?:number|null;competition_weight_category?:string|null;[key:string]:any};
type Session={id:string;group_id:string;session_date:string;start_time:string;title:string;status:string;locked?:boolean;duration_minutes?:number|null;timing_change_reason?:string|null;timing_changed_at?:string|null;timing_original_session_date?:string|null;timing_original_start_time?:string|null;venue?:string|null};
type Event={id:string;user_id?:string;name:string;starts_at:string;location?:string|null;status?:string|null;result?:string|null;coach_user_id?:string|null;discipline?:string|null;verification_status?:string|null};

const academyIconMap:any={athletes:'people',coaches:'coach',training:'training',events:'event',people:'people',finance:'finance',calendar:'calendar',ai:'ai',settings:'settings',code:'searchCircle',refresh:'refresh',chevron:'arrow',documents:'file-document-outline',message:'message',bell:'bell',shield:'shield',medal:'medal'};
function Icon({name,size=20,color=c.accentBright}:{name:string;size?:number;color?:string}){return <AppIcon name={academyIconMap[name]||name} size={size} color={color}/>} 


function LineGraph({values,labels,suffix='' }:{values:number[];labels:string[];suffix?:string}){
 const [width,setWidth]=useState(0);
 const max=Math.max(1,...values); const min=Math.min(...values); const range=Math.max(1,max-min);
 const points=values.map((v,i)=>({x:values.length>1?(i/(values.length-1))*Math.max(0,width-12):width/2,y:8+((max-v)/range)*84}));
 return <View onLayout={e=>setWidth(e.nativeEvent.layout.width)} style={{height:126,position:'relative',marginTop:8}}>
  {width>0?points.slice(0,-1).map((p,i)=>{const n=points[i+1];const dx=n.x-p.x,dy=n.y-p.y;const len=Math.sqrt(dx*dx+dy*dy);const angle=Math.atan2(dy,dx)+'rad';return <View key={i} style={{position:'absolute',left:p.x+6,top:p.y,width:len,height:2,borderRadius:2,backgroundColor:c.accent,transform:[{rotate:angle}],transformOrigin:'left center'}}/>}):null}
  {points.map((p,i)=><View key={'p'+i} style={{position:'absolute',left:p.x,top:p.y-3,width:8,height:8,borderRadius:4,backgroundColor:c.accent,borderWidth:2,borderColor:c.background}}><View style={{position:'absolute',left:-12,top:-20,width:34}}><Text style={{color:c.muted,fontSize:7,textAlign:'center'}}>{Math.round(values[i])}{suffix}</Text></View></View>)}
  <View style={{position:'absolute',left:0,right:0,bottom:0,flexDirection:'row',justifyContent:'space-between'}}>{labels.map((label,i)=><Text key={i} style={{color:c.muted,fontSize:7}}>{label}</Text>)}</View>
 </View>;
}

function Stat({icon,label,value,sub,accent=c.accent,onPress}:{icon:string;label:string;value:string|number;sub:string;accent?:string;onPress?:()=>void}){
 const content=<Card style={{flex:1,minWidth:0,padding:14}}>
  <View style={{flexDirection:'row',alignItems:'center',gap:10}}>
   <View style={{width:40,height:40,borderRadius:13,backgroundColor:accent+'20',alignItems:'center',justifyContent:'center'}}><Icon name={icon} color={accent} size={21}/></View>
   <View style={{flex:1,minWidth:0}}><Text numberOfLines={1} adjustsFontSizeToFit style={{color:c.muted,fontSize:8,fontWeight:'900',letterSpacing:.5}}>{label.toUpperCase()}</Text><Text style={{color:c.text,fontSize:23,fontWeight:'900',marginTop:2}}>{value}</Text></View>
  </View>
  <Text style={{color:c.accentBright,fontSize:8,fontWeight:'800',marginTop:9}}>{sub}</Text>
 </Card>;
 return onPress?<Pressable onPress={onPress} style={({pressed})=>({flex:1,opacity:pressed?.72:1})}>{content}</Pressable>:content;
}

export default function Academy(){
 const {session,profile,syncVersion}=useAuth();
 const isAcademyRole = profile?.role === 'academy_admin' || profile?.role === 'academy';
 const [tab,setTab]=useState<Tab>('Dashboard');
 const router=useRouter();
 const [navOrder,setNavOrder]=useState<string[]>([...ACADEMY_NAV_DEFAULT]);
 const [academy,setAcademy]=useState<any>(null);
 const [members,setMembers]=useState<Member[]>([]); const [expandedMember,setExpandedMember]=useState<string|null>(null);
 const [sessions,setSessions]=useState<Session[]>([]); const [academySessionRows,setAcademySessionRows]=useState<Session[]>([]); const [activeGroupCount,setActiveGroupCount]=useState(0);
 const [groupRows,setGroupRows]=useState<any[]>([]);
 const [attendanceRows,setAttendanceRows]=useState<any[]>([]);
 const [events,setEvents]=useState<Event[]>([]);
 const [academyApprovals,setAcademyApprovals]=useState<any[]>([]);
 const [coachLinks,setCoachLinks]=useState<any[]>([]);
 const [coachSeats,setCoachSeats]=useState<any[]>([]);
 const [trainingLogs,setTrainingLogs]=useState<any[]>([]);
 const [medalRows,setMedalRows]=useState<any[]>([]);
 const [certificateRows,setCertificateRows]=useState<any[]>([]);
 const [documentRows,setDocumentRows]=useState<any[]>([]);
 const [calendarRows,setCalendarRows]=useState<any[]>([]);
 const [attendance,setAttendance]=useState<number[]>(Array(7).fill(0));
 const [savedCode,setSavedCode]=useState('');
 const [code,setCode]=useState('');
 const [eventName,setEventName]=useState(''); const [eventDate,setEventDate]=useState(''); const [eventLocation,setEventLocation]=useState(''); const [eventAthlete,setEventAthlete]=useState(''); const [eventCoach,setEventCoach]=useState('');
 const [financeAccount,setFinanceAccount]=useState<any>(null); const [financeTx,setFinanceTx]=useState<any[]>([]);
 const [groupName,setGroupName]=useState(''); const [groupFocus,setGroupFocus]=useState(''); const [groupCoach,setGroupCoach]=useState(''); const [groupCoachPickerOpen,setGroupCoachPickerOpen]=useState(false); const [groupCoachSearch,setGroupCoachSearch]=useState(''); const [groupAthleteIds,setGroupAthleteIds]=useState<string[]>([]); const [groupAthletePickerOpen,setGroupAthletePickerOpen]=useState(false); const [groupAthleteSearch,setGroupAthleteSearch]=useState(''); const [groupDays,setGroupDays]=useState<string[]>(['mon','wed','fri']); const [groupHour,setGroupHour]=useState('05'); const [groupMinute,setGroupMinute]=useState('00'); const [groupPeriod,setGroupPeriod]=useState<'AM'|'PM'>('PM'); const [groupTimePicker,setGroupTimePicker]=useState<null|'hour'|'minute'>(null); const [groupDuration,setGroupDuration]=useState('90'); const [timingSession,setTimingSession]=useState<Session|null>(null); const [temporarySessionDate,setTemporarySessionDate]=useState(''); const [temporarySessionTime,setTemporarySessionTime]=useState(''); const [temporarySessionReason,setTemporarySessionReason]=useState(''); const [attendanceSession,setAttendanceSession]=useState<Session|null>(null); const [attendanceAthletes,setAttendanceAthletes]=useState<any[]>([]); const [attendanceStatus,setAttendanceStatus]=useState<Record<string,string>>({}); const [attendanceBusy,setAttendanceBusy]=useState(false); const [financeType,setFinanceType]=useState<'income'|'expense'>('income'); const [financeAmount,setFinanceAmount]=useState(''); const [financeCategory,setFinanceCategory]=useState('Training fees'); const [financeDescription,setFinanceDescription]=useState('');
 const [busy,setBusy]=useState(false);
 const [refreshing,setRefreshing]=useState(false);
 const [aiQuestion,setAiQuestion]=useState('');
 const [aiAnswer,setAiAnswer]=useState('');
 const [aiBusy,setAiBusy]=useState(false);
 const [aiOpen,setAiOpen]=useState(false);
 const [aiUsed,setAiUsed]=useState(0);
 const [aiLimit,setAiLimit]=useState(1000);
 const [dataError,setDataError]=useState('');

 const load=async()=>{
  if(!profile?.academy_id)return;
  const today=getIndiaDateIso();
  const start=addDaysToDateIso(today, -6) || today;

  setDataError('');
  const [a,m,cc,usage]=await Promise.all([
   supabase.from('academies').select('id,name,city,state,country,status').eq('id',profile.academy_id).maybeSingle(),
   supabase.from('academy_memberships').select('*').eq('academy_id',profile.academy_id).order('created_at',{ascending:false}),
   supabase.rpc('get_my_connection_code'),
   supabase.from('subscription_usage').select('ai_requests_used,ai_requests_limit').eq('user_id',session?.user?.id||'').eq('usage_month',`${today.slice(0,7)}-01`).maybeSingle()
  ]);
  if(a.error||m.error){setDataError(a.error?.message||m.error?.message||'Could not load academy data.');}
  setAcademy(a.data);
  setSavedCode(cc.data?.code||'');
  const fallbackLimit=getAiLimit((profile as any)?.plan_id || (profile as any)?.plan || 'academy');
  setAiUsed(Number(usage.data?.ai_requests_used||0));
  setAiLimit(Number(usage.data?.ai_requests_limit||fallbackLimit));
  const base=(m.data||[]) as any[];
  const ids=base.map(x=>x.user_id);
  if(ids.length){
   const p=await supabase.from('profiles').select('*').in('user_id',ids);
   const map=new Map((p.data||[]).map((x:any)=>[x.user_id,x]));
   setMembers(base.map(x=>({...x,...(map.get(x.user_id)||{})})));
  }else setMembers([]);
  const fa=await supabase.from('finance_accounts').select('id,name,currency').eq('academy_id',profile.academy_id).eq('owner_type','academy').maybeSingle();
  if(fa.data){setFinanceAccount(fa.data); const tx=await supabase.from('finance_transactions').select('id,type,amount,category,description,transaction_date').eq('account_id',fa.data.id).order('transaction_date',{ascending:false}).limit(100); setFinanceTx(tx.data||[]);} else {setFinanceAccount(null);setFinanceTx([]);}

  const activeAthleteIds=base.filter(x=>x.role==='athlete'&&x.status==='active').map(x=>x.user_id);
  const coachIds=base.filter(x=>x.role==='coach'&&x.status==='active').map(x=>x.user_id);
  const cutoff=addDaysToDateIso(today, -90) || today;
  const [eventResult,groupResult,linkResult,approvalResult,seatResult,trainingResult,medalResult,certificateResult,documentResult,calendarResult]=await Promise.all([
   activeAthleteIds.length?supabase.from('tournaments').select('id,user_id,name,starts_at,location,status,result,coach_user_id,discipline,verification_status').in('user_id',activeAthleteIds).gte('starts_at',cutoff).order('starts_at',{ascending:false}).limit(100):Promise.resolve({data:[],error:null}),
   supabase.from('training_groups').select('id,name,academy_id,focus_area,coach_user_id,conversation_id,active,recurrence_days,start_time,duration_minutes,default_venue').eq('academy_id',profile.academy_id).eq('active',true).order('name'),
   coachIds.length&&activeAthleteIds.length?supabase.from('coach_athlete_links').select('id,coach_user_id,athlete_user_id,academy_id,status,created_at').in('coach_user_id',coachIds).in('athlete_user_id',activeAthleteIds).eq('status','active'):Promise.resolve({data:[],error:null}),
   supabase.from('coach_approval_requests').select('id,athlete_user_id,coach_user_id,academy_id,request_type,current_value,requested_value,athlete_weight_kg,notes,status,created_at,reviewed_at').eq('academy_id',profile.academy_id).order('created_at',{ascending:false}).limit(100),
   supabase.from('academy_coach_seats').select('coach_user_id,seat_type,status,activation_fee,monthly_fee').eq('academy_id',profile.academy_id).order('created_at'),
   activeAthleteIds.length?supabase.from('training_sessions').select('id,user_id,title,session_date,minutes,intensity').in('user_id',activeAthleteIds).gte('session_date',cutoff).order('session_date',{ascending:false}).limit(400):Promise.resolve({data:[],error:null}),
   activeAthleteIds.length?supabase.from('medals').select('id,user_id,event_name,medal_type,category,awarded_at,result_notes,sport,discipline,verification_status').in('user_id',activeAthleteIds).order('awarded_at',{ascending:false}).limit(200):Promise.resolve({data:[],error:null}),
   activeAthleteIds.length?supabase.from('certificates').select('id,user_id,title,issued_by,issued_at,verification_status').in('user_id',activeAthleteIds).order('issued_at',{ascending:false}).limit(200):Promise.resolve({data:[],error:null}),
   activeAthleteIds.length?supabase.from('documents').select('id,user_id,title,document_type,expires_at,created_at').in('user_id',activeAthleteIds).order('created_at',{ascending:false}).limit(250):Promise.resolve({data:[],error:null}),
   activeAthleteIds.length?supabase.from('calendar_events').select('id,user_id,title,event_type,event_date,reminder_at,notes').in('user_id',activeAthleteIds).gte('event_date',cutoff).order('event_date').limit(250):Promise.resolve({data:[],error:null})
  ]);
  setEvents((eventResult.data||[]) as Event[]);
  setGroupRows(groupResult.data||[]);
  setActiveGroupCount((groupResult.data||[]).length);
  setCoachLinks(linkResult.data||[]);
  setAcademyApprovals(approvalResult.data||[]);
  setCoachSeats(seatResult.data||[]);
  setTrainingLogs(trainingResult.data||[]);
  setMedalRows(medalResult.data||[]);
  setCertificateRows(certificateResult.data||[]);
  setDocumentRows(documentResult.data||[]);
  setCalendarRows(calendarResult.data||[]);

  const groupIds=(groupResult.data||[]).map((x:any)=>x.id);
  if(groupIds.length){
   const sessionResult=await supabase.from('training_group_sessions').select('id,group_id,session_date,start_time,title,status,venue,training_type,notes,locked,duration_minutes,timing_change_reason,timing_changed_at,timing_original_session_date,timing_original_start_time').in('group_id',groupIds).gte('session_date',cutoff).order('session_date',{ascending:false}).limit(400);
   const allSessions=sessionResult.data||[];
   const attendanceResult=allSessions.length?await supabase.from('training_group_attendance').select('session_id,athlete_user_id,status,marked_at,note').in('session_id',allSessions.map((x:any)=>x.id)):({data:[],error:null} as any);
   const sessionById=new Map(allSessions.map((x:any)=>[x.id,x]));
   setAttendanceRows((attendanceResult.data||[]).map((row:any)=>({...row,group_id:sessionById.get(row.session_id)?.group_id,session_date:sessionById.get(row.session_id)?.session_date,session_title:sessionById.get(row.session_id)?.title})));
   setAcademySessionRows(allSessions.filter((x:any)=>x.status!=='cancelled') as Session[]);
   setSessions(allSessions.filter((x:any)=>x.session_date>=today&&x.status!=='cancelled').sort((x:any,y:any)=>String(x.session_date).localeCompare(String(y.session_date))).slice(0,40) as Session[]);
   const lastSeven=allSessions.filter((x:any)=>x.session_date>=start&&x.session_date<=today);
   const marks=attendanceResult.data||[];
   setAttendance(Array.from({length:7},(_,i)=>{const day=addDaysToDateIso(today, i-6) || today;const sessionIds=new Set(lastSeven.filter((x:any)=>x.session_date===day).map((x:any)=>x.id));return marks.filter((x:any)=>sessionIds.has(x.session_id)&&['present','late'].includes(x.status)).length}));
  }else{
   setSessions([]);setAcademySessionRows([]);setActiveGroupCount(0);setGroupRows([]);setAttendanceRows([]);setAttendance(Array(7).fill(0));
  }
 };

 useEffect(()=>{const subscription=DeviceEventEmitter.addListener('athleten-academy-navigation-updated',(ids:string[])=>{if(Array.isArray(ids))setNavOrder(ids.filter(id=>ACADEMY_NAV_AVAILABLE.some(item=>item.id===id)).slice(0,6));});return()=>subscription.remove();},[]);
 useEffect(()=>{void (async()=>{try{const raw=await AsyncStorage.getItem(ACADEMY_NAV_KEY);if(raw){const p=JSON.parse(raw);if(Array.isArray(p)){const valid=p.filter((x:string)=>ACADEMY_NAV_AVAILABLE.some(a=>a.id===x));const legacySecondary=valid.filter((x:string)=>x==='Finance'||x==='AI');const priority=valid.filter((x:string)=>x!=='Finance'&&x!=='AI');setNavOrder([...priority,...ACADEMY_NAV_DEFAULT.filter(x=>!priority.includes(x)),...legacySecondary].slice(0,6));}}}catch{}})()},[]);
 useEffect(()=>{void load()},[profile?.academy_id,syncVersion]);
 const refresh=async()=>{setRefreshing(true);try{await load()}finally{setRefreshing(false)}};
 useEffect(()=>{
  if(profile && !isAcademyRole){
   router.replace(profile.role === 'coach' ? '/coach' : profile.role === 'admin' || profile.role === 'super_admin' || profile.role === 'support_admin' ? '/admin' : '/(tabs)');
  }
 },[profile,isAcademyRole,router]);

 const athletes=members.filter(x=>x.role==='athlete'&&x.status==='active').length;
 const coaches=members.filter(x=>x.role==='coach'&&x.status==='active').length;
 const activeGroups=activeGroupCount;
 const maxAttendance=Math.max(1,...attendance);
 const avgAttendance=athletes?Math.min(100,Math.round((attendance.reduce((a,b)=>a+b,0)/(7*athletes))*100)):0;

 async function saveCode(){
  const value=code.trim().toUpperCase(); if(!value)return;
  setBusy(true); const {data,error}=await supabase.rpc('set_connection_code',{p_code:value}); setBusy(false);
  if(error){alert(error.message);return} setSavedCode(String(data?.code||value));setCode('');
 }
 async function setMemberStatus(userId:string,status:'active'|'suspended'){
  const target=members.find(member=>member.user_id===userId);
  if(!target||target.role==='academy_admin'||userId===session?.user?.id)return;
  setBusy(true);
  const {error}=await supabase.from('academy_memberships').update({status,updated_at:new Date().toISOString()}).eq('academy_id',profile?.academy_id).eq('user_id',userId).eq('role',target.role);
  setBusy(false);
  if(error){alert(error.message);return}
  await load();
 }

 async function createTrainingGroup(){
  const name=groupName.trim();
  const coach=groupCoach?members.find(m=>m.user_id===groupCoach&&m.role==='coach'&&m.status==='active'):null;
  if(!name)return alert('Enter a group name.');
  if(groupCoach&&!coach)return alert('The selected Coach is no longer an active academy member.');
  if(!groupDays.length)return alert('Select at least one training day.');
  const duration=Number(groupDuration);
  if(!Number.isInteger(duration)||duration<15||duration>360)return alert('Duration must be between 15 and 360 minutes.');
  const hour24=(Number(groupHour)%12)+(groupPeriod==='PM'?12:0);
  const startTime=`${String(hour24).padStart(2,'0')}:${groupMinute}:00`;
  const validAthletes=groupAthleteIds.filter(id=>members.some(m=>m.user_id===id&&m.role==='athlete'&&m.status==='active'));
  if(validAthletes.length!==groupAthleteIds.length)return alert('One or more selected athletes are no longer active academy members.');
  setBusy(true);
  const {error}=await supabase.rpc('academy_create_training_group',{p_name:name,p_focus:groupFocus.trim(),p_recurrence_days:groupDays,p_start_time:startTime,p_duration_minutes:duration,p_coach_user_id:coach?.user_id||null,p_athlete_ids:validAthletes});
  setBusy(false);
  if(error){
    const message=String(error.message||'');
    if(/Coach account approval|account approval/i.test(message))alert('Coach approval required. The selected Coach must complete the required age/guardian approval before the Academy can publish a training schedule for them. This protection cannot be skipped.');
    else if(/active member of this academy|active Academy Coach/i.test(message))alert('The selected Coach does not currently have an active Coach membership/seat in this Academy. Activate the Coach membership first.');
    else alert(message);
    return;
   }
  setGroupName('');setGroupFocus('');setGroupCoach('');setGroupAthleteIds([]);setGroupDays(['mon','wed','fri']);
  await load();
 }
 async function assignTrainingGroupCoach(groupId:string,coachUserId:string|null){
  setBusy(true);
  const {error}=await supabase.rpc('academy_assign_training_group_coach',{p_group_id:groupId,p_coach_user_id:coachUserId});
  setBusy(false);
  if(error){alert(error.message);return;}
  await load();
 }

 function beginTemporaryTimingChange(s:Session){
  if(s.status!=='scheduled'||s.locked)return alert('Only unlocked scheduled sessions can be changed.');
  setTimingSession(s);
  setTemporarySessionDate(s.session_date);
  setTemporarySessionTime(String(s.start_time||'').slice(0,5));
  setTemporarySessionReason('');
 }
 async function saveTemporaryTimingChange(){
  if(!timingSession)return;
  if(!/^\d{4}-\d{2}-\d{2}$/.test(temporarySessionDate))return alert('Choose a valid session date.');
  if(!/^([01]\d|2[0-3]):[0-5]\d$/.test(temporarySessionTime))return alert('Enter a valid time in 24-hour format, such as 17:30.');
  setBusy(true);
  const {error}=await supabase.rpc('academy_update_training_group_session_timing',{
   p_session_id:timingSession.id,
   p_session_date:temporarySessionDate,
   p_start_time:temporarySessionTime+':00',
   p_reason:temporarySessionReason.trim()||null
  });
  setBusy(false);
  if(error){alert(error.message);return;}
  setTimingSession(null);
  await load();
  alert('Temporary timing saved. A notification has been queued for the affected athletes and Academy/Coach staff. The weekly group schedule is unchanged.');
 }
 async function restoreTemporaryTimingChange(s:Session){
  if(!s.timing_changed_at)return;
  setBusy(true);
  const {error}=await supabase.rpc('academy_restore_training_group_session_timing',{p_session_id:s.id});
  setBusy(false);
  if(error){alert(error.message);return;}
  await load();
  alert('Original session timing restored. Affected athletes and Academy/Coach staff have been notified.');
 }
 async function openAcademyAttendance(s:Session){
  setAttendanceBusy(true);
  try{
   const [memberResult,attendanceResult]=await Promise.all([
    supabase.from('training_group_members').select('athlete_user_id').eq('group_id',s.group_id).eq('status','active'),
    supabase.from('training_group_attendance').select('athlete_user_id,status').eq('session_id',s.id)
   ]);
   if(memberResult.error||attendanceResult.error)throw memberResult.error||attendanceResult.error;
   const roster=(memberResult.data||[]).map((row:any)=>members.find((m:any)=>m.user_id===row.athlete_user_id)||{user_id:row.athlete_user_id,role:'athlete'});
   const statusMap:Record<string,string>={};
   for(const row of attendanceResult.data||[])statusMap[row.athlete_user_id]=row.status;
   setAttendanceAthletes(roster);
   setAttendanceStatus(statusMap);
   setAttendanceSession(s);
  }catch(error){
   alert(error instanceof Error?error.message:'Could not load session attendance. Refresh and try again.');
  }finally{
   setAttendanceBusy(false);
  }
 }
 async function setAcademyAttendanceStatus(athleteId:string,status:'present'|'late'|'absent'|'excused'){
  const selected=attendanceSession;
  if(!selected||selected.locked||selected.status==='completed'||selected.status==='cancelled')return;
  if(selected.session_date>getIndiaDateIso())return alert('Attendance can be recorded on or after the training date.');
  setAttendanceBusy(true);
  try{
   const {error}=await supabase.from('training_group_attendance').upsert({
    session_id:selected.id,athlete_user_id:athleteId,status,updated_at:new Date().toISOString()
   },{onConflict:'session_id,athlete_user_id'});
   if(error)throw error;
   setAttendanceStatus(v=>({...v,[athleteId]:status}));
   await load();
  }catch(error){
   alert(error instanceof Error?error.message:'Attendance could not be saved. Refresh and try again.');
  }finally{
   setAttendanceBusy(false);
  }
 }
 async function completeAcademyAttendance(){
  if(!attendanceSession)return;
  if(attendanceSession.session_date>getIndiaDateIso())return alert('A future session cannot be completed.');
  if(!attendanceAthletes.length)return alert('Add at least one active athlete to this training group before completing the session.');
  if(!attendanceAthletes.every((athlete:any)=>['present','late','absent','excused'].includes(attendanceStatus[athlete.user_id])))
   return alert('Mark every active athlete present, late, absent or excused before completing the session.');
  setAttendanceBusy(true);
  try{
   const {error}=await supabase.rpc('academy_complete_training_group_session',{p_session_id:attendanceSession.id});
   if(error)throw error;
   setAttendanceSession(null);
   await load();
   alert('Session completed. Present and late athletes have been synced to Training History.');
  }catch(error){
   alert(error instanceof Error?error.message:'The session could not be completed. Refresh and try again.');
  }finally{
   setAttendanceBusy(false);
  }
 }
 async function reviewAcademyApproval(requestId:string,status:'approved'|'rejected'){
  const request=academyApprovals.find((x:any)=>x.id===requestId);
  if(!request||request.coach_user_id!==session?.user?.id){alert('Only the assigned Coach can review this request.');return;}
  setBusy(true);
  const {error}=await supabase.rpc('review_coach_approval',{p_request_id:requestId,p_status:status,p_notes:null});
  setBusy(false);
  if(error){alert(error.message);return;}
  await load();
 }

 async function createFinanceAccount(){
  if(financeAccount||!profile?.academy_id)return; setBusy(true); const {data,error}=await supabase.from('finance_accounts').insert({owner_user_id:session?.user?.id,academy_id:profile.academy_id,owner_type:'academy',name:(academy?.name||'AthleteN Academy')+' Finance',currency:'INR'}).select('id,name,currency').single(); setBusy(false); if(error){alert(error.message);return} setFinanceAccount(data); setFinanceTx([]);
 }
 async function addFinanceTransaction(){
  if(!financeAccount)return; const amount=Number(financeAmount); if(!Number.isFinite(amount)||amount<=0||!financeCategory.trim())return alert('Enter a valid amount and category.'); setBusy(true); const {error}=await supabase.from('finance_transactions').insert({account_id:financeAccount.id,user_id:session?.user?.id,type:financeType,amount,category:financeCategory.trim(),description:financeDescription.trim()||null}); setBusy(false); if(error){alert(error.message);return} setFinanceAmount('');setFinanceDescription(''); await load();
 }
 async function createEvent(){
  if(!eventName.trim()||!eventDate.trim()||!eventAthlete.trim())return alert('Enter competition name, date and athlete account code/username.');
  const athlete=members.find(m=>m.status==='active'&&(m.user_id===eventAthlete.trim()||m.username?.toLowerCase()===eventAthlete.trim().toLowerCase()||m.full_name?.toLowerCase()===eventAthlete.trim().toLowerCase())); if(!athlete||athlete.role!=='athlete')return alert('Choose an active academy athlete.');
  const coach=eventCoach.trim()?members.find(m=>m.role==='coach'&&(m.user_id===eventCoach.trim()||m.username?.toLowerCase()===eventCoach.trim().toLowerCase()||m.full_name?.toLowerCase()===eventCoach.trim().toLowerCase())):undefined; if(eventCoach.trim()&&!coach)return alert('Choose an active academy coach.');
  if(!/^\d{4}-\d{2}-\d{2}$/.test(eventDate.trim()))return alert('Select a valid date.');
  setBusy(true); const {error}=await supabase.rpc('academy_create_tournament',{p_name:eventName.trim(),p_starts_at:eventDate.trim(),p_location:eventLocation.trim(),p_athlete_user_id:athlete.user_id,p_discipline:athlete.discipline||null,p_coach_user_id:coach?.user_id||null}); setBusy(false); if(error){alert(error.message);return} setEventName('');setEventDate('');setEventLocation('');setEventAthlete('');setEventCoach('');await load();
 }
 async function askAI(prompt?:string){
  const q=(prompt||aiQuestion).trim();if(!q||!session)return;
  if(aiUsed>=aiLimit){setAiAnswer('You have reached this month’s Academy AI limit. Your allowance resets at the start of next month.');setAiOpen(true);return;}
  setAiBusy(true);setAiAnswer('');
  const {data:reservation,error:reserveError}=await supabase.rpc('reserve_ai_usage',{p_user_id:session.user.id,p_plan_id:(profile as any)?.plan_id || (profile as any)?.plan || 'academy',p_topic:'Academy AI',p_monthly_limit:aiLimit});
  if(reserveError||!reservation){setAiBusy(false);setAiAnswer('AI limit reached or your Academy AI entitlement is not active.');setAiOpen(true);return;}
  setAiUsed(v=>v+1);setAiOpen(true);
  const context='Academy: '+(academy?.name||'AthleteN Academy')+'; active athletes: '+athletes+'; active coaches: '+coaches+'; active training groups: '+activeGroups+'; recent and upcoming competitions: '+events.length+'; training logs in the last 90 days: '+trainingLogs.length+'; recorded training hours: '+Math.round(totalTrainingMinutes/60*10)/10+'; academy attendance rate: '+academyAttendanceRate+'%; recorded medals: '+medalRows.length+'; certificates: '+certificateRows.length+'; linked coach-athlete relationships: '+coachLinks.length+'.';
  try{
   const response=await fetch('https://athleten.netlify.app/.netlify/functions/ai-coach',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+session.access_token},body:JSON.stringify({topic:'Performance Reports',prompt:context+'\nAcademy admin question: '+q})});
   const data=await response.json().catch(()=>({}));
   setAiAnswer(response.ok?String(data.answer||'No response returned.'):String(data.error||'AI Coach is unavailable right now.'));
  }catch(e){ await supabase.rpc('cancel_ai_usage',{p_usage_id:reservation,p_user_id:session.user.id}); setAiUsed(v=>Math.max(0,v-1)); setAiAnswer('AI Coach connection failed. Your AI message was returned. Please try again.'); }
  setAiBusy(false);setAiQuestion('');
 }

 const quick=(next:Tab)=>setTab(next);
 const activeAthletes=members.filter((m:any)=>m.role==='athlete'&&m.status==='active');
 const activeCoaches=members.filter((m:any)=>m.role==='coach'&&m.status==='active');
 const pendingAcademyApprovals=academyApprovals.filter((r:any)=>r.status==='pending');
 const markedAttendance=attendanceRows.filter((r:any)=>['present','late','absent','excused'].includes(r.status));
 const presentAttendance=markedAttendance.filter((r:any)=>r.status==='present'||r.status==='late');
 const academyAttendanceRate=markedAttendance.length?Math.round(presentAttendance.length/markedAttendance.length*100):0;
 const totalTrainingMinutes=trainingLogs.reduce((n:number,x:any)=>n+Number(x.minutes||0),0);
 const athleteName=(id:string)=>members.find((m:any)=>m.user_id===id)?.full_name||members.find((m:any)=>m.user_id===id)?.username||'Athlete';
 const coachName=(id:string)=>members.find((m:any)=>m.user_id===id)?.full_name||members.find((m:any)=>m.user_id===id)?.username||'Coach';
 const recentCalendar=[
  ...sessions.map((x:any)=>({...x,calendarKind:'Training'})),
  ...events.map((x:any)=>({...x,calendarKind:'Competition',session_date:String(x.starts_at||'').slice(0,10),start_time:''})),
  ...calendarRows.map((x:any)=>({...x,calendarKind:'Athlete calendar',session_date:String(x.event_date||'').slice(0,10),start_time:''}))
 ].filter((x:any)=>x.session_date).sort((a:any,b:any)=>String(a.session_date).localeCompare(String(b.session_date)));
 const upcomingCompetitionCount=events.filter((x:any)=>getIndiaDateIso(x.starts_at)>=getIndiaDateIso()).length;
 const financeIncome=financeTx.filter((x:any)=>x.type==='income').reduce((n:number,x:any)=>n+Number(x.amount||0),0);
 const financeExpense=financeTx.filter((x:any)=>x.type==='expense').reduce((n:number,x:any)=>n+Number(x.amount||0),0);
 const financeBalance=financeIncome-financeExpense;
 const remaining=Math.max(0,aiLimit-aiUsed);
 const aiPanel=<View style={{gap:11}}>
  <View style={{flexDirection:'row',alignItems:'center',justifyContent:'space-between'}}><View><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1.2}}>ATHLETEN AI</Text><Text style={{color:c.text,fontSize:20,fontWeight:'900',marginTop:3}}>Academy AI</Text></View><Pressable onPress={()=>setAiOpen(false)} style={{width:36,height:36,borderRadius:12,backgroundColor:c.surface,alignItems:'center',justifyContent:'center'}}><Text style={{color:c.muted,fontSize:20}}>×</Text></Pressable></View>
  <View style={{backgroundColor:c.accentSoft,borderWidth:1,borderColor:c.accentDeep,borderRadius:14,padding:12}}><Text style={{color:c.accentBright,fontSize:10,fontWeight:'900'}}>{remaining.toLocaleString('en-IN')} / {aiLimit.toLocaleString('en-IN')} AI messages remaining</Text><View style={{height:6,borderRadius:4,backgroundColor:c.background,marginTop:8,overflow:'hidden'}}><View style={{height:6,width:((aiLimit?Math.min(100,(aiUsed/aiLimit)*100):100)+'%') as any,backgroundColor:c.accent}}/></View><Text style={{color:c.muted,fontSize:8,marginTop:6}}>Usage is enforced by the server for your Academy plan.</Text></View>
  <Text style={{color:c.muted,fontSize:10,lineHeight:16}}>Ask about athletes, coaches, training, attendance, competitions, or academy operations.</Text>
  <View style={{flexDirection:'row',gap:7}}>{['Academy status?','Attendance trend?','Competition prep?'].map(x=><Pressable key={x} onPress={()=>void askAI(x)} style={{flex:1,backgroundColor:c.surface,borderWidth:1,borderColor:c.border,borderRadius:11,padding:9}}><Text style={{color:c.text,fontSize:8,fontWeight:'800'}}>{x}</Text></Pressable>)}</View>
  <View style={{backgroundColor:c.background,borderWidth:1,borderColor:c.border,borderRadius:13,flexDirection:'row',alignItems:'center'}}><TextInput value={aiQuestion} onChangeText={setAiQuestion} onSubmitEditing={()=>void askAI()} placeholder="Ask AthleteN AI…" placeholderTextColor={c.muted} style={{flex:1,color:c.text,paddingHorizontal:12,paddingVertical:12,fontSize:11}}/><Pressable onPress={()=>void askAI()} disabled={aiBusy||remaining<=0} style={{width:45,height:42,marginRight:4,borderRadius:10,backgroundColor:remaining>0?c.accent:c.border,alignItems:'center',justifyContent:'center'}}>{aiBusy?<ActivityIndicator color="#fff"/>:<Icon name="chevron" size={18} color="#fff"/>}</Pressable></View>
  {aiAnswer?<View style={{backgroundColor:c.surface,borderWidth:1,borderColor:c.border,borderRadius:13,padding:12}}><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1}}>ATHLETEN AI</Text><Text style={{color:c.text,fontSize:10,lineHeight:17,marginTop:5}}>{aiAnswer}</Text></View>:null}
 </View>;
 const bottomBar=<View style={{position:'absolute',left:10,right:10,bottom:10,backgroundColor:'#0B1019',borderWidth:1,borderColor:c.borderStrong,borderRadius:22,padding:7,shadowOpacity:.35,shadowRadius:14,elevation:12}}><View style={{flexDirection:'row',alignItems:'center',gap:5}}>{navOrder.map(id=>{const meta=ACADEMY_NAV_AVAILABLE.find(x=>x.id===id)!;const active=id===tab;return <Pressable key={id} onPress={()=>id==='AI'?setAiOpen(true):setTab(id as Tab)} style={{flex:1,alignItems:'center',justifyContent:'center',paddingVertical:8,borderRadius:15,backgroundColor:active?c.accent:'transparent'}}><Icon name={meta.icon} size={17} color={active?'#fff':c.muted}/><Text style={{color:active?'#fff':c.muted,fontSize:7,fontWeight:'900',marginTop:3}}>{meta.label}</Text></Pressable>})}</View></View>;

 return <Screen bottomBar={bottomBar}>

  <View style={{flexDirection:'row',alignItems:'center',justifyContent:'space-between',marginBottom:12}}>
   <View><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1.5}}>ATHLETEN ACADEMY</Text><Text style={{color:c.text,fontSize:25,fontWeight:'900',marginTop:3}}>{academy?.name||'Academy'}</Text></View>
   <View style={{flexDirection:'row',alignItems:'center',gap:8}}><RefreshButton onPress={()=>void refresh()} busy={refreshing}/>
     <Pressable onPress={()=>router.push('/academy-operations')} style={{height:40,paddingHorizontal:10,borderRadius:13,backgroundColor:c.accentSoft,borderWidth:1,borderColor:c.accentDeep,alignItems:'center',justifyContent:'center'}}><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900'}}>OPS</Text></Pressable>
     <Pressable onPress={()=>router.push('/academy-settings')} style={{width:40,height:40,borderRadius:13,backgroundColor:c.surface,borderWidth:1,borderColor:c.border,alignItems:'center',justifyContent:'center'}}><Icon name="settings" size={18}/></Pressable>
    </View>
  </View>


  {dataError?<Card style={{borderColor:'#8b3a45'}}><Text style={{color:'#ff8f9f',fontSize:10,fontWeight:'900'}}>DATA ERROR</Text><Text style={{color:c.text,fontSize:9,marginTop:4}}>{dataError}</Text><Button title="RETRY" onPress={()=>void load()} secondary/></Card>:null}

  {tab==='Dashboard'?<>
   <View style={{marginTop:4,marginBottom:12}}><Text style={{color:c.muted,fontSize:10}}>ACADEMY CONTROL CENTER</Text><Text style={{color:c.text,fontSize:27,fontWeight:'900',marginTop:3}}>Run your academy.</Text><Text style={{color:c.muted,fontSize:11,marginTop:3}}>People, training, competitions, finance and AI in one place.</Text></View>

   <View style={{flexDirection:'row',flexWrap:'wrap',gap:9}}>
    <Stat icon="athletes" label="Athletes" value={athletes} sub="Active members" accent="#2186ff" onPress={()=>setTab("People")}/>
    <Stat icon="coaches" label="Coaches" value={coaches} sub="Active coaches" accent="#1bb6c9" onPress={()=>setTab("People")}/>
    <Stat icon="training" label="Training" value={activeGroups} sub="Active groups" accent="#8a5cff" onPress={()=>setTab("Training")}/>
    <Stat icon="events" label="Competitions" value={upcomingCompetitionCount} sub="Upcoming events" accent="#ff9b2f" onPress={()=>setTab("Events")}/>
   </View>

   <Card style={{marginTop:2,padding:17,backgroundColor:'#061A2B',borderColor:'#164B73'}}>
    <Text style={{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1.3}}>ACADEMY OVERVIEW</Text>
    <Text style={{color:c.text,fontSize:22,fontWeight:'900',marginTop:6}}>{academy?.name||'AthleteN Academy'}</Text>
    <Text style={{color:c.muted,fontSize:10,marginTop:3}}>{[academy?.city,academy?.state,academy?.country].filter(Boolean).join(' · ')||'Location not set'}</Text>
    <View style={{flexDirection:'row',gap:8,marginTop:14}}>
     <View style={{flex:1,backgroundColor:c.background,borderRadius:12,padding:11}}><Text style={{color:c.muted,fontSize:7}}>DISCIPLINES</Text><Text style={{color:c.text,fontSize:10,fontWeight:'900',marginTop:4}}>Kyorugi · Poomsae</Text></View>
     <View style={{flex:1,backgroundColor:c.background,borderRadius:12,padding:11}}><Text style={{color:c.muted,fontSize:7}}>STATUS</Text><Text style={{color:c.accentBright,fontSize:10,fontWeight:'900',marginTop:4}}>ACTIVE</Text></View>
    </View>
   </Card>

   <Card style={{marginTop:2,padding:17,borderColor:'#345E8B'}}>
    <View style={{flexDirection:'row',alignItems:'center',gap:10}}><View style={{width:42,height:42,borderRadius:14,backgroundColor:c.accentSoft,alignItems:'center',justifyContent:'center'}}><Icon name="ai" size={22}/></View><View style={{flex:1}}><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1.2}}>ATHLETEN AI FOR ACADEMY</Text><Text style={{color:c.text,fontSize:18,fontWeight:'900',marginTop:3}}>Ask about your academy.</Text></View></View>
    <Text style={{color:c.muted,fontSize:10,lineHeight:16,marginTop:10}}>Ask about athletes, coaches, training load, attendance or upcoming competitions.</Text>
    <View style={{flexDirection:'row',gap:7,marginTop:11}}>
     {['Academy status?','Attendance trend?','Competition prep?'].map(x=><Pressable key={x} onPress={()=>void askAI(x)} style={{flex:1,backgroundColor:c.background,borderWidth:1,borderColor:c.border,borderRadius:11,padding:9}}><Text style={{color:c.text,fontSize:8,fontWeight:'800'}}>{x}</Text></Pressable>)}
    </View>
    <View style={{marginTop:10,backgroundColor:c.background,borderWidth:1,borderColor:c.border,borderRadius:13,flexDirection:'row',alignItems:'center'}}>
     <TextInput value={aiQuestion} onChangeText={setAiQuestion} onSubmitEditing={()=>void askAI()} placeholder="Ask AthleteN AI…" placeholderTextColor={c.muted} style={{flex:1,color:c.text,paddingHorizontal:12,paddingVertical:12,fontSize:11}}/>
     <Pressable onPress={()=>void askAI()} disabled={aiBusy} style={{width:45,height:42,marginRight:4,borderRadius:10,backgroundColor:c.accent,alignItems:'center',justifyContent:'center'}}>{aiBusy?<ActivityIndicator color="#fff"/>:<Icon name="chevron" size={18} color="#fff"/>}</Pressable>
    </View>
    {aiAnswer?<View style={{marginTop:10,backgroundColor:c.accentSoft,borderWidth:1,borderColor:c.accentDeep,borderRadius:13,padding:12}}><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1}}>AI COACH</Text><Text style={{color:c.text,fontSize:10,lineHeight:17,marginTop:5}}>{aiAnswer}</Text></View>:null}
   </Card>

   <View style={{marginTop:2}}><Text style={{color:c.text,fontSize:14,fontWeight:'900',marginBottom:8}}>Upcoming Schedule</Text>{sessions.length?sessions.slice(0,4).map(s=><Card key={s.id} style={{padding:12,marginBottom:7}}><View style={{flexDirection:'row',alignItems:'center',gap:11}}><View style={{width:45,alignItems:'center'}}><Text style={{color:c.accentBright,fontSize:10,fontWeight:'900'}}>{formatDateDmy(s.session_date).slice(0,2)}</Text><Text style={{color:c.muted,fontSize:7}}>{formatDateDmy(s.session_date).slice(3,5)}</Text></View><View style={{flex:1}}><Text style={{color:c.text,fontWeight:'900',fontSize:11}}>{s.title}</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>{s.start_time?.slice(0,5)} · Training session</Text></View><Icon name="chevron" size={15} color={c.muted}/></View></Card>):<Card><Text style={{color:c.text,fontWeight:'900'}}>No upcoming training</Text><Text style={{color:c.muted,fontSize:10,marginTop:4}}>Connect a coach to see academy training here.</Text></Card>}</View>

   <View><Text style={{color:c.text,fontSize:14,fontWeight:'900',marginBottom:8}}>Attendance · Last 7 Days</Text><Card><View style={{flexDirection:'row',alignItems:'center',gap:8}}><View style={{width:34,height:34,borderRadius:11,backgroundColor:c.accentSoft,alignItems:'center',justifyContent:'center'}}><Icon name="calendar" size={17}/></View><View><Text style={{color:c.text,fontSize:11,fontWeight:'900'}}>Attendance trend</Text><Text style={{color:c.muted,fontSize:8,marginTop:2}}>Present + late sessions</Text></View></View><LineGraph values={attendance} labels={['M','T','W','T','F','S','S']} /><View style={{flexDirection:'row',justifyContent:'space-between',marginTop:5}}><Text style={{color:c.muted,fontSize:9}}>Average attendance</Text><Text style={{color:c.accentBright,fontSize:16,fontWeight:'900'}}>{avgAttendance}%</Text></View></Card></View>

   <View><Text style={{color:c.text,fontSize:14,fontWeight:'900',marginBottom:8}}>Quick Actions</Text><View style={{gap:7}}>
    {[
     ['athletes','Manage Athletes','People'],['coaches','Manage Coaches','Coaches'],['training','Manage Training Groups','Training'],['calendar','Open Academy Calendar','Calendar'],['events','Manage Competitions','Events'],['calendar','Attendance Overview','Attendance'],['shield','Review Coach Approvals','Approvals'],['ai','Academy Intelligence','Intelligence'],['trophy','Academy Achievements','Achievements'],['message','Academy Communication','Communication'],['documents','Academy Documents','Documents'],['finance','Open Finance','Finance']
    ].map(([icon,title,dest])=><Pressable key={title} onPress={()=>quick(dest as Tab)} style={{backgroundColor:c.surface,borderWidth:1,borderColor:c.border,borderRadius:14,padding:13,flexDirection:'row',alignItems:'center',gap:11}}><Icon name={icon} size={18}/><Text style={{color:c.text,fontSize:11,fontWeight:'900',flex:1}}>{title}</Text><Icon name="chevron" size={15} color={c.muted}/></Pressable>)}
   </View></View>

   <Card accent style={{marginTop:2}}>
    <View style={{flexDirection:'row',alignItems:'center',gap:10}}><View style={{width:40,height:40,borderRadius:12,backgroundColor:'#ffffff14',alignItems:'center',justifyContent:'center'}}><Icon name="code" size={20}/></View><View style={{flex:1}}><Text style={{color:c.text,fontSize:14,fontWeight:'900'}}>Academy Connection Code</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>Athletes can join by entering this code.</Text></View></View>
    <Text style={{color:c.accentBright,fontSize:24,fontWeight:'900',marginTop:8}}>{savedCode||'NOT SET'}</Text>
    <Field label="NEW CODE" value={code} onChangeText={v=>setCode(v.toUpperCase())} autoCapitalize="characters" autoCorrect={false} maxLength={30} placeholder="ATN-ACADEMY-01"/>
    <Button title="SAVE ACADEMY CODE" onPress={()=>void saveCode()} busy={busy}/>
   </Card>
  </>:null}

  {tab==='People'?<View style={{gap:10}}>
   <Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>People</Text>
   <Text style={{color:c.muted,fontSize:10}}>Manage academy athletes and coaches. Tap an athlete to open their complete performance record.</Text>
   <Card><Text style={{color:c.text,fontSize:14,fontWeight:'900'}}>Invite coaches with your academy code</Text><Text style={{color:c.muted,fontSize:10,marginTop:5}}>Share this code with a coach. They join the academy from their own Coach Profile by entering the code. This prevents an academy from linking a coach without that coach's action.</Text><Text selectable style={{color:c.accentBright,fontSize:20,fontWeight:'900',marginTop:10}}>{savedCode||'ACADEMY CODE NOT SET'}</Text></Card>
   {members.length?members.map(m=>{
    const displayName=m.full_name?.trim()||m.username?.trim()||m.name?.trim()||`AthleteN account · ${m.user_id.slice(0,8)}`;
    const expanded=expandedMember===m.user_id;
    const coachAthleteIds=coachLinks.filter((x:any)=>x.coach_user_id===m.user_id&&x.status==='active').map((x:any)=>x.athlete_user_id);
    const coachGroups=groupRows.filter((x:any)=>x.coach_user_id===m.user_id);
    return <Card key={m.user_id} style={{padding:13}}>
     <View style={{flexDirection:'row',alignItems:'center',gap:10}}>
      <Pressable onPress={()=>setExpandedMember(expanded?null:m.user_id)} style={{flex:1,minWidth:0,flexDirection:'row',alignItems:'center',gap:10}}>
       <View style={{width:40,height:40,borderRadius:12,backgroundColor:c.accentSoft,alignItems:'center',justifyContent:'center'}}><Icon name={m.role==='coach'?'coaches':'athletes'} size={18}/></View>
       <View style={{flex:1,minWidth:0}}><Text style={{color:c.text,fontSize:12,fontWeight:'900'}}>{displayName}</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>{m.role.toUpperCase()} · {m.status.toUpperCase()}{m.discipline?' · '+m.discipline:''}{m.belt?' · '+m.belt:''}</Text><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900',marginTop:4}}>{m.username?'@'+m.username+' · ':''}{m.role==='coach'?coachAthleteIds.length+' linked athletes · '+coachGroups.length+' groups':m.weight_kg?Number(m.weight_kg).toFixed(1)+' kg · '+(m.competition_weight_category||'Category not set'):'Tap to view full details'}</Text></View>
       <Icon name="chevron" size={16} color={c.accentBright}/>
      </Pressable>
      {m.role==='academy_admin'?<Text style={{color:c.muted,fontSize:7,fontWeight:'900'}}>ADMIN</Text>:m.status==='active'||m.status==='suspended'?<Pressable disabled={busy} onPress={()=>void setMemberStatus(m.user_id,m.status==='active'?'suspended':'active')} style={{borderWidth:1,borderColor:m.status==='active'?'#8b3a45':c.accent,borderRadius:9,paddingHorizontal:8,paddingVertical:6}}><Text style={{color:m.status==='active'?'#ff8f9f':c.accentBright,fontSize:7,fontWeight:'900'}}>{m.status==='active'?'SUSPEND':'REACTIVATE'}</Text></Pressable>:null}
     </View>
     {expanded?<View style={{marginTop:12,paddingTop:11,borderTopWidth:1,borderTopColor:c.border,gap:7}}>
      <Text style={{color:c.accentBright,fontSize:9,fontWeight:'900',letterSpacing:1}}>ACCOUNT DETAILS</Text>
      <Text style={{color:c.text,fontSize:10}}>Full name: {m.full_name||'Not provided'}</Text>
      <Text style={{color:c.text,fontSize:10}}>Username: {m.username?'@'+m.username:'Not set'}</Text>
      <Text style={{color:c.text,fontSize:10}}>Account ID: {m.user_id}</Text>
      <Text style={{color:c.text,fontSize:10}}>Academy role: {m.role} · Membership: {m.status}</Text>
      <Text style={{color:c.text,fontSize:10}}>Discipline: {m.discipline||'Not set'}</Text>
      {m.role==='athlete'?<><Text style={{color:c.text,fontSize:10}}>Belt: {m.belt||'Not set'}</Text><Text style={{color:c.text,fontSize:10}}>Weight: {m.weight_kg!=null?Number(m.weight_kg).toFixed(1)+' kg':'Not set'}</Text><Text style={{color:c.text,fontSize:10}}>Competition category: {m.competition_weight_category||'Not set'}</Text><Text style={{color:c.text,fontSize:10}}>Active coach links: {coachLinks.filter((x:any)=>x.athlete_user_id===m.user_id&&x.status==='active').length}</Text></>:null}
      {m.role==='coach'?<><Text style={{color:c.text,fontSize:10}}>Linked athletes: {coachAthleteIds.length}</Text><Text style={{color:c.text,fontSize:10}}>Training groups: {coachGroups.length}</Text>{coachGroups.length?coachGroups.map((g:any)=><Text key={g.id} style={{color:c.muted,fontSize:9}}>• {g.name}{g.focus_area?' · '+g.focus_area:''}</Text>):null}</>:null}
      <Text style={{color:c.muted,fontSize:9}}>Membership created: {m.created_at?formatDateDmy(m.created_at):'Date unavailable'}</Text>
      {m.role==='athlete'?<Pressable onPress={()=>router.push({pathname:'/academy-athlete-detail',params:{athleteId:m.user_id}})} style={{alignSelf:'flex-start',backgroundColor:c.accent,borderRadius:10,paddingHorizontal:12,paddingVertical:8}}><Text style={{color:'#fff',fontSize:9,fontWeight:'900'}}>OPEN FULL ATHLETE RECORD</Text></Pressable>:null}
     </View>:null}
    </Card>;
   }):<Card><Text style={{color:c.text,fontWeight:'900'}}>No connected people yet</Text><Text style={{color:c.muted,fontSize:10,marginTop:4}}>Share the academy code so coaches and athletes can join from their own accounts.</Text></Card>}
  </View>:null}

  {tab==='Training'?<View style={{gap:9}}>
   <Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Training</Text>
   <Text style={{color:c.muted,fontSize:10}}>Your Academy can create groups, set schedules and manage attendance without assigning a Coach. A Coach is optional, not a requirement.</Text>
   <Card style={{gap:10}}>
    <Text style={{color:c.text,fontSize:14,fontWeight:'900'}}>Create training group</Text>
    <Field label="GROUP NAME" value={groupName} onChangeText={setGroupName} placeholder="Elite Kyorugi"/>
    <Field label="FOCUS" value={groupFocus} onChangeText={setGroupFocus} placeholder="Beginners / Intermediate / Advanced · Kyorugi"/>
    <Text style={{color:c.muted,fontSize:9,fontWeight:'900',letterSpacing:.7}}>COACH · OPTIONAL</Text>
    <Pressable onPress={()=>{setGroupCoachSearch('');setGroupCoachPickerOpen(true);}} style={{padding:12,borderRadius:12,borderWidth:1,borderColor:c.borderStrong,backgroundColor:c.background}}>
     <Text style={{color:c.text,fontSize:12,fontWeight:'800'}}>{members.find(m=>m.user_id===groupCoach)?.full_name||members.find(m=>m.user_id===groupCoach)?.username||'Academy-led · no Coach assigned'}</Text>
     <Text style={{color:c.muted,fontSize:9,marginTop:3}}>{groupCoach?'Coach assigned · Tap to change':'The Academy administrator can run this group independently · Tap to assign a Coach only if needed'}</Text>
    </Pressable>
    <Text style={{color:c.muted,fontSize:9,fontWeight:'900',letterSpacing:.7}}>ATHLETES · OPTIONAL</Text>
    <Pressable onPress={()=>{setGroupAthleteSearch('');setGroupAthletePickerOpen(true);}} style={{padding:12,borderRadius:12,borderWidth:1,borderColor:c.borderStrong,backgroundColor:c.background}}>
     <Text style={{color:c.text,fontSize:12,fontWeight:'800'}}>Select athletes</Text>
     <Text style={{color:c.muted,fontSize:9,marginTop:3}}>{groupAthleteIds.length} selected · Tap to search and choose multiple accounts</Text>
    </Pressable>
    {groupAthleteIds.length?<View style={{flexDirection:'row',flexWrap:'wrap',gap:6}}>{groupAthleteIds.map(id=>{const a=members.find(m=>m.user_id===id);return <Pressable key={id} onPress={()=>setGroupAthleteIds(p=>p.filter(x=>x!==id))} style={{backgroundColor:c.accentSoft,borderColor:c.accentDeep,borderWidth:1,borderRadius:20,paddingHorizontal:9,paddingVertical:6}}><Text style={{color:c.accentBright,fontSize:9,fontWeight:'800'}}>{a?.full_name||a?.username||'Athlete'} ×</Text></Pressable>})}</View>:null}
    <Text style={{color:c.muted,fontSize:9,fontWeight:'900',letterSpacing:.7}}>TRAINING DAYS</Text>
    <View style={{flexDirection:'row',flexWrap:'wrap',gap:6}}>{[['sun','Sun'],['mon','Mon'],['tue','Tue'],['wed','Wed'],['thu','Thu'],['fri','Fri'],['sat','Sat']].map(([key,label])=>{const selected=groupDays.includes(key);return <Pressable key={key} onPress={()=>setGroupDays(p=>selected?p.filter(x=>x!==key):[...p,key])} accessibilityRole="checkbox" accessibilityState={{checked:selected}} style={{paddingHorizontal:13,paddingVertical:10,borderRadius:11,borderWidth:1,borderColor:selected?c.accent:c.borderStrong,backgroundColor:selected?c.accentSoft:c.surface}}><Text style={{color:selected?c.accentBright:c.muted,fontSize:10,fontWeight:'900'}}>{selected?'✓ ':''}{label}</Text></Pressable>})}</View>
    <Text style={{color:c.muted,fontSize:9,fontWeight:'900',letterSpacing:.7}}>START TIME · 12-HOUR FORMAT</Text>
    <View style={{flexDirection:'row',alignItems:'center',gap:7}}>
     <Pressable onPress={()=>setGroupTimePicker('hour')} style={{flex:1,padding:12,borderRadius:12,borderWidth:1,borderColor:c.borderStrong,backgroundColor:c.background,alignItems:'center'}}><Text style={{color:c.muted,fontSize:8}}>HOUR</Text><Text style={{color:c.text,fontSize:20,fontWeight:'900',marginTop:3}}>{groupHour}</Text></Pressable>
     <Text style={{color:c.text,fontSize:22,fontWeight:'900'}}>:</Text>
     <Pressable onPress={()=>setGroupTimePicker('minute')} style={{flex:1,padding:12,borderRadius:12,borderWidth:1,borderColor:c.borderStrong,backgroundColor:c.background,alignItems:'center'}}><Text style={{color:c.muted,fontSize:8}}>MINUTE</Text><Text style={{color:c.text,fontSize:20,fontWeight:'900',marginTop:3}}>{groupMinute}</Text></Pressable>
     <View style={{flexDirection:'row',gap:4}}>{(['AM','PM'] as const).map(x=><Pressable key={x} onPress={()=>setGroupPeriod(x)} style={{paddingHorizontal:10,paddingVertical:13,borderRadius:10,backgroundColor:groupPeriod===x?c.accent:c.surface,borderWidth:1,borderColor:groupPeriod===x?c.accent:c.border}}><Text style={{color:groupPeriod===x?'#fff':c.muted,fontSize:10,fontWeight:'900'}}>{x}</Text></Pressable>)}</View>
    </View>
    <Text style={{color:c.accentBright,fontSize:10,fontWeight:'900'}}>{Number(groupHour)}:{groupMinute} {groupPeriod}</Text>
    <Field label="DURATION (MINUTES)" value={groupDuration} onChangeText={setGroupDuration} keyboardType="number-pad" placeholder="90"/>
    <Button title="CREATE TRAINING GROUP" onPress={()=>void createTrainingGroup()} busy={busy}/>
   </Card>
   <Text style={{color:c.text,fontSize:14,fontWeight:'900',marginTop:8}}>Upcoming sessions · temporary changes</Text>
   <Text style={{color:c.muted,fontSize:9}}>Change a single session without changing the group's regular weekly schedule. Affected athletes and Academy/Coach staff receive an in-app and push notification when available.</Text>
   {sessions.length?sessions.map(s=>{
    const group=groupRows.find((g:any)=>g.id===s.group_id);
    const editing=timingSession?.id===s.id;
    return <Card key={s.id} style={{padding:13,gap:8}}>
     <Text style={{color:c.text,fontWeight:'900'}}>{s.title}</Text>
     <Text style={{color:c.muted,fontSize:9}}>{group?.name||'Academy training'} · {formatDateDmy(s.session_date)} · {s.start_time?.slice(0,5)||'Time not set'}</Text>
     <Text style={{color:c.accentBright,fontSize:8,fontWeight:'900'}}>{group?.coach_user_id?('COACH: '+coachName(group.coach_user_id)):'ACADEMY-LED · NO COACH REQUIRED'}</Text>
     {s.timing_changed_at?<Text style={{color:c.warning,fontSize:8}}>Temporary override · originally {s.timing_original_session_date?formatDateDmy(s.timing_original_session_date):'scheduled'}{s.timing_original_start_time?' at '+String(s.timing_original_start_time).slice(0,5):''}{s.timing_change_reason?' · '+s.timing_change_reason:''}</Text>:null}
     {s.timing_changed_at&&s.status==='scheduled'&&!s.locked?<Button title="RESTORE ORIGINAL TIMING" secondary onPress={()=>void restoreTemporaryTimingChange(s)} busy={busy}/>:null}
     {s.status==='scheduled'&&!s.locked?<Button title={editing?'EDITING THIS SESSION':'CHANGE THIS SESSION ONLY'} secondary onPress={()=>editing?setTimingSession(null):beginTemporaryTimingChange(s)}/>:<Text style={{color:c.muted,fontSize:8,fontWeight:'900'}}>{String(s.status||'scheduled').toUpperCase()} · TIMING LOCKED</Text>}
     {editing?<View style={{gap:8,marginTop:3}}>
      <Text style={{color:c.accentBright,fontSize:8,fontWeight:'900'}}>TEMPORARY OVERRIDE · WEEKLY SCHEDULE STAYS THE SAME</Text>
      <DateField label="NEW SESSION DATE" value={temporarySessionDate} onChange={setTemporarySessionDate} placeholder="Select date"/>
      <Field label="NEW START TIME (24-HOUR)" value={temporarySessionTime} onChangeText={setTemporarySessionTime} placeholder="17:30"/>
      <Field label="REASON · OPTIONAL" value={temporarySessionReason} onChangeText={setTemporarySessionReason} placeholder="Schedule adjustment"/>
      <Button title="SAVE & NOTIFY USERS" onPress={()=>void saveTemporaryTimingChange()} busy={busy}/>
      <Button title="CANCEL" secondary onPress={()=>setTimingSession(null)}/>
     </View>:null}
    </Card>;
   }):<Card><Text style={{color:c.text,fontWeight:'900'}}>No upcoming sessions</Text><Text style={{color:c.muted,fontSize:10,marginTop:4}}>Create an Academy group above to generate a schedule.</Text></Card>}
  </View>:null}

{tab==='Events'?<View style={{gap:9}}><Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Competitions</Text><Text style={{color:c.muted,fontSize:10}}>Register active Academy athletes, assign a Coach, and review recent or upcoming competition records.</Text><Card><Text style={{color:c.text,fontSize:14,fontWeight:'900'}}>Create competition</Text><Field label="NAME" value={eventName} onChangeText={setEventName} placeholder="Delhi Open 2026"/><DateField label="DATE" value={eventDate} onChange={setEventDate} placeholder="DD MM YYYY"/><Field label="LOCATION" value={eventLocation} onChangeText={setEventLocation} placeholder="Noida"/><Field label="ATHLETE USERNAME / NAME" value={eventAthlete} onChangeText={setEventAthlete} placeholder="Select an academy athlete"/><Field label="COACH USERNAME (OPTIONAL)" value={eventCoach} onChangeText={setEventCoach} placeholder="Coach username"/><Button title="CREATE COMPETITION" onPress={()=>void createEvent()} busy={busy}/></Card>{events.length?events.map(e=><Card key={e.id}><View style={{flexDirection:'row',gap:10,alignItems:'center'}}><View style={{width:40,height:40,borderRadius:12,backgroundColor:'#ff9b2f20',alignItems:'center',justifyContent:'center'}}><Icon name="events" size={18} color="#ff9b2f"/></View><View style={{flex:1}}><Text style={{color:c.text,fontWeight:'900'}}>{e.name}</Text><Text style={{color:c.muted,fontSize:9,marginTop:4}}>{formatDateDmy(e.starts_at)} · {e.location||'Location TBD'}</Text></View></View></Card>):<Card><Text style={{color:c.text,fontWeight:'900'}}>No upcoming competitions</Text></Card>}</View>:null}


  {tab==='Coaches'?<View style={{gap:10}}>
   <Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Coach Management Centre</Text>
   <Text style={{color:c.muted,fontSize:10,lineHeight:16}}>Academy-wide coach roster, allocated athlete links, training groups and seat usage. Athletes connect through their own account; this panel does not silently transfer an athlete.</Text>
   <View style={{flexDirection:'row',gap:8}}><Stat icon="coaches" label="Active coaches" value={activeCoaches.length} sub="Academy staff"/><Stat icon="people" label="Coach links" value={coachLinks.length} sub="Active athlete relationships"/></View>
   {activeCoaches.length?activeCoaches.map((coach:any)=>{
    const links=coachLinks.filter((x:any)=>x.coach_user_id===coach.user_id);
    const groups=groupRows.filter((x:any)=>x.coach_user_id===coach.user_id);
    const seat=coachSeats.find((x:any)=>x.coach_user_id===coach.user_id&&x.status==='active');
    return <Card key={coach.user_id} style={{padding:14}}>
     <View style={{flexDirection:'row',alignItems:'center',gap:10}}>
      <View style={{width:40,height:40,borderRadius:12,backgroundColor:c.accentSoft,alignItems:'center',justifyContent:'center'}}><Icon name="coaches" size={18}/></View>
      <View style={{flex:1}}><Text style={{color:c.text,fontSize:12,fontWeight:'900'}}>{coach.full_name||coach.username||'Coach'}</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>{coach.username?'@'+coach.username+' · ':''}{coach.discipline||'Taekwondo'} · {seat?.seat_type==='included'?'Included seat':seat?.seat_type==='paid'?'Paid seat':'Seat status unavailable'}</Text></View>
      <Text style={{color:c.accentBright,fontSize:9,fontWeight:'900'}}>{coach.status.toUpperCase()}</Text>
     </View>
     <View style={{flexDirection:'row',gap:8,marginTop:12}}>
      <View style={{flex:1,backgroundColor:c.background,borderRadius:10,padding:10}}><Text style={{color:c.muted,fontSize:8}}>LINKED ATHLETES</Text><Text style={{color:c.text,fontSize:18,fontWeight:'900',marginTop:3}}>{links.length}</Text></View>
      <View style={{flex:1,backgroundColor:c.background,borderRadius:10,padding:10}}><Text style={{color:c.muted,fontSize:8}}>TRAINING GROUPS</Text><Text style={{color:c.text,fontSize:18,fontWeight:'900',marginTop:3}}>{groups.length}</Text></View>
     </View>
     {groups.map((g:any)=><Text key={g.id} style={{color:c.muted,fontSize:9,marginTop:7}}>{g.name} · {g.focus_area||'General training'} · {g.recurrence_days?.join?.(', ')||'Schedule set'}</Text>)}
     <Pressable onPress={()=>setTab('People')} style={{alignSelf:'flex-start',marginTop:9}}><Text style={{color:c.accentBright,fontSize:9,fontWeight:'900'}}>OPEN ACADEMY ROSTER ›</Text></Pressable>
    </Card>;
   }):<Card><Text style={{color:c.text,fontWeight:'900'}}>No active coaches yet</Text><Text style={{color:c.muted,fontSize:10,marginTop:4}}>Invite coaches using the Academy connection code. Each Coach must join from their own account.</Text></Card>}
   <Card><Text style={{color:c.text,fontSize:12,fontWeight:'900'}}>Coach permissions</Text><Text style={{color:c.muted,fontSize:9,lineHeight:15,marginTop:5}}>Coaches manage their own linked athlete relationships, training sessions, attendance and approval decisions. Academy Admins manage the organization and can review cross-coach performance, but cannot approve another Coach’s pending athlete decisions.</Text></Card>
  </View>:null}

  {tab==='Attendance'?<View style={{gap:10}}>
   <Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Academy Attendance</Text>
   <Text style={{color:c.muted,fontSize:10,lineHeight:16}}>Academy administrators can mark attendance and complete sessions directly, even when no Coach is assigned. Coaches can still record attendance in their assigned training groups. Coach access is optional.</Text>
   <View style={{flexDirection:'row',gap:8}}>
    <Stat icon="calendar" label="Attendance rate" value={academyAttendanceRate+'%'} sub="Present + late / marked"/>
    <Stat icon="people" label="Marked records" value={markedAttendance.length} sub="All visible sessions"/>
   </View>
   <View style={{flexDirection:'row',gap:8}}>
    <Stat icon="calendar" label="Present / late" value={presentAttendance.length} sub="Recorded attendance"/>
    <Stat icon="calendar" label="Absent" value={markedAttendance.filter((x:any)=>x.status==='absent').length} sub="Recorded absence"/>
   </View>
   <Card style={{gap:8}}>
    <Text style={{color:c.text,fontSize:12,fontWeight:'900'}}>Choose a training session</Text>
    {academySessionRows.length?academySessionRows.slice().sort((a:any,b:any)=>String(b.session_date).localeCompare(String(a.session_date))).slice(0,40).map(s=>{
     const group=groupRows.find((g:any)=>g.id===s.group_id);
     return <Pressable key={s.id} onPress={()=>void openAcademyAttendance(s)} style={{paddingVertical:9,borderBottomWidth:1,borderBottomColor:c.border,flexDirection:'row',alignItems:'center',gap:8}}>
      <View style={{flex:1}}>
       <Text style={{color:c.text,fontSize:10,fontWeight:'900'}}>{s.title}</Text>
       <Text style={{color:c.muted,fontSize:8,marginTop:3}}>{formatDateDmy(s.session_date)} · {s.start_time?.slice(0,5)||'Time not set'} · {group?.coach_user_id?'Coach assigned':'Academy-led'}</Text>
      </View>
      <Text style={{color:s.status==='completed'?c.success:s.status==='cancelled'?c.danger:s.locked?c.warning:s.session_date>getIndiaDateIso()?c.warning:c.accentBright,fontSize:8,fontWeight:'900'}}>{s.status==='completed'?'COMPLETED':s.status==='cancelled'?'CANCELLED':s.locked?'LOCKED':s.session_date>getIndiaDateIso()?'UPCOMING':'MANAGE ›'}</Text>
     </Pressable>;
    }):<Text style={{color:c.muted,fontSize:10}}>No training sessions are available yet.</Text>}
   </Card>
   {attendanceSession?<Card style={{gap:9}}>
    <Text style={{color:c.text,fontSize:14,fontWeight:'900'}}>{attendanceSession.title}</Text>
    <Text style={{color:c.muted,fontSize:9}}>{formatDateDmy(attendanceSession.session_date)} · {attendanceSession.start_time?.slice(0,5)||'Time not set'} · {attendanceAthletes.length} active athletes</Text>
    <Text style={{color:attendanceSession.status==='completed'?c.success:attendanceSession.locked?c.warning:c.accentBright,fontSize:8,fontWeight:'900'}}>{attendanceSession.status==='completed'?'COMPLETED · RECORDS SYNCED':attendanceSession.status==='cancelled'?'CANCELLED · READ-ONLY':attendanceSession.locked?'LOCKED · ATTENDANCE READ-ONLY':attendanceSession.session_date>getIndiaDateIso()?'UPCOMING · ATTENDANCE NOT OPEN':'ACADEMY ATTENDANCE CONTROL'}</Text>
    {attendanceSession.session_date>getIndiaDateIso()?<Text style={{color:c.warning,fontSize:9}}>This session is in the future. You can view the roster, but attendance opens on the scheduled date.</Text>:null}
    {attendanceSession.locked&&attendanceSession.status!=='completed'?<Text style={{color:c.warning,fontSize:9}}>Attendance has been locked for this session. Existing marks are read-only.</Text>:null}
    <View style={{flexDirection:'row',flexWrap:'wrap',gap:5}}>
     {(['present','late','absent','excused','unmarked'] as const).map(value=>{
      const count=attendanceAthletes.filter((athlete:any)=>(attendanceStatus[athlete.user_id]||'unmarked')===value).length;
      return <View key={value} style={{paddingHorizontal:8,paddingVertical:6,borderRadius:8,borderWidth:1,borderColor:c.border,backgroundColor:c.surface}}><Text style={{color:c.muted,fontSize:8,fontWeight:'900'}}>{value.toUpperCase()} · {count}</Text></View>;
     })}
    </View>
    {attendanceAthletes.length?attendanceAthletes.map((athlete:any)=>{
     const status=attendanceStatus[athlete.user_id]||'unmarked';
     return <View key={athlete.user_id} style={{padding:10,borderRadius:11,borderWidth:1,borderColor:c.border,gap:7}}>
      <View style={{flexDirection:'row',justifyContent:'space-between',alignItems:'center'}}>
       <Text style={{color:c.text,fontSize:10,fontWeight:'900'}}>{athlete.full_name||athlete.username||'Athlete'}</Text>
       <Text style={{color:status==='present'?c.success:status==='late'?c.warning:status==='absent'?c.danger:c.muted,fontSize:8,fontWeight:'900'}}>{status.toUpperCase()}</Text>
      </View>
      <View style={{flexDirection:'row',flexWrap:'wrap',gap:5}}>
       {(['present','late','absent','excused'] as const).map(value=><Pressable key={value} disabled={attendanceBusy||attendanceSession.locked||attendanceSession.status==='completed'||attendanceSession.status==='cancelled'||attendanceSession.session_date>getIndiaDateIso()} onPress={()=>void setAcademyAttendanceStatus(athlete.user_id,value)} style={{paddingVertical:7,paddingHorizontal:9,borderRadius:8,borderWidth:1,borderColor:status===value?c.accent:c.border,backgroundColor:status===value?c.accentSoft:c.surface,opacity:(attendanceSession.locked||attendanceSession.status==='completed'||attendanceSession.status==='cancelled'||attendanceSession.session_date>getIndiaDateIso())?0.5:1}}>
        <Text style={{color:status===value?c.accentBright:c.muted,fontSize:8,fontWeight:'900'}}>{value.toUpperCase()}</Text>
       </Pressable>)}
      </View>
     </View>;
    }):<Text style={{color:c.muted,fontSize:10}}>No active athletes are assigned to this group session. Add at least one athlete before completing it.</Text>}
    {attendanceSession.status!=='completed'&&attendanceSession.status!=='cancelled'&&!attendanceSession.locked&&attendanceSession.session_date<=getIndiaDateIso()&&attendanceAthletes.length>0?<Button title="COMPLETE SESSION & SYNC TRAINING HISTORY" onPress={()=>void completeAcademyAttendance()} busy={attendanceBusy}/>:null}
    <Button title="CLOSE SESSION VIEW" secondary onPress={()=>setAttendanceSession(null)}/>
   </Card>:null}
   {attendanceRows.length?<Card><Text style={{color:c.text,fontSize:12,fontWeight:'900'}}>Recent attendance history</Text>{attendanceRows.slice().sort((a:any,b:any)=>String(b.marked_at||'').localeCompare(String(a.marked_at||''))).slice(0,35).map((row:any)=>{
    const linkedGroup=groupRows.find((g:any)=>g.id===row.group_id);
    return <View key={row.session_id+'-'+row.athlete_user_id} style={{paddingVertical:8,borderBottomWidth:1,borderBottomColor:c.border}}>
     <View style={{flexDirection:'row',alignItems:'center',gap:8}}><View style={{flex:1}}><Text style={{color:c.text,fontSize:10,fontWeight:'900'}}>{athleteName(row.athlete_user_id)}</Text><Text style={{color:c.muted,fontSize:8,marginTop:3}}>{linkedGroup?.name||row.session_title||'Academy training'} · {row.session_date?formatDateDmy(row.session_date):'Attendance record'}</Text></View><Text style={{color:row.status==='present'?c.success:row.status==='late'?c.warning:row.status==='absent'?c.danger:c.muted,fontSize:9,fontWeight:'900'}}>{String(row.status).toUpperCase()}</Text></View>
    </View>;
   })}</Card>:null}
  </View>:null}

{tab==='Calendar'?<View style={{gap:10}}>
   <Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Academy Calendar</Text>
   <Text style={{color:c.muted,fontSize:10}}>Upcoming group sessions and registered competitions across active Academy athletes.</Text>
   {recentCalendar.length?recentCalendar.slice(0,80).map((row:any)=><Card key={row.calendarKind+'-'+row.id} style={{padding:12}}>
    <View style={{flexDirection:'row',alignItems:'center',gap:10}}>
     <View style={{width:42,height:42,borderRadius:12,backgroundColor:row.calendarKind==='Competition'?'#ff9b2f20':c.accentSoft,alignItems:'center',justifyContent:'center'}}><Icon name={row.calendarKind==='Competition'?'events':'calendar'} size={18}/></View>
     <View style={{flex:1}}><Text style={{color:c.text,fontWeight:'900',fontSize:11}}>{row.title||row.name}</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>{formatDateDmy(row.session_date)}{row.start_time?' · '+String(row.start_time).slice(0,5):''} · {row.calendarKind}</Text><Text style={{color:c.muted,fontSize:8,marginTop:2}}>{row.calendarKind==='Competition'?row.location||'Location TBD':row.venue||row.focus_area||'Group training'}</Text></View>
    </View>
   </Card>):<Card><Text style={{color:c.text,fontWeight:'900'}}>No scheduled activities yet</Text></Card>}
  </View>:null}

  {tab==='Intelligence'?<View style={{gap:10}}>
   <Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Academy Intelligence</Text>
   <Text style={{color:c.muted,fontSize:10,lineHeight:16}}>Operational indicators from saved Academy records. These are summaries, not performance predictions or health assessments.</Text>
   <View style={{flexDirection:'row',flexWrap:'wrap',gap:8}}>
    <Stat icon="athletes" label="Athletes" value={activeAthletes.length} sub="Active members"/>
    <Stat icon="coaches" label="Coaches" value={activeCoaches.length} sub="Active coaches"/>
    <Stat icon="training" label="Training logs" value={trainingLogs.length} sub="Last 90 days"/>
    <Stat icon="calendar" label="Attendance" value={academyAttendanceRate+'%'} sub="Marked sessions"/>
    <Stat icon="events" label="Competitions" value={events.length} sub="Recent and upcoming"/>
    <Stat icon="trophy" label="Medals" value={medalRows.length} sub="Saved results"/>
   </View>
   <Card><Text style={{color:c.text,fontWeight:'900',fontSize:12}}>Training activity · Last 90 days</Text><Text style={{color:c.accentBright,fontSize:23,fontWeight:'900',marginTop:5}}>{Math.round(totalTrainingMinutes/60*10)/10} hours</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>Total minutes recorded by active Academy athletes. No extra activity is required to improve this number.</Text></Card>
   <Card><Text style={{color:c.text,fontWeight:'900',fontSize:12}}>Coach workload</Text>{activeCoaches.map((coach:any)=><View key={coach.user_id} style={{flexDirection:'row',justifyContent:'space-between',paddingVertical:8,borderBottomWidth:1,borderBottomColor:c.border}}><Text style={{color:c.text,fontSize:10}}>{coach.full_name||coach.username||'Coach'}</Text><Text style={{color:c.accentBright,fontSize:9,fontWeight:'900'}}>{coachLinks.filter((x:any)=>x.coach_user_id===coach.user_id).length} athlete links · {groupRows.filter((x:any)=>x.coach_user_id===coach.user_id).length} groups</Text></View>)}</Card>
  <Card><Text style={{color:c.text,fontWeight:'900',fontSize:12}}>Competition trends</Text><Text style={{color:c.muted,fontSize:9,marginTop:5}}>{events.filter((x:any)=>x.status==='completed'||x.result).length} completed/result records · {events.filter((x:any)=>getIndiaDateIso(x.starts_at)>=getIndiaDateIso()).length} upcoming records.</Text><Text style={{color:c.muted,fontSize:8,marginTop:5}}>Only saved Academy athlete records are counted. Missing records are not treated as losses or poor performance.</Text></Card>
  </View>:null}

  {tab==='Achievements'?<View style={{gap:10}}>
   <Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Academy Achievements</Text>
   <Text style={{color:c.muted,fontSize:10}}>Medals and certificates recorded on Academy athlete profiles.</Text>
   <View style={{flexDirection:'row',gap:8}}><Stat icon="trophy" label="Medals" value={medalRows.length} sub="Saved results"/><Stat icon="shield" label="Certificates" value={certificateRows.length} sub="Saved documents"/></View>
   {medalRows.map((row:any)=><Card key={'medal-'+row.id} style={{padding:12}}><View style={{flexDirection:'row',alignItems:'center',gap:10}}><Text style={{fontSize:22}}>🏅</Text><View style={{flex:1}}><Text style={{color:c.text,fontSize:11,fontWeight:'900'}}>{row.event_name||'Competition medal'}</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>{athleteName(row.user_id)} · {row.medal_type||'Medal'} · {row.category||row.discipline||'Category not set'}</Text></View><Text style={{color:row.verification_status==='verified'?c.success:c.muted,fontSize:8,fontWeight:'900'}}>{String(row.verification_status||'unverified').toUpperCase()}</Text></View></Card>)}
   {certificateRows.map((row:any)=><Card key={'certificate-'+row.id} style={{padding:12}}><View style={{flexDirection:'row',alignItems:'center',gap:10}}><Icon name="documents" size={20}/><View style={{flex:1}}><Text style={{color:c.text,fontSize:11,fontWeight:'900'}}>{row.title||'Certificate'}</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>{athleteName(row.user_id)} · {row.issued_by||'Issuer not set'} · {row.issued_at||'Date not set'}</Text></View><Text style={{color:row.verification_status==='verified'?c.success:c.muted,fontSize:8,fontWeight:'900'}}>{String(row.verification_status||'unverified').toUpperCase()}</Text></View></Card>)}
   {!medalRows.length&&!certificateRows.length?<Card><Text style={{color:c.text,fontWeight:'900'}}>No achievements recorded yet</Text><Text style={{color:c.muted,fontSize:10,marginTop:4}}>Verified competition results and certificates will appear as athletes add them.</Text></Card>:null}
  </View>:null}

  {tab==='Approvals'?<View style={{gap:10}}>
   <Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Coach Approval Oversight</Text>
   <Text style={{color:c.muted,fontSize:10,lineHeight:16}}>View belt-change and competition-category requests across the Academy. Only the assigned Coach can approve or reject their request.</Text>
   <View style={{flexDirection:'row',gap:8}}><Stat icon="shield" label="Pending" value={pendingAcademyApprovals.length} sub="Awaiting assigned Coach"/><Stat icon="check" label="Reviewed" value={academyApprovals.filter((x:any)=>x.status!=='pending').length} sub="Decision history"/></View>
   {academyApprovals.length?academyApprovals.map((row:any)=><Card key={row.id} style={{padding:13}}>
    <View style={{flexDirection:'row',alignItems:'center',gap:8}}><View style={{flex:1}}><Text style={{color:c.text,fontSize:11,fontWeight:'900'}}>{athleteName(row.athlete_user_id)}</Text><Text style={{color:c.muted,fontSize:8,marginTop:3}}>{row.request_type==='belt_change'?'Belt change':'Competition category'} · {coachName(row.coach_user_id)}</Text></View><Text style={{color:row.status==='pending'?c.warning:row.status==='approved'?c.success:c.muted,fontSize:8,fontWeight:'900'}}>{String(row.status).toUpperCase()}</Text></View>
    <Text style={{color:c.text,fontSize:10,marginTop:8}}>{row.current_value||'Not set'} → <Text style={{fontWeight:'900'}}>{row.requested_value}</Text></Text>
    {row.status==='pending'&&row.coach_user_id===session?.user?.id?<View style={{flexDirection:'row',gap:8,marginTop:10}}><Button title="REJECT" secondary onPress={()=>void reviewAcademyApproval(row.id,'rejected')} busy={busy}/><Button title="APPROVE" onPress={()=>void reviewAcademyApproval(row.id,'approved')} busy={busy}/></View>:row.status==='pending'?<Text style={{color:c.muted,fontSize:8,marginTop:8}}>Assigned Coach must review this request from their Coach workspace.</Text>:null}
   </Card>):<Card><Text style={{color:c.text,fontWeight:'900'}}>No approval requests yet</Text></Card>}
  </View>:null}


  {tab==='Documents'?<View style={{gap:10}}>
   <Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Academy Documents</Text>
   <Text style={{color:c.muted,fontSize:10}}>Document index for active Academy athletes. Open the athlete record for its full document and certificate history.</Text>
   {documentRows.length?documentRows.map((row:any)=><Pressable key={row.id} onPress={()=>router.push({pathname:'/academy-athlete-detail',params:{athleteId:row.user_id}})}><Card style={{padding:12}}><View style={{flexDirection:'row',alignItems:'center',gap:10}}><Icon name="documents" size={20}/><View style={{flex:1}}><Text style={{color:c.text,fontSize:11,fontWeight:'900'}}>{row.title||'Athlete document'}</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>{athleteName(row.user_id)} · {row.document_type||'Document'} · {row.expires_at?'Expires '+String(row.expires_at).slice(0,10):'No expiry recorded'}</Text></View><Icon name="chevron" size={16}/></View></Card></Pressable>):<Card><Text style={{color:c.text,fontWeight:'900'}}>No Academy documents yet</Text><Text style={{color:c.muted,fontSize:10,marginTop:4}}>Documents uploaded by active Academy athletes will appear here.</Text></Card>}
  </View>:null}

  {tab==='Communication'?<View style={{gap:10}}>
   <Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Academy Communication</Text>
   <Text style={{color:c.muted,fontSize:10,lineHeight:16}}>Use existing private AthleteN conversations and training-group chats. Group access and membership permissions remain enforced by the messaging service.</Text>
   <Pressable onPress={()=>router.push('/notifications')} style={{backgroundColor:c.surface,borderWidth:1,borderColor:c.border,borderRadius:14,padding:14,flexDirection:'row',alignItems:'center',gap:10}}><Icon name="bell" size={20}/><View style={{flex:1}}><Text style={{color:c.text,fontSize:11,fontWeight:'900'}}>Open Notifications</Text><Text style={{color:c.muted,fontSize:8,marginTop:3}}>Academy and Coach alerts delivered to this account.</Text></View><Icon name="chevron" size={16}/></Pressable>
   <Pressable onPress={()=>router.push('/messages')} style={{backgroundColor:c.accentSoft,borderWidth:1,borderColor:c.accentDeep,borderRadius:14,padding:14,flexDirection:'row',alignItems:'center',gap:10}}><Icon name="message" size={20}/><View style={{flex:1}}><Text style={{color:c.text,fontSize:11,fontWeight:'900'}}>Open AthleteN Messages</Text><Text style={{color:c.muted,fontSize:8,marginTop:3}}>Direct conversations, group management, replies and notifications.</Text></View><Icon name="chevron" size={16}/></Pressable>
   {groupRows.length?groupRows.map((g:any)=><Card key={g.id} style={{padding:12}}><View style={{flexDirection:'row',alignItems:'center',gap:8}}><View style={{flex:1}}><Text style={{color:c.text,fontSize:11,fontWeight:'900'}}>{g.name}</Text><Text style={{color:g.academy_id?c.accentBright:c.muted,fontSize:8,fontWeight:'900',marginTop:3}}>{g.academy_id?'ACADEMY-CONTROLLED':'COACH FALLBACK'} · {coachName(g.coach_user_id)} · {g.focus_area||'Training group'}</Text></View>{g.conversation_id?<Pressable onPress={()=>router.push({pathname:'/messages',params:{conversationId:g.conversation_id}})} style={{backgroundColor:c.accent,borderRadius:10,paddingHorizontal:11,paddingVertical:8}}><Text style={{color:'#fff',fontSize:8,fontWeight:'900'}}>OPEN CHAT</Text></Pressable>:<Text style={{color:c.muted,fontSize:8}}>No group chat linked</Text>}</View><Text style={{color:c.muted,fontSize:8,fontWeight:'900',marginTop:10}}>ASSIGN / TRANSFER COACH</Text><View style={{flexDirection:'row',flexWrap:'wrap',gap:6,marginTop:6}}><Pressable disabled={busy||!g.coach_user_id} onPress={()=>void assignTrainingGroupCoach(g.id,null)} style={{padding:8,borderRadius:9,borderWidth:1,borderColor:!g.coach_user_id?c.accent:c.border}}><Text style={{color:!g.coach_user_id?c.accentBright:c.muted,fontSize:8,fontWeight:'900'}}>ACADEMY-LED</Text></Pressable>{members.filter((m:any)=>m.role==='coach'&&m.status==='active').map((m:any)=><Pressable key={m.user_id} disabled={busy||g.coach_user_id===m.user_id} onPress={()=>void assignTrainingGroupCoach(g.id,m.user_id)} style={{padding:8,borderRadius:9,borderWidth:1,borderColor:g.coach_user_id===m.user_id?c.accent:c.border}}><Text style={{color:g.coach_user_id===m.user_id?c.accentBright:c.text,fontSize:8,fontWeight:'900'}}>{m.full_name||m.username||'Coach'}{g.coach_user_id===m.user_id?' ✓':''}</Text></Pressable>)}</View></Card>):<Card><Text style={{color:c.text,fontWeight:'900'}}>No training groups yet</Text></Card>}
   <Card><Text style={{color:c.text,fontSize:11,fontWeight:'900'}}>Announcements and guardian updates</Text><Text style={{color:c.muted,fontSize:9,lineHeight:15,marginTop:5}}>Use group conversations for now. A separate broadcast/announcement feature and parent/guardian delivery flow are not enabled in this release, to avoid sending messages without the right consent and notification controls.</Text></Card>
  </View>:null}

  {tab!=='Dashboard'?<View style={{marginTop:2,marginBottom:2}}><Card style={{padding:14,borderColor:c.accentDeep,backgroundColor:'#071523'}}><View style={{flexDirection:'row',alignItems:'center',gap:10}}><View style={{width:38,height:38,borderRadius:12,backgroundColor:c.accentSoft,alignItems:'center',justifyContent:'center'}}><Icon name="ai" size={20}/></View><View style={{flex:1}}><Text style={{color:c.text,fontSize:13,fontWeight:'900'}}>AthleteN AI</Text><Text style={{color:c.muted,fontSize:8,marginTop:2}}>{remaining.toLocaleString('en-IN')} / {aiLimit.toLocaleString('en-IN')} messages remaining</Text></View><Pressable onPress={()=>setAiOpen(true)} style={{backgroundColor:c.accent,borderRadius:11,paddingHorizontal:12,paddingVertical:9}}><Text style={{color:'#fff',fontSize:8,fontWeight:'900'}}>ASK AI</Text></Pressable></View></Card></View>:null}

  {tab==='Finance'?<View style={{gap:10}}><Text style={{color:c.text,fontSize:23,fontWeight:'900'}}>Finance</Text><Text style={{color:c.muted,fontSize:10}}>Academy income and expenses. Record membership or training-fee receipts manually; this ledger is not a payment gateway.</Text>{financeAccount?<><Card accent><Text style={{color:c.muted,fontSize:8,fontWeight:'900'}}>ACADEMY FINANCE ACCOUNT</Text><Text style={{color:c.text,fontSize:18,fontWeight:'900',marginTop:3}}>{financeAccount.name}</Text><Text style={{color:c.accentBright,fontSize:9,fontWeight:'900',marginTop:3}}>INR · {financeTx.length} recent transactions</Text><View style={{flexDirection:'row',gap:7,marginTop:12}}><View style={{flex:1,backgroundColor:c.background,borderRadius:10,padding:9}}><Text style={{color:c.muted,fontSize:7}}>INCOME</Text><Text style={{color:c.success,fontSize:12,fontWeight:'900',marginTop:4}}>₹{financeIncome.toLocaleString('en-IN')}</Text></View><View style={{flex:1,backgroundColor:c.background,borderRadius:10,padding:9}}><Text style={{color:c.muted,fontSize:7}}>EXPENSES</Text><Text style={{color:'#ff8f9f',fontSize:12,fontWeight:'900',marginTop:4}}>₹{financeExpense.toLocaleString('en-IN')}</Text></View><View style={{flex:1,backgroundColor:c.background,borderRadius:10,padding:9}}><Text style={{color:c.muted,fontSize:7}}>NET</Text><Text style={{color:c.text,fontSize:12,fontWeight:'900',marginTop:4}}>₹{financeBalance.toLocaleString('en-IN')}</Text></View></View></Card><Card><Text style={{color:c.text,fontSize:14,fontWeight:'900'}}>Add transaction</Text><View style={{flexDirection:'row',gap:7}}><Pressable onPress={()=>setFinanceType('income')} style={{flex:1,padding:10,borderRadius:11,backgroundColor:financeType==='income'?c.accent:c.surface,borderWidth:1,borderColor:c.border}}><Text style={{color:financeType==='income'?'#fff':c.muted,textAlign:'center',fontSize:9,fontWeight:'900'}}>INCOME</Text></Pressable><Pressable onPress={()=>setFinanceType('expense')} style={{flex:1,padding:10,borderRadius:11,backgroundColor:financeType==='expense'?'#8b3a45':c.surface,borderWidth:1,borderColor:c.border}}><Text style={{color:financeType==='expense'?'#fff':c.muted,textAlign:'center',fontSize:9,fontWeight:'900'}}>EXPENSE</Text></Pressable></View><Field label="AMOUNT (INR)" value={financeAmount} onChangeText={setFinanceAmount} keyboardType="decimal-pad" placeholder="0"/><Field label="CATEGORY" value={financeCategory} onChangeText={setFinanceCategory} placeholder="Training fees"/><Field label="DESCRIPTION" value={financeDescription} onChangeText={setFinanceDescription} placeholder="Monthly academy fee"/><Button title="ADD TRANSACTION" onPress={()=>void addFinanceTransaction()} busy={busy}/></Card>{financeTx.map(tx=><Card key={tx.id} style={{padding:12}}><View style={{flexDirection:'row',alignItems:'center'}}><View style={{flex:1}}><Text style={{color:c.text,fontWeight:'900',fontSize:11}}>{tx.category}</Text><Text style={{color:c.muted,fontSize:8,marginTop:3}}>{tx.description||'No description'} · {formatDateDmy(tx.transaction_date)}</Text></View><Text style={{color:tx.type==='income'?c.accentBright:'#ff8f9f',fontSize:13,fontWeight:'900'}}>{tx.type==='income'?'+':'-'} ₹{Number(tx.amount).toLocaleString('en-IN')}</Text></View></Card>)}</>:<Card><Text style={{color:c.text,fontWeight:'900'}}>Create academy finance account</Text><Text style={{color:c.muted,fontSize:10,marginTop:4}}>This creates the real finance ledger for this academy.</Text><Button title="CREATE FINANCE ACCOUNT" onPress={()=>void createFinanceAccount()} busy={busy}/></Card>}</View>:null}
  <View style={{marginTop:18,gap:10}}>
  <Pressable onPress={()=>router.push('/reports')} style={{backgroundColor:c.accentSoft,borderWidth:1,borderColor:c.accentDeep,borderRadius:16,padding:14,flexDirection:'row',alignItems:'center',gap:11}}>
   <View style={{width:40,height:40,borderRadius:13,backgroundColor:c.background,alignItems:'center',justifyContent:'center'}}><Icon name="ai" size={19}/></View>
   <View style={{flex:1}}><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1.2}}>ATHLETEN INTELLIGENCE</Text><Text style={{color:c.text,fontSize:14,fontWeight:'900',marginTop:2}}>AI Monthly & Match Reports</Text><Text style={{color:c.muted,fontSize:10,marginTop:2}}>Generate reports for your academy workspace.</Text></View><Icon name="arrow" size={16} color={c.muted}/>
  </Pressable>
  <PlanSection />
  <Pressable onPress={()=>router.push('/academy-settings')} style={{backgroundColor:c.surface,borderWidth:1,borderColor:c.borderStrong,borderRadius:18,padding:14,flexDirection:'row',alignItems:'center',gap:11}}>
   <View style={{width:40,height:40,borderRadius:13,backgroundColor:c.accentSoft,alignItems:'center',justifyContent:'center'}}><Icon name="settings" size={19}/></View>
   <View style={{flex:1}}><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1.2}}>ACADEMY SETTINGS</Text><Text style={{color:c.text,fontSize:14,fontWeight:'900',marginTop:2}}>Settings</Text><Text style={{color:c.muted,fontSize:10,marginTop:2}}>Academy profile, navigation, plan and account settings.</Text></View>
   <Icon name="arrow" size={16} color={c.muted}/>
  </Pressable>
 </View>
  <Modal visible={groupCoachPickerOpen} transparent animationType="slide" onRequestClose={()=>setGroupCoachPickerOpen(false)}><View style={{flex:1,backgroundColor:'#000000B8',justifyContent:'flex-end'}}><View style={{backgroundColor:c.background,borderTopLeftRadius:24,borderTopRightRadius:24,borderWidth:1,borderColor:c.borderStrong,padding:16,maxHeight:'78%'}}><Text style={{color:c.text,fontSize:16,fontWeight:'900'}}>Select academy coach</Text><TextInput value={groupCoachSearch} onChangeText={setGroupCoachSearch} placeholder="Search name or username" placeholderTextColor={c.muted} style={{marginTop:10,backgroundColor:c.surface,borderWidth:1,borderColor:c.border,borderRadius:11,padding:11,color:c.text}}/><ScrollView keyboardShouldPersistTaps="handled" style={{marginTop:8}}><Pressable onPress={()=>{setGroupCoach('');setGroupCoachPickerOpen(false);}} style={{padding:12,borderBottomWidth:1,borderBottomColor:c.border}}><Text style={{color:c.accentBright,fontSize:12,fontWeight:'900'}}>Academy-led · no Coach assigned</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>The Academy administrator is responsible until a Coach is assigned.</Text></Pressable>{members.filter(m=>m.role==='coach'&&m.status==='active'&&(`${m.full_name||''} ${m.username||''}`).toLowerCase().includes(groupCoachSearch.toLowerCase())).map(m=><Pressable key={m.user_id} onPress={()=>{setGroupCoach(m.user_id);setGroupCoachPickerOpen(false);}} style={{padding:12,borderBottomWidth:1,borderBottomColor:c.border}}><Text style={{color:c.text,fontSize:12,fontWeight:'900'}}>{m.full_name||m.username||'Coach'}</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>{m.username?'@'+m.username+' · ':''}{m.discipline||'Taekwondo'} · Active coach</Text></Pressable>)}</ScrollView><Button title="CLOSE" secondary onPress={()=>setGroupCoachPickerOpen(false)}/></View></View></Modal>
  <Modal visible={groupAthletePickerOpen} transparent animationType="slide" onRequestClose={()=>setGroupAthletePickerOpen(false)}><View style={{flex:1,backgroundColor:'#000000B8',justifyContent:'flex-end'}}><View style={{backgroundColor:c.background,borderTopLeftRadius:24,borderTopRightRadius:24,borderWidth:1,borderColor:c.borderStrong,padding:16,maxHeight:'82%'}}><Text style={{color:c.text,fontSize:16,fontWeight:'900'}}>Select athletes</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>Choose multiple active AthleteN accounts.</Text><TextInput value={groupAthleteSearch} onChangeText={setGroupAthleteSearch} placeholder="Search athlete name or username" placeholderTextColor={c.muted} style={{marginTop:10,backgroundColor:c.surface,borderWidth:1,borderColor:c.border,borderRadius:11,padding:11,color:c.text}}/><ScrollView keyboardShouldPersistTaps="handled" style={{marginTop:8}}>{members.filter(m=>m.role==='athlete'&&m.status==='active'&&(`${m.full_name||''} ${m.username||''}`).toLowerCase().includes(groupAthleteSearch.toLowerCase())).map(m=>{const selected=groupAthleteIds.includes(m.user_id);return <Pressable key={m.user_id} onPress={()=>setGroupAthleteIds(p=>selected?p.filter(x=>x!==m.user_id):[...p,m.user_id])} style={{padding:12,borderBottomWidth:1,borderBottomColor:c.border,flexDirection:'row',alignItems:'center',gap:10}}><View style={{width:24,height:24,borderRadius:7,borderWidth:1,borderColor:selected?c.accent:c.borderStrong,backgroundColor:selected?c.accent:c.surface,alignItems:'center',justifyContent:'center'}}><Text style={{color:'#fff',fontWeight:'900'}}>{selected?'✓':''}</Text></View><View style={{flex:1}}><Text style={{color:c.text,fontSize:12,fontWeight:'900'}}>{m.full_name||m.username||'Athlete'}</Text><Text style={{color:c.muted,fontSize:9,marginTop:3}}>{m.username?'@'+m.username+' · ':''}{m.discipline||'Taekwondo'}{m.belt?' · '+m.belt:''}</Text></View></Pressable>})}</ScrollView><Text style={{color:c.accentBright,fontSize:10,fontWeight:'900',marginVertical:8}}>{groupAthleteIds.length} selected</Text><Button title="DONE" onPress={()=>setGroupAthletePickerOpen(false)}/></View></View></Modal>
  <Modal visible={groupTimePicker!==null} transparent animationType="fade" onRequestClose={()=>setGroupTimePicker(null)}><View style={{flex:1,backgroundColor:'#000000B8',justifyContent:'center',padding:24}}><View style={{backgroundColor:c.background,borderRadius:22,borderWidth:1,borderColor:c.borderStrong,padding:16}}><Text style={{color:c.text,fontSize:15,fontWeight:'900'}}>{groupTimePicker==='hour'?'Select hour':'Select minutes'}</Text><View style={{flexDirection:'row',flexWrap:'wrap',gap:7,marginTop:12}}>{(groupTimePicker==='hour'?Array.from({length:12},(_,i)=>String(i+1).padStart(2,'0')):['00','15','30','45']).map(x=><Pressable key={x} onPress={()=>{if(groupTimePicker==='hour')setGroupHour(x);else setGroupMinute(x);setGroupTimePicker(null);}} style={{width:groupTimePicker==='hour'?'22%':'46%',padding:13,borderRadius:11,backgroundColor:(groupTimePicker==='hour'?groupHour:groupMinute)===x?c.accent:c.surface,alignItems:'center'}}><Text style={{color:(groupTimePicker==='hour'?groupHour:groupMinute)===x?'#fff':c.text,fontSize:13,fontWeight:'900'}}>{x}</Text></Pressable>)}</View><Button title="CLOSE" secondary onPress={()=>setGroupTimePicker(null)}/></View></View></Modal>
  <Modal visible={aiOpen} transparent animationType="slide" onRequestClose={()=>setAiOpen(false)}><View style={{flex:1,backgroundColor:'#000000B8',justifyContent:'flex-end'}}><View style={{backgroundColor:c.background,borderTopLeftRadius:28,borderTopRightRadius:28,borderWidth:1,borderColor:c.borderStrong,padding:18,paddingBottom:28,maxHeight:'82%'}}><ScrollView keyboardShouldPersistTaps="handled" showsVerticalScrollIndicator={false}>{aiPanel}</ScrollView></View></View></Modal>
 </Screen>;
}
