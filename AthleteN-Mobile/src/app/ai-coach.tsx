import { useCallback, useEffect, useRef, useState } from 'react';
import { ActivityIndicator, FlatList, KeyboardAvoidingView, Platform, Pressable, Text, TextInput, View, StyleSheet } from 'react-native';
import { useAuth } from '@/context/AuthContext';
import { useRouter } from 'expo-router';
import { Colors } from '@/constants/theme';
import { supabase } from '@/lib/supabase';

const c = Colors.dark;
const FREE_LAUNCH_NOTICE = 'AI Coach is included during the free-launch phase.';
type Turn = { id: string; role: 'user' | 'assistant'; content: string; created_at?: string };
type Conversation = { id: string };

function renderInlineMarkdown(text: string, keyPrefix: string) {
  const tokens = text.split(/(\*\*[^*]+\*\*|__[^_]+__|\*[^*]+\*|_[^_]+_|\x60[^\x60]+\x60)/g).filter(Boolean);
  return tokens.map((token, index) => {
    const bold = (token.startsWith('**') && token.endsWith('**')) || (token.startsWith('__') && token.endsWith('__'));
    const italic = !bold && ((token.startsWith('*') && token.endsWith('*')) || (token.startsWith('_') && token.endsWith('_')));
    const code = token.startsWith('\x60') && token.endsWith('\x60');
    const content = bold || italic || code ? token.slice(bold ? 2 : 1, bold ? -2 : -1) : token;
    return <Text key={keyPrefix + '-' + index} style={[bold && s.markdownBold, italic && s.markdownItalic, code && s.markdownCode]}>{content}</Text>;
  });
}

function MarkdownMessage({ content }: { content: string }) {
  const normalized = content.replace(/<br\s*\/?>/gi, '\n').replace(/\r\n?/g, '\n');
  return (
    <View style={s.markdown}>
      {normalized.split('\n').map((rawLine, index) => {
        const line = rawLine.trimEnd();
        if (!line.trim()) return <View key={'space-' + index} style={s.markdownSpacer} />;
        const heading = line.match(/^#{1,3}\s+(.+)$/);
        const bullet = line.match(/^\s*[-*+]\s+(.+)$/);
        const numbered = line.match(/^\s*\d+[.)]\s+(.+)$/);
        const quote = line.match(/^>\s?(.*)$/);
        const value = heading?.[1] || bullet?.[1] || numbered?.[1] || quote?.[1] || line;
        const numberPrefix = numbered ? line.match(/^\s*\d+[.)]/)?.[0] + ' ' : '';
        return (
          <Text key={'line-' + index} selectable style={[s.message, heading && s.markdownHeading, (bullet || numbered) && s.markdownList, quote && s.markdownQuote]}>
            {bullet ? '• ' : numbered ? numberPrefix : quote ? '│ ' : null}
            {renderInlineMarkdown(value, 'inline-' + index)}
          </Text>
        );
      })}
    </View>
  );
}

