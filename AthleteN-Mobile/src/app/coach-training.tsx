// @ts-nocheck
import { formatDateDmy } from '@/lib/format-date.mjs';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Alert, Pressable, ScrollView, Text, TextInput, View } from 'react-native';
import { Screen, Header, Section, Card, Button, c } from '@/components/mobile-ui';
import { DateField } from '@/components/date-field';
import { useAuth } from '@/context/AuthContext';
import { supabase } from '@/lib/supabase';

const DAYS=['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
const todayIST=()=>new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const validDate=(v:string)=>{if(!/^\d{4}-\d{2}-\d{2}$/.test(v))return false;const d=new Date(v+'T00:00:00Z');return !Number.isNaN(d.getTime())&&d.toISOString().slice(0,10)===v;};
const validTime=(v:string)=>/^([01]\d|2[0-3]):[0-5]\d$/.test(v);
type Athlete={user_id:string;full_name?:string|null};
type Group={id:string;name:string;academy_id?:string|null;focus_area?:string|null;recurrence_days:string[];start_time?:string|null;duration_minutes:number;active:boolean};
type Session={id:string;group_id:string;session_date:string;start_time?:string|null;title:string;status:string;training_type?:string|null;locked?:boolean};

export default function CoachTraining(){
 const {profile,syncVersion}=useAuth();
 const [athletes,setAthletes]=useState<Athlete[]>([]);
 const [groups,setGroups]=useState<Group[]>([]);
 const [sessions,setSessions]=useState<Session[]>([]);
 const [selectedAthletes,setSelectedAthletes]=useState<string[]>([]);
 const [selectedSession,setSelectedSession]=useState<Session|null>(null);
 const [attendance,setAttendance]=useState<Record<string,string>>({});
 const [attendedMinutes,setAttendedMinutes]=useState<Record<string,string>>({});
 const [attendanceDisputes,setAttendanceDisputes]=useState<any[]>([]);
 const [name,setName]=useState('Regular Kyorugi Training');
 const [focus,setFocus]=useState('Kyorugi');
 const [duration,setDuration]=useState('90');
 const [startTime,setStartTime]=useState('17:00');
 const [days,setDays]=useState<string[]>(['Mon','Wed','Fri']);
 const [busy,setBusy]=useState(false); const [extraDate,setExtraDate]=useState(todayIST()); const [extraType,setExtraType]=useState('sparring'); const [extraTitle,setExtraTitle]=useState('Extra Sparring'); const [extraTime,setExtraTime]=useState('19:00'); const [extraVenue,setExtraVenue]=useState(''); const [extraNotes,setExtraNotes]=useState(''); const [holidayDate,setHolidayDate]=useState(todayIST()); const [loadError,setLoadError]=useState<string|null>(null); const [holidayReason,setHolidayReason]=useState('Academy holiday'); const [holidayGroup,setHolidayGroup]=useState<string>(''); const [extraGroup,setExtraGroup]=useState<string>('');

 const load=useCallback(async()=>{
  if(!profile?.user_id)return;
  setLoadError(null);
  const g=await supabase.from('training_groups').select('id,name,academy_id,focus_area,recurrence_days,start_time,duration_minutes,active,coach_user_id').eq('coach_user_id',profile.user_id).eq('active',true).order('created_at',{ascending:false});
  if(g.error)throw g.error;
  const groupRows=(g.data||[]) as Group[];
  setGroups(groupRows);
  const gids=groupRows.map((x:any)=>x.id);
  const [links,members]=await Promise.all([
   supabase.from('coach_athlete_links').select('athlete_user_id').eq('coach_user_id',profile.user_id).eq('status','active'),
   gids.length?supabase.from('training_group_members').select('athlete_user_id').in('group_id',gids).eq('status','active'):Promise.resolve({data:[],error:null} as any)
  ]);
  if(links.error)throw links.error;
  if(members.error)throw members.error;
  const ids=Array.from(new Set([...(links.data||[]).map((x:any)=>x.athlete_user_id),...(members.data||[]).map((x:any)=>x.athlete_user_id)]));
  if(ids.length){
   const p=await supabase.from('profiles').select('user_id,full_name').in('user_id',ids);
   if(p.error)throw p.error;
   setAthletes((p.data||[]) as Athlete[]);
  }else setAthletes([]);
  if(gids.length){
   const s=await supabase.from('training_group_sessions').select('id,group_id,session_date,start_time,title,status,training_type,venue,notes,locked').in('group_id',gids).order('session_date',{ascending:false}).limit(100);
   if(s.error)throw s.error;
   setSessions((s.data||[]) as Session[]);
  }else setSessions([]);
 },[profile?.user_id,syncVersion]);

 useEffect(()=>{void load().catch(e=>setLoadError(e instanceof Error?e.message:'Training data could not be loaded.'))},[load]);

 const toggleDay=(d:string)=>setDays(v=>v.includes(d)?v.filter(x=>x!==d):[...v,d]);
 const toggleAthlete=(id:string)=>setSelectedAthletes(v=>v.includes(id)?v.filter(x=>x!==id):[...v,id]);

 async function createGroup(){
  if(!profile?.user_id||!name.trim()||!days.length||!selectedAthletes.length)return Alert.alert('Complete training setup','Choose a name, at least one weekly day and at least one athlete.');
  if(!validTime(startTime)||!Number.isFinite(Number(duration))||Number(duration)<15||Number(duration)>360)return Alert.alert('Invalid schedule','Enter a valid 24-hour time and duration between 15 and 360 minutes.');
  setBusy(true);
  const {data,error}=await supabase.rpc('create_coach_training_group',{p_name:name.trim(),p_focus:focus.trim(),p_recurrence_days:days,p_start_time:startTime,p_duration_minutes:Number(duration)||90,p_athlete_ids:selectedAthletes});
  setBusy(false);
  if(error){const message=String(error.message||'');if(/Coach account approval|account approval/i.test(message))Alert.alert('Coach approval required','Complete the required age/guardian approval in your AthleteN account before managing training groups. This protection cannot be skipped.');else if(/existing Academy schedule|Academy schedule/i.test(message))Alert.alert('Academy schedule already exists','Your Academy schedule is the source of truth for these athletes. Use the existing Academy group and edit its sessions instead of creating a duplicate Coach schedule.');else Alert.alert('Could not create training group',message);}
  else{setSelectedAthletes([]);await load();Alert.alert('Training group created','AthleteN generated the next 8 weeks of regular sessions.');}
 }

 async function createExtra(){ const gid=extraGroup||groups[0]?.id; if(!gid)return Alert.alert('No training group','Create a regular group first.'); if(!validDate(extraDate)||!validTime(extraTime)||!Number.isFinite(Number(duration))||Number(duration)<15||Number(duration)>360)return Alert.alert('Invalid schedule','Check the date, 24-hour time, and duration (15–360 minutes).'); setBusy(true); try{const {error}=await supabase.rpc('create_coach_extra_training',{p_group_id:gid,p_session_date:extraDate,p_start_time:extraTime,p_duration_minutes:Number(duration),p_training_type:extraType,p_title:extraTitle.trim()||'Extra training',p_focus:null,p_venue:extraVenue.trim()||null,p_notes:extraNotes.trim()||null}); if(error)throw error; await load();Alert.alert('Extra training added','The session is now on the group schedule.');}catch(e){Alert.alert('Could not add extra training',e instanceof Error?e.message:'Request failed.')}finally{setBusy(false)} }
 async function cancelDate(){ if(!validDate(holidayDate))return Alert.alert('Invalid date','Select a valid date in DD-MM-YYYY format.'); setBusy(true);try{const {data,error}=await supabase.rpc('cancel_coach_training_date',{p_date:holidayDate,p_group_id:holidayGroup||null,p_reason:holidayReason.trim()||'Academy holiday'});if(error)throw error;await load();Alert.alert('Training cancelled',String(data||0)+' session(s) cancelled.');}catch(e){Alert.alert('Could not cancel training',e instanceof Error?e.message:'Request failed.')}finally{setBusy(false)} }
 async function markAllPresent(){ if(!selectedSession||selectedSession.status==='cancelled'||selectedSession.locked)return; const m=await supabase.from('training_group_members').select('athlete_user_id').eq('group_id',selectedSession.group_id).eq('status','active'); const ids=(m.data||[]).map((x:any)=>x.athlete_user_id); const {error}=await supabase.from('training_group_attendance').upsert(ids.map(id=>({session_id:selectedSession.id,athlete_user_id:id,status:'present',updated_at:new Date().toISOString()})),{onConflict:'session_id,athlete_user_id'}); if(error)Alert.alert('Attendance not saved',error.message); else setAttendance(Object.fromEntries(ids.map(id=>[id,'present']))); }
 async function lockAttendance(){
  if(!selectedSession)return;
  if(selectedSession.status==='cancelled')return Alert.alert('Session cancelled','Cancelled sessions cannot be completed.');
  if(selectedSession.session_date>todayIST())return Alert.alert('Session is in the future','Attendance can be finalized after the scheduled training date.');
  if(!selectedAthletes.every(id=>['present','late','absent','excused'].includes(attendance[id])))return Alert.alert('Attendance incomplete','Mark every active athlete present, late, absent or excused before completing the session.');
  setBusy(true);
  const {error}=await supabase.from('training_group_sessions')
   .update({locked:true,status:'completed',completed_at:new Date().toISOString(),updated_at:new Date().toISOString()})
   .eq('id',selectedSession.id).eq('locked',false);
  setBusy(false);
  if(error)Alert.alert('Could not complete session',error.message);
  else {
   setSelectedSession({...selectedSession,locked:true,status:'completed'});
   await load();
   Alert.alert('Session completed','Attendance is locked and present/late athletes are now synced to Training History.');
  }
 }
 async function openAttendance(s:Session){
  setSelectedSession(s);
  const {data,error}=await supabase.from('training_group_attendance').select('athlete_user_id,status,attended_minutes').eq('session_id',s.id);
  if(error){Alert.alert('Could not load attendance',error.message);return;}
  const map:Record<string,string>={}; const minuteMap:Record<string,string>={}; for(const a of data||[]){map[a.athlete_user_id]=a.status||'absent';minuteMap[a.athlete_user_id]=a.attended_minutes==null?'':String(a.attended_minutes);} setAttendance(map); setAttendedMinutes(minuteMap);
  const disputeResult=await supabase.from('training_attendance_disputes').select('id,athlete_user_id,message,status,created_at').eq('session_id',s.id).order('created_at',{ascending:false});
  if(disputeResult.error)Alert.alert('Could not load attendance review requests',disputeResult.error.message);
  setAttendanceDisputes(disputeResult.data||[]);
  const m=await supabase.from('training_group_members').select('athlete_user_id').eq('group_id',s.group_id).eq('status','active');
  if(m.error){Alert.alert('Could not load group members',m.error.message);return;}
  setSelectedAthletes((m.data||[]).map((x:any)=>x.athlete_user_id));
 }

 async function reviewAttendanceDispute(id:string,status:'reviewing'|'resolved'|'rejected'){
  const {error}=await supabase.from('training_attendance_disputes').update({
   status,reviewed_by:profile?.user_id,reviewed_at:new Date().toISOString(),updated_at:new Date().toISOString()
  }).eq('id',id);
  if(error){Alert.alert('Could not update review request',error.message);return;}
  setAttendanceDisputes(rows=>rows.map(row=>row.id===id?{...row,status}:row));
 }
 async function toggleAttendance(id:string){ const next=attendance[id]==='present'?'absent':'present'; setAttendance(v=>({...v,[id]:next})); const {error}=await supabase.from('training_group_attendance').upsert({session_id:selectedSession?.id,athlete_user_id:id,status:next,updated_at:new Date().toISOString()},{onConflict:'session_id,athlete_user_id'}); if(error)Alert.alert('Attendance not saved',error.message); }

 const selectedMemberCount=selectedSession?selectedAthletes.length:0; const attendanceCounts=useMemo(()=>{const vals=Object.values(attendance);return {present:vals.filter(v=>v==='present').length,late:vals.filter(v=>v==='late').length,absent:vals.filter(v=>v==='absent').length,excused:vals.filter(v=>v==='excused').length}},[attendance]); const selectedGroupName=useMemo(()=>selectedSession?groups.find(g=>g.id===selectedSession.group_id)?.name:'', [selectedSession,groups]); const TYPES=['sparring','poomsae','technique','kicking','footwork','defense','pads','strength','endurance','mobility','tactics','tournament','grading','camp','recovery','other'];

 return <Screen>
  <Header back eyebrow="COACH / TRAINING" title="Training Control" subtitle="Build regular weekly training, assign athletes, and mark attendance session by session."/>
  {loadError?<Card><Text style={{color:c.danger,fontWeight:'900'}}>Training data failed to load</Text><Text style={{color:c.muted,fontSize:11,marginTop:4}}>{loadError}</Text><Button title="RETRY" onPress={()=>void load().catch(e=>setLoadError(e instanceof Error?e.message:'Retry failed'))}/></Card>:null}
  <Section title="CREATE REGULAR TRAINING">
   <Card>
    <TextInput value={name} onChangeText={setName} placeholder="Training group name" placeholderTextColor={c.muted} style={input}/>
    <TextInput value={focus} onChangeText={setFocus} placeholder="Focus: Kyorugi, Poomsae..." placeholderTextColor={c.muted} style={input}/>
    <View style={{flexDirection:'row',gap:8}}><TextInput value={startTime} onChangeText={setStartTime} placeholder="17:00" placeholderTextColor={c.muted} style={[input,{flex:1}]}/><TextInput value={duration} onChangeText={setDuration} placeholder="90" keyboardType="number-pad" placeholderTextColor={c.muted} style={[input,{flex:1}]}/></View>
    <Text style={label}>WEEKLY SCHEDULE</Text>
    <View style={{flexDirection:'row',flexWrap:'wrap',gap:7}}>{DAYS.map(d=><Pressable key={d} onPress={()=>toggleDay(d)} style={{paddingVertical:9,paddingHorizontal:11,borderRadius:10,borderWidth:1,borderColor:days.includes(d)?c.accent:c.border,backgroundColor:days.includes(d)?c.accentSoft:c.surface}}><Text style={{color:days.includes(d)?c.accentBright:c.muted,fontWeight:'900',fontSize:10}}>{d}</Text></Pressable>)}</View>
    <Text style={label}>ATHLETES</Text>
    {athletes.length?athletes.map(a=><Pressable key={a.user_id} onPress={()=>toggleAthlete(a.user_id)} style={{padding:10,borderRadius:11,borderWidth:1,borderColor:selectedAthletes.includes(a.user_id)?c.accent:c.border,marginBottom:6}}><Text style={{color:c.text,fontWeight:'900'}}>{selectedAthletes.includes(a.user_id)?'✓ ':''}{a.full_name||'Athlete'}</Text></Pressable>):<Text style={{color:c.muted,fontSize:10}}>Connect athletes first.</Text>}
    <Button title="CREATE WEEKLY TRAINING GROUP" onPress={()=>void createGroup()} busy={busy}/>
   </Card>
  </Section>
  <Section title="EXTRA / SPECIAL TRAINING"><Card><Text style={label}>GROUP</Text><View style={{flexDirection:'row',flexWrap:'wrap',gap:7,marginBottom:8}}>{groups.map(g=><Pressable key={g.id} onPress={()=>setExtraGroup(g.id)} style={{padding:9,borderRadius:10,borderWidth:1,borderColor:(extraGroup||groups[0]?.id)===g.id?c.accent:c.border}}><Text style={{color:(extraGroup||groups[0]?.id)===g.id?c.accentBright:c.muted,fontWeight:'900',fontSize:10}}>{g.name}</Text></Pressable>)}</View><DateField label="SESSION DATE" value={extraDate} onChange={setExtraDate} placeholder="Select session date"/><View style={{flexDirection:'row',flexWrap:'wrap',gap:6,marginBottom:8}}>{TYPES.map(t=><Pressable key={t} onPress={()=>{setExtraType(t);setExtraTitle(t[0].toUpperCase()+t.slice(1)+' Training')}} style={{paddingVertical:7,paddingHorizontal:9,borderRadius:9,borderWidth:1,borderColor:extraType===t?c.accent:c.border}}><Text style={{color:extraType===t?c.accentBright:c.muted,fontSize:9,fontWeight:'900'}}>{t.toUpperCase()}</Text></Pressable>)}</View><View style={{flexDirection:'row',gap:8}}><TextInput value={extraTime} onChangeText={setExtraTime} placeholder="19:00" placeholderTextColor={c.muted} style={[input,{flex:1}]}/><TextInput value={duration} onChangeText={setDuration} placeholder="90" keyboardType="number-pad" placeholderTextColor={c.muted} style={[input,{flex:1}]}/></View><TextInput value={extraTitle} onChangeText={setExtraTitle} placeholder="Session title" placeholderTextColor={c.muted} style={input}/><TextInput value={extraVenue} onChangeText={setExtraVenue} placeholder="Venue (optional)" placeholderTextColor={c.muted} style={input}/><TextInput value={extraNotes} onChangeText={setExtraNotes} placeholder="Session notes" placeholderTextColor={c.muted} style={[input,{minHeight:60,textAlignVertical:'top'}]}/><Button title="ADD EXTRA TRAINING" onPress={()=>void createExtra()} busy={busy}/></Card></Section>
  <Section title="HOLIDAY / CANCEL TRAINING"><Card><Text style={{color:c.text,fontWeight:'900'}}>Mark a day off</Text><Text style={{color:c.muted,fontSize:10,marginTop:3,marginBottom:8}}>Cancelled sessions do not count as absences. Affected athletes, the assigned Coach and Academy administrators receive an in-app notification. Push delivery still depends on a valid Android push configuration.</Text><DateField label="HOLIDAY DATE" value={holidayDate} onChange={setHolidayDate} placeholder="Select holiday date"/><View style={{flexDirection:'row',flexWrap:'wrap',gap:7,marginBottom:8}}><Pressable onPress={()=>setHolidayGroup('')} style={{padding:9,borderRadius:10,borderWidth:1,borderColor:holidayGroup===''?c.accent:c.border}}><Text style={{color:holidayGroup===''?c.accentBright:c.muted,fontSize:9,fontWeight:'900'}}>ALL GROUPS</Text></Pressable>{groups.map(g=><Pressable key={g.id} onPress={()=>setHolidayGroup(g.id)} style={{padding:9,borderRadius:10,borderWidth:1,borderColor:holidayGroup===g.id?c.accent:c.border}}><Text style={{color:holidayGroup===g.id?c.accentBright:c.muted,fontSize:9,fontWeight:'900'}}>{g.name}</Text></Pressable>)}</View><TextInput value={holidayReason} onChangeText={setHolidayReason} placeholder="Reason" placeholderTextColor={c.muted} style={input}/><Button title={holidayGroup?'CANCEL SELECTED GROUP DAY':'CANCEL ALL GROUPS THAT DAY'} onPress={()=>void cancelDate()} busy={busy}/></Card></Section>
  <Section title="ACTIVE TRAINING GROUPS">
   {groups.length?groups.map(g=><Card key={g.id}><View style={{flexDirection:'row',justifyContent:'space-between',gap:10}}><View style={{flex:1}}><Text style={{color:c.text,fontSize:15,fontWeight:'900'}}>{g.name}</Text><Text style={{color:g.academy_id?c.accentBright:c.muted,fontSize:8,fontWeight:'900',marginTop:3}}>{g.academy_id?'ACADEMY-CONTROLLED SCHEDULE':'COACH FALLBACK SCHEDULE'}</Text><Text style={{color:c.muted,fontSize:10,marginTop:3}}>{g.focus_area||'Training'} · {g.recurrence_days.join(' · ')} · {g.start_time||'Time not set'}</Text></View><Text style={{color:c.accentBright,fontWeight:'900'}}>{g.duration_minutes}m</Text></View></Card>):<Card accent><Text style={{color:c.text,fontWeight:'900'}}>No regular groups yet</Text><Text style={{color:c.muted,fontSize:10,marginTop:3}}>Create one above and AthleteN will generate recurring sessions.</Text></Card>}
  </Section>
  <Section title="SESSIONS / ATTENDANCE">
   {sessions.length?sessions.map(s=><Pressable key={s.id} onPress={()=>void openAttendance(s)}><Card><View style={{flexDirection:'row',justifyContent:'space-between',alignItems:'center'}}><View style={{flex:1}}><Text style={{color:c.text,fontWeight:'900'}}>{s.title}</Text><Text style={{color:c.muted,fontSize:10,marginTop:3}}>{formatDateDmy(s.session_date)} · {s.start_time||'Time not set'} · {(s.training_type||'regular').toUpperCase()}</Text></View><Text style={{color:s.status==='cancelled'?'#ff7082':c.accentBright,fontWeight:'900'}}>{s.status==='cancelled'?'OFF':'ATTEND ›'}</Text></View></Card></Pressable>):<Card><Text style={{color:c.muted}}>No training sessions yet.</Text></Card>}
  </Section>
  {selectedSession?<Section title={'ATTENDANCE · '+selectedGroupName}><Card><Text style={{color:c.text,fontWeight:'900'}}>{selectedSession.title}</Text><Text style={{color:c.muted,fontSize:10,marginBottom:8}}>{formatDateDmy(selectedSession.session_date)} · {selectedMemberCount} athletes · {selectedSession.status==='completed'?'Completed · attendance locked':selectedSession.locked?'Attendance locked':'Tap a status to update, then complete the session.'}</Text><View style={{flexDirection:'row',flexWrap:'wrap',gap:6,marginBottom:10}}><Text style={{color:c.success,fontSize:9,fontWeight:'900'}}>PRESENT {attendanceCounts.present}</Text><Text style={{color:c.warning,fontSize:9,fontWeight:'900'}}>LATE {attendanceCounts.late}</Text><Text style={{color:c.danger,fontSize:9,fontWeight:'900'}}>ABSENT {attendanceCounts.absent}</Text><Text style={{color:c.muted,fontSize:9,fontWeight:'900'}}>EXCUSED {attendanceCounts.excused}</Text></View><Pressable disabled={selectedSession.locked||selectedSession.status==='cancelled'} onPress={()=>void markAllPresent()}><Text style={{color:c.accentBright,fontWeight:'900',fontSize:10,marginBottom:8}}>MARK ALL PRESENT</Text></Pressable>{athletes.filter(a=>selectedAthletes.includes(a.user_id)).map(a=><View key={a.user_id} style={{padding:10,borderRadius:11,borderWidth:1,borderColor:c.border,marginBottom:6}}><View style={{flexDirection:'row',justifyContent:'space-between'}}><Text style={{color:c.text,fontWeight:'900'}}>{a.full_name||'Athlete'}</Text><Text style={{color:c.muted,fontSize:9,fontWeight:'900'}}>{(attendance[a.user_id]||'absent').toUpperCase()}</Text></View>{['present','late'].includes(attendance[a.user_id])?<View style={{marginTop:8}}>
 <Text style={{color:c.muted,fontSize:8,marginBottom:4}}>ACTUAL MINUTES ATTENDED · OPTIONAL</Text>
 <TextInput value={attendedMinutes[a.user_id]||''} onChangeText={value=>setAttendedMinutes(v=>({...v,[a.user_id]:value}))} onEndEditing={async event=>{
  const raw=String(event.nativeEvent.text||'').trim();
  const mins=raw===''?null:Number(raw);
  if(mins!==null&&(!Number.isInteger(mins)||mins<1||mins>1440)){Alert.alert('Invalid duration','Enter 1–1440 minutes, or leave blank to use the session duration.');return;}
  const {error}=await supabase.from('training_group_attendance').upsert({session_id:selectedSession.id,athlete_user_id:a.user_id,attended_minutes:mins,updated_at:new Date().toISOString()},{onConflict:'session_id,athlete_user_id'});
  if(error)Alert.alert('Duration not saved',error.message);
 }} editable={!selectedSession.locked&&selectedSession.status!=='cancelled'} keyboardType="number-pad" placeholder="Use scheduled duration" placeholderTextColor={c.muted} style={[input,{marginBottom:4}]}/>
 </View>:null}
 <View style={{flexDirection:'row',gap:5,marginTop:8}}>{['present','late','absent','excused'].map(st=><Pressable key={st} disabled={selectedSession.locked||selectedSession.status==='cancelled'} onPress={()=>void (async()=>{const previous=attendance[a.user_id];setAttendance(v=>({...v,[a.user_id]:st}));try{const {error}=await supabase.from('training_group_attendance').upsert({session_id:selectedSession.id,athlete_user_id:a.user_id,status:st,updated_at:new Date().toISOString()},{onConflict:'session_id,athlete_user_id'});if(error)throw error;}catch(e){setAttendance(v=>({...v,[a.user_id]:previous||'absent'}));Alert.alert('Attendance not saved',e instanceof Error?e.message:'Request failed');}})()} style={{paddingVertical:6,paddingHorizontal:7,borderRadius:8,borderWidth:1,borderColor:attendance[a.user_id]===st?c.accent:c.border}}><Text style={{color:attendance[a.user_id]===st?c.accentBright:c.muted,fontSize:8,fontWeight:'900'}}>{st.toUpperCase()}</Text></Pressable>)}</View></View>)}{selectedSession.status!=='completed'?<Button title="COMPLETE SESSION & LOCK ATTENDANCE" onPress={()=>void lockAttendance()} busy={busy}/>:<Text style={{color:c.success,fontSize:10,fontWeight:'900'}}>COMPLETED · SYNCED TO ATHLETE TRAINING HISTORY</Text>}
 {attendanceDisputes.length?<View style={{marginTop:14,gap:8}}>
  <Text style={{color:c.text,fontSize:10,fontWeight:'900'}}>ATHLETE ATTENDANCE REVIEW REQUESTS</Text>
  {attendanceDisputes.map(item=><View key={item.id} style={{padding:10,borderRadius:10,borderWidth:1,borderColor:c.border,gap:6}}>
   <Text style={{color:c.text,fontSize:10}}>{athletes.find(a=>a.user_id===item.athlete_user_id)?.full_name||'Athlete'} · {item.message}</Text>
   <Text style={{color:c.muted,fontSize:8,fontWeight:'900'}}>STATUS: {String(item.status).toUpperCase()}</Text>
   {item.status!=='resolved'&&item.status!=='rejected'?<View style={{flexDirection:'row',gap:6}}>
    {(['reviewing','resolved','rejected'] as const).map(status=><Pressable key={status} onPress={()=>void reviewAttendanceDispute(item.id,status)} style={{padding:7,borderRadius:7,borderWidth:1,borderColor:c.border}}><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900'}}>{status.toUpperCase()}</Text></Pressable>)}
   </View>:null}
  </View>)}
 </View>:null}
 </Card></Section>:null}
 
  
</Screen>;
}
const input={backgroundColor:c.surface,borderWidth:1,borderColor:c.border,borderRadius:12,color:c.text,padding:12,fontSize:12,marginBottom:8} as any;
const label={color:c.muted,fontSize:9,fontWeight:'900',letterSpacing:1,marginTop:4,marginBottom:7} as any;
