// @ts-nocheck
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Pressable, Text, View } from 'react-native';
import { Image } from 'expo-image';
import { useRouter } from 'expo-router';
import { Screen, Card, c, Icon, RefreshButton } from '@/components/mobile-ui';
import { useAuth } from '@/context/AuthContext';
import { supabase } from '@/lib/supabase';
import CoachNav from '@/components/coach-nav';
import PlanSection from '@/components/plan-section';

type Athlete = { athlete_user_id: string; full_name?: string | null; discipline?: string | null; belt?: string | null; weight_kg?: number | null };
type DayPoint = { label: string; sessions: number; attended: number };

function BellIcon() { return <Icon name="bell.fill" size={22} color={c.text}/>; }
const dateLabel=(value:string)=>{const d=new Date(String(value).slice(0,10)+'T12:00:00');return Number.isNaN(d.getTime())?'Date unavailable':String(d.getDate()).padStart(2,'0')+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+d.getFullYear()};
const greeting=()=>{const hour=Number(new Intl.DateTimeFormat('en-IN',{timeZone:'Asia/Kolkata',hour:'2-digit',hourCycle:'h23'}).format(new Date()));return hour<12?'GOOD MORNING,':hour<17?'GOOD AFTERNOON,':'GOOD EVENING,'};

function IconTile({ icon, tone }: { icon: string; tone: 'blue' | 'green' | 'red' | 'purple' | 'slate' }) {
  const bg = tone === 'green' ? '#073d24' : tone === 'red' ? '#451522' : tone === 'purple' ? '#2c174f' : tone === 'slate' ? '#152033' : '#0b274c';
  const color = tone === 'green' ? '#39e878' : tone === 'red' ? '#ff7082' : tone === 'purple' ? '#c16cff' : '#69a9ff';
  return <View style={{ width: 54, height: 54, borderRadius: 17, backgroundColor: bg, alignItems: 'center', justifyContent: 'center' }}><Icon name={icon} size={23} color={color}/></View>;
}

function ActionCard({ icon, tone, title, subtitle, onPress }: { icon: string; tone: 'blue' | 'green' | 'red' | 'purple'; title: string; subtitle: string; onPress: () => void }) {
  return <Pressable onPress={onPress} style={({ pressed }) => [{ width: '48.5%' }, pressed && { opacity: 0.72 }]}><Card><View style={{ minHeight: 108, justifyContent: 'space-between', gap: 10 }}><IconTile icon={icon} tone={tone}/><View style={{ flexDirection: 'row', alignItems: 'flex-end', gap: 8 }}><View style={{ flex: 1 }}><Text style={{ color: c.text, fontSize: 16, fontWeight: '900' }}>{title}</Text><Text style={{ color: c.muted, fontSize: 10, lineHeight: 15, marginTop: 3 }}>{subtitle}</Text></View><Icon name="arrow" size={16} color={c.muted}/></View></View></Card></Pressable>;
}

