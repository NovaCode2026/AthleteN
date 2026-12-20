// @ts-nocheck
import { getIndiaDateIso } from '@/lib/format-date.mjs';
import { useEffect,useRef,useState } from 'react';
import { AppState,Pressable,Text,View } from 'react-native';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { useRouter } from 'expo-router';
import { useAuth } from '@/context/AuthContext';
import { supabase } from '@/lib/supabase';
import { Screen,Header,Card,Button,Field,c } from '@/components/mobile-ui';

const blocks=(d:string)=>d==='poomsae'?['Warm-up','Stance & balance','Poomsae technique','Speed & precision','Performance reps','Cooldown']:['Warm-up','Footwork','Kicks','Defence','Sparring','Conditioning','Cooldown'];
type TimerState={elapsedMs:number;startedAt:number|null};
const emptyTimer:TimerState={elapsedMs:0,startedAt:null};
export default function TrainingSession(){
 const {session,profile}=useAuth();const router=useRouter();const discipline=String(profile?.discipline||'').toLowerCase();const isPoomsae=discipline==='poomsae';
 const [running,setRunning]=useState(false);const [seconds,setSeconds]=useState(0);const [timerReady,setTimerReady]=useState(false);const [title,setTitle]=useState('');const [notes,setNotes]=useState('');const [busy,setBusy]=useState(false);
 const timerRef=useRef<TimerState>(emptyTimer);const storageKey=useRef('');
 const userId=session?.user?.id;
 const getElapsedMs=()=>{const t=timerRef.current;return t.elapsedMs+(t.startedAt===null?0:Math.max(0,Date.now()-t.startedAt))};
 const syncDisplay=()=>setSeconds(Math.floor(getElapsedMs()/1000));
 const persist=async(next:TimerState)=>{timerRef.current=next;syncDisplay();if(storageKey.current)await AsyncStorage.setItem(storageKey.current,JSON.stringify(next));};
 useEffect(()=>{if(!userId)return;storageKey.current=`athleten:training-session-timer:${userId}:${discipline||'unknown'}`;let cancelled=false;(async()=>{try{const raw=await AsyncStorage.getItem(storageKey.current);if(raw){const parsed=JSON.parse(raw);if(typeof parsed.elapsedMs==='number'&&(parsed.startedAt===null||typeof parsed.startedAt==='number')){timerRef.current=parsed;setRunning(parsed.startedAt!==null);syncDisplay();}}}catch{}if(!cancelled)setTimerReady(true)})();return()=>{cancelled=true}},[userId,discipline]);
 useEffect(()=>{if(!timerReady)return;const id=setInterval(syncDisplay,250);const sub=AppState.addEventListener('change',state=>{if(state==='active')syncDisplay()});return()=>{clearInterval(id);sub.remove()}},[timerReady]);
 const toggle=async()=>{if(!timerReady)return;if(timerRef.current.startedAt===null){await persist({...timerRef.current,startedAt:Date.now()});setRunning(true);}else{await persist({elapsedMs:getElapsedMs(),startedAt:null});setRunning(false);}};
 const finish=async()=>{if(!session||getElapsedMs()<1000||busy)return;setBusy(true);const totalSeconds=Math.floor(getElapsedMs()/1000);const mins=Math.max(1,Math.round(totalSeconds/60));const {error}=await supabase.from('training_sessions').insert({user_id:session.user.id,title:title.trim()||((profile?.discipline||'Taekwondo')+' session'),session_date:getIndiaDateIso(),minutes:mins,intensity:'Session Mode',notes:notes.trim()||null,discipline:profile?.discipline||null,sport:'taekwondo'});setBusy(false);if(error)return;await AsyncStorage.removeItem(storageKey.current);timerRef.current=emptyTimer;setSeconds(0);setRunning(false);router.replace('/training')};
 const hh=String(Math.floor(seconds/3600)).padStart(2,'0'),mm=String(Math.floor((seconds%3600)/60)).padStart(2,'0'),ss=String(seconds%60).padStart(2,'0');
 if(!['kyorugi','poomsae'].includes(discipline))return <Screen><Header back eyebrow="TAEKWONDO TRAINING" title="Choose your discipline" subtitle="Select Taekwondo, then choose Kyorugi or Poomsae in your profile before starting a session."/><Card accent><Button title="OPEN PROFILE & SELECT" onPress={()=>router.push('/profile')}/></Card></Screen>;
 return <Screen><Header back eyebrow={isPoomsae?"POOMSAE TRAINING MODE":"KYORUGI TRAINING MODE"} title={isPoomsae?"Poomsae Session":"Kyorugi Session"} subtitle={isPoomsae?"Track a focused form-practice session with Poomsae-specific stages.":"Track a sparring and conditioning session with Kyorugi-specific stages."}/>
 <Card accent><Text style={{color:c.accentBright,fontSize:9,fontWeight:'900',letterSpacing:1.2}}>{isPoomsae?"LIVE POOMSAE SESSION":"LIVE KYORUGI SESSION"}</Text><Text style={{color:c.text,fontSize:54,fontWeight:'900',letterSpacing:2,textAlign:'center',marginVertical:10}}>{hh}:{mm}:{ss}</Text><View style={{flexDirection:'row',gap:9}}><Button title={!timerReady?'LOADING…':running?'PAUSE':'START'} onPress={toggle}/><Button title="FINISH & SAVE" onPress={finish} busy={busy} secondary/></View><Text style={{color:c.muted,fontSize:10,marginTop:8}}>{running?'Timer continues when AthleteN is in the background or the screen is locked.':'Timer is saved locally and can be resumed later.'}</Text></Card>
 <Field label="SESSION NAME" value={title} onChangeText={setTitle} placeholder={isPoomsae?'Poomsae performance session':'Kyorugi sparring session'}/>
 <Field label="SESSION NOTES" value={notes} onChangeText={setNotes} placeholder="What did you work on?" />
 <Card><Text style={{color:c.muted,fontSize:8,fontWeight:'900',letterSpacing:1.2}}>SUGGESTED FLOW</Text>{blocks(profile?.discipline).map((x,i)=><View key={x} style={{flexDirection:'row',alignItems:'center',gap:10,paddingVertical:8,borderBottomWidth:i===blocks(profile?.discipline).length-1?0:1,borderBottomColor:c.border}}><Text style={{color:c.accentBright,fontWeight:'900',width:22}}>{i+1}</Text><Text style={{color:c.text,fontSize:12,fontWeight:'800'}}>{x}</Text></View>)}</Card>
 <Card><Text style={{color:c.text,fontSize:13,fontWeight:'900'}}>Why this exists</Text><Text style={{color:c.muted,fontSize:10,lineHeight:16}}>It uses the same training_sessions table as the existing Training screen, so there is one training history instead of two.</Text></Card>
 </Screen>;
}
