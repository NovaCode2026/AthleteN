import { useState } from 'react';
import { ActivityIndicator,Pressable,ScrollView,Text,TextInput,View,StyleSheet } from 'react-native';
import { useRouter } from 'expo-router';
import { useAuth } from '@/context/AuthContext';
import { supabase } from '@/lib/supabase';
import { Colors } from '@/constants/theme';

const c=Colors.dark;
const TOPICS=['Training Coach','Tournament Preparation','Match Analysis','Goal Suggestions','Performance Reports','Motivational Feedback','Recovery Advice'] as const;
const QUICK_QUESTIONS=['What should I focus on in my next practice?','Help me prepare for my next competition.','How can I review a recent match?'];

export default function AICoachScreen(){
 const {session,profile}=useAuth();const router=useRouter();
 const [busy,setBusy]=useState(false);
 const [topic,setTopic]=useState<(typeof TOPICS)[number]>('Training Coach');
 const [prompt,setPrompt]=useState('');const [turns,setTurns]=useState<{role:'user'|'assistant';content:string}[]>([]);
 const [providerConsent,setProviderConsent]=useState(false);
 const [error,setError]=useState('');


 async function ask(value?:string){
  const question=(value??prompt).trim();
  if(!question){setError('Enter a question first.');return}
  if(!session){setError('Sign in to use AI Coach.');return}
  if(!providerConsent){setError('Review and accept how AI Coach uses your records before sending a question.');return}
  setBusy(true);setError('');
  try{
   const baseUrl=(process.env.EXPO_PUBLIC_ATHLETEN_API_URL||'https://athleten.netlify.app').replace(/\/$/,'');
   const response=await fetch(baseUrl+'/.netlify/functions/ai-coach',{
    method:'POST',
    headers:{'Content-Type':'application/json',Authorization:'Bearer '+session.access_token},
    body:JSON.stringify({topic,prompt:question,messages:turns.slice(-10)})
   });
   const payload=await response.json().catch(()=>({}));
   if(!response.ok)throw new Error(payload?.error||'AI Coach is unavailable right now. Please try again later.');
   if(typeof payload?.answer!=='string'||!payload.answer.trim())throw new Error('AI Coach returned an empty response. Please try again.');
   setTurns(previous=>[...previous,{role:'user',content:question},{role:'assistant',content:payload.answer.trim()}]);setPrompt('');
  }catch(e){
   setError(e instanceof Error?e.message:'AI Coach could not complete the request.');
  }finally{setBusy(false)}
 }

 return <ScrollView style={s.screen} contentContainerStyle={s.content} keyboardShouldPersistTaps="handled">
  <View>
   <Text style={s.kicker}>ATHLETEN AI COACH · CONVERSATION</Text>
   <Text style={s.title}>Ask. Review. Improve.</Text>
   <Text style={s.sub}>Ask about your saved training, goals, competitions and results. Replies use records from this account; missing details are not guessed. Chat history stays on this screen and is cleared when you leave.</Text>
  </View>
  <View style={s.card}>
   <Text style={s.section}>CHOOSE A COACHING TOPIC</Text>
   <View style={s.topicWrap}>{TOPICS.map(x=><Pressable key={x} onPress={()=>setTopic(x)} style={[s.topic,topic===x&&s.topicActive]}><Text style={[s.topicText,topic===x&&s.topicTextActive]}>{x}</Text></Pressable>)}</View>
   <Text style={s.section}>YOUR QUESTION</Text>
   <TextInput value={prompt} onChangeText={setPrompt} placeholder="Describe your training question, match situation or goal…" placeholderTextColor={c.muted} style={s.input} multiline maxLength={4000} textAlignVertical="top"/>
   <View style={s.quickHead}><Text style={s.section}>QUICK QUESTIONS</Text></View>
   {QUICK_QUESTIONS.map(q=><Pressable key={q} onPress={()=>{setPrompt(q);setError('')}} style={s.quick}><Text style={s.quickText}>{q}</Text></Pressable>)}
   <Pressable accessibilityRole="checkbox" accessibilityState={{checked:providerConsent}} onPress={()=>setProviderConsent(value=>!value)} style={s.consentRow}>
    <View style={[s.consentBox,providerConsent&&s.consentBoxChecked]}><Text style={s.consentCheck}>{providerConsent?'✓':''}</Text></View>
    <Text style={s.consentText}>I understand that my question and selected training, competition, match, goal and medal records are sent to Groq, an external AI provider, to create replies. Weight and injury records are excluded.</Text>
   </Pressable>
   <Pressable onPress={()=>void ask()} disabled={busy} style={[s.ask,busy&&s.disabled]}>
    {busy?<ActivityIndicator color="#fff"/>:<Text style={s.askText}>ASK AI COACH</Text>}
   </Pressable>
   {error?<View style={s.errorBox}><Text style={s.errorText}>{error}</Text></View>:null}
   {turns.map((turn,index)=><View key={index} style={[s.answer,turn.role==='user'&&s.userMessage]}><Text style={s.answerLabel}>{turn.role==='user'?'YOU':'ATHLETEN AI COACH'}</Text><Text style={s.answerText}>{turn.content}</Text></View>)}
   {turns.length>0?<Pressable accessibilityRole="button" onPress={()=>setTurns([])}><Text style={s.link}>CLEAR THIS CHAT</Text></Pressable>:null}
  </View>
  <View style={s.distinction}>
   <Text style={s.distinctionTitle}>AI COACH ≠ ATHLETE INTELLIGENCE</Text>
   <Text style={s.distinctionText}>AI Coach answers the question you type. Athlete Intelligence is the separate dashboard that calculates charts, trends and summaries from records saved in your account.</Text>
   <Pressable onPress={()=>router.push('/ai')}><Text style={s.link}>OPEN ATHLETE INTELLIGENCE →</Text></Pressable>
  </View>
  <Text style={s.disclaimer}>AI guidance is general sports support, not medical advice or a replacement for your qualified coach or healthcare professional. The server may pause AI requests when account, subscription or budget checks are not ready.</Text>
 </ScrollView>;
}

