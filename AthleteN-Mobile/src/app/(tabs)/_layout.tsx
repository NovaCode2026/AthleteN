// @ts-nocheck
import { Tabs, usePathname, useRouter } from 'expo-router';
import { AppState, DeviceEventEmitter, Pressable, StyleSheet, Text, View } from 'react-native';
import { useEffect, useMemo, useState } from 'react';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { Colors } from '@/constants/theme';
import { Icon } from '@/components/mobile-ui';
import { useAuth } from '@/context/AuthContext';
import { hasFeature } from '@/lib/entitlements';
import { supabase } from '@/lib/supabase';

const c = Colors.dark;
export const KEY = 'athleten.bottom-navigation.v2';
export const DEFAULT = ['index','training','ai','compete','profile','explore'] as const;
export const REQUIRED_NAV_ITEM = 'explore';
export const MAX_NAV_ITEMS = 6;
export function normalizeNavigationOrder(ids: string[], eligibleIds: string[], defaults: string[]) { const valid = [...new Set(ids.filter(id => id !== REQUIRED_NAV_ITEM && eligibleIds.includes(id)))].slice(0, MAX_NAV_ITEMS - 1); return [...valid, REQUIRED_NAV_ITEM]; }
export function getDefaultNavigation(discipline?: string | null) {
 return String(discipline || '').toLowerCase() === 'poomsae'
  ? ['index','training','compete','profile','explore']
  : [...DEFAULT];
}

export const NAV_ITEMS = [
 {id:'index',label:'Home',icon:'dashboard',feature:null},
 {id:'training',label:'Train',icon:'training',feature:null},
 {id:'ai',label:'Intelligence',icon:'chart',feature:null},
 {id:'compete',label:'Compete',icon:'event',feature:null},
 {id:'profile',label:'Profile',icon:'person',feature:null},
 {id:'explore',label:'More',icon:'more',feature:null},
 {id:'calendar',label:'Calendar',icon:'calendar',feature:'calendar'},
 {id:'journey',label:'Journey',icon:'chart-timeline',feature:'athlete_journey'},
 {id:'weight',label:'Weight',icon:'chart',feature:'weight_tracking'},
 {id:'messages',label:'Messages',icon:'message',feature:'messaging'},
 {id:'documents',label:'Documents',icon:'file-document-outline',feature:'documents'},
 {id:'attendance',label:'Attendance',icon:'check',feature:'attendance'},
 {id:'analytics',label:'Analytics',icon:'chart',feature:'advanced_analytics'},
 {id:'reports',label:'Reports',icon:'file-document-outline',feature:'ai_monthly_reports'},
 {id:'coach',label:'Coach',icon:'people',feature:'coach_dashboard'},
 {id:'verification-review',label:'Verify',icon:'check',feature:'weight_verification'},
 {id:'academy',label:'Academy',icon:'school-outline',feature:'academy_management'},
 {id:'badges',label:'Badges',icon:'trophy',feature:null},
 {id:'taekwondo-hub',label:'Taekwondo',icon:'event',feature:null,route:'/taekwondo'},
 {id:'scanner-panel',label:'Scanner',icon:'scan',feature:null,route:'/scanner'},
 {id:'plans-panel',label:'Account types',icon:'credit-card',feature:null,route:'/plans'},
 {id:'notifications-panel',label:'Alerts',icon:'bell',feature:null,route:'/notifications'},
 {id:'medals-panel',label:'Medals',icon:'trophy',feature:null,route:'/medals'},
 {id:'checklist-panel',label:'Checklist',icon:'check',feature:null,route:'/checklist'},
 {id:'away-mode-panel',label:'Away Mode',icon:'calendar',feature:null,route:'/away-mode'},
 {id:'nutrition-panel',label:'Nutrition',icon:'heart',feature:null,route:'/nutrition'},
 {id:'missions-panel',label:'Missions',icon:'target',feature:null,route:'/missions'},
 {id:'passport-panel',label:'Passport',icon:'shield',feature:null,route:'/athlete-passport'},
 {id:'support-panel',label:'Support',icon:'shield',feature:null,route:'/support'},
 {id:'team-panel',label:'Team',icon:'people',feature:null,route:'/team'},
 {id:'session-panel',label:'Session',icon:'training',feature:null,route:'/training-session'},
 {id:'competition-mode-panel',label:'Comp. Mode',icon:'event',feature:null,route:'/competition-mode'},
] as const;
const TAB_SCREEN_IDS = new Set(['index','training','ai','compete','profile','explore','journey','weight','messages','documents','attendance','analytics','reports','coach','verification-review','academy','badges']);
export const AVAILABLE = NAV_ITEMS;

function DashboardGlyph({color,size=19}:{color:string;size?:number}) {
 const cell=Math.max(4,Math.round(size*.34)); const gap=Math.max(2,Math.round(size*.1));
 return <View style={{width:size,height:size,flexDirection:'row',flexWrap:'wrap',gap,alignContent:'center',justifyContent:'center'}}>
  {[0,1,2,3].map(i=><View key={i} style={{width:cell,height:cell,borderRadius:2,backgroundColor:color}}/>)} 
 </View>;
}

