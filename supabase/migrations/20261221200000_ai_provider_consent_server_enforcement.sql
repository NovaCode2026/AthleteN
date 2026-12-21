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

create or replace function public.record_ai_provider_consent(
  p_policy_version text,
  p_action text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_event_id uuid;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;
  if p_action not in ('accepted', 'withdrawn') then
    raise exception 'Invalid consent action' using errcode = '22023';
  end if;
  if p_policy_version is null or char_length(trim(p_policy_version)) not between 1 and 32 then
    raise exception 'Invalid policy version' using errcode = '22023';
  end if;

  insert into public.ai_provider_consent_events(user_id, policy_version, action)
  values (v_user_id, trim(p_policy_version), p_action)
  returning id into v_event_id;

  return v_event_id;
end;
$$;

revoke all on function public.record_ai_provider_consent(text, text) from public, anon;
grant execute on function public.record_ai_provider_consent(text, text) to authenticated;
