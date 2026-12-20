import { useRouter } from 'expo-router';
import { Linking, Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';
import { Colors } from '@/constants/theme';
import { useAuth } from '@/context/AuthContext';

const c = Colors.dark;

export default function PlansScreen() {
  const { profile } = useAuth();
  const router = useRouter();
  const role = String(profile?.role || 'athlete');
  const roleLabel = role === 'academy_admin' || role === 'academy' ? 'Academy' : role === 'coach' ? 'Coach' : 'Athlete';

  return <ScrollView style={s.screen} contentContainerStyle={s.content}>
    <Text style={s.kicker}>ATHLETEN · FREE LAUNCH</Text>
    <Text style={s.title}>Everything is free.</Text>
    <Text style={s.subtitle}>AthleteN is free for every account during the user-growth phase. Athlete features, analytics, reports and AI Coach are included. AI availability can still be affected by Groq service limits or temporary outages.</Text>
    <View style={s.card}>
      <Text style={s.label}>YOUR ACCOUNT TYPE</Text>
      <Text style={s.role}>{roleLabel}</Text>
      <Text style={s.body}>Your current workspace and permissions are based on your verified account role. There are no paid plans, subscriptions or AI monthly allowances during this phase.</Text>
    </View>
    <Text style={s.section}>CREATE A PROFESSIONAL ACCOUNT</Text>
    <Text style={s.body}>Athlete accounts are the default. If you are a coach or run an academy, request the appropriate account type. AthleteN Admin reviews these requests before assigning workspace permissions.</Text>
    <Pressable style={s.option} onPress={() => router.push('/support?role=coach' as any)}>
      <View style={{flex:1,gap:4}}>
        <Text style={s.optionTitle}>Coach account</Text>
        <Text style={s.body}>Request a dedicated Coach workspace to manage connected athletes, training and attendance.</Text>
      </View>
      <Text style={s.arrow}>›</Text>
    </Pressable>
    <Pressable style={s.option} onPress={() => router.push('/support?role=academy_admin' as any)}>
      <View style={{flex:1,gap:4}}>
        <Text style={s.optionTitle}>Academy account</Text>
        <Text style={s.body}>Request an Academy workspace to manage your academy, coaches and athletes.</Text>
      </View>
      <Text style={s.arrow}>›</Text>
    </Pressable>
    <View style={s.note}>
      <Text style={s.noteTitle}>Account verification</Text>
      <Text style={s.body}>A request does not immediately grant Coach or Academy permissions. Admin review protects athlete records and prevents unauthorised access. Academy accounts must also complete Academy Setup and contact-email verification.</Text>
    </View>
    <View style={s.note}>
      <Text style={s.noteTitle}>Account deletion</Text>
      <Text style={s.body}>Account and data deletion is handled through a verified request, not an instant delete button.</Text>
      <Pressable onPress={() => void Linking.openURL('https://athleten.netlify.app/data-deletion.html')}><Text style={s.link}>OPEN DATA DELETION INSTRUCTIONS</Text></Pressable>
    </View>
    <Pressable style={s.back} onPress={() => router.back()}><Text style={s.backText}>GO BACK</Text></Pressable>
  </ScrollView>;
}

const s = StyleSheet.create({
  screen:{flex:1,backgroundColor:c.background},
  content:{padding:18,paddingBottom:50,gap:13},
  kicker:{color:c.accentBright,fontSize:9,fontWeight:'900',letterSpacing:1.5},
  title:{color:c.text,fontSize:29,fontWeight:'900'},
  subtitle:{color:c.muted,fontSize:12,lineHeight:19},
  card:{backgroundColor:c.accentSoft,borderWidth:1,borderColor:c.accentDeep,borderRadius:18,padding:16,gap:7},
  label:{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1.2},
  role:{color:c.text,fontSize:21,fontWeight:'900'},
  body:{color:c.muted,fontSize:11,lineHeight:17},
  section:{color:c.accentBright,fontSize:9,fontWeight:'900',letterSpacing:1.3,marginTop:5},
  option:{backgroundColor:c.surface,borderWidth:1,borderColor:c.borderStrong,borderRadius:17,padding:15,flexDirection:'row',alignItems:'center',gap:12},
  optionTitle:{color:c.text,fontSize:15,fontWeight:'900'},
  arrow:{color:c.accentBright,fontSize:26,fontWeight:'900'},
  note:{backgroundColor:c.surface,borderWidth:1,borderColor:c.border,borderRadius:15,padding:14,gap:5},
  noteTitle:{color:c.text,fontSize:12,fontWeight:'900'},
  link:{color:c.accentBright,fontSize:9,fontWeight:'900',letterSpacing:0.6},
  back:{borderWidth:1,borderColor:c.border,borderRadius:12,padding:13,alignItems:'center'},
  backText:{color:c.text,fontSize:9,fontWeight:'900',letterSpacing:1},
});