function TrainingChart({ points }: { points: DayPoint[] }) {
 const [chartWidth, setChartWidth] = useState(0);
  const max = Math.max(1, ...points.flatMap(p => [p.sessions, p.attended]));
  return <View style={{ gap: 8 }}>
    <View onLayout={e => setChartWidth(e.nativeEvent.layout.width)} style={{ height: 150, position: 'relative', paddingTop: 8 }}>
      {[34,76,118].map(y => <View key={y} style={{ position:'absolute', left:0, right:0, top:y, height:1, backgroundColor:c.border }} />)}
      <View style={{ position:'absolute', left:0, right:0, bottom:8, height:1, backgroundColor:c.borderStrong }} />
      {points.map((p, i) => {
        const x = points.length === 1 ? 0.5 : i / (points.length - 1);
        const y1 = 142 - (p.sessions / max) * 124;
        const y2 = 142 - (p.attended / max) * 124;
        const prev = points[i - 1];
        const segment = (fromX:number, fromY:number, toX:number, toY:number, color:string, key:string) => {
          const dx = chartWidth * (toX-fromX); const dy = toY-fromY; const length = Math.sqrt(dx*dx+dy*dy); const angle = Math.atan2(dy,dx)*180/Math.PI;
          return <View key={key} style={{ position:'absolute', left: chartWidth * fromX, top: Math.min(fromY,toY), width:length, height:3, borderRadius:2, backgroundColor:color, transform:[{rotate:angle+'deg'}], transformOrigin:'left center' as any }} />;
        };
        const px = points.length === 1 ? 0.5 : (i-1) / (points.length-1);
        const py1 = prev ? 142-(prev.sessions/max)*124 : y1; const py2 = prev ? 142-(prev.attended/max)*124 : y2;
        return <View key={p.label+i} style={{ position:'absolute', left: chartWidth ? chartWidth*x-16 : 0, top:0, bottom:0, width:32, alignItems:'center' }}>
          {prev ? segment(px,py1,x,y1,c.accentBright,'s'+i) : null}
          {prev ? segment(px,py2,x,y2,c.success,'a'+i) : null}
          <View style={{ position:'absolute', left:'50%', marginLeft:-4, top:y1-4, width:8,height:8,borderRadius:4,backgroundColor:c.accentBright }} />
          <View style={{ position:'absolute', left:'50%', marginLeft:-4, top:y2-4, width:8,height:8,borderRadius:4,backgroundColor:c.success }} />
          <Text style={{ position:'absolute', bottom:0, color:c.muted, fontSize:8 }}>{p.label}</Text>
        </View>;
      })}
    </View>
    <View style={{ flexDirection:'row', gap:14 }}><View style={{flexDirection:'row',alignItems:'center',gap:5}}><View style={{width:8,height:8,borderRadius:4,backgroundColor:c.accentBright}}/><Text style={{color:c.muted,fontSize:9}}>Sessions</Text></View><View style={{flexDirection:'row',alignItems:'center',gap:5}}><View style={{width:8,height:8,borderRadius:4,backgroundColor:c.success}}/><Text style={{color:c.muted,fontSize:9}}>Athletes attended</Text></View></View>
    <Text style={{ color:c.muted,fontSize:9 }}>Last 7 days · scheduled group sessions and attendance.</Text>
  </View>;
}

