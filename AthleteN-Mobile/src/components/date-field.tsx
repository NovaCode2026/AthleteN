import React,{useEffect,useMemo,useRef,useState} from 'react';
import {Modal,Pressable,Text,TextInput,View,StyleSheet} from 'react-native';
import {Colors} from '@/constants/theme';
import {getIndiaDateIso} from '@/lib/format-date.mjs';

const c=Colors.dark;
const pad=(n:number)=>String(n).padStart(2,'0');
const iso=(d:Date)=>`${d.getFullYear()}-${pad(d.getMonth()+1)}-${pad(d.getDate())}`;
const parse=(value?:string)=>{if(!value)return null;const m=/^(\d{4})-(\d{2})-(\d{2})$/.exec(value);if(!m)return null;const d=new Date(Number(m[1]),Number(m[2])-1,Number(m[3]));return d.getFullYear()===Number(m[1])&&d.getMonth()===Number(m[2])-1&&d.getDate()===Number(m[3])?d:null};
const display=(value?:string)=>{const d=parse(value);return d?pad(d.getDate())+'-'+pad(d.getMonth()+1)+'-'+d.getFullYear():''};
const formatTyped=(value:string)=>{const digits=value.replace(/\D/g,'').slice(0,8);return digits.length<=2?digits:digits.length<=4?digits.slice(0,2)+'-'+digits.slice(2):digits.slice(0,2)+'-'+digits.slice(2,4)+'-'+digits.slice(4)};
const parseTyped=(value:string)=>{const m=/^(\d{2})-(\d{2})-(\d{4})$/.exec(value);if(!m)return null;const d=new Date(Number(m[3]),Number(m[2])-1,Number(m[1]));return d.getFullYear()===Number(m[3])&&d.getMonth()===Number(m[2])-1&&d.getDate()===Number(m[1])?iso(d):null};
const todayDate=()=>parse(getIndiaDateIso())||new Date();
export function DateField({label,value,onChange,placeholder='Select date',disabled=false,minDate,maxDate}:{label:string;value:string;onChange:(value:string)=>void;placeholder?:string;disabled?:boolean;minDate?:string;maxDate?:string}){
 const [open,setOpen]=useState(false);
 const editingRef=useRef(false);
 const [typed,setTyped]=useState(display(value));
 const [error,setError]=useState('');
 const selected=parse(value);
 useEffect(()=>{if(!editingRef.current)setTyped(display(value))},[value]);
 const onType=(raw:string)=>{editingRef.current=true;const next=formatTyped(raw);setTyped(next);const normalized=parseTyped(next);if(!normalized){setError(next.length===10?'Enter a valid date in DD-MM-YYYY format.':'');onChange('');return;}if(minDate&&normalized<minDate){setError(`Choose a date on or after ${display(minDate)}.`);onChange('');return;}if(maxDate&&normalized>maxDate){setError(`Choose a date on or before ${display(maxDate)}.`);onChange('');return;}setError('');onChange(normalized)};
 const [month,setMonth]=useState(()=>{const d=selected||todayDate();return new Date(d.getFullYear(),d.getMonth(),1)});
 const first=useMemo(()=>new Date(month.getFullYear(),month.getMonth(),1).getDay(),[month]);
 const days=useMemo(()=>new Date(month.getFullYear(),month.getMonth()+1,0).getDate(),[month]);
 const min=parse(minDate),max=parse(maxDate);
 const blocked=(day:number)=>{const d=new Date(month.getFullYear(),month.getMonth(),day);return !!((min&&d<min)||(max&&d>max))};
 const choose=(day:number)=>{const d=new Date(month.getFullYear(),month.getMonth(),day);setError('');setTyped(display(iso(d)));onChange(iso(d));setOpen(false)};
 const shift=(delta:number)=>setMonth(m=>new Date(m.getFullYear(),m.getMonth()+delta,1));
 return <View style={styles.wrap}>
  <Text style={styles.label}>{label}</Text>
  <View style={styles.entryRow}><TextInput value={typed} onChangeText={onType} onFocus={()=>{editingRef.current=true}} onBlur={()=>{editingRef.current=false}} keyboardType="number-pad" maxLength={10} placeholder="DD-MM-YYYY" placeholderTextColor={c.muted} style={styles.manualInput} editable={!disabled}/><Pressable accessibilityRole="button" accessibilityLabel={`Choose ${label}`} disabled={disabled} onPress={()=>{const d=selected||todayDate();setMonth(new Date(d.getFullYear(),d.getMonth(),1));setOpen(true)}} style={[styles.field,disabled&&styles.disabled]}>
   <Text style={styles.icon}>▦</Text>
  </Pressable></View>
  <Modal visible={open} transparent animationType="fade" onRequestClose={()=>setOpen(false)}>
   <View style={styles.backdrop}><View style={styles.dialog}>
    <View style={styles.header}><Pressable onPress={()=>shift(-1)} style={styles.arrow}><Text style={styles.arrowText}>‹</Text></Pressable><Text style={styles.month}>{month.toLocaleDateString('en-IN',{month:'long',year:'numeric'})}</Text><Pressable onPress={()=>shift(1)} style={styles.arrow}><Text style={styles.arrowText}>›</Text></Pressable></View>
    <View style={styles.grid}>{['S','M','T','W','T','F','S'].map((d,i)=><Text key={i} style={styles.weekday}>{d}</Text>)}{Array.from({length:first},(_,i)=><View key={'blank'+i} style={styles.day}/>)}{Array.from({length:days},(_,i)=>{const day=i+1;const active=!!selected&&iso(selected)===iso(new Date(month.getFullYear(),month.getMonth(),day));return <Pressable key={day} disabled={blocked(day)} onPress={()=>choose(day)} style={[styles.day,active&&styles.activeDay,blocked(day)&&styles.blocked]}><Text style={[styles.dayText,active&&styles.activeText]}>{day}</Text></Pressable>})}</View>
    <View style={styles.footer}><Pressable onPress={()=>setOpen(false)}><Text style={styles.cancel}>CANCEL</Text></Pressable><Pressable onPress={()=>{setError('');setTyped('');onChange('');setOpen(false)}}><Text style={styles.cancel}>CLEAR</Text></Pressable><Pressable onPress={()=>{const now=todayDate();setError('');setMonth(new Date(now.getFullYear(),now.getMonth(),1));setTyped(display(iso(now)));onChange(iso(now));setOpen(false)}}><Text style={styles.today}>TODAY</Text></Pressable></View>
   </View></View>
  </Modal>
  {error?<Text accessibilityRole="alert" style={styles.error}>{error}</Text>:null}
 </View>
}
const styles=StyleSheet.create({wrap:{gap:5},entryRow:{flexDirection:'row',alignItems:'center',gap:8},manualInput:{flex:1,backgroundColor:c.background,borderWidth:1,borderColor:c.borderStrong,borderRadius:13,padding:13,minHeight:48,color:c.text,fontSize:14},label:{color:c.textSecondary,fontSize:10,fontWeight:'800'},field:{backgroundColor:c.background,borderWidth:1,borderColor:c.borderStrong,borderRadius:13,padding:13,minHeight:48,flexDirection:'row',alignItems:'center',justifyContent:'space-between'},disabled:{opacity:.65},value:{color:c.text,fontSize:14},placeholder:{color:c.muted},icon:{color:c.accentBright,fontSize:18},error:{color:c.danger||'#ff8a98',fontSize:11},backdrop:{flex:1,backgroundColor:'rgba(0,0,0,.68)',justifyContent:'center',padding:22},dialog:{backgroundColor:c.surface,borderWidth:1,borderColor:c.borderStrong,borderRadius:20,padding:16},header:{flexDirection:'row',alignItems:'center',justifyContent:'space-between',marginBottom:15},month:{color:c.text,fontSize:16,fontWeight:'900'},arrow:{width:38,height:38,borderRadius:12,backgroundColor:c.background,alignItems:'center',justifyContent:'center'},arrowText:{color:c.accentBright,fontSize:28,lineHeight:30},grid:{flexDirection:'row',flexWrap:'wrap'},weekday:{width:'14.2857%',textAlign:'center',color:c.muted,fontWeight:'900',paddingVertical:8},day:{width:'14.2857%',aspectRatio:1,alignItems:'center',justifyContent:'center',borderRadius:12},dayText:{color:c.text,fontSize:13},activeDay:{backgroundColor:c.accent},activeText:{color:'#fff',fontWeight:'900'},blocked:{opacity:.25},footer:{flexDirection:'row',justifyContent:'space-between',paddingTop:15},cancel:{color:c.muted,fontSize:11,fontWeight:'900'},today:{color:c.accentBright,fontSize:11,fontWeight:'900'}});