export default function AICoachScreen() {
  const { session } = useAuth();
  const router = useRouter();
  const [turns, setTurns] = useState<Turn[]>([]);
  const [conversation, setConversation] = useState<Conversation | null>(null);
  const [prompt, setPrompt] = useState('');
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [failedPrompt, setFailedPrompt] = useState('');
  const [failedTurnId, setFailedTurnId] = useState('');
  const list = useRef<FlatList<Turn>>(null);

  useEffect(() => {
    let active = true;
    async function load() {
      if (!session?.user.id) { setLoading(false); return; }
      setLoading(true);
      try {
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
    await sendQuestion(question);
  }, [prompt, busy, session?.user.id, conversation, turns]);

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

  async function sendQuestion(question: string, retryTurnId?: string) {
    if (!session?.user.id) return;
    setBusy(true); setError(''); setPrompt('');
    const optimistic: Turn = retryTurnId
      ? { id: retryTurnId, role: 'user', content: question }
      : { id: 'local-' + Date.now(), role: 'user', content: question };
    if (!retryTurnId) setTurns(previous => [...previous, optimistic]);
    try {
      const chat = await ensureConversation();
      const baseUrl = (process.env.EXPO_PUBLIC_ATHLETEN_API_URL || 'https://athleten.netlify.app').replace(/\/$/, '');
      const history = turns.filter(turn => !turn.id.startsWith('local-')).slice(-10).map(({ role, content }) => ({ role, content }));
      const response = await fetch(baseUrl + '/.netlify/functions/ai-coach', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + session.access_token },
        body: JSON.stringify({ topic: 'Training Coach', prompt: question, messages: history })
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(payload?.error || 'AI Coach is unavailable. Please try again.');
      if (typeof payload?.answer !== 'string' || !payload.answer.trim()) throw new Error('AI Coach returned an empty response.');

      const { data: savedUser, error: saveUserError } = await supabase.from('ai_chat_messages')
        .insert({ conversation_id: chat.id, user_id: session.user.id, role: 'user', content: question })
        .select('id,role,content,created_at').single();
      if (saveUserError) throw saveUserError;

      const { data: savedAssistant, error: saveAssistantError } = await supabase.from('ai_chat_messages')
        .insert({ conversation_id: chat.id, user_id: session.user.id, role: 'assistant', content: payload.answer.trim() })
        .select('id,role,content,created_at').single();
      if (saveAssistantError) throw new Error('Reply received, but could not save it. Check your connection and try again.');
      await supabase.from('ai_chat_conversations').update({ updated_at: new Date().toISOString() })
        .eq('id', chat.id).eq('user_id', session.user.id);
      setTurns(previous => [...previous.filter(item => item.id !== optimistic.id), savedUser as Turn, savedAssistant as Turn]);
      setFailedPrompt(''); setFailedTurnId('');
    } catch (e) {
      setError(e instanceof Error ? e.message : 'AI Coach could not complete the request.');
      setFailedPrompt(question); setFailedTurnId(optimistic.id);
    } finally { setBusy(false); }
  }

  async function resendFailedMessage() {
    if (!failedPrompt || busy) return;
    const question = failedPrompt;
    const retryId = failedTurnId;
    setFailedPrompt(''); setFailedTurnId(''); setError('');
    await sendQuestion(question, retryId);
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
      {item.role === 'assistant' ? <MarkdownMessage content={item.content} /> : <Text selectable style={s.message}>{item.content}</Text>}
    </View>
  );

  return (
    <KeyboardAvoidingView style={s.screen} behavior={Platform.OS === 'ios' ? 'padding' : undefined} keyboardVerticalOffset={Platform.OS === 'ios' ? 92 : 0}>
      <View style={s.header}>
        <View><Text style={s.title}>AI Coach</Text><Text style={s.subtitle}>Your athlete-development conversation</Text></View>
        <Pressable onPress={() => void newChat()} disabled={busy} style={s.newChat}><Text style={s.newChatText}>＋ NEW CHAT</Text></Pressable>
      </View>
      {loading ? <View style={s.center}><ActivityIndicator color={c.accentBright}/><Text style={s.hint}>Loading your conversation…</Text></View> : (
        <FlatList
          ref={list} style={s.list} data={turns} keyExtractor={item => item.id} renderItem={renderTurn}
          contentContainerStyle={s.messages} keyboardShouldPersistTaps="handled"
          onContentSizeChange={() => list.current?.scrollToEnd({ animated: true })}
          ListEmptyComponent={<View style={s.welcome}><Text style={s.welcomeTitle}>What are we working on?</Text><Text style={s.hint}>Ask about training, competitions, match performance, goals or recovery. AthleteN AI stays focused on sports support.</Text></View>}
        />
      )}
      {error ? <View style={s.errorWrap}><Text style={s.error}>{error}</Text>{failedPrompt ? <Pressable accessibilityRole="button" onPress={() => void resendFailedMessage()} disabled={busy} style={s.retry}><Text style={s.retryText}>↻ RESEND MESSAGE</Text></Pressable> : null}</View> : null}
      <View style={s.composer}>
        <TextInput value={prompt} onChangeText={setPrompt} placeholder="Message AthleteN…" placeholderTextColor={c.muted}
          style={s.input} multiline maxLength={4000} editable={!busy} />
        <Pressable onPress={() => void ask()} disabled={busy || !prompt.trim()} style={[s.send, (busy || !prompt.trim()) && s.sendDisabled]}>
          {busy ? <ActivityIndicator color="#fff" size="small"/> : <Text style={s.sendText}>↑</Text>}
        </Pressable>
      </View>
      <Text style={s.privacy}>Messages are saved to your AthleteN account. Your question and permitted athlete context are processed by Groq to generate replies. Do not share information you do not want sent to an external AI provider.</Text>
    </KeyboardAvoidingView>
  );
}

const s = StyleSheet.create({
  screen:{flex:1,backgroundColor:c.background},list:{flex:1},header:{paddingHorizontal:18,paddingTop:12,paddingBottom:10,flexDirection:'row',alignItems:'center',justifyContent:'space-between',borderBottomWidth:1,borderColor:c.border},
  title:{color:c.text,fontSize:24,fontWeight:'900'},subtitle:{color:c.muted,fontSize:11,marginTop:3},newChat:{paddingHorizontal:11,paddingVertical:9,borderRadius:20,borderWidth:1,borderColor:c.border},newChatText:{color:c.accentBright,fontSize:9,fontWeight:'900'},
  messages:{padding:16,gap:12,flexGrow:1},markdown:{gap:2},markdownSpacer:{height:5},markdownBold:{fontWeight:'900'},markdownItalic:{fontStyle:'italic'},markdownCode:{fontFamily:Platform.OS === 'ios' ? 'Menlo' : 'monospace',backgroundColor:c.surface,borderRadius:3},markdownHeading:{fontWeight:'900',fontSize:16,marginTop:8,marginBottom:3},markdownList:{paddingLeft:3},markdownQuote:{color:c.muted},bubble:{maxWidth:'92%',padding:14,borderRadius:17,gap:7,borderWidth:1},userBubble:{alignSelf:'flex-end',backgroundColor:c.surface,borderColor:c.borderStrong,borderBottomRightRadius:5},aiBubble:{alignSelf:'flex-start',backgroundColor:c.accentSoft,borderColor:c.accentDeep,borderBottomLeftRadius:5},
  role:{color:c.accentBright,fontSize:9,fontWeight:'900',letterSpacing:1},message:{color:c.text,fontSize:14,lineHeight:21},welcome:{flex:1,justifyContent:'center',alignItems:'center',paddingHorizontal:28,gap:10,minHeight:250},welcomeTitle:{color:c.text,fontSize:21,fontWeight:'900',textAlign:'center'},hint:{color:c.muted,fontSize:12,lineHeight:19,textAlign:'center'},
  composer:{marginHorizontal:12,marginBottom:4,padding:7,borderRadius:22,borderWidth:1,borderColor:c.borderStrong,backgroundColor:c.surface,flexDirection:'row',alignItems:'flex-end',gap:8},input:{flex:1,color:c.text,fontSize:14,lineHeight:20,maxHeight:120,minHeight:42,paddingHorizontal:11,paddingVertical:10},send:{width:40,height:40,borderRadius:20,backgroundColor:c.accent,alignItems:'center',justifyContent:'center'},sendDisabled:{opacity:.4},sendText:{color:'#fff',fontSize:24,fontWeight:'900',marginTop:-2},
  privacy:{color:c.muted,fontSize:9,lineHeight:13,textAlign:'center',paddingHorizontal:18,paddingBottom:8},errorWrap:{paddingHorizontal:16,paddingVertical:5,gap:7},error:{color:c.danger,fontSize:11},retry:{alignSelf:'flex-start',paddingHorizontal:12,paddingVertical:8,borderRadius:16,borderWidth:1,borderColor:c.accentDeep},retryText:{color:c.accentBright,fontSize:10,fontWeight:'900',letterSpacing:.5},center:{flex:1,alignItems:'center',justifyContent:'center',gap:10}
});
