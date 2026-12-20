import { useCallback, useEffect, useRef, useState } from 'react';
import { ActivityIndicator, Alert, FlatList, KeyboardAvoidingView, Platform, Pressable, Text, TextInput, View, StyleSheet } from 'react-native';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { useAuth } from '@/context/AuthContext';
import { Colors } from '@/constants/theme';
import { supabase } from '@/lib/supabase';

const c = Colors.dark;
type Turn = { id: string; role: 'user' | 'assistant'; content: string; created_at?: string };
type Conversation = { id: string };

export default function AICoachScreen() {
  const { session } = useAuth();
  const [turns, setTurns] = useState<Turn[]>([]);
  const [conversation, setConversation] = useState<Conversation | null>(null);
  const [prompt, setPrompt] = useState('');
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [consent, setConsent] = useState(false);
  const list = useRef<FlatList<Turn>>(null);

  useEffect(() => {
    let active = true;
    async function load() {
      if (!session?.user.id) { setLoading(false); return; }
      setLoading(true);
      try {
        const consentValue = await AsyncStorage.getItem('athleten-ai-provider-consent:' + session.user.id);
        if (active) setConsent(consentValue === 'accepted');
        const { data: chats, error: chatError } = await supabase.from('ai_chat_conversations')
          .select('id').eq('user_id', session.user.id).order('updated_at', { ascending: false }).limit(1);
        if (chatError) throw chatError;
        let activeChat = chats?.[0] as Conversation | undefined;
        if (!activeChat) {
          const { data, error: createError } = await supabase.from('ai_chat_conversations')
            .insert({ user_id: session.user.id, title: 'AI Coach' }).select('id').single();
          if (createError) throw createError;
          activeChat = data as Conversation;
        }
        const { data: rows, error: messagesError } = await supabase.from('ai_chat_messages')
          .select('id,role,content,created_at').eq('conversation_id', activeChat.id)
          .eq('user_id', session.user.id).order('created_at', { ascending: true }).limit(200);
        if (messagesError) throw messagesError;
        if (active) { setConversation(activeChat); setTurns((rows || []) as Turn[]); }
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : 'Could not load chat history.');
      } finally { if (active) setLoading(false); }
    }
    void load();
    return () => { active = false; };
  }, [session?.user.id]);

  const ask = useCallback(async () => {
    const question = prompt.trim();
    if (!question || busy || !session?.user.id) return;
    if (!consent) {
      Alert.alert(
        'AI provider data sharing',
        'Your message and selected AthleteN training, competition, match, goal and medal records will be sent to Groq to generate replies. Weight and dedicated injury logs are excluded. Free-text notes may contain personal details. Do you consent?',
        [
          { text: 'Not now', style: 'cancel' },
          { text: 'Agree and continue', onPress: () => {
            setConsent(true);
            void AsyncStorage.setItem('athleten-ai-provider-consent:' + session.user.id, 'accepted');
            setTimeout(() => void sendQuestion(question), 0);
          } }
        ]
      );
      return;
    }
    await sendQuestion(question);
  }, [prompt, busy, session?.user.id, consent, conversation, turns]);

  async function ensureConversation() {
    if (conversation) return conversation;
    if (!session?.user.id) throw new Error('Sign in to use AI Coach.');
    const { data, error: createError } = await supabase.from('ai_chat_conversations')
      .insert({ user_id: session.user.id, title: 'AI Coach' }).select('id').single();
    if (createError) throw createError;
    const created = data as Conversation;
    setConversation(created);
    return created;
  }

  async function sendQuestion(question: string) {
    if (!session?.user.id) return;
    setBusy(true); setError(''); setPrompt('');
    const optimistic: Turn = { id: 'local-' + Date.now(), role: 'user', content: question };
    setTurns(previous => [...previous, optimistic]);
    try {
      const chat = await ensureConversation();
      const { data: savedUser, error: saveUserError } = await supabase.from('ai_chat_messages')
        .insert({ conversation_id: chat.id, user_id: session.user.id, role: 'user', content: question })
        .select('id,role,content,created_at').single();
      if (saveUserError) throw saveUserError;

      const baseUrl = (process.env.EXPO_PUBLIC_ATHLETEN_API_URL || 'https://athleten.netlify.app').replace(/\/$/, '');
      const history = turns.slice(-10).map(({ role, content }) => ({ role, content }));
      const response = await fetch(baseUrl + '/.netlify/functions/ai-coach', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + session.access_token },
        body: JSON.stringify({ topic: 'Training Coach', prompt: question, messages: history, providerConsent: true })
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(payload?.error || 'AI Coach is unavailable. Please try again.');
      if (typeof payload?.answer !== 'string' || !payload.answer.trim()) throw new Error('AI Coach returned an empty response.');

      const { data: savedAssistant, error: saveAssistantError } = await supabase.from('ai_chat_messages')
        .insert({ conversation_id: chat.id, user_id: session.user.id, role: 'assistant', content: payload.answer.trim() })
        .select('id,role,content,created_at').single();
      if (saveAssistantError) throw new Error('Reply received, but could not save it. Check your connection and try again.');
      await supabase.from('ai_chat_conversations').update({ updated_at: new Date().toISOString() })
        .eq('id', chat.id).eq('user_id', session.user.id);
      setTurns(previous => [...previous.filter(item => item.id !== optimistic.id), savedUser as Turn, savedAssistant as Turn]);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'AI Coach could not complete the request.');
      // Keep the unsaved user message visible so it can be retried or copied.
    } finally { setBusy(false); }
  }

  async function newChat() {
    if (!session?.user.id || busy) return;
    try {
      const { data, error: createError } = await supabase.from('ai_chat_conversations')
        .insert({ user_id: session.user.id, title: 'AI Coach' }).select('id').single();
      if (createError) throw createError;
      setConversation(data as Conversation); setTurns([]); setError('');
    } catch (e) { setError(e instanceof Error ? e.message : 'Could not start a new chat.'); }
  }

  const renderTurn = ({ item }: { item: Turn }) => (
    <View style={[s.bubble, item.role === 'user' ? s.userBubble : s.aiBubble]}>
      <Text style={s.role}>{item.role === 'user' ? 'YOU' : 'ATHLETEN AI'}</Text>
      <Text selectable style={s.message}>{item.content}</Text>
    </View>
  );

  return (
    <KeyboardAvoidingView style={s.screen} behavior={Platform.OS === 'ios' ? 'padding' : 'height'} keyboardVerticalOffset={Platform.OS === 'ios' ? 92 : 0}>
      <View style={s.header}>
        <View><Text style={s.title}>AI Coach</Text><Text style={s.subtitle}>Your athlete-development conversation</Text></View>
        <Pressable onPress={() => void newChat()} disabled={busy} style={s.newChat}><Text style={s.newChatText}>＋ NEW CHAT</Text></Pressable>
      </View>
      {loading ? <View style={s.center}><ActivityIndicator color={c.accentBright}/><Text style={s.hint}>Loading your conversation…</Text></View> : (
        <FlatList
          ref={list} data={turns} keyExtractor={item => item.id} renderItem={renderTurn}
          contentContainerStyle={s.messages} keyboardShouldPersistTaps="handled"
          onContentSizeChange={() => list.current?.scrollToEnd({ animated: true })}
          ListEmptyComponent={<View style={s.welcome}><Text style={s.welcomeTitle}>What are we working on?</Text><Text style={s.hint}>Ask about training, competitions, match performance, goals or recovery. AthleteN AI stays focused on sports support.</Text></View>}
        />
      )}
      {error ? <Text style={s.error}>{error}</Text> : null}
      <View style={s.composer}>
        <TextInput value={prompt} onChangeText={setPrompt} placeholder="Message AthleteN…" placeholderTextColor={c.muted}
          style={s.input} multiline maxLength={4000} editable={!busy} />
        <Pressable onPress={() => void ask()} disabled={busy || !prompt.trim()} style={[s.send, (busy || !prompt.trim()) && s.sendDisabled]}>
          {busy ? <ActivityIndicator color="#fff" size="small"/> : <Text style={s.sendText}>↑</Text>}
        </Pressable>
      </View>
      <Text style={s.privacy}>Messages are saved to your AthleteN account. Provider consent is requested before the first AI request. Do not share information you do not want sent to Groq.</Text>
    </KeyboardAvoidingView>
  );
}

