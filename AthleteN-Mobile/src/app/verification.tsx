import { formatDateDmy } from "../lib/format-date.mjs";
import { useCallback,useEffect,useState } from 'react';
import { Linking,Pressable,Text } from 'react-native';
import { useAuth } from '@/context/AuthContext';
import { supabase } from '@/lib/supabase';
import { Screen,Header,Card,Section,Empty,c } from '@/components/mobile-ui';

const PROOFS=[['school_id','School ID'],['fee_receipt','Fee receipt'],['bonafide','Bonafide certificate']];

export default function VerificationScreen(){
 const {session,profile}=useAuth();const [rows,setRows]=useState<any[]>([]);const [message,setMessage]=useState('');
 const load=useCallback(async()=>{if(!session)return;const {data,error}=await supabase.from('student_verifications').select('*').eq('user_id',session.user.id).order('created_at',{ascending:false});if(error){setMessage(error.message);return}setRows(data||[])},[session]);
 useEffect(()=>{void load();if(!session)return;const channel=supabase.channel('mobile-verification-'+session.user.id).on('postgres_changes',{event:'*',schema:'public',table:'student_verifications',filter:'user_id=eq.'+session.user.id},()=>void load()).subscribe();return()=>{void supabase.removeChannel(channel)}},[load,session]);
 async function openProof(x:any){if(!x.file_path)return;const {data,error}=await supabase.storage.from('verification-proofs').createSignedUrl(x.file_path,300);if(error||!data?.signedUrl){setMessage(error?.message||'Could not open proof.');return}await Linking.openURL(data.signedUrl)}
 if(profile?.role!=='athlete')return <Screen><Header back eyebrow="ATHLETEN TRUST" title="Verification history" subtitle="Legacy Student verification records are only visible to the account owner."/><Card><Text style={{color:c.muted,fontSize:10}}>Coach and Academy roles use their existing Admin-reviewed account workflows.</Text></Card></Screen>;
 return <Screen><Header eyebrow="ATHLETEN TRUST" title="Verification history" subtitle="Student-plan verification is paused during the free-launch phase."/><Card accent><Text style={{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1}}>FREE LAUNCH</Text><Text style={{color:c.text,fontSize:16,fontWeight:'900'}}>No new Student proof is required</Text><Text style={{color:'#BBD6FF',fontSize:10,lineHeight:16}}>Student is not offered as a paid plan during free launch. Existing verification records remain available for reference.</Text></Card>{message?<Text style={{color:c.danger,fontSize:10}}>{message}</Text>:null}<Section title="HISTORY">{rows.length?rows.map(x=><Card key={x.id}><Text style={{color:c.text,fontSize:13,fontWeight:'900'}}>{PROOFS.find(p=>p[0]===x.document_type)?.[1]||x.document_type||'Verification request'}</Text><Text style={{color:c.muted,fontSize:10}}>{x.status||'pending'} • {x.created_at?formatDateDmy(x.created_at):'—'}</Text>{x.file_path?<Pressable onPress={()=>void openProof(x)}><Text style={{color:c.accentBright,fontSize:9,fontWeight:'900',marginTop:5}}>OPEN PROOF ›</Text></Pressable>:null}</Card>):<Empty text="No legacy verification requests are currently recorded."/>}</Section></Screen>
}