export default function Coach() {
  const { profile, syncVersion } = useAuth();
  const router = useRouter();
  const [athletes, setAthletes] = useState<Athlete[]>([]);
  const [events, setEvents] = useState(0);
  const [approvals, setApprovals] = useState(0);
  const [wins, setWins] = useState(0);
  const [losses, setLosses] = useState(0);
  const [draws, setDraws] = useState(0);
  const [avatar, setAvatar] = useState<string | null>(null);
  const [trainingPoints, setTrainingPoints] = useState<DayPoint[]>([]);
  const [upcomingSessions, setUpcomingSessions] = useState<any[]>([]);
  const [refreshing, setRefreshing] = useState(false);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [coachAccess, setCoachAccess] = useState<any>({ loading: true, paid: false, academyName: null, seat: null, membership: null, planStatus: null });

  const load = useCallback(async () => {
    if (!profile?.user_id) return;
    setLoadError(null);
    setCoachAccess((current:any)=>({...current,loading:true,failed:false}));
    const nowIso = new Date().toISOString();
    const [membershipResult, subscriptionResult] = await Promise.all([
      supabase.from('academy_memberships').select('academy_id,role,status,joined_at').eq('user_id', profile.user_id).eq('role', 'coach').eq('status', 'active').order('created_at', { ascending: false }).limit(1).maybeSingle(),
      supabase.from('subscriptions').select('plan_id,status,current_period_end').eq('user_id', profile.user_id).eq('plan_id', 'coach').in('status', ['active','trialing']).or('current_period_end.is.null,current_period_end.gt.' + nowIso).order('created_at', { ascending: false }).limit(1).maybeSingle(),
    ]);
    if (membershipResult.error) throw membershipResult.error;
    if (subscriptionResult.error) throw subscriptionResult.error;
    const membership = membershipResult.data;
    let academyName: string | null = null;
    let seat: any = null;
    if (membership?.academy_id) {
      const [academyResult, seatResult] = await Promise.all([
        supabase.from('academies').select('name,status').eq('id', membership.academy_id).eq('status', 'active').maybeSingle(),
        supabase.from('academy_coach_seats').select('id,seat_type,status,activated_at,deactivated_at').eq('academy_id', membership.academy_id).eq('coach_user_id', profile.user_id).eq('status', 'active').maybeSingle(),
      ]);
      if (academyResult.error) throw academyResult.error;
      if (seatResult.error) throw seatResult.error;
      academyName = academyResult.data?.name || null;
      seat = academyResult.data ? seatResult.data : null;
    }
    const paid = !!subscriptionResult.data;
    setCoachAccess({ loading: false, paid, academyName, seat, membership, planStatus: subscriptionResult.data?.status || null, academyId: membership?.academy_id || null });
    const hasWorkspace = paid || !!seat;
    if (!hasWorkspace) {
      setAthletes([]); setUpcomingSessions([]); setTrainingPoints([]); setApprovals(0); setEvents(0);
      setWins(0); setLosses(0); setDraws(0); setAvatar(null);
      return;
    }
    const links = await supabase.from('coach_athlete_links').select('athlete_user_id').eq('coach_user_id', profile.user_id).eq('status', 'active');
    if (links.error) throw links.error;
    const today = new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
    const coachGroups = await supabase.from('training_groups').select('id,name').eq('coach_user_id',profile.user_id).eq('active',true);
    if (coachGroups.error) throw coachGroups.error;
    const coachGroupRows = coachGroups.data || [];
    const coachGroupIds = coachGroupRows.map((g:any)=>g.id);
    const groupMembers = coachGroupIds.length ? await supabase.from('training_group_members').select('athlete_user_id').in('group_id',coachGroupIds).eq('status','active') : {data:[],error:null} as any;
    if (groupMembers.error) throw groupMembers.error;
    const ids = Array.from(new Set([...(links.data||[]).map((x:any)=>x.athlete_user_id),...(groupMembers.data||[]).map((x:any)=>x.athlete_user_id)]));
    if (coachGroupIds.length) {
      const scheduled = await supabase.from('training_group_sessions').select('id,group_id,session_date,start_time,title,status,venue').in('group_id',coachGroupIds).gte('session_date',today).neq('status','cancelled').order('session_date',{ascending:true}).order('start_time',{ascending:true}).limit(5);
      if (scheduled.error) throw scheduled.error;
      const groupNames = new Map(coachGroupRows.map((g:any)=>[g.id,g.name]));
      setUpcomingSessions((scheduled.data||[]).map((row:any)=>({...row,group_name:groupNames.get(row.group_id)||'Training group'})));
    } else setUpcomingSessions([]);


    if (ids.length) {
      const p = await supabase.from('profiles').select('user_id,full_name,discipline,belt,weight_kg').in('user_id', ids);
      if (p.error) throw p.error;
      const byId = new Map((p.data || []).map((x: any) => [x.user_id, x]));
      setAthletes(ids.map((id: string) => ({ athlete_user_id: id, ...(byId.get(id) || {}) })));

      const matches = await supabase.from('matches').select('result').in('user_id', ids).limit(500);
      if (matches.error) throw matches.error;
      const results = matches.data || [];
      setWins(results.filter((m: any) => /win/i.test(String(m.result || ''))).length);
      setLosses(results.filter((m: any) => /loss/i.test(String(m.result || ''))).length);
      setDraws(results.filter((m: any) => /draw|tie/i.test(String(m.result || ''))).length);

      const since = new Date();
      since.setDate(since.getDate() - 6);
      const groupRows = await supabase.from('training_groups').select('id').eq('coach_user_id', profile.user_id).eq('active', true);
      if (groupRows.error) throw groupRows.error;
      const groupIds = (groupRows.data || []).map((g:any)=>g.id);
      const sessionRows = groupIds.length ? await supabase.from('training_group_sessions').select('id,session_date').in('group_id',groupIds).gte('session_date',since.toISOString().slice(0,10)).neq('status','cancelled').order('session_date',{ascending:true}) : {data:[],error:null} as any;
      if (sessionRows.error) throw sessionRows.error;
      const sessionIds = (sessionRows.data || []).map((s:any)=>s.id);
      const attendanceRows = sessionIds.length ? await supabase.from('training_group_attendance').select('session_id,athlete_user_id,status').in('session_id',sessionIds).in('status',['present','late']) : {data:[],error:null} as any;
      if (attendanceRows.error) throw attendanceRows.error;
      const attendedBySession = new Map<string,number>();
      for (const a of attendanceRows.data || []) attendedBySession.set(a.session_id,(attendedBySession.get(a.session_id)||0)+1);
      const points: DayPoint[] = [];
      for (let i = 6; i >= 0; i -= 1) {
        const d = new Date(); d.setDate(d.getDate()-i);
        const key=`${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`;
        const todays=(sessionRows.data||[]).filter((s:any)=>String(s.session_date).slice(0,10)===key);
        points.push({label:d.toLocaleDateString(undefined,{weekday:'short'}).slice(0,2),sessions:todays.length,attended:todays.reduce((n:number,s:any)=>n+(attendedBySession.get(s.id)||0),0)});
      }
      setTrainingPoints(points);
    } else {
      setAthletes([]);
      setWins(0); setLosses(0); setDraws(0);
      setTrainingPoints(['M','T','W','T','F','S','S'].map(label => ({ label, sessions: 0, attended: 0 })));
    }

    const approval = await supabase.from('coach_approval_requests').select('id', { count: 'exact', head: true }).eq('coach_user_id', profile.user_id).eq('status', 'pending');
    if (approval.error) throw approval.error;
    setApprovals(approval.count || 0);
    const tournaments = await supabase.from('tournaments').select('id', { count: 'exact', head: true }).eq('coach_user_id', profile.user_id).gte('starts_at', new Date().toISOString());
    if (tournaments.error) throw tournaments.error;
    setEvents(tournaments.count || 0);

    if (profile.profile_image_path) {
      const signed = await supabase.storage.from('avatars').createSignedUrl(String(profile.profile_image_path), 3600);
      setAvatar(signed.data?.signedUrl || null);
    } else setAvatar(null);
  }, [profile?.user_id, profile?.profile_image_path, syncVersion]);

  const refresh=async()=>{setRefreshing(true);try{await load()}catch(e){setLoadError(e instanceof Error?e.message:'Coach dashboard data failed to load.');setCoachAccess((current:any)=>({...current,loading:false,failed:true}));}finally{setRefreshing(false)}};

 useEffect(() => { void load().catch(e=>{setLoadError(e instanceof Error?e.message:'Coach dashboard data failed to load.');setCoachAccess((current:any)=>({...current,loading:false,failed:true}));}); }, [load]);

  const totalMatches = wins + losses + draws;
  const recordText = totalMatches ? String(wins) + 'W · ' + String(losses) + 'L' + (draws ? ' · ' + String(draws) + 'D' : '') : 'No match data yet';
  const firstName = (profile?.full_name || 'Coach').split(' ')[0];
  const initial = (profile?.full_name || 'C').slice(0, 1).toUpperCase();
  const totalTraining = useMemo(() => trainingPoints.reduce((sum, p) => sum + p.sessions, 0), [trainingPoints]);
  const totalAttended = useMemo(() => trainingPoints.reduce((sum, p) => sum + p.attended, 0), [trainingPoints]);
  const hasCoachWorkspace = !!coachAccess.paid || !!coachAccess.seat;
  const winRate = totalMatches ? Math.round((wins / totalMatches) * 100) : 0;

  if (coachAccess.loading) {
    return <Screen><View style={{ paddingTop: 32 }}><Card><Text style={{ color: c.text, fontWeight: '900' }}>Checking Coach access…</Text><Text style={{ color: c.muted, fontSize: 10, marginTop: 5 }}>Verifying your Coach plan and Academy seat.</Text></Card></View></Screen>;
  }
  if (coachAccess.failed) {
    return <Screen><View style={{ paddingTop: 32, gap: 12 }}><Card><Text style={{ color: c.danger, fontSize: 15, fontWeight: '900' }}>Could not verify Coach access</Text><Text style={{ color: c.muted, fontSize: 11, lineHeight: 17, marginTop: 6 }}>{loadError||'Check your connection and retry. Your Coach access has not been changed.'}</Text><Pressable onPress={()=>void refresh()}><Text style={{ color: c.accentBright, fontSize: 11, fontWeight: '900', marginTop: 12 }}>RETRY ACCESS CHECK →</Text></Pressable></Card></View></Screen>;
  }

  if (!coachAccess.loading && !hasCoachWorkspace) {
    return <Screen><View style={{ gap: 14, paddingTop: 24 }}>
      <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10 }}><Image source={require('@/assets/logo.png')} style={{ width: 44, height: 44, borderRadius: 13 }} contentFit="cover"/><View><Text style={{ color: c.text, fontSize: 17, fontWeight: '900', letterSpacing: 2 }}>ATHLETEN</Text><Text style={{ color: c.muted, fontSize: 9, fontWeight: '800' }}>COACH ACCOUNT</Text></View></View>
      <Card><Text style={{ color: c.text, fontSize: 22, fontWeight: '900' }}>Activate your Coach workspace</Text><Text style={{ color: c.muted, fontSize: 12, lineHeight: 19, marginTop: 7 }}>Choose a Coach plan or connect to an Academy that can assign you an active sponsored Coach seat. Your personal account and data remain yours.</Text></Card>
      <Pressable onPress={() => router.push('/plans')}><Card><Text style={{ color: c.accentBright, fontSize: 15, fontWeight: '900' }}>Plans</Text><Text style={{ color: c.muted, fontSize: 10, marginTop: 4 }}>Activate an independent Coach subscription</Text></Card></Pressable>
      <Pressable onPress={() => router.push('/coach-profile')}><Card><Text style={{ color: c.accentBright, fontSize: 15, fontWeight: '900' }}>Connect Academy</Text><Text style={{ color: c.muted, fontSize: 10, marginTop: 4 }}>Enter the connection code provided by your Academy</Text></Card></Pressable>
      <Pressable onPress={() => router.push('/support')}><Card><Text style={{ color: c.accentBright, fontSize: 15, fontWeight: '900' }}>Support</Text><Text style={{ color: c.muted, fontSize: 10, marginTop: 4 }}>Get help with your Coach account</Text></Card></Pressable>
    </View></Screen>;
  }

  return <Screen bottomBar={<CoachNav active="home" />}>
    <View style={{ gap: 18 }}>
      {loadError?<Card><Text style={{color:c.danger,fontSize:12,fontWeight:'900'}}>Dashboard data needs attention</Text><Text style={{color:c.muted,fontSize:10,marginTop:4}}>{loadError}</Text><Pressable onPress={()=>void refresh()}><Text style={{color:c.accentBright,fontSize:10,fontWeight:'900',marginTop:8}}>RETRY LOADING →</Text></Pressable></Card>:null}
      <View style={{ flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingTop: 2 }}>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 9 }}>
          <Image source={require('@/assets/logo.png')} style={{ width: 42, height: 42, borderRadius: 13 }} contentFit="cover" />
          <View><Text style={{ color: c.text, fontSize: 15, fontWeight: '900', letterSpacing: 2.2 }}>ATHLETEN</Text><Text style={{ color: c.muted, fontSize: 7, fontWeight: '800', letterSpacing: 1 }}>COACH PERFORMANCE</Text></View>
        </View>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 12 }}>
          <Pressable onPress={()=>void refresh()} disabled={refreshing} hitSlop={8} style={{width:34,height:40,alignItems:'center',justifyContent:'center'}}><Icon name="refresh" size={19} color={refreshing?c.muted:c.accentBright}/></Pressable>
          <Pressable onPress={() => router.push('/coach-notifications')} hitSlop={8} style={{ width: 34, height: 40, alignItems: 'center', justifyContent: 'center' }}><BellIcon /></Pressable>
          <Pressable onPress={() => router.push('/coach-profile')} style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
            {avatar ? <Image source={{ uri: avatar }} style={{ width: 48, height: 48, borderRadius: 24 }} contentFit="cover" /> : <View style={{ width: 48, height: 48, borderRadius: 24, backgroundColor: '#17335e', alignItems: 'center', justifyContent: 'center' }}><Text style={{ color: '#6faaff', fontSize: 20, fontWeight: '900' }}>{initial}</Text></View>}
            <View><Text style={{ color: c.text, fontSize: 15, fontWeight: '900' }}>{firstName}</Text><Text style={{ color: c.muted, fontSize: 10, marginTop: 2 }}>View profile ›</Text></View>
          </Pressable>
        </View>
      </View>

      <View style={{ gap: 6 }}>
        <Text style={{ color: c.muted, fontSize: 11, fontWeight: '900', letterSpacing: 2 }}>{greeting()}</Text>
        <Text style={{ color: c.text, fontSize: 38, lineHeight: 43, fontWeight: '900' }}>{firstName}<Text style={{ color: c.accentBright }}>.</Text></Text>
        <Text style={{ color: c.muted, fontSize: 15, lineHeight: 22, fontWeight: '700' }}>Train. Compete. Develop. <Text style={{ color: c.textSecondary }}>All in one place.</Text></Text>
      <PlanSection />
      </View>

      <Card><Text style={{ color: c.text, fontSize: 14, fontWeight: '900' }}>Coach access</Text><View style={{ flexDirection: 'row', justifyContent: 'space-between', marginTop: 9 }}><Text style={{ color: c.muted, fontSize: 10 }}>Workspace access</Text><Text style={{ color: c.success, fontSize: 10, fontWeight: '900' }}>{coachAccess.paid ? 'Personal Coach plan' : 'Academy-sponsored seat'}</Text></View>{coachAccess.academyName ? <View style={{ flexDirection: 'row', justifyContent: 'space-between', marginTop: 7 }}><Text style={{ color: c.muted, fontSize: 10 }}>Academy</Text><Text style={{ color: c.text, fontSize: 10, fontWeight: '800' }}>{coachAccess.academyName}</Text></View> : null}{coachAccess.seat ? <View style={{ flexDirection: 'row', justifyContent: 'space-between', marginTop: 7 }}><Text style={{ color: c.muted, fontSize: 10 }}>Sponsored seat</Text><Text style={{ color: c.success, fontSize: 10, fontWeight: '800' }}>Active · {coachAccess.seat.seat_type}</Text></View> : null}</Card>

      <View style={{gap:10}}>
        <View style={{flexDirection:'row',justifyContent:'space-between',alignItems:'center'}}>
          <View><Text style={{color:c.text,fontSize:20,fontWeight:'900'}}>Training schedule</Text><Text style={{color:c.muted,fontSize:10,marginTop:2}}>Your next Academy and Coach sessions</Text></View>
          <Pressable onPress={()=>router.push('/coach-training')}><Text style={{color:c.accentBright,fontSize:12,fontWeight:'900'}}>View all ›</Text></Pressable>
        </View>
        {upcomingSessions.length?upcomingSessions.slice(0,3).map((item:any)=><Pressable key={item.id} onPress={()=>router.push('/coach-training')}><Card><View style={{flexDirection:'row',alignItems:'center',gap:12}}>
          <View style={{width:48,height:52,borderRadius:13,backgroundColor:c.accentSoft,alignItems:'center',justifyContent:'center'}}><Text style={{color:c.accentBright,fontSize:17,fontWeight:'900'}}>{new Date(String(item.session_date).slice(0,10)+'T12:00:00').getDate()}</Text><Text style={{color:c.muted,fontSize:8,fontWeight:'900'}}>{dateLabel(item.session_date).slice(0,2)}</Text></View>
          <View style={{flex:1}}><Text style={{color:c.text,fontSize:13,fontWeight:'900'}} numberOfLines={1}>{item.title||'Training session'}</Text><Text style={{color:c.muted,fontSize:10,marginTop:3}}>{dateLabel(item.session_date)} · {item.group_name} · {String(item.start_time||'').slice(0,5)||'Time not set'}</Text><Text style={{color:c.muted,fontSize:9,marginTop:2}}>{item.venue||'Venue not set'}</Text></View><Icon name="arrow" size={16} color={c.accentBright}/>
        </View></Card></Pressable>):<Card><Text style={{color:c.text,fontWeight:'900'}}>No upcoming sessions</Text><Text style={{color:c.muted,fontSize:10,lineHeight:15}}>Create a session or check your assigned Academy schedule. New sessions will appear here.</Text><Pressable onPress={()=>router.push('/coach-training')}><Text style={{color:c.accentBright,fontSize:11,fontWeight:'900'}}>OPEN TRAINING CENTER →</Text></Pressable></Card>}
      </View>

      <Pressable onPress={() => router.push('/coach-athletes')}>
        <Card><View style={{ flexDirection: 'row', minHeight: 92 }}>
          <View style={{ flex: 1, flexDirection: 'row', alignItems: 'center', gap: 10 }}><IconTile icon="athlete" tone="blue" /><View><Text style={{ color: c.muted, fontSize: 11 }}>Your Athletes</Text><Text style={{ color: c.text, fontSize: 26, fontWeight: '900', marginTop: 2 }}>{athletes.length}</Text><Text style={{ color: c.muted, fontSize: 10 }}>Active athletes</Text></View></View>
          <View style={{ width: 1, backgroundColor: c.borderStrong, marginVertical: 5 }} />
          <View style={{ flex: 1, flexDirection: 'row', alignItems: 'center', gap: 10, paddingLeft: 14 }}><IconTile icon="calendar" tone="blue" /><View><Text style={{ color: c.muted, fontSize: 11 }}>Upcoming Events</Text><Text style={{ color: c.text, fontSize: 26, fontWeight: '900', marginTop: 2 }}>{events}</Text><Text style={{ color: c.muted, fontSize: 10 }}>Scheduled</Text></View></View>
        </View></Card>
      </Pressable>

      <View style={{ flexDirection: 'row', flexWrap: 'wrap', justifyContent: 'space-between', rowGap: 10 }}>
        <ActionCard icon="people" tone="blue" title="Athletes" subtitle="Manage your team" onPress={() => router.push('/coach-athletes')} />
        <ActionCard icon="training" tone="green" title="Training" subtitle="Plans & progress" onPress={() => router.push('/coach-training')} />
        <ActionCard icon="calendar" tone="blue" title="Attendance" subtitle="Mark & review attendance" onPress={() => router.push('/coach-training')} />
        <ActionCard icon="event" tone="red" title="Competitions" subtitle="Tournaments & results" onPress={() => router.push('/coach-competition')} />
        <ActionCard icon="message" tone="purple" title="Messages" subtitle="Chat with your team" onPress={() => router.push('/messages')} />
      </View>

      <View style={{ gap: 10 }}>
        <View style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' }}><Text style={{ color: c.text, fontSize: 20, fontWeight: '900' }}>Performance</Text><Pressable onPress={() => router.push('/coach-competition')}><Text style={{ color: c.accentBright, fontSize: 13, fontWeight: '900' }}>Competition ›</Text></Pressable></View>
        <Card><View style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' }}><View><Text style={{ color: c.text, fontSize: 15, fontWeight: '900' }}>Training attendance</Text><Text style={{ color: c.muted, fontSize: 10, marginTop: 2 }}>Last 7 days · {totalAttended} athlete attendances</Text></View><Text style={{ color: c.accentBright, fontSize: 18, fontWeight: '900' }}>{totalTraining} sessions</Text></View><TrainingChart points={trainingPoints} /></Card>
        <View style={{ flexDirection: 'row', gap: 8 }}><Card><Text style={{ color: c.accentBright, fontSize: 20, fontWeight: '900' }}>{wins}</Text><Text style={{ color: c.muted, fontSize: 9 }}>Wins</Text></Card><Card><Text style={{ color: c.text, fontSize: 20, fontWeight: '900' }}>{losses}</Text><Text style={{ color: c.muted, fontSize: 9 }}>Losses</Text></Card><Card><Text style={{ color: c.text, fontSize: 13, fontWeight: '900' }}>{winRate}%</Text><Text style={{ color: c.muted, fontSize: 9 }}>Win rate</Text></Card></View>
      </View>

      <View style={{ gap: 10 }}>
        <View style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' }}><Text style={{ color: c.text, fontSize: 20, fontWeight: '900' }}>Recent Activity</Text><Pressable onPress={() => router.push('/coach-notifications')}><Text style={{ color: c.accentBright, fontSize: 13, fontWeight: '900' }}>View all ›</Text></Pressable></View>
        <Pressable onPress={() => router.push('/coach-notifications')}><Card><View style={{ flexDirection: 'row', alignItems: 'center', gap: 13, minHeight: 72 }}><IconTile icon="warning" tone={approvals ? 'red' : 'slate'} /><View style={{ flex: 1 }}><Text style={{ color: c.text, fontSize: 14, fontWeight: '900' }}>{approvals ? String(approvals) + ' athlete request' + (approvals === 1 ? '' : 's') + ' waiting' : 'Everything is up to date'}</Text><Text style={{ color: c.muted, fontSize: 10, lineHeight: 16, marginTop: 3 }}>{approvals ? 'Open notifications to review pending connections.' : 'New coaching activity and alerts will appear here.'}</Text></View><Text style={{ color: c.muted, fontSize: 24 }}>›</Text></View></Card></Pressable>
      </View>

      <View style={{ gap: 10 }}>
        <View style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' }}><Text style={{ color: c.text, fontSize: 20, fontWeight: '900' }}>Quick tools</Text><Pressable onPress={() => router.push('/coach-more')}><Text style={{ color: c.accentBright, fontSize: 13, fontWeight: '900' }}>More ›</Text></Pressable></View>
        <Pressable onPress={() => router.push('/scanner')}><Card accent><View style={{ flexDirection: 'row', alignItems: 'center', gap: 12 }}><IconTile icon="ai" tone="blue" /><View style={{ flex: 1 }}><Text style={{ color: c.accentBright, fontSize: 9, fontWeight: '900', letterSpacing: 1 }}>COACH TOOL</Text><Text style={{ color: c.text, fontSize: 15, fontWeight: '900', marginTop: 3 }}>Tournament Scanner</Text><Text style={{ color: c.muted, fontSize: 10, lineHeight: 15, marginTop: 2 }}>Scan an official event source and track changes.</Text></View><Text style={{ color: c.accentBright, fontSize: 24 }}>›</Text></View></Card></Pressable>
      </View>
    </View>
  
  
</Screen>;
}
