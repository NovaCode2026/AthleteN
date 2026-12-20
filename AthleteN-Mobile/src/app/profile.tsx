// @ts-nocheck
import { formatDateDmy, getIndiaDateIso } from "../lib/format-date.mjs";
import { useNavigationScrollToTop } from '@/components/mobile-ui';
import { useCallback, useEffect, useState } from 'react';
import { ActivityIndicator, Pressable, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';
import { Image } from 'expo-image';
import * as ImagePicker from 'expo-image-picker';
import { Colors } from '@/constants/theme';
import { Icon } from '@/components/mobile-ui';
import { useAuth } from '@/context/AuthContext';
import { supabase } from '@/lib/supabase';
import { useRouter } from 'expo-router';
import { PerformanceLine } from '@/components/performance-chart';
import { Screen } from '@/components/mobile-ui';
import AthleteNLogo from '@/components/athleten-logo';
import { DateField } from '@/components/date-field';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

const c = Colors.dark;
const rewardsCentreVisible = __DEV__ || process.env.EXPO_PUBLIC_ATHLETEN_ADS_TEST_MODE === 'true';

function ScreenLikeProfile({router,profile,session,signOut,topInset=0}:{router:any;profile:any;session:any;signOut:()=>void;topInset?:number}){
  const scrollRef=useNavigationScrollToTop();
  return <ScrollView ref={scrollRef} style={s.screen} contentContainerStyle={[s.content,{paddingTop:Math.max(topInset,16)}]} showsVerticalScrollIndicator={false}>
    <View style={s.brandRow}><Text style={s.brand}>ATHLETEN</Text><Text style={s.brandSub}>ACADEMY PROFILE</Text></View>
    <View style={s.card}>
      <Text style={s.name}>{String(profile?.full_name||'Academy Admin')}</Text>
      <Text style={s.meta}>{String(profile?.username||'')} • Academy Admin</Text>
      <Text style={s.meta}>{profile?.role === 'coach' ? 'Coach account' : profile?.role === 'academy_admin' || profile?.role === 'academy' ? 'Academy account' : 'Athlete account'}</Text>
    </View>
    <Pressable onPress={()=>router.push('/academy')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>ACADEMY</Text><Text style={s.adminTitle}>Academy Dashboard</Text><Text style={s.meta}>Manage athletes, coaches, training, events and finance.</Text></View><Text style={s.adminArrow}>›</Text></Pressable>
    <Pressable onPress={()=>router.push('/academy-settings')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>SETTINGS</Text><Text style={s.adminTitle}>Academy Settings</Text><Text style={s.meta}>Configure your academy workspace.</Text></View><Text style={s.adminArrow}>›</Text></Pressable>
    <Pressable onPress={()=>router.push('/notification-settings')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>ALERTS</Text><Text style={s.adminTitle}>Notification Settings</Text><Text style={s.meta}>Manage academy notifications.</Text></View><Text style={s.adminArrow}>›</Text></Pressable>
    <Pressable onPress={signOut} style={s.signOut}><Text style={s.signOutText}>SIGN OUT</Text></Pressable>
  </ScrollView>
}

export default function ProfileScreen() {
  const { profile, session, signOut, refreshProfile } = useAuth();
  const insets=useSafeAreaInsets();
  const router = useRouter();
  const [name,setName]=useState(profile?.full_name||'');
  const [dob,setDob]=useState(String(profile?.date_of_birth||''));
  const [gender,setGender]=useState(String(profile?.gender||''));
  const [sport,setSport]=useState<'taekwondo'|''>(String(profile?.sport||'').toLowerCase()==='taekwondo'?'taekwondo':'');
  const [connectionCode,setConnectionCode]=useState('');
  const [discipline,setDiscipline]=useState<'kyorugi'|'poomsae'|null>(()=>{const current=String(profile?.discipline||'').toLowerCase();return current==='poomsae'?'poomsae':current==='kyorugi'?'kyorugi':null});
  const [weight,setWeight]=useState('');
  const [target,setTarget]=useState('');
  const [weights,setWeights]=useState<any[]>([]);
  const [goals,setGoals]=useState<any[]>([]);
  const [goalTitle,setGoalTitle]=useState('');
  const [goalDate,setGoalDate]=useState('');
  const [goalProgress,setGoalProgress]=useState('0');
  const [message,setMessage]=useState('');
  const [busy,setBusy]=useState(false);
  const [nutritionEnabled,setNutritionEnabled]=useState(profile?.role==='athlete'||!profile?.role);
  const [avatarUrl,setAvatarUrl]=useState<string|null>(null);
  const [avatarBusy,setAvatarBusy]=useState(false);

  const load=useCallback(async()=>{
    if(!session)return;
    const [w,g,n]=await Promise.all([
      supabase.from('weight_logs').select('id,logged_at,weight_kg,target_weight_kg,notes').eq('user_id',session.user.id).order('logged_at',{ascending:false}).limit(30),
      supabase.from('goals').select('id,title,target_date,status,progress,notes').eq('user_id',session.user.id).order('target_date',{ascending:true}),
      supabase.from('profiles').select('role').eq('user_id',session.user.id).maybeSingle()
    ]);
    if(w.error||g.error||n.error)setMessage(w.error?.message||g.error?.message||n.error?.message||'Could not load profile data.');
    if(profile?.profile_image_path){const signed=await supabase.storage.from('avatars').createSignedUrl(String(profile.profile_image_path),3600);setAvatarUrl(signed.data?.signedUrl||null)}else setAvatarUrl(null);
    setWeights(w.data||[]); setGoals(g.data||[]); setNutritionEnabled((n.data?.role||profile?.role)==='athlete');
  },[session]);
  useEffect(()=>{void load()},[load]);
  useEffect(()=>{setSport(String(profile?.sport||'').toLowerCase()==='taekwondo'?'taekwondo':'');const current=String(profile?.discipline||'').toLowerCase();setDiscipline(current==='poomsae'?'poomsae':current==='kyorugi'?'kyorugi':null)},[profile?.sport,profile?.discipline]);

  async function changePhoto(){
    if(!session)return;
    const permission=await ImagePicker.requestMediaLibraryPermissionsAsync();
    if(!permission.granted){setMessage('Photo library permission is required to choose a profile photo.');return}
    const result=await ImagePicker.launchImageLibraryAsync({mediaTypes:['images'],allowsEditing:true,aspect:[1,1],quality:.85});
    if(result.canceled||!result.assets[0]?.uri)return;
    setAvatarBusy(true);setMessage('');
    try{
      const asset=result.assets[0];const response=await fetch(asset.uri);const body=await response.arrayBuffer();
      const ext=(asset.fileName?.split('.').pop()||'jpg').toLowerCase().replace(/[^a-z0-9]/g,'')||'jpg';
      const path=session.user.id+'/'+Date.now()+'.'+ext;
      const upload=await supabase.storage.from('avatars').upload(path,body,{contentType:asset.mimeType||'image/jpeg',upsert:false,cacheControl:'3600'});
      if(upload.error)throw upload.error;
      const update=await supabase.from('profiles').update({profile_image_path:path}).eq('user_id',session.user.id);
      if(update.error)throw update.error;
      const signed=await supabase.storage.from('avatars').createSignedUrl(path,3600);setAvatarUrl(signed.data?.signedUrl||null);await refreshProfile();setMessage('Profile photo updated.');
    }catch(error){setMessage(error instanceof Error?error.message:'Could not update profile photo.')}finally{setAvatarBusy(false)}
  }

  async function saveProfile(){
    if(!session||!name.trim()||!dob.trim()||!gender.trim()||sport!=='taekwondo'||!discipline||!['kyorugi','poomsae'].includes(discipline)){setMessage('Complete your identity, choose Taekwondo, then choose Kyorugi or Poomsae.');return}
    if(profile?.date_of_birth && dob.trim()!==String(profile.date_of_birth)){setMessage('Date of birth is locked after first submission. Contact support to request a correction.');return}
    setBusy(true);setMessage('');
    try{
      const {error}=await supabase.from('profiles').update({full_name:name.trim(),date_of_birth:dob.trim(),gender:gender.trim(),sport:'taekwondo',discipline}).eq('user_id',session.user.id);
      if(error)throw error;
      if(connectionCode.trim()){
        const {error:connectError}=await supabase.rpc('connect_athlete_by_code',{p_code:connectionCode.trim().toUpperCase()});
        if(connectError){
          await refreshProfile();
          setMessage('Profile saved, but the coach or academy code could not be applied: '+connectError.message);
          return;
        }
        setConnectionCode('');
        await refreshProfile();
        setMessage('Profile saved and coach / academy connected.');
      }else{
        await refreshProfile();
        setMessage('Profile saved. You can connect to a coach or academy later using their code.');
      }
    }catch(error){
      setMessage(error instanceof Error?error.message:'Could not save your profile.');
    }finally{setBusy(false)}
  }
  async function addWeight(){
    const value=Number(weight); const t=target.trim()?Number(target):null;
    if(!session||!Number.isFinite(value)||value<=0){setMessage('Enter a valid weight.');return}
    setBusy(true);
    const {error}=await supabase.from('weight_logs').insert({user_id:session.user.id,logged_at:getIndiaDateIso(),weight_kg:value,target_weight_kg:t});
    setBusy(false); if(error)setMessage(error.message); else {setWeight('');setTarget('');setMessage('Weight saved.');await load()}
  }
  async function addGoal(){
    if(!session||!goalTitle.trim()){setMessage('Goal title is required.');return}
    const p=Math.max(0,Math.min(100,Number(goalProgress)||0));
    setBusy(true);
    const {error}=await supabase.from('goals').insert({user_id:session.user.id,title:goalTitle.trim(),target_date:goalDate.trim()||null,progress:p,status:p>=100?'completed':'active'});
    setBusy(false);if(error)setMessage(error.message);else{setGoalTitle('');setGoalDate('');setGoalProgress('0');setMessage('Goal saved.');await load()}
  }
  async function updateGoal(g:any,delta:number){
    const p=Math.max(0,Math.min(100,Number(g.progress)+delta));
    const {error}=await supabase.from('goals').update({progress:p,status:p>=100?'completed':'active'}).eq('id',g.id).eq('user_id',session?.user.id);
    if(error)setMessage(error.message);else await load()
  }
  async function remove(table:string,id:string){
    setBusy(true);const {error}=await supabase.from(table).delete().eq('id',id).eq('user_id',session?.user.id);setBusy(false);
    if(error)setMessage(error.message);else await load()
  }
  const isAdmin=profile?.role==='admin'||profile?.role==='super_admin';
  const isAcademyAdmin=profile?.role==='academy_admin'||profile?.role==='academy';
  if(isAcademyAdmin){
    return <ScreenLikeProfile router={router} profile={profile} session={session} signOut={signOut} topInset={insets.top} />;
  }
  const weightChart=[...weights].reverse().slice(-7).map(w=>({label:String(w.logged_at).slice(5,10).replace('-','/'),value:Number(w.weight_kg)}));

  return <ScrollView style={s.screen} contentContainerStyle={[s.content,{paddingTop:Math.max(insets.top,16)}]} showsVerticalScrollIndicator={false}>
    <View style={s.brandRow}><AthleteNLogo symbolOnly width={92} height={56} style={s.logo}/><Text style={s.brandSub}>ATHLETE PROFILE</Text></View>
    <View style={s.profileHero}><Pressable accessibilityRole="button" accessibilityLabel="Change profile photo" onPress={()=>void changePhoto()} disabled={avatarBusy} style={s.avatarWrap}>{avatarUrl?<Image source={{uri:avatarUrl}} style={s.avatar} contentFit="cover"/>:<View style={s.avatar}><Text style={s.avatarText}>{String(profile?.full_name||'A').slice(0,1).toUpperCase()}</Text></View>}<View style={s.photoBadge}><Text style={s.photoBadgeText}>{avatarBusy?'…':'+'}</Text></View></Pressable><View style={s.heroCopy}><Text style={s.name}>{String(profile?.full_name||'Athlete')}</Text><Text style={s.meta}>{discipline==='poomsae'?'Poomsae':discipline==='kyorugi'?'Kyorugi':'Discipline not selected'} • {profile?.role === 'coach' ? 'Coach account' : profile?.role === 'academy_admin' || profile?.role === 'academy' ? 'Academy account' : 'Athlete account'}</Text><Pressable onPress={()=>void changePhoto()}><Text style={s.changePhoto}>CHANGE PROFILE PHOTO</Text></Pressable></View><View style={s.liveDot}/></View>
    {rewardsCentreVisible ? (
      <Pressable onPress={()=>router.push('/rewards')} style={s.adminCard} accessibilityRole="button">
        <View style={s.adminCardCopy}><Text style={s.adminKicker}>ATHLETEN BENEFITS</Text><Text style={s.adminTitle}>Rewards Centre</Text><Text style={s.meta}>Internal rewarded-ad test controls.</Text></View><Text style={s.adminArrow}>›</Text>
      </Pressable>
    ) : null}

    <Section title="ATHLETE IDENTITY"><View style={s.card}>
      <Field label="Full name" value={name} onChangeText={setName} placeholder="Your full name"/><DateField label="Date of birth" value={dob} onChange={setDob} placeholder="Select date" disabled={!!profile?.date_of_birth} maxDate={getIndiaDateIso()}/>{profile?.date_of_birth?<Text style={s.meta}>Date of birth is locked after first submission. Contact support for a correction request.</Text>:null}<Field label="Gender" value={gender} onChangeText={setGender} placeholder="Gender"/><Text style={s.label}>1 · SPORT</Text><View style={s.choiceRow}><Choice title="🥋 Taekwondo" active={sport==='taekwondo'} onPress={()=>{if(sport!=='taekwondo'){setSport('taekwondo');setDiscipline(null)}}}/></View><Text style={s.meta}>Taekwondo is the only supported sport in this release. Additional sports will appear only after their own disciplines and tools are ready.</Text>
      <Field label="Coach / Academy connection code (optional)" value={connectionCode} onChangeText={setConnectionCode} placeholder="Enter coach or academy code" autoCapitalize="characters" autoCorrect={false}/><Text style={s.meta}>You can add the code later. Use the code provided by your coach or academy to connect your account.</Text>
      <Text style={s.label}>2 · TAEKWONDO DISCIPLINE</Text>{sport==='taekwondo'?<><View style={s.choiceRow}><Choice title="Kyorugi · Sparring" active={discipline==='kyorugi'} onPress={()=>setDiscipline('kyorugi')}/><Choice title="Poomsae · Forms" active={discipline==='poomsae'} onPress={()=>setDiscipline('poomsae')}/></View><Text style={s.meta}>Kyorugi opens sparring and bout tools. Poomsae opens form practice, repetitions, categories, score and placing records.</Text></>:<Text style={s.meta}>Select a sport first to see its available disciplines.</Text>}<Button title="SAVE PROFILE" onPress={saveProfile} busy={busy}/>
    </View></Section>

    <Section title="WEIGHT"><View style={s.card}>
      <View style={s.weightHero}><View><Text style={s.smallKicker}>LATEST</Text><Text style={s.weightValue}>{weights[0]?Number(weights[0].weight_kg).toFixed(1):'—'} <Text style={s.weightUnit}>KG</Text></Text></View><View style={s.weightBadge}><Text style={s.weightBadgeText}>{weights.length} LOGS</Text></View></View>
      <PerformanceLine title="Weight trend" subtitle="Latest saved measurements" data={weightChart} unit="kg" accent={c.success}/>
      <View style={s.inlineFields}><Field label="Current weight" value={weight} onChangeText={setWeight} placeholder="50.0" keyboardType="decimal-pad" compact/><Field label="Target" value={target} onChangeText={setTarget} placeholder="Optional" keyboardType="decimal-pad" compact/></View>
      <Button title="LOG WEIGHT" onPress={addWeight} busy={busy}/>
      {weights.slice(0,4).map(w=><View style={s.listRow} key={w.id}><View><Text style={s.listTitle}>{Number(w.weight_kg).toFixed(1)} kg</Text><Text style={s.meta}>{formatDateDmy(w.logged_at)}</Text></View><Pressable onPress={()=>remove('weight_logs',w.id)}><Text style={s.delete}>DELETE</Text></Pressable></View>)}
      {!weights.length?<Text style={s.meta}>No weight measurements saved yet.</Text>:null}
    </View></Section>

    <Section title="GOALS"><View style={s.card}>
      <Field label="Goal" value={goalTitle} onChangeText={setGoalTitle} placeholder="What are you working toward?"/><DateField label="Target date" value={goalDate} onChange={setGoalDate} placeholder="Select target date" minDate={getIndiaDateIso()}/><Field label="Starting progress %" value={goalProgress} onChangeText={setGoalProgress} placeholder="0" keyboardType="number-pad"/><Button title="ADD GOAL" onPress={addGoal} busy={busy}/>
      {goals.map(g=><View style={s.goalRow} key={g.id}><View style={s.goalTop}><Text style={s.listTitle}>{g.title}</Text><Text style={s.progressText}>{String(g.progress)}%</Text></View><View style={s.progressTrack}><View style={[s.progressFill,{width:`${Math.max(0,Math.min(100,Number(g.progress)))}%` as any}]}/></View><Text style={s.meta}>{g.target_date?formatDateDmy(g.target_date):'No target date'} • {String(g.status)}</Text><View style={s.goalActions}><Pressable style={s.smallButton} onPress={()=>updateGoal(g,-10)}><Text style={s.smallText}>−10</Text></Pressable><Pressable style={s.smallButton} onPress={()=>updateGoal(g,10)}><Text style={s.smallText}>+10</Text></Pressable><Pressable style={s.smallButton} onPress={()=>remove('goals',g.id)}><Text style={s.delete}>DELETE</Text></Pressable></View></View>)}
      {!goals.length?<Text style={s.meta}>No goals saved yet.</Text>:null}
    </View></Section>

    {message?<Text style={s.message}>{message}</Text>:null}
    <Text style={s.settingsSection}>ATHLETEN ACCOUNT</Text>
    <Pressable onPress={()=>router.push('/badges')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>ACHIEVEMENTS</Text><Text style={s.adminTitle}>My Badges</Text><Text style={s.meta}>View earned badges, founding status and AthleteN progression.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable>
    {isAdmin?<><Pressable onPress={()=>router.push('/admin-panel')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>{profile?.role==='super_admin'?'SUPER ADMIN':'ADMINISTRATION'}</Text><Text style={s.adminTitle}>Admin Control Center</Text><Text style={s.meta}>Manage users, roles, plans, feature flags, badges and audit activity.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable><Pressable onPress={()=>router.push('/admin-badges')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>BADGES</Text><Text style={s.adminTitle}>Badge Control</Text><Text style={s.meta}>Securely award and review badges from the admin workspace.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable></>:null}
    <Pressable onPress={()=>router.push('/plans')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>ACCOUNT TYPE</Text><Text style={s.adminTitle}>Account types</Text><Text style={s.meta}>Request a Coach or Academy workspace. All features are free during launch.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable>

    nutritionEnabled?<><Text style={s.settingsSection}>ATHLETE WELLNESS</Text><Pressable onPress={()=>router.push('/nutrition')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>FUEL & RECOVERY</Text><Text style={s.adminTitle}>Nutrition & Hydration</Text><Text style={s.meta}>Log meals, optional calories and hydration.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable></>:null

    <Text style={s.settingsSection}>MY TEAM</Text>
    <Pressable onPress={()=>router.push('/team')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>COACH & ACADEMY</Text><Text style={s.adminTitle}>Coach & Academy</Text><Text style={s.meta}>Connect with your coach or academy using their unique code.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable>

    <Text style={s.settingsSection}>ACCOUNT CONTROL</Text>
    <Pressable onPress={()=>router.push('/settings')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>SETTINGS</Text><Text style={s.adminTitle}>Central Settings</Text><Text style={s.meta}>Account, privacy, messaging, notifications, security, support and important controls.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable>

    <Text style={s.settingsSection}>PERSONALIZATION</Text>
    <Pressable onPress={()=>router.push('/navigation-settings')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>NAVIGATION</Text><Text style={s.adminTitle}>Customize Bottom Bar</Text><Text style={s.meta}>Choose and reorder the AthleteN features you want at the bottom.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable>
    <Pressable onPress={()=>router.push('/notification-settings')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>ALERTS</Text><Text style={s.adminTitle}>Notification Settings</Text><Text style={s.meta}>Control training, competition, coach and account alerts.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable>

    <Text style={s.settingsSection}>ATHLETE JOURNEY</Text>
    <Pressable onPress={()=>router.push('/athlete-journey')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>LONG-TERM DEVELOPMENT</Text><Text style={s.adminTitle}>Athlete Journey</Text><Text style={s.meta}>Seasons, competition journal, Fight IQ, techniques, challenges, records and milestones.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable>

    <Text style={s.settingsSection}>ATHLETEN FEATURES</Text>
    <Pressable onPress={()=>router.push('/explore')} style={s.adminCard}><View style={s.adminCardCopy}><Text style={s.adminKicker}>FEATURE HUB</Text><Text style={s.adminTitle}>More AthleteN Features</Text><Text style={s.meta}>Taekwondo Hub, Calendar, Medals, Documents, Messages and more.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable>

    <Text style={s.settingsSection}>SECURITY</Text>
    <Pressable onPress={()=>router.push('/change-password')} style={s.settingsRow}><Icon name="lock" size={18}/><View style={s.settingsCopy}><Text style={s.settingsTitle}>Password & Security</Text><Text style={s.meta}>Change your current password and manage account security.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable>
    <Pressable onPress={()=>router.push('/support')} style={s.settingsRow}><Icon name="info" size={18}/><View style={s.settingsCopy}><Text style={s.settingsTitle}>AthleteN Support</Text><Text style={s.meta}>Get help with your account or the app.</Text></View><Icon name="arrow" size={16} color={c.muted}/></Pressable>

    <Text style={s.settingsSection}>ACCOUNT ACTIONS</Text>
    <Pressable onPress={signOut} style={s.signOut}><Text style={s.signOutText}>SIGN OUT</Text></Pressable>  </ScrollView>
}

function Section({title,children}:{title:string;children:React.ReactNode}){return <View style={s.sectionBlock}><Text style={s.section}>{title}</Text>{children}</View>}
function Field({label,value,onChangeText,placeholder,keyboardType,compact,autoCapitalize,autoCorrect,editable=true}:{label:string;value:string;onChangeText:(v:string)=>void;placeholder:string;keyboardType?:any;compact?:boolean;autoCapitalize?:'none'|'sentences'|'words'|'characters';autoCorrect?:boolean;editable?:boolean}){return <View style={[s.field,compact&&s.compactField]}><Text style={s.label}>{label}</Text><TextInput value={value} onChangeText={onChangeText} placeholder={placeholder} placeholderTextColor={c.muted} keyboardType={keyboardType} autoCapitalize={autoCapitalize} autoCorrect={autoCorrect} editable={editable} style={s.input}/></View>}
function Choice({title,active,onPress}:{title:string;active:boolean;onPress:()=>void}){return <Pressable onPress={onPress} style={[s.choice,active&&s.choiceActive]}><Text style={[s.choiceText,active&&s.choiceTextActive]}>{title}</Text></Pressable>}
function Button({title,onPress,busy}:{title:string;onPress:()=>void;busy:boolean}){return <Pressable onPress={onPress} disabled={busy} style={s.button}>{busy?<ActivityIndicator color="#fff"/>:<Text style={s.buttonText}>{title}</Text>}</Pressable>}

const s=StyleSheet.create({
 screen:{flex:1,backgroundColor:c.background},content:{paddingHorizontal:18,paddingTop:16,paddingBottom:96,gap:14,width:'100%',maxWidth:900,alignSelf:'center'},brandRow:{flexDirection:'row',alignItems:'center',gap:12},logo:{width:92,height:56},brand:{color:c.text,fontSize:15,fontWeight:'900',letterSpacing:3.4},brandSub:{color:c.muted,fontSize:7,fontWeight:'800',letterSpacing:1.1},profileHero:{flexDirection:'row',alignItems:'center',backgroundColor:c.surfaceRaised,borderWidth:1,borderColor:c.borderStrong,borderRadius:23,padding:17,gap:13,shadowColor:'#000',shadowOpacity:.14,shadowRadius:14,elevation:2},avatarWrap:{width:56,height:56,alignItems:'center',justifyContent:'center'},avatarImage:{width:56,height:56,borderRadius:18},photoBadge:{position:'absolute',right:-2,bottom:-2,width:20,height:20,borderRadius:10,backgroundColor:c.accent,alignItems:'center',justifyContent:'center'},photoBadgeText:{color:'#fff',fontSize:11,fontWeight:'900'},changePhoto:{color:c.accentBright,fontSize:9,fontWeight:'900'},avatar:{width:56,height:56,borderRadius:18,backgroundColor:c.accentDeep,borderWidth:1,borderColor:c.accent,alignItems:'center',justifyContent:'center'},avatarText:{color:c.accentBright,fontSize:22,fontWeight:'900'},heroCopy:{flex:1,minWidth:0},name:{color:c.text,fontSize:20,fontWeight:'900'},liveDot:{width:9,height:9,borderRadius:5,backgroundColor:c.success},sectionBlock:{gap:7},section:{color:c.muted,fontSize:9,fontWeight:'900',letterSpacing:1.5},card:{backgroundColor:c.surface,borderWidth:1,borderColor:c.borderStrong,borderRadius:20,padding:16,gap:12,shadowColor:'#000',shadowOpacity:.12,shadowRadius:12,elevation:2},field:{gap:5},compactField:{flex:1},label:{color:c.textSecondary,fontSize:10,fontWeight:'800'},input:{backgroundColor:c.background,borderWidth:1,borderColor:c.borderStrong,borderRadius:13,color:c.text,padding:13,fontSize:14},choiceRow:{flexDirection:'row',gap:8},choice:{flex:1,borderWidth:1,borderColor:c.border,borderRadius:12,padding:12,alignItems:'center'},choiceActive:{backgroundColor:c.accentSoft,borderColor:c.accent},choiceText:{color:c.textSecondary,fontSize:12,fontWeight:'800'},choiceTextActive:{color:c.accentBright},button:{backgroundColor:c.accent,borderRadius:14,padding:14,alignItems:'center',shadowColor:c.accent,shadowOpacity:.2,shadowRadius:10,elevation:2},buttonText:{color:'#fff',fontSize:10,fontWeight:'900',letterSpacing:1},weightHero:{flexDirection:'row',justifyContent:'space-between',alignItems:'center'},smallKicker:{color:c.muted,fontSize:8,fontWeight:'900',letterSpacing:1.3},weightValue:{color:c.text,fontSize:30,fontWeight:'900'},weightUnit:{color:c.muted,fontSize:10},weightBadge:{backgroundColor:c.accentSoft,borderRadius:999,paddingHorizontal:10,paddingVertical:6},weightBadgeText:{color:c.accentBright,fontSize:8,fontWeight:'900'},inlineFields:{flexDirection:'row',gap:9},listRow:{flexDirection:'row',justifyContent:'space-between',alignItems:'center',borderTopWidth:1,borderTopColor:c.border,paddingTop:10},listTitle:{color:c.text,fontSize:13,fontWeight:'800'},meta:{color:c.muted,fontSize:11,lineHeight:17},delete:{color:c.danger,fontSize:8,fontWeight:'900'},goalRow:{backgroundColor:c.background,borderWidth:1,borderColor:c.border,borderRadius:13,padding:12,gap:8},goalTop:{flexDirection:'row',justifyContent:'space-between',gap:8},progressText:{color:c.accentBright,fontSize:10,fontWeight:'900'},progressTrack:{height:6,borderRadius:4,backgroundColor:c.border,overflow:'hidden'},progressFill:{height:'100%',backgroundColor:c.accent,borderRadius:4},goalActions:{flexDirection:'row',gap:7},smallButton:{borderWidth:1,borderColor:c.border,borderRadius:9,paddingHorizontal:10,paddingVertical:7},smallText:{color:c.text,fontSize:9,fontWeight:'800'},message:{color:c.accentBright,fontSize:11},adminCard:{flexDirection:'row',alignItems:'center',backgroundColor:c.surfaceRaised,borderWidth:1,borderColor:c.borderStrong,borderLeftWidth:3,borderLeftColor:c.accentBright,borderRadius:19,padding:17,gap:13,minHeight:102,shadowColor:'#000',shadowOpacity:.12,shadowRadius:12,elevation:2},adminCardCopy:{flex:1,minWidth:0,gap:4},adminKicker:{color:c.accentBright,fontSize:9,fontWeight:'900',letterSpacing:1.4},adminTitle:{color:c.text,fontSize:16,fontWeight:'900',lineHeight:21},adminArrow:{color:c.muted,fontSize:28},settingsSection:{color:c.muted,fontSize:9,fontWeight:'900',letterSpacing:1.5,marginTop:8},settingsRow:{flexDirection:'row',alignItems:'center',gap:12,backgroundColor:c.surface,borderWidth:1,borderColor:c.borderStrong,borderRadius:18,padding:15},settingsIcon:{color:c.accentBright,fontSize:18},settingsCopy:{flex:1},settingsTitle:{color:c.text,fontSize:13,fontWeight:'800'},signOut:{borderWidth:1,borderColor:'#61303A',borderRadius:13,padding:13,alignItems:'center'},signOutText:{color:c.danger,fontSize:10,fontWeight:'900',letterSpacing:1}
});
