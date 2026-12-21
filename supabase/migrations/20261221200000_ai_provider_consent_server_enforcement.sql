-- Server-authoritative, append-only consent events for third-party AI processing.
create table if not exists public.ai_provider_consent_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  policy_version text not null check (char_length(policy_version) between 1 and 32),
  action text not null check (action in ('accepted', 'withdrawn')),
  created_at timestamptz not null default now()
);

create index if not exists ai_provider_consent_events_user_created_idx
  on public.ai_provider_consent_events(user_id, created_at desc, id desc);

alter table public.ai_provider_consent_events enable row level security;

drop policy if exists "Users read own AI provider consent events" on public.ai_provider_consent_events;
create policy "Users read own AI provider consent events"
  on public.ai_provider_consent_events
  for select to authenticated
  using (auth.uid() = user_id);

revoke all on table public.ai_provider_consent_events from anon, authenticated;
grant select on table public.ai_provider_consent_events to authenticated;

-- Only the trusted Netlify server may append consent events. Authenticated clients
-- cannot insert, update or delete consent records directly.
grant select, insert on table public.ai_provider_consent_events to service_role;
