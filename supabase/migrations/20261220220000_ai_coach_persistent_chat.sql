-- Persistent, account-scoped AthleteN AI Coach conversations.
create table if not exists public.ai_chat_conversations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  title text not null default 'AI Coach',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.ai_chat_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.ai_chat_conversations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('user','assistant')),
  content text not null check (char_length(content) between 1 and 12000),
  created_at timestamptz not null default now()
);

create index if not exists ai_chat_conversations_user_updated_idx
  on public.ai_chat_conversations(user_id, updated_at desc);
create index if not exists ai_chat_messages_conversation_created_idx
  on public.ai_chat_messages(conversation_id, created_at asc);

alter table public.ai_chat_conversations enable row level security;
alter table public.ai_chat_messages enable row level security;

drop policy if exists "Users read own AI chat conversations" on public.ai_chat_conversations;
create policy "Users read own AI chat conversations" on public.ai_chat_conversations
  for select to authenticated using (auth.uid() = user_id);
drop policy if exists "Users create own AI chat conversations" on public.ai_chat_conversations;
create policy "Users create own AI chat conversations" on public.ai_chat_conversations
  for insert to authenticated with check (auth.uid() = user_id);
drop policy if exists "Users update own AI chat conversations" on public.ai_chat_conversations;
create policy "Users update own AI chat conversations" on public.ai_chat_conversations
  for update to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "Users read own AI chat messages" on public.ai_chat_messages;
create policy "Users read own AI chat messages" on public.ai_chat_messages
  for select to authenticated using (auth.uid() = user_id);
drop policy if exists "Users create own AI chat messages" on public.ai_chat_messages;
create policy "Users create own AI chat messages" on public.ai_chat_messages
  for insert to authenticated with check (
    auth.uid() = user_id and exists (
      select 1 from public.ai_chat_conversations c
      where c.id = conversation_id and c.user_id = auth.uid()
    )
  );

grant select, insert, update on public.ai_chat_conversations to authenticated;
grant select, insert on public.ai_chat_messages to authenticated;