function Bar({state,navigation}:{state:any;navigation:any}) {
 const {profile}=useAuth(); const insets=useSafeAreaInsets(); const router=useRouter(); const pathname=usePathname();
 const eligible=useMemo(()=>NAV_ITEMS.filter(x=>!x.feature||hasFeature(profile?.plan_id,x.feature,profile?.role)),[profile?.plan_id,profile?.role]);
 const defaults=useMemo(()=>getDefaultNavigation(profile?.discipline).filter(id=>eligible.some(x=>x.id===id)),[eligible,profile?.discipline]);
 const [order,setOrder]=useState<string[]>([...defaults]);
 useEffect(()=>{let alive=true;const load=async()=>{try{const local=await AsyncStorage.getItem(KEY);const localParsed=local?JSON.parse(local):[];const localValid=Array.isArray(localParsed)?localParsed.filter((x:string)=>eligible.some(a=>a.id===x)):[];const {data}=await supabase.rpc('get_my_navigation_preferences');if(!alive)return;const remoteValid=Array.isArray(data)?data.filter((x:string)=>eligible.some(a=>a.id===x)):[];const chosen=remoteValid.length?remoteValid:localValid;const next=normalizeNavigationOrder(chosen.length?chosen:defaults,eligible.map(x=>x.id),defaults);setOrder(next);await AsyncStorage.setItem(KEY,JSON.stringify(next));}catch{if(alive)setOrder([...defaults])}};void load();const sub=AppState.addEventListener('change',(state)=>{if(state==='active')void load()});const localRefresh=DeviceEventEmitter.addListener('athleten-navigation-updated',(ids:string[])=>{if(!alive)return;const next=normalizeNavigationOrder(Array.isArray(ids)?ids:[],eligible.map(x=>x.id),defaults);setOrder(next);void AsyncStorage.setItem(KEY,JSON.stringify(next));});return()=>{alive=false;sub.remove();localRefresh.remove()}},[eligible.map(x=>x.id).join('|'),defaults.join('|')]);
 useEffect(()=>{if(!profile?.user_id)return;let alive=true;const channel=supabase.channel('athleten-nav-'+profile.user_id+'-'+Date.now()+'-'+Math.random()).on('postgres_changes',{event:'*',schema:'public',table:'user_navigation_preferences',filter:`user_id=eq.${profile.user_id}`},async()=>{if(!alive)return;try{const {data}=await supabase.rpc('get_my_navigation_preferences');if(alive&&Array.isArray(data)){const next=normalizeNavigationOrder(data,eligible.map(a=>a.id),defaults);if(next.length){setOrder(next);await AsyncStorage.setItem(KEY,JSON.stringify(next));}}}catch{}}).subscribe();return()=>{alive=false;void supabase.removeChannel(channel)}},[profile?.user_id,eligible.map(x=>x.id).join('|')]);
 const visible=normalizeNavigationOrder(order,eligible.map(x=>x.id),defaults);
 return <View style={[s.outer,{paddingBottom:Math.max(insets.bottom,6)}]}><View style={s.bar}>
  {visible.map(id=>{const meta=eligible.find(x=>x.id===id)!;const routeIndex=state.routes.findIndex((r:any)=>r.name===id);const active=routeIndex>=0?state.index===routeIndex:pathname===(meta as any).route;return <Pressable key={id} onPress={()=>{DeviceEventEmitter.emit('athleten-scroll-to-top');if(routeIndex>=0)navigation.navigate(id);else router.push((meta as any).route||('/'+id) as never)}} accessibilityRole="button" accessibilityState={active?{selected:true}:{}} style={s.item}><View style={[s.icon,active&&s.active]}>{id==='index'?<DashboardGlyph color={active?c.accentBright:c.muted}/>:<Icon name={meta.icon} size={19} color={active?c.accentBright:c.muted}/>}</View><Text style={[s.label,active&&s.activeLabel]} numberOfLines={1}>{meta.label}</Text></Pressable>})}
 </View></View>;
}

export default function TabLayout(){
 const {profile}=useAuth();
 const pathname=usePathname();
 const eligible=NAV_ITEMS.filter(x=>!x.feature||hasFeature(profile?.plan_id,x.feature,profile?.role));
 // Dedicated Coach and Academy workspaces have their own navigation. Hide the global
 // athlete tab bar on those routes so two bottom bars never stack or overlap.
 const isAcademyWorkspace=pathname==='/academy'||pathname.endsWith('/academy');
 const isCoachWorkspace=['/coach','/coach-athletes','/coach-training','/coach-tournaments','/coach-more'].includes(pathname);
 const hideGlobalBar=isAcademyWorkspace||isCoachWorkspace;
 return <Tabs tabBar={(p:any)=>hideGlobalBar?null:<Bar {...p}/>} screenOptions={{headerShown:false,sceneStyle:{backgroundColor:c.background}}}>
  {eligible.filter(x=>TAB_SCREEN_IDS.has(x.id)).map(x=><Tabs.Screen key={x.id} name={x.id}/>)}
 </Tabs>;
}
const s=StyleSheet.create({outer:{backgroundColor:'rgba(8,12,19,0.96)',borderTopWidth:1,borderTopColor:c.border, paddingTop:4},bar:{height:66,flexDirection:'row',paddingHorizontal:6,paddingTop:4,gap:2},item:{flex:1,alignItems:'center',justifyContent:'center',gap:3,borderRadius:16,marginHorizontal:1},icon:{width:40,height:32,borderRadius:12,alignItems:'center',justifyContent:'center'},active:{backgroundColor:'rgba(76,141,255,0.16)',borderWidth:1,borderColor:'rgba(76,141,255,0.2)'},label:{color:c.muted,fontSize:9,fontWeight:'800',letterSpacing:0.1},activeLabel:{color:c.accentBright}});