const s = StyleSheet.create({
  screen:{flex:1,backgroundColor:c.background},header:{paddingHorizontal:18,paddingTop:12,paddingBottom:10,flexDirection:'row',alignItems:'center',justifyContent:'space-between',borderBottomWidth:1,borderColor:c.border},
  title:{color:c.text,fontSize:24,fontWeight:'900'},subtitle:{color:c.muted,fontSize:11,marginTop:3},newChat:{paddingHorizontal:11,paddingVertical:9,borderRadius:20,borderWidth:1,borderColor:c.border},newChatText:{color:c.accentBright,fontSize:9,fontWeight:'900'},
  messages:{padding:16,gap:12,flexGrow:1},bubble:{maxWidth:'92%',padding:14,borderRadius:17,gap:7,borderWidth:1},userBubble:{alignSelf:'flex-end',backgroundColor:c.surface,borderColor:c.borderStrong,borderBottomRightRadius:5},aiBubble:{alignSelf:'flex-start',backgroundColor:c.accentSoft,borderColor:c.accentDeep,borderBottomLeftRadius:5},
  role:{color:c.accentBright,fontSize:9,fontWeight:'900',letterSpacing:1},message:{color:c.text,fontSize:14,lineHeight:21},welcome:{flex:1,justifyContent:'center',alignItems:'center',paddingHorizontal:28,gap:10,minHeight:250},welcomeTitle:{color:c.text,fontSize:21,fontWeight:'900',textAlign:'center'},hint:{color:c.muted,fontSize:12,lineHeight:19,textAlign:'center'},
  composer:{marginHorizontal:12,marginBottom:8,padding:7,borderRadius:22,borderWidth:1,borderColor:c.borderStrong,backgroundColor:c.surface,flexDirection:'row',alignItems:'flex-end',gap:8},input:{flex:1,color:c.text,fontSize:14,lineHeight:20,maxHeight:120,minHeight:42,paddingHorizontal:11,paddingVertical:10},send:{width:40,height:40,borderRadius:20,backgroundColor:c.accent,alignItems:'center',justifyContent:'center'},sendDisabled:{opacity:.4},sendText:{color:'#fff',fontSize:24,fontWeight:'900',marginTop:-2},
  privacy:{color:c.muted,fontSize:9,lineHeight:13,textAlign:'center',paddingHorizontal:18,paddingBottom:8},error:{color:c.danger,fontSize:11,paddingHorizontal:16,paddingVertical:5},center:{flex:1,alignItems:'center',justifyContent:'center',gap:10}
});