const s=StyleSheet.create({
 screen:{flex:1,backgroundColor:c.background},content:{paddingHorizontal:18,paddingTop:16,paddingBottom:54,gap:15,width:'100%',maxWidth:900,alignSelf:'center'},
 kicker:{color:c.accentBright,fontSize:9,fontWeight:'900',letterSpacing:1.5},title:{color:c.text,fontSize:32,fontWeight:'900',letterSpacing:-.8,marginTop:5},sub:{color:c.muted,fontSize:12,lineHeight:18,marginTop:4},
 usageCard:{backgroundColor:c.surface,borderWidth:1,borderColor:c.borderStrong,borderRadius:19,padding:16,gap:10,shadowColor:'#000',shadowOpacity:.12,shadowRadius:12,elevation:2},usageTop:{flexDirection:'row',justifyContent:'space-between',alignItems:'center'},usageLabel:{color:c.muted,fontSize:8,fontWeight:'900',letterSpacing:1},usageValue:{color:c.text,fontSize:17,fontWeight:'900',marginTop:4},remaining:{color:c.accentBright,fontSize:10,fontWeight:'900'},track:{height:7,borderRadius:7,backgroundColor:c.background,overflow:'hidden'},fill:{height:7,borderRadius:7,backgroundColor:c.accent},hint:{color:c.muted,fontSize:9,lineHeight:14},
 card:{backgroundColor:c.surface,borderWidth:1,borderColor:c.borderStrong,borderRadius:21,padding:17,gap:12,shadowColor:'#000',shadowOpacity:.13,shadowRadius:13,elevation:2},section:{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1.3},topicWrap:{flexDirection:'row',flexWrap:'wrap',gap:7},topic:{borderWidth:1,borderColor:c.border,borderRadius:999,paddingHorizontal:10,paddingVertical:8},topicActive:{backgroundColor:c.accentSoft,borderColor:c.accent},topicText:{color:c.muted,fontSize:9,fontWeight:'800'},topicTextActive:{color:c.text},
 input:{minHeight:124,backgroundColor:c.background,borderWidth:1,borderColor:c.borderStrong,borderRadius:14,color:c.text,padding:14,fontSize:13,lineHeight:19},quickHead:{marginTop:2},quick:{borderWidth:1,borderColor:c.border,borderRadius:11,padding:10},quickText:{color:c.textSecondary,fontSize:10,fontWeight:'700'},ask:{minHeight:46,backgroundColor:c.accent,borderRadius:12,alignItems:'center',justifyContent:'center'},askText:{color:'#fff',fontSize:10,fontWeight:'900',letterSpacing:1},disabled:{opacity:.45},
 consentRow:{flexDirection:'row',alignItems:'flex-start',gap:9,paddingVertical:4},consentBox:{width:19,height:19,borderRadius:5,borderWidth:1,borderColor:c.borderStrong,alignItems:'center',justifyContent:'center'},consentBoxChecked:{backgroundColor:c.accent,borderColor:c.accent},consentCheck:{color:'#fff',fontSize:13,fontWeight:'900'},consentText:{flex:1,color:c.muted,fontSize:9,lineHeight:14},
 errorBox:{backgroundColor:'#321B22',borderWidth:1,borderColor:'#7A3545',borderRadius:12,padding:12},errorText:{color:c.danger,fontSize:10,fontWeight:'800',lineHeight:16},answer:{backgroundColor:c.accentSoft,borderWidth:1,borderColor:c.accentDeep,borderRadius:16,padding:16,gap:8},userMessage:{backgroundColor:c.background,borderColor:c.borderStrong},answerLabel:{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1},answerText:{color:c.text,fontSize:12,lineHeight:19},
 rewardShortcut:{flexDirection:'row',alignItems:'center',gap:12,backgroundColor:c.accentSoft,borderWidth:1,borderColor:c.borderStrong,borderRadius:15,padding:14},rewardShortcutTitle:{color:c.text,fontSize:12,fontWeight:'900'},rewardShortcutText:{color:c.muted,fontSize:10,lineHeight:15},rewardShortcutArrow:{color:c.accentBright,fontSize:26,fontWeight:'800'},
 distinction:{backgroundColor:c.surface,borderWidth:1,borderColor:c.border,borderRadius:16,padding:14,gap:7},distinctionTitle:{color:c.text,fontSize:9,fontWeight:'900',letterSpacing:1},distinctionText:{color:c.muted,fontSize:10,lineHeight:17},link:{color:c.accentBright,fontSize:9,fontWeight:'900',marginTop:4},disclaimer:{color:c.muted,fontSize:9,lineHeight:15}
});
