import { Pressable, Text, View } from 'react-native';
import { useRouter } from 'expo-router';
import { useAuth } from '@/context/AuthContext';
import { Card, c, Icon } from '@/components/mobile-ui';

export default function PlanSection() {
  const { profile } = useAuth();
  const router = useRouter();
  const role = String(profile?.role || 'athlete');
  const label = role === 'academy_admin' || role === 'academy' ? 'Academy' : role === 'coach' ? 'Coach' : 'Athlete';

  return <Card style={{ gap: 9 }}>
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
      <Icon name="settings" size={14}/>
      <Text style={{ color: c.muted, fontSize: 8, fontWeight: '900', letterSpacing: 1.4 }}>ATHLETEN ACCESS</Text>
    </View>
    <Text style={{ color: c.text, fontSize: 19, fontWeight: '900' }}>Free for everyone</Text>
    <Text style={{ color: c.muted, fontSize: 10 }}>Current workspace: {label}. All AthleteN features and AI are included during the free-launch phase.</Text>
    <Pressable onPress={() => router.push('/plans')} style={{ borderWidth: 1, borderColor: c.accent, borderRadius: 11, paddingVertical: 11, alignItems: 'center' }}>
      <Text style={{ color: c.accentBright, fontSize: 9, fontWeight: '900', letterSpacing: 1 }}>ACCOUNT TYPES</Text>
    </Pressable>
  </Card>;
}
