import { useState } from 'react';
import { ActivityIndicator,Pressable,ScrollView,Text,TextInput,View,StyleSheet } from 'react-native';
import { useRouter } from 'expo-router';
import { useAuth } from '@/context/AuthContext';
import { Colors } from '@/constants/theme';

const c=Colors.dark;
const TOPICS=['Training Coach','Tournament Preparation','Match Analysis','Goal Suggestions','Performance Reports','Motivational Feedback','Recovery Advice'] as const;
const QUICK_QUESTIONS=['What should I focus on in my next practice?','Help me prepare for my next competition.','How can I review a recent match?'];

const INLINE_TOKEN=/\\*\\*[^*]+\\*\\*|\\*[^*]+\\*|`[^`]+`/g;

function InlineMarkdown({value,baseStyle}: {value:string;baseStyle:any}) {
 const parts=value.split(INLINE_TOKEN);
 const tokens=value.match(INLINE_TOKEN)||[];
 return <Text style={baseStyle}>{parts.map((part,index)=>{
  const token=tokens[index];
  return <Text key={index}>{part}{token?<Text style={token.startsWith('**')?s.mdStrong:token.startsWith('`')?s.mdCode:s.mdItalic}>{token.startsWith('**')?token.slice(2,-2):token.startsWith('`')?token.slice(1,-1):token.slice(1,-1)}</Text>:null}</Text>;
 })}</Text>;
}

function MarkdownMessage({content}: {content:string}) {
 const lines=content.replace(/\\r/g,'').split('\\n');
 const blocks:any[]=[];let paragraph:string[]=[];
 const flush=()=>{if(paragraph.length){blocks.push({type:'paragraph',text:paragraph.join(' ')});paragraph=[];}};
 const cells=(line:string)=>line.trim().replace(/^\\|/,'').replace(/\\|$/,'').split('|').map(cell=>cell.trim());
 for(let i=0;i<lines.length;i++){
  const line=lines[i].trim();
  if(!line){flush();continue;}
  if(line.startsWith('|')&&i+1<lines.length&&/^\\s*\\|?\\s*:?-{3,}/.test(lines[i+1])){
   flush();const headers=cells(line);i+=2;const rows=[];
   while(i<lines.length&&lines[i].trim().startsWith('|')){rows.push(cells(lines[i]));i++;}
   i--;blocks.push({type:'table',headers,rows});continue;
  }
  const heading=line.match(/^(#{1,3})\\s+(.+)$/);
  if(heading){flush();blocks.push({type:'heading',level:heading[1].length,text:heading[2]});continue;}
  if(/^[-*]\\s+/.test(line)){flush();blocks.push({type:'bullet',text:line.replace(/^[-*]\\s+/, '')});continue;}
  if(/^\\d+[.)]\\s+/.test(line)){flush();blocks.push({type:'number',text:line.replace(/^\\d+[.)]\\s+/, '')});continue;}
  if(line.startsWith('>')){flush();blocks.push({type:'quote',text:line.replace(/^>\\s?/, '')});continue;}
  paragraph.push(line);
 }
 flush();
 return <View style={s.mdContainer}>{blocks.map((block,index)=>{
  if(block.type==='heading')return <InlineMarkdown key={index} value={block.text} baseStyle={block.level===1?s.mdH1:block.level===2?s.mdH2:s.mdH3}/>;
  if(block.type==='bullet'||block.type==='number')return <View key={index} style={s.mdListRow}><Text style={s.mdBullet}>{block.type==='bullet'?'•':'›'}</Text><View style={s.mdListBody}><InlineMarkdown value={block.text} baseStyle={s.mdParagraph}/></View></View>;
  if(block.type==='quote')return <View key={index} style={s.mdQuote}><InlineMarkdown value={block.text} baseStyle={s.mdParagraph}/></View>;
  if(block.type==='table')return <ScrollView key={index} horizontal showsHorizontalScrollIndicator={false}><View style={s.mdTable}>{[block.headers,...block.rows].map((row:string[],rowIndex:number)=><View key={rowIndex} style={[s.mdTableRow,rowIndex===0&&s.mdTableHeader]}>{row.map((cell:string,cellIndex:number)=><View key={cellIndex} style={s.mdTableCell}><InlineMarkdown value={cell} baseStyle={rowIndex===0?s.mdTableHeaderText:s.mdTableText}/></View>)}</View>)}</View></ScrollView>;
  return <InlineMarkdown key={index} value={block.text} baseStyle={s.mdParagraph}/>;
 })}</View>;
}

export default function AICoachScreen(){
 const {session}=useAuth();const router=useRouter();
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
    body:JSON.stringify({topic,prompt:question,messages:turns.slice(-10),providerConsent:true})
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
   <Text style={s.sub}>Ask about your saved training, goals, competitions and results. Replies use records from this account; missing details are not guessed. AI Coach is free during the free-launch phase, subject to Groq service limits. Chat history stays on this screen and is cleared when you leave.</Text>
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
    <Text style={s.consentText}>I understand that my question and selected training, competition, match, goal and medal records are sent to Groq, an external AI provider, to create replies. Weight and dedicated injury logs are excluded; free-text notes may contain personal details, so do not include anything you do not want sent to Groq.</Text>
   </Pressable>
   <Pressable onPress={()=>void ask()} disabled={busy} style={[s.ask,busy&&s.disabled]}>
    {busy?<ActivityIndicator color="#fff"/>:<Text style={s.askText}>ASK AI COACH</Text>}
   </Pressable>
   {error?<View style={s.errorBox}><Text style={s.errorText}>{error}</Text></View>:null}
   {turns.map((turn,index)=><View key={index} style={[s.answer,turn.role==='user'&&s.userMessage]}><Text style={s.answerLabel}>{turn.role==='user'?'YOU':'ATHLETEN AI COACH'}</Text><MarkdownMessage content={turn.content}/></View>)}
   {turns.length>0?<Pressable accessibilityRole="button" onPress={()=>setTurns([])}><Text style={s.link}>CLEAR THIS CHAT</Text></Pressable>:null}
  </View>
  <View style={s.distinction}>
   <Text style={s.distinctionTitle}>AI COACH ≠ ATHLETE INTELLIGENCE</Text>
   <Text style={s.distinctionText}>AI Coach answers the question you type. Athlete Intelligence is the separate dashboard that calculates charts, trends and summaries from records saved in your account.</Text>
   <Pressable onPress={()=>router.push('/ai')}><Text style={s.link}>OPEN ATHLETE INTELLIGENCE →</Text></Pressable>
  </View>
  <Text style={s.disclaimer}>AI guidance is general sports support, not medical advice or a replacement for your qualified coach or healthcare professional. AI availability depends on Groq service availability and safe-use checks.</Text>
 </ScrollView>;
}

const s=StyleSheet.create({
 screen:{flex:1,backgroundColor:c.background},content:{paddingHorizontal:18,paddingTop:16,paddingBottom:54,gap:15,width:'100%',maxWidth:900,alignSelf:'center'},
 kicker:{color:c.accentBright,fontSize:9,fontWeight:'900',letterSpacing:1.5},title:{color:c.text,fontSize:32,fontWeight:'900',letterSpacing:-.8,marginTop:5},sub:{color:c.muted,fontSize:12,lineHeight:18,marginTop:4},
 
 card:{backgroundColor:c.surface,borderWidth:1,borderColor:c.borderStrong,borderRadius:21,padding:17,gap:12,shadowColor:'#000',shadowOpacity:.13,shadowRadius:13,elevation:2},section:{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1.3},topicWrap:{flexDirection:'row',flexWrap:'wrap',gap:7},topic:{borderWidth:1,borderColor:c.border,borderRadius:999,paddingHorizontal:10,paddingVertical:8},topicActive:{backgroundColor:c.accentSoft,borderColor:c.accent},topicText:{color:c.muted,fontSize:9,fontWeight:'800'},topicTextActive:{color:c.text},
 input:{minHeight:124,backgroundColor:c.background,borderWidth:1,borderColor:c.borderStrong,borderRadius:14,color:c.text,padding:14,fontSize:13,lineHeight:19},quickHead:{marginTop:2},quick:{borderWidth:1,borderColor:c.border,borderRadius:11,padding:10},quickText:{color:c.textSecondary,fontSize:10,fontWeight:'700'},ask:{minHeight:46,backgroundColor:c.accent,borderRadius:12,alignItems:'center',justifyContent:'center'},askText:{color:'#fff',fontSize:10,fontWeight:'900',letterSpacing:1},disabled:{opacity:.45},
 consentRow:{flexDirection:'row',alignItems:'flex-start',gap:9,paddingVertical:4},consentBox:{width:19,height:19,borderRadius:5,borderWidth:1,borderColor:c.borderStrong,alignItems:'center',justifyContent:'center'},consentBoxChecked:{backgroundColor:c.accent,borderColor:c.accent},consentCheck:{color:'#fff',fontSize:13,fontWeight:'900'},consentText:{flex:1,color:c.muted,fontSize:9,lineHeight:14},
 errorBox:{backgroundColor:'#321B22',borderWidth:1,borderColor:'#7A3545',borderRadius:12,padding:12},errorText:{color:c.danger,fontSize:10,fontWeight:'800',lineHeight:16},answer:{backgroundColor:c.accentSoft,borderWidth:1,borderColor:c.accentDeep,borderRadius:16,padding:16,gap:8},userMessage:{backgroundColor:c.background,borderColor:c.borderStrong},answerLabel:{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1},answerText:{color:c.text,fontSize:12,lineHeight:19},mdContainer:{gap:9},mdParagraph:{color:c.text,fontSize:13,lineHeight:21},mdH1:{color:c.text,fontSize:20,lineHeight:27,fontWeight:'900',marginTop:4},mdH2:{color:c.text,fontSize:16,lineHeight:23,fontWeight:'900',marginTop:5},mdH3:{color:c.accentBright,fontSize:13,lineHeight:20,fontWeight:'900',marginTop:4},mdStrong:{fontWeight:'900',color:c.text},mdItalic:{fontStyle:'italic'},mdCode:{fontFamily:'monospace',backgroundColor:c.background,color:c.accentBright},mdListRow:{flexDirection:'row',alignItems:'flex-start',gap:8},mdBullet:{color:c.accentBright,fontSize:16,lineHeight:21,fontWeight:'900',width:12},mdListBody:{flex:1},mdQuote:{borderLeftWidth:3,borderLeftColor:c.accent,paddingLeft:10,marginVertical:2},mdTable:{borderWidth:1,borderColor:c.border,borderRadius:10,overflow:'hidden',minWidth:260},mdTableRow:{flexDirection:'row',borderBottomWidth:1,borderBottomColor:c.border},mdTableHeader:{backgroundColor:c.background},mdTableCell:{flex:1,minWidth:95,padding:9},mdTableHeaderText:{color:c.accentBright,fontSize:10,fontWeight:'900'},mdTableText:{color:c.text,fontSize:10,lineHeight:15},

 distinction:{backgroundColor:c.surface,borderWidth:1,borderColor:c.border,borderRadius:16,padding:14,gap:7},distinctionTitle:{color:c.text,fontSize:9,fontWeight:'900',letterSpacing:1},distinctionText:{color:c.muted,fontSize:10,lineHeight:17},link:{color:c.accentBright,fontSize:9,fontWeight:'900',marginTop:4},disclaimer:{color:c.muted,fontSize:9,lineHeight:15}
});
