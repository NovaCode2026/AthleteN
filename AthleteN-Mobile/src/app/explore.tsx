import { useCallback, useEffect, useMemo, useState } from 'react';
import { Pressable, Text, TextInput, View } from 'react-native';
import { useRouter } from 'expo-router';
import { useAuth } from '@/context/AuthContext';
import { supabase } from '@/lib/supabase';
import { Screen, Header, Section, Card, FeatureRow, Icon, c } from '@/components/mobile-ui';

type HubItem = { title: string; text: string; route: string; icon?: string; badge?: string };
const rewardsCentreVisible = __DEV__ || process.env.EXPO_PUBLIC_ATHLETEN_ADS_TEST_MODE === 'true';

export default function ExploreScreen() {
  const router = useRouter();
  const { session, profile } = useAuth();
  const [query, setQuery] = useState('');
  const [counts, setCounts] = useState({ docs: 0, check: 0, roadmap: 0, notices: 0 });

  const load = useCallback(async () => {
    if (!session) return;
    const uid = session.user.id;
    const [docs, checklist, roadmap, notifications] = await Promise.all([
      supabase.from('documents').select('id', { count: 'exact', head: true }).eq('user_id', uid),
      supabase.from('competition_checklists').select('id,completed').eq('user_id', uid),
      supabase.from('roadmap_items').select('id', { count: 'exact', head: true }),
      supabase.from('notifications').select('id', { count: 'exact', head: true }).eq('user_id', uid).is('read_at', null),
    ]);
    setCounts({
      docs: docs.count || 0,
      check: (checklist.data || []).filter((item: any) => !item.completed).length,
      roadmap: roadmap.count || 0,
      notices: notifications.count || 0,
    });
  }, [session]);

  useEffect(() => { void load(); }, [load]);

  const groups = useMemo(() => {
    const athleteGroups: { title: string; items: HubItem[] }[] = [
      { title: 'Training & Taekwondo', items: [
        { title: 'Taekwondo Hub', text: profile?.discipline ? profile.discipline + ' performance and technique tools' : 'Kyorugi and Poomsae performance tools', route: '/taekwondo', icon: 'event' },
        { title: 'Training Session Mode', text: 'Start a timed session and save it to your training history', route: '/training-session', icon: 'training' },
        { title: 'Attendance', text: 'Attendance percentage and session history', route: '/attendance', icon: 'check' },
        { title: 'Weight & Category', text: 'Competition-category context and personal records', route: '/weight', icon: 'chart' },
      ]},
      { title: 'Competition', items: [
        { title: 'Competition Mode', text: 'Preparation, checklist, event intelligence and review', route: '/competition-mode', icon: 'event' },
        { title: 'Competition Checklist', text: 'Gear, documents and preparation tasks', route: '/checklist', icon: 'check', badge: String(counts.check) },
        { title: 'Away Mode', text: 'Travel plans, packing and event itinerary', route: '/away-mode', icon: 'calendar' },
        { title: 'Tournament Scanner', text: 'Find and review tournament information', route: '/scanner', icon: 'scan' },
        { title: 'Calendar', text: 'Training and competition timeline', route: '/calendar', icon: 'calendar' },
      ]},
      { title: 'Athlete Records', items: [
        { title: 'Athlete Passport', text: 'Share-ready athlete identity and achievements', route: '/athlete-passport', icon: 'shield' },
        { title: 'Athlete Journey', text: 'Milestones, seasons, records and development', route: '/athlete-journey', icon: 'chart' },
        { title: 'Medals', text: 'Your complete medal record', route: '/medals', icon: 'trophy' },
        { title: 'Documents', text: 'Private athlete documents', route: '/documents', icon: 'file-document-outline', badge: String(counts.docs) },
        { title: 'Verification', text: 'Athlete and student verification status', route: '/verification', icon: 'shield' },
        { title: 'Missions & Quests', text: 'Optional daily, weekly and personal goals', route: '/missions', icon: 'target' },
      ]},
      { title: 'Performance & AI', items: [
        { title: 'Performance Analytics', text: 'Training, progress and saved performance trends', route: '/analytics', icon: 'chart' },
        { title: 'Athlete Intelligence', text: 'Signals and insights from your saved records', route: '/ai', icon: 'chart' },
        { title: 'Athlete Reports', text: 'Generate a shareable performance summary', route: '/reports', icon: 'file-document-outline' },
        { title: 'AI Coach', text: 'Ask questions and get AI-generated guidance', route: '/ai-coach', icon: 'ai' },
        { title: 'Daily Leaderboard', text: 'Opt-in verified activity rankings; resets at midnight IST', route: '/leaderboard', icon: 'trophy' },
        { title: "Today's Command Center", text: 'Your next useful action across the athlete workflow', route: '/athlete-command', icon: 'dashboard' },
      ]},
      { title: 'Team & Community', items: [
        { title: 'My Team', text: 'Connect or manage your Coach and Academy', route: '/team', icon: 'people' },
        { title: 'Messages', text: 'Athlete, Coach and team conversations', route: '/messages', icon: 'message' },
        { title: 'Notifications', text: 'Updates and activity alerts', route: '/notifications', icon: 'bell', badge: String(counts.notices) },
        { title: 'Roadmap', text: 'Vote on what AthleteN builds next', route: '/roadmap', icon: 'chart', badge: String(counts.roadmap) },
        { title: 'Feedback', text: 'Report a problem or suggest an improvement', route: '/feedback', icon: 'message' },
      ]},
      { title: 'Account & Preferences', items: [
        { title: 'Plans & Usage', text: 'Subscription, feature access and AI usage', route: '/plans', icon: 'credit-card' },
        ...(rewardsCentreVisible ? [{ title: 'Rewards Centre', text: 'Bonus AI credits and reward history', route: '/rewards', icon: 'gift' }] : []),
        { title: 'Settings', text: 'Account preferences and app settings', route: '/settings', icon: 'settings' },
        { title: 'Notification Preferences', text: 'Choose which alerts you receive', route: '/notification-settings', icon: 'bell' },
        { title: 'Customize Navigation', text: 'Reorder shortcuts on your bottom navigation', route: '/navigation-settings', icon: 'menu' },
        { title: 'Support & Safety', text: 'Help, policies and safety reporting', route: '/support', icon: 'shield' },
      ]},
    ];

    if (profile?.role === 'coach') athleteGroups.push({ title: 'Coach Workspace', items: [
      { title: 'Coach Dashboard', text: 'Roster, activity and coaching overview', route: '/coach', icon: 'people' },
      { title: 'Coach Notifications', text: 'Requests and coaching updates', route: '/coach-notifications', icon: 'bell' },
      { title: 'Coach More', text: 'Competition centre, reports and profile', route: '/coach-more', icon: 'dashboard' },
    ]});
    if (profile?.role === 'academy_admin') athleteGroups.push({ title: 'Academy Workspace', items: [
      { title: 'Academy Management', text: 'Athletes, staff, attendance, fees and operations', route: '/academy', icon: 'school-outline' },
      { title: 'Academy Settings', text: 'Academy profile, plan and controls', route: '/academy-settings', icon: 'settings' },
      { title: 'Academy Setup', text: 'Review academy onboarding', route: '/academy-setup', icon: 'check' },
    ]});
    if (['admin', 'super_admin', 'support_admin'].includes(String(profile?.role || ''))) athleteGroups.push({ title: 'Administration', items: [
      { title: 'Admin Control Center', text: 'Users, plans, roles and platform controls', route: '/admin-panel', icon: 'shield' },
      { title: 'Admin Operations & Verification', text: 'Verification and scoped operations', route: '/admin-operations', icon: 'check' },
      { title: 'Admin Support', text: 'Review and manage support tickets', route: '/admin-support', icon: 'message' },
      { title: 'Badge Management', text: 'Review and award verified badges', route: '/admin-badges', icon: 'trophy' },
      ...(profile?.role === 'super_admin' ? [{ title: 'Mobile Release Management', text: 'Manage approved Android releases', route: '/admin-releases', icon: 'download' }] : []),
    ]});
    return athleteGroups;
  }, [profile?.role, profile?.discipline, counts]);

  const normalizedQuery = query.trim().toLowerCase();
  const visibleGroups = groups.map(group => ({
    ...group,
    items: group.items.filter(item => !normalizedQuery || [item.title, item.text, group.title].some(value => value.toLowerCase().includes(normalizedQuery))),
  })).filter(group => group.items.length > 0);

  return (
    <Screen>
      <Header eyebrow="ATHLETEN HUB" title="More" subtitle="Everything else, organised by what you need to do." />
      <Card accent>
        <Text style={{ color: c.accentBright, fontSize: 10, fontWeight: '900', letterSpacing: 1.1 }}>QUICK ACCESS</Text>
        <View style={{ flexDirection: 'row', gap: 8, marginTop: 12 }}>
          {[
            { title: 'Training', route: '/training', icon: 'training' },
            { title: 'Compete', route: '/compete', icon: 'event' },
            { title: 'Profile', route: '/profile', icon: 'person' },
          ].map(item => (
            <Pressable key={item.title} accessibilityRole="button" accessibilityLabel={`${item.title} quick access`} onPress={() => router.push(item.route as never)} style={({ pressed }) => ({ flex: 1, minHeight: 104, borderRadius: 16, borderWidth: 1, borderColor: c.borderStrong, backgroundColor: c.surface, alignItems: 'center', justifyContent: 'center', gap: 8, paddingHorizontal: 5, paddingVertical: 12, opacity: pressed ? 0.74 : 1 })}>
              <View style={{ width: 38, height: 38, borderRadius: 12, backgroundColor: c.accentSoft, alignItems: 'center', justifyContent: 'center' }}><Icon name={item.icon} size={19} color={c.accentBright} /></View>
              <Text numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.8} style={{ color: c.text, fontSize: 11, fontWeight: '900', textAlign: 'center' }}>{item.title}</Text>
              <View style={{ position: 'absolute', right: 9, bottom: 8 }}><Icon name="arrow" size={14} color={c.muted} /></View>
            </Pressable>
          ))}
        </View>
      </Card>
      <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10, backgroundColor: c.surface, borderWidth: 1, borderColor: c.border, borderRadius: 14, paddingHorizontal: 12, marginTop: 14, marginBottom: 4 }}>
        <Icon name="search" size={18} color={c.muted} />
        <TextInput value={query} onChangeText={setQuery} placeholder="Search tools and pages" placeholderTextColor={c.muted} returnKeyType="search" style={{ flex: 1, minHeight: 44, color: c.text, fontSize: 13 }} />
        {query.length > 0 ? <Text onPress={() => setQuery('')} style={{ color: c.accentBright, fontWeight: '800', padding: 6 }}>Clear</Text> : null}
      </View>
      {visibleGroups.map(group => (
        <Section key={group.title} title={group.title}>
          {group.items.map(item => <FeatureRow key={item.route} title={item.title} text={item.text} icon={item.icon} badge={item.badge} onPress={() => router.push(item.route as never)} />)}
        </Section>
      ))}
      {visibleGroups.length === 0 ? <Card><Text style={{ color: c.text, fontWeight: '800' }}>No matching tools</Text><Text style={{ color: c.muted, fontSize: 12, marginTop: 5 }}>Try a different search term.</Text></Card> : null}
      <Card accent>
        <Text style={{ color: c.accentBright, fontSize: 9, fontWeight: '900', letterSpacing: 1.2 }}>ATHLETEN MOBILE</Text>
        <Text style={{ color: c.text, fontSize: 18, fontWeight: '900', marginTop: 5 }}>One athlete record. Every workflow.</Text>
        <Text style={{ color: '#BBD6FF', fontSize: 11, lineHeight: 17, marginTop: 5 }}>Tools are grouped by training, competition, records, intelligence, team and account—use search when you need something fast.</Text>
      </Card>
    </Screen>
  );
}
