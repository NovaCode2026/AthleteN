-- TEMPORARY PROD-SCHEMA DRY RUN ONLY. Apply only inside BEGIN/ROLLBACK.

-- >>> supabase/migrations/20261124090000_rewarded_ad_credit_ledger.sql
-- Rewarded-ad credits are separate from subscription_usage and the platform AI budget.
-- This migration is a candidate only; do not apply it to production until the migration
-- history is reconciled and a reviewed staging replay has passed.

CREATE TABLE IF NOT EXISTS public.reward_ad_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  provider text NOT NULL CHECK (provider = 'admob'),
  custom_data_hash text NOT NULL UNIQUE CHECK (length(custom_data_hash) = 64),
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS reward_ad_sessions_user_created_idx
  ON public.reward_ad_sessions(user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.reward_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  provider text NOT NULL CHECK (provider IN ('admob', 'achievement', 'admin_adjustment')),
  provider_transaction_id text,
  reward_key text NOT NULL CHECK (reward_key IN ('ai_message')),
  amount integer NOT NULL CHECK (amount <> 0),
  event_type text NOT NULL CHECK (event_type IN ('earned', 'redeemed', 'expired', 'reversed')),
  source_session_id uuid REFERENCES public.reward_ad_sessions(id) ON DELETE SET NULL,
  expires_at timestamptz,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT reward_ledger_provider_tx_unique UNIQUE(provider, provider_transaction_id),
  CONSTRAINT reward_ledger_metadata_object CHECK (jsonb_typeof(metadata) = 'object')
);

CREATE INDEX IF NOT EXISTS reward_ledger_user_created_idx
  ON public.reward_ledger(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS reward_ledger_user_reward_expiry_idx
  ON public.reward_ledger(user_id, reward_key, expires_at);

ALTER TABLE public.reward_ad_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reward_ledger ENABLE ROW LEVEL SECURITY;

-- No client policies: all writes and wallet reads are performed by authenticated
-- Netlify functions using the service role after resolving the caller's Auth identity.
REVOKE ALL ON TABLE public.reward_ad_sessions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.reward_ledger FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT ON TABLE public.reward_ad_sessions TO service_role;
GRANT SELECT ON TABLE public.reward_ledger TO service_role;

CREATE OR REPLACE FUNCTION public.grant_rewarded_ad_credit(
  p_custom_data_hash text,
  p_provider_transaction_id text,
  p_ad_unit text,
  p_reward_item text,
  p_reward_amount integer,
  p_ad_timestamp_ms bigint,
  p_expected_ad_unit text
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_session public.reward_ad_sessions%ROWTYPE;
  v_now timestamptz := now();
  v_day_start timestamptz := date_trunc('day', now() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
  v_month_start timestamptz := date_trunc('month', now() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
  v_month_end timestamptz := (date_trunc('month', now() AT TIME ZONE 'UTC') + interval '1 month') AT TIME ZONE 'UTC';
  v_daily_count integer;
  v_monthly_credits integer;
  v_event_id uuid;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;

  IF p_custom_data_hash IS NULL OR length(p_custom_data_hash) <> 64
     OR p_provider_transaction_id IS NULL OR length(p_provider_transaction_id) NOT BETWEEN 8 AND 200
     OR p_expected_ad_unit IS NULL OR p_ad_unit IS DISTINCT FROM p_expected_ad_unit
     OR p_reward_item IS DISTINCT FROM 'athleten_ai_message'
     OR p_reward_amount IS DISTINCT FROM 2
     OR p_ad_timestamp_ms IS NULL
     OR p_ad_timestamp_ms < (extract(epoch FROM (v_now - interval '24 hours')) * 1000)::bigint
     OR p_ad_timestamp_ms > (extract(epoch FROM (v_now + interval '5 minutes')) * 1000)::bigint THEN
    RETURN 'rejected';
  END IF;

  -- A callback replay is acknowledged but never grants a second credit.
  IF EXISTS (
    SELECT 1 FROM public.reward_ledger
    WHERE provider = 'admob'
      AND provider_transaction_id = p_provider_transaction_id
  ) THEN
    RETURN 'duplicate';
  END IF;

  SELECT * INTO v_session
  FROM public.reward_ad_sessions
  WHERE custom_data_hash = p_custom_data_hash
    AND provider = 'admob'
  FOR UPDATE;

  IF NOT FOUND OR v_session.consumed_at IS NOT NULL OR v_session.expires_at <= v_now THEN
    RETURN 'rejected';
  END IF;

  -- Serialize grants for one user so simultaneous valid callbacks cannot exceed caps.
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_session.user_id::text, 0));

  SELECT count(*)::integer INTO v_daily_count
  FROM public.reward_ledger
  WHERE user_id = v_session.user_id
    AND provider = 'admob'
    AND event_type = 'earned'
    AND created_at >= v_day_start;

  IF v_daily_count >= 3 THEN
    RETURN 'rejected';
  END IF;

  SELECT coalesce(sum(amount), 0)::integer INTO v_monthly_credits
  FROM public.reward_ledger
  WHERE user_id = v_session.user_id
    AND provider = 'admob'
    AND event_type = 'earned'
    AND created_at >= v_month_start
    AND created_at < v_month_end;

  IF v_monthly_credits + 2 > 30 THEN
    RETURN 'rejected';
  END IF;

  INSERT INTO public.reward_ledger(
    user_id, provider, provider_transaction_id, reward_key,
    amount, event_type, source_session_id, expires_at, metadata
  )
  VALUES (
    v_session.user_id, 'admob', p_provider_transaction_id, 'ai_message',
    2, 'earned', v_session.id, v_month_end,
    jsonb_build_object('ad_unit', p_ad_unit, 'reward_item', p_reward_item)
  )
  RETURNING id INTO v_event_id;

  UPDATE public.reward_ad_sessions
  SET consumed_at = v_now
  WHERE id = v_session.id;

  RETURN 'granted';
END;
$function$;

REVOKE ALL ON FUNCTION public.grant_rewarded_ad_credit(text,text,text,text,integer,bigint,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.grant_rewarded_ad_credit(text,text,text,text,integer,bigint,text)
  TO service_role;

-- <<< supabase/migrations/20261124090000_rewarded_ad_credit_ledger.sql


-- >>> supabase/migrations/20261124090100_rewarded_ai_credit_consumption.sql
-- Consume ad-earned AI messages through the same protected AI request and
-- platform-budget path as subscription AI. Bonus credits never change a plan quota.

CREATE OR REPLACE FUNCTION public.reserve_reward_ai_usage(
  p_user_id uuid,
  p_topic text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_role text;
  v_plan text;
  v_balance integer;
  v_expiry timestamptz;
  v_usage_id uuid;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;
  IF p_user_id IS NULL OR p_topic IS NULL OR length(btrim(p_topic)) = 0 OR length(p_topic) > 64 THEN
    RETURN NULL;
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_user_id::text, 0));

  SELECT coalesce(p.role, 'athlete'), coalesce(p.plan_id, 'free')
    INTO v_role, v_plan
  FROM public.profiles p
  WHERE p.user_id = p_user_id
  FOR UPDATE;

  IF NOT FOUND THEN RETURN NULL; END IF;

  IF (v_plan IN ('free', 'student', 'pro', 'elite') AND v_role <> 'athlete')
     OR (v_plan = 'coach' AND v_role <> 'coach')
     OR (v_plan = 'academy' AND v_role <> 'academy_admin') THEN
    RETURN NULL;
  END IF;

  IF v_plan = 'student' AND NOT EXISTS (
    SELECT 1 FROM public.student_verifications sv
    WHERE sv.user_id = p_user_id AND sv.status = 'approved'
  ) THEN
    RETURN NULL;
  END IF;

  SELECT coalesce(sum(l.amount), 0)::integer, min(l.expires_at)
    INTO v_balance, v_expiry
  FROM public.reward_ledger l
  WHERE l.user_id = p_user_id
    AND l.reward_key = 'ai_message'
    AND l.expires_at > now();

  IF v_balance <= 0 THEN RETURN NULL; END IF;

  INSERT INTO public.ai_usage_events(
    user_id, plan_id, topic, tokens_used,
    input_tokens, output_tokens, total_tokens, api_cost_minor
  )
  VALUES (
    p_user_id, v_plan, btrim(p_topic), 0, 0, 0, 0, 0
  )
  RETURNING id INTO v_usage_id;

  INSERT INTO public.reward_ledger(
    user_id, provider, reward_key, amount, event_type, expires_at, metadata
  )
  VALUES (
    p_user_id, 'admob', 'ai_message', -1, 'redeemed', v_expiry,
    jsonb_build_object('usage_event_id', v_usage_id)
  );

  RETURN v_usage_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_reward_ai_usage(
  p_usage_id uuid,
  p_user_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_redemption public.reward_ledger%ROWTYPE;
  v_created_at timestamptz;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;
  IF p_usage_id IS NULL OR p_user_id IS NULL THEN RETURN false; END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_user_id::text, 0));

  SELECT a.created_at INTO v_created_at
  FROM public.ai_usage_events a
  WHERE a.id = p_usage_id AND a.user_id = p_user_id
    AND a.tokens_used = 0 AND a.created_at >= now() - interval '2 minutes'
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN EXISTS (
      SELECT 1 FROM public.reward_ledger l
      WHERE l.user_id = p_user_id AND l.event_type = 'reversed'
        AND l.metadata ->> 'usage_event_id' = p_usage_id::text
    );
  END IF;

  SELECT l.* INTO v_redemption
  FROM public.reward_ledger l
  WHERE l.user_id = p_user_id AND l.event_type = 'redeemed'
    AND l.metadata ->> 'usage_event_id' = p_usage_id::text
  FOR UPDATE;

  IF NOT FOUND THEN RETURN false; END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.reward_ledger l
    WHERE l.user_id = p_user_id AND l.event_type = 'reversed'
      AND l.metadata ->> 'usage_event_id' = p_usage_id::text
  ) THEN
    INSERT INTO public.reward_ledger(
      user_id, provider, reward_key, amount, event_type, expires_at, metadata
    )
    VALUES (
      p_user_id, v_redemption.provider, v_redemption.reward_key, 1,
      'reversed', v_redemption.expires_at,
      jsonb_build_object('usage_event_id', p_usage_id, 'reverses_ledger_id', v_redemption.id)
    );
  END IF;

  DELETE FROM public.ai_usage_events
  WHERE id = p_usage_id AND user_id = p_user_id AND tokens_used = 0
    AND created_at >= now() - interval '2 minutes';

  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.reserve_reward_ai_usage(uuid,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_reward_ai_usage(uuid,text)
  TO service_role;

REVOKE ALL ON FUNCTION public.cancel_reward_ai_usage(uuid,uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_reward_ai_usage(uuid,uuid)
  TO service_role;

-- <<< supabase/migrations/20261124090100_rewarded_ai_credit_consumption.sql


-- >>> supabase/migrations/20261124100000_private_messaging_contact_preferences.sql
-- Private, per-user contact presentation data.
-- This migration is additive and is not authorized for production application.
create table if not exists public.messaging_private_contacts (
  owner_user_id uuid not null references auth.users(id) on delete cascade,
  contact_user_id uuid not null references auth.users(id) on delete cascade,
  nickname text,
  personal_note text,
  relationship_label text,
  organization_label text,
  custom_labels text[] not null default '{}'::text[],
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint messaging_private_contacts_pkey primary key (owner_user_id, contact_user_id),
  constraint messaging_private_contacts_not_self check (owner_user_id <> contact_user_id),
  constraint messaging_private_contacts_nickname_length check (nickname is null or char_length(btrim(nickname)) between 1 and 60),
  constraint messaging_private_contacts_note_length check (personal_note is null or char_length(personal_note) <= 1000),
  constraint messaging_private_contacts_relationship_length check (relationship_label is null or char_length(relationship_label) <= 60),
  constraint messaging_private_contacts_organization_length check (organization_label is null or char_length(organization_label) <= 100),
  constraint messaging_private_contacts_labels_count check (cardinality(custom_labels) <= 20)
);

alter table public.messaging_private_contacts enable row level security;

revoke all on table public.messaging_private_contacts from public, anon, authenticated, service_role;
grant select, insert, update, delete on table public.messaging_private_contacts to authenticated;

drop policy if exists "users read their own private messaging contacts" on public.messaging_private_contacts;
create policy "users read their own private messaging contacts"
  on public.messaging_private_contacts
  for select to authenticated
  using (owner_user_id = (select auth.uid()));

drop policy if exists "users create their own private messaging contacts" on public.messaging_private_contacts;
create policy "users create their own private messaging contacts"
  on public.messaging_private_contacts
  for insert to authenticated
  with check (owner_user_id = (select auth.uid()));

drop policy if exists "users update their own private messaging contacts" on public.messaging_private_contacts;
create policy "users update their own private messaging contacts"
  on public.messaging_private_contacts
  for update to authenticated
  using (owner_user_id = (select auth.uid()))
  with check (owner_user_id = (select auth.uid()));

drop policy if exists "users delete their own private messaging contacts" on public.messaging_private_contacts;
create policy "users delete their own private messaging contacts"
  on public.messaging_private_contacts
  for delete to authenticated
  using (owner_user_id = (select auth.uid()));

create or replace function public.set_messaging_private_contact_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  new.updated_at := now();
  return new;
end;
$function$;

revoke all on function public.set_messaging_private_contact_updated_at() from public, anon, authenticated;
drop trigger if exists messaging_private_contacts_set_updated_at on public.messaging_private_contacts;
create trigger messaging_private_contacts_set_updated_at
  before update on public.messaging_private_contacts
  for each row execute function public.set_messaging_private_contact_updated_at();

create index if not exists messaging_private_contacts_contact_idx
  on public.messaging_private_contacts (contact_user_id);

-- <<< supabase/migrations/20261124100000_private_messaging_contact_preferences.sql


-- >>> supabase/migrations/20261124110000_message_notification_preview_privacy.sql
-- Per-user opt-in for message text on lock screens.
-- Defaults to private previews; push dispatch only includes message text when enabled.
alter table public.notification_preferences
  add column if not exists message_preview boolean not null default false;

create or replace function public.dispatch_notification_push()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  token_row record;
  push_body jsonb;
  v_sender_name text;
  v_message_body text;
  v_conversation_id uuid;
  v_preview_enabled boolean := false;
  v_title text;
  v_body text;
begin
  if new.notification_type = 'message' and new.message_id is not null then
    select
      coalesce(nullif(btrim(p.full_name), ''), 'AthleteN member'),
      m.body,
      m.conversation_id,
      coalesce(np.message_preview, false)
    into v_sender_name, v_message_body, v_conversation_id, v_preview_enabled
    from public.messages m
    left join public.profiles p on p.user_id = m.sender_id
    left join public.notification_preferences np on np.user_id = new.user_id
    where m.id = new.message_id;

    v_title := case when v_preview_enabled
      then 'New message from ' || coalesce(v_sender_name, 'AthleteN member')
      else 'New message'
    end;
    v_body := case
      when v_preview_enabled and nullif(btrim(v_message_body), '') is not null then v_message_body
      when v_preview_enabled then 'You received an attachment.'
      else 'Open AthleteN to view your new message.'
    end;
  else
    v_title := coalesce(new.title, 'AthleteN');
    v_body := coalesce(new.body, '');
  end if;

  for token_row in
    select dpt.token
    from public.device_push_tokens dpt
    where dpt.user_id = new.user_id
      and (
        dpt.token like 'ExponentPushToken[%'
        or dpt.token like 'ExpoPushToken[%'
      )
  loop
    begin
      push_body := jsonb_build_object(
        'to', token_row.token,
        'title', v_title,
        'body', v_body,
        'sound', 'default',
        'priority', 'high',
        'channelId', 'athleten-default-v2',
        'data', jsonb_build_object(
          'notificationId', new.id::text,
          'notificationType', coalesce(new.notification_type, 'general'),
          'messageId', new.message_id::text,
          'conversationId', v_conversation_id::text,
          'route', coalesce(new.action_route, '/notifications')
        )
      );

      perform net.http_post(
        url := 'https://exp.host/--/api/v2/push/send',
        body := push_body,
        headers := '{"Content-Type":"application/json"}'::jsonb,
        timeout_milliseconds := 5000
      );
    exception when others then
      raise warning 'AthleteN push enqueue failed for notification % (SQLSTATE %)',
        new.id, SQLSTATE;
    end;
  end loop;

  return new;
end;
$function$;

revoke all on function public.dispatch_notification_push() from public, anon, authenticated;

-- <<< supabase/migrations/20261124110000_message_notification_preview_privacy.sql


-- >>> supabase/migrations/20261124120000_daily_athlete_leaderboard.sql
-- Private-by-default opt-in and public-safe alias for AthleteN's daily leaderboard.
-- Candidate migration only. Do not apply to production until migration history is
-- reconciled and the complete migration chain has passed a reviewed staging replay.
--
-- Daily scores are derived from verified activity inside the Asia/Kolkata calendar
-- day. The API switches to the next day at 00:00 IST; no destructive reset or cron
-- job is required, and source activity records remain intact.

alter table public.profiles
  add column if not exists leaderboard_opt_in boolean not null default false,
  add column if not exists leaderboard_display_name text;

do $$
begin
  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conname = 'profiles_leaderboard_display_name_check'
      and conrelid = 'public.profiles'::regclass
  ) then
    alter table public.profiles
      add constraint profiles_leaderboard_display_name_check
      check (
        leaderboard_display_name is null
        or (
          leaderboard_display_name = btrim(leaderboard_display_name)
          and char_length(leaderboard_display_name) between 2 and 24
          and leaderboard_display_name ~ '^[A-Za-z0-9][A-Za-z0-9 ._-]{1,23}$'
        )
      );
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conname = 'profiles_leaderboard_opt_in_requires_alias'
      and conrelid = 'public.profiles'::regclass
  ) then
    alter table public.profiles
      add constraint profiles_leaderboard_opt_in_requires_alias
      check (not leaderboard_opt_in or leaderboard_display_name is not null);
  end if;
end
$$;

create unique index if not exists profiles_daily_leaderboard_alias_unique_idx
  on public.profiles (lower(leaderboard_display_name))
  where leaderboard_opt_in = true
    and leaderboard_display_name is not null;

create index if not exists profiles_daily_leaderboard_opt_in_idx
  on public.profiles (role, user_id)
  where leaderboard_opt_in = true;

comment on column public.profiles.leaderboard_opt_in is
  'Explicit opt-in to show a user-chosen public-safe alias and daily leaderboard score.';

comment on column public.profiles.leaderboard_display_name is
  'Public-safe leaderboard alias; full name, username and profile image are never exposed by the leaderboard endpoint.';

-- <<< supabase/migrations/20261124120000_daily_athlete_leaderboard.sql


-- >>> supabase/migrations/20261124130000_secure_message_edit_delete_actions.sql
-- Server-enforced message edit/delete actions.
-- Candidate only: do not apply until Supabase migration history is reconciled
-- and the additive migration is replayed and tested in an isolated staging database.

alter table public.messages
  add column if not exists edited_at timestamptz,
  add column if not exists deleted_for_everyone_at timestamptz;

create table if not exists public.messaging_hidden_messages (
  user_id uuid not null references auth.users(id) on delete cascade,
  message_id uuid not null references public.messages(id) on delete cascade,
  hidden_at timestamptz not null default now(),
  primary key (user_id, message_id)
);

alter table public.messaging_hidden_messages enable row level security;
drop policy if exists "Users can read their own hidden messages" on public.messaging_hidden_messages;
create policy "Users can read their own hidden messages"
  on public.messaging_hidden_messages
  for select to authenticated
  using (user_id = (select auth.uid()));

revoke all on public.messaging_hidden_messages from public, anon, authenticated;
grant select on public.messaging_hidden_messages to authenticated;

create or replace function public.hide_message_for_me(p_message_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_conversation_id uuid;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_age_approved(v_user) then raise exception 'Age approval required before using messaging'; end if;
  if p_message_id is null then raise exception 'Message is required'; end if;

  select m.conversation_id into v_conversation_id
  from public.messages m
  where m.id = p_message_id;

  if v_conversation_id is null or not public.is_conversation_member(v_conversation_id) then
    raise exception 'Message not found or conversation access denied';
  end if;

  insert into public.messaging_hidden_messages(user_id, message_id)
  values (v_user, p_message_id)
  on conflict (user_id, message_id) do nothing;
end;
$function$;

create or replace function public.edit_message(
  p_message_id uuid,
  p_body text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_message public.messages%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_age_approved(v_user) then raise exception 'Age approval required before editing messages'; end if;
  if p_message_id is null then raise exception 'Message is required'; end if;
  if p_body is null or char_length(btrim(p_body)) not between 1 and 4000 then
    raise exception 'Message must contain between 1 and 4000 characters';
  end if;

  select * into v_message
  from public.messages m
  where m.id = p_message_id
  for update;

  if v_message.id is null then raise exception 'Message not found'; end if;
  if v_message.sender_id <> v_user then raise exception 'Only the sender can edit this message'; end if;
  if not public.is_conversation_member(v_message.conversation_id) then raise exception 'Conversation access denied'; end if;
  if v_message.deleted_for_everyone_at is not null then raise exception 'Deleted messages cannot be edited'; end if;
  if v_message.attachment_path is not null then raise exception 'Attachment messages cannot be edited'; end if;
  if v_message.created_at < now() - interval '15 minutes' then raise exception 'Messages can only be edited for 15 minutes after sending'; end if;

  update public.messages
  set body = btrim(p_body),
      edited_at = now()
  where id = p_message_id;
end;
$function$;

create or replace function public.delete_message_for_everyone(p_message_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_message public.messages%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_age_approved(v_user) then raise exception 'Age approval required before deleting messages'; end if;
  if p_message_id is null then raise exception 'Message is required'; end if;

  select * into v_message
  from public.messages m
  where m.id = p_message_id
  for update;

  if v_message.id is null then raise exception 'Message not found'; end if;
  if v_message.sender_id <> v_user then raise exception 'Only the sender can delete this message for everyone'; end if;
  if not public.is_conversation_member(v_message.conversation_id) then raise exception 'Conversation access denied'; end if;
  if v_message.deleted_for_everyone_at is not null then return; end if;
  if v_message.attachment_path is not null then
    raise exception 'Attachment messages cannot be deleted for everyone yet; use Delete for me';
  end if;
  if v_message.created_at < now() - interval '15 minutes' then
    raise exception 'Messages can only be deleted for everyone for 15 minutes after sending';
  end if;

  update public.messages
  set body = 'This message was deleted',
      message_type = 'normal',
      edited_at = null,
      deleted_for_everyone_at = now()
  where id = p_message_id;
end;
$function$;

revoke all on function public.hide_message_for_me(uuid) from public, anon;
revoke all on function public.edit_message(uuid, text) from public, anon;
revoke all on function public.delete_message_for_everyone(uuid) from public, anon;
grant execute on function public.hide_message_for_me(uuid) to authenticated;
grant execute on function public.edit_message(uuid, text) to authenticated;
grant execute on function public.delete_message_for_everyone(uuid) to authenticated;

comment on column public.messages.edited_at is
  'Timestamp of the most recent sender-authorized edit within the 15-minute edit window.';
comment on column public.messages.deleted_for_everyone_at is
  'Soft-delete tombstone visible to conversation members; original message body is replaced.';

-- <<< supabase/migrations/20261124130000_secure_message_edit_delete_actions.sql


-- >>> supabase/migrations/20261124140000_message_reactions.sql
-- Lightweight, conversation-scoped message reactions.
-- Candidate only: do not apply to production until migration history is reconciled
-- and this migration is replayed and role-tested in an isolated staging database.

create table if not exists public.message_reactions (
  message_id uuid not null references public.messages(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  reaction text not null check (reaction in ('👍','❤️','😂','😮','😢','🙏')),
  created_at timestamptz not null default now(),
  constraint message_reactions_pkey primary key (message_id, user_id)
);

create index if not exists message_reactions_user_message_idx
  on public.message_reactions(user_id, message_id);

alter table public.message_reactions enable row level security;

drop policy if exists "Conversation members can read message reactions" on public.message_reactions;
create policy "Conversation members can read message reactions"
  on public.message_reactions
  for select to authenticated
  using (
    public.is_age_approved((select auth.uid()))
    and exists (
      select 1
      from public.messages m
      where m.id = message_reactions.message_id
        and public.is_conversation_member(m.conversation_id)
    )
  );

drop policy if exists "Members can add their own message reactions" on public.message_reactions;
create policy "Members can add their own message reactions"
  on public.message_reactions
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and public.is_age_approved((select auth.uid()))
    and exists (
      select 1
      from public.messages m
      where m.id = message_reactions.message_id
        and m.deleted_for_everyone_at is null
        and public.is_conversation_member(m.conversation_id)
    )
  );

drop policy if exists "Users can update their own message reactions" on public.message_reactions;
create policy "Users can update their own message reactions"
  on public.message_reactions
  for update to authenticated
  using (
    user_id = (select auth.uid())
    and public.is_age_approved((select auth.uid()))
    and exists (
      select 1
      from public.messages m
      where m.id = message_reactions.message_id
        and m.deleted_for_everyone_at is null
        and public.is_conversation_member(m.conversation_id)
    )
  )
  with check (
    user_id = (select auth.uid())
    and public.is_age_approved((select auth.uid()))
    and exists (
      select 1
      from public.messages m
      where m.id = message_reactions.message_id
        and m.deleted_for_everyone_at is null
        and public.is_conversation_member(m.conversation_id)
    )
  );

drop policy if exists "Users can remove their own message reactions" on public.message_reactions;
create policy "Users can remove their own message reactions"
  on public.message_reactions
  for delete to authenticated
  using (
    user_id = (select auth.uid())
    and public.is_age_approved((select auth.uid()))
    and exists (
      select 1
      from public.messages m
      where m.id = message_reactions.message_id
        and public.is_conversation_member(m.conversation_id)
    )
  );

revoke all on public.message_reactions from public, anon;
grant select, insert, update, delete on public.message_reactions to authenticated;

comment on table public.message_reactions is
  'At most one allowed emoji reaction per authenticated conversation member per message.';

do $$
begin
  if exists (select 1 from pg_catalog.pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1
       from pg_catalog.pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'message_reactions'
     ) then
    alter publication supabase_realtime add table public.message_reactions;
  end if;
end
$$;

-- <<< supabase/migrations/20261124140000_message_reactions.sql


-- >>> supabase/migrations/20261124150000_rich_media_attachment_limits.sql
-- Expand private messaging attachments to common audio/video formats.
-- Enforce the same 10 MB limit at the Storage bucket, independent of client validation.
-- Candidate migration only: replay in isolated staging after migration-history reconciliation.
update storage.buckets
set file_size_limit = 10485760,
    allowed_mime_types = array[
      'application/pdf',
      'image/png',
      'image/jpeg',
      'image/webp',
      'text/plain',
      'application/msword',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'text/csv',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/zip',
      'video/mp4',
      'audio/mpeg',
      'audio/mp4',
      'audio/aac',
      'audio/wav'
    ]::text[]
where id = 'message-attachments';

-- <<< supabase/migrations/20261124150000_rich_media_attachment_limits.sql


-- >>> supabase/migrations/20261124160000_messaging_lifecycle_and_disappearing_messages.sql
-- Messaging lifecycle hardening: expiring messages, attachment cleanup queue,
-- sender-authorized deletion of all attachment types, and group member removal.
-- Candidate migration only. Reconcile the live migration ledger and replay this
-- migration in an isolated staging database before any production application.

ALTER TABLE public.conversations
  ADD COLUMN IF NOT EXISTS disappearing_messages_after_seconds integer NOT NULL DEFAULT 0;

DO $constraint$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'conversations_disappearing_ttl_allowed'
      AND conrelid = 'public.conversations'::regclass
  ) THEN
    ALTER TABLE public.conversations
      ADD CONSTRAINT conversations_disappearing_ttl_allowed
      CHECK (disappearing_messages_after_seconds IN (0, 86400, 604800, 2592000, 7776000));
  END IF;
END
$constraint$;

ALTER TABLE public.messages
  ADD COLUMN IF NOT EXISTS expires_at timestamptz;

CREATE INDEX IF NOT EXISTS messages_expiry_due_idx
  ON public.messages (expires_at)
  WHERE expires_at IS NOT NULL;

-- A private, service-role-only queue lets message deletion and TTL expiry remove
-- actual Storage objects without exposing the queue or service credentials to clients.
CREATE TABLE IF NOT EXISTS public.messaging_attachment_cleanup_queue (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  bucket_id text NOT NULL DEFAULT 'message-attachments'
    CHECK (bucket_id = 'message-attachments'),
  object_path text NOT NULL UNIQUE,
  message_id uuid REFERENCES public.messages(id) ON DELETE SET NULL,
  requested_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  reason text NOT NULL CHECK (reason IN ('deleted_for_everyone', 'expired')),
  requested_at timestamptz NOT NULL DEFAULT now(),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  last_attempt_at timestamptz,
  completed_at timestamptz,
  last_error text
);

ALTER TABLE public.messaging_attachment_cleanup_queue ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.messaging_attachment_cleanup_queue FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.messaging_attachment_cleanup_queue TO service_role;

CREATE OR REPLACE FUNCTION public.set_message_expiry_from_conversation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_ttl integer;
BEGIN
  SELECT c.disappearing_messages_after_seconds
    INTO v_ttl
  FROM public.conversations c
  WHERE c.id = NEW.conversation_id;

  IF coalesce(v_ttl, 0) > 0 THEN
    NEW.expires_at := coalesce(NEW.created_at, now()) + make_interval(secs => v_ttl);
  ELSE
    NEW.expires_at := NULL;
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.set_message_expiry_from_conversation() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS messages_set_expiry_before_insert ON public.messages;
CREATE TRIGGER messages_set_expiry_before_insert
  BEFORE INSERT ON public.messages
  FOR EACH ROW
  EXECUTE FUNCTION public.set_message_expiry_from_conversation();

CREATE OR REPLACE FUNCTION public.queue_message_attachment_cleanup_before_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF OLD.attachment_path IS NOT NULL AND btrim(OLD.attachment_path) <> '' THEN
    INSERT INTO public.messaging_attachment_cleanup_queue (
      bucket_id, object_path, message_id, requested_by, reason
    )
    VALUES (
      'message-attachments', OLD.attachment_path, OLD.id, auth.uid(), 'expired'
    )
    ON CONFLICT (object_path) DO NOTHING;
  END IF;
  RETURN OLD;
END;
$function$;

REVOKE ALL ON FUNCTION public.queue_message_attachment_cleanup_before_delete() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS messages_queue_attachment_cleanup_before_delete ON public.messages;
CREATE TRIGGER messages_queue_attachment_cleanup_before_delete
  BEFORE DELETE ON public.messages
  FOR EACH ROW
  EXECUTE FUNCTION public.queue_message_attachment_cleanup_before_delete();

CREATE OR REPLACE FUNCTION public.set_conversation_disappearing_messages(
  p_conversation_id uuid,
  p_after_seconds integer
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_kind text;
  v_created_by uuid;
  v_is_admin boolean;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_user) THEN
    RAISE EXCEPTION 'Age approval is required before changing message expiry settings';
  END IF;
  IF p_conversation_id IS NULL THEN RAISE EXCEPTION 'Conversation is required'; END IF;
  IF p_after_seconds IS NULL OR p_after_seconds NOT IN (0, 86400, 604800, 2592000, 7776000) THEN
    RAISE EXCEPTION 'Choose Never, 24 hours, 7 days, 30 days, or 90 days';
  END IF;

  SELECT c.kind, c.created_by, cm.is_admin
    INTO v_kind, v_created_by, v_is_admin
  FROM public.conversations c
  JOIN public.conversation_members cm
    ON cm.conversation_id = c.id AND cm.user_id = v_user
  WHERE c.id = p_conversation_id
  FOR UPDATE OF c;

  IF v_kind IS NULL THEN RAISE EXCEPTION 'Conversation not found or access denied'; END IF;
  IF v_kind = 'group' AND v_created_by <> v_user AND NOT coalesce(v_is_admin, false) THEN
    RAISE EXCEPTION 'Only group admins can change disappearing-message settings';
  END IF;

  UPDATE public.conversations
  SET disappearing_messages_after_seconds = p_after_seconds
  WHERE id = p_conversation_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.set_conversation_disappearing_messages(uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_conversation_disappearing_messages(uuid, integer) TO authenticated;

-- Delete text and attachment messages for everyone. The object is queued for
-- private Storage removal before the database reference is cleared.
CREATE OR REPLACE FUNCTION public.delete_message_for_everyone(p_message_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_message public.messages%ROWTYPE;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_user) THEN
    RAISE EXCEPTION 'Age approval required before deleting messages';
  END IF;
  IF p_message_id IS NULL THEN RAISE EXCEPTION 'Message is required'; END IF;

  SELECT * INTO v_message
  FROM public.messages m
  WHERE m.id = p_message_id
  FOR UPDATE;

  IF v_message.id IS NULL THEN RAISE EXCEPTION 'Message not found'; END IF;
  IF v_message.sender_id <> v_user THEN
    RAISE EXCEPTION 'Only the sender can delete this message for everyone';
  END IF;
  IF NOT public.is_conversation_member(v_message.conversation_id) THEN
    RAISE EXCEPTION 'Conversation access denied';
  END IF;
  IF v_message.deleted_for_everyone_at IS NOT NULL THEN RETURN; END IF;
  IF v_message.expires_at IS NOT NULL AND v_message.expires_at <= now() THEN
    RAISE EXCEPTION 'This message has already expired';
  END IF;
  IF v_message.created_at < now() - interval '15 minutes' THEN
    RAISE EXCEPTION 'Messages can only be deleted for everyone for 15 minutes after sending';
  END IF;

  IF v_message.attachment_path IS NOT NULL AND btrim(v_message.attachment_path) <> '' THEN
    INSERT INTO public.messaging_attachment_cleanup_queue (
      bucket_id, object_path, message_id, requested_by, reason
    )
    VALUES (
      'message-attachments', v_message.attachment_path, v_message.id, v_user, 'deleted_for_everyone'
    )
    ON CONFLICT (object_path) DO NOTHING;
  END IF;

  UPDATE public.messages
  SET body = 'This message was deleted',
      message_type = 'normal',
      edited_at = NULL,
      deleted_for_everyone_at = now(),
      attachment_path = NULL,
      attachment_name = NULL,
      attachment_type = NULL,
      attachment_size = NULL
  WHERE id = p_message_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.delete_message_for_everyone(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_message_for_everyone(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.record_messaging_attachment_cleanup_failure(
  p_queue_id uuid,
  p_error text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  UPDATE public.messaging_attachment_cleanup_queue
  SET attempts = attempts + 1,
      last_attempt_at = now(),
      last_error = left(coalesce(nullif(btrim(p_error), ''), 'Storage removal failed'), 500)
  WHERE id = p_queue_id
    AND completed_at IS NULL;
END;
$function$;

REVOKE ALL ON FUNCTION public.record_messaging_attachment_cleanup_failure(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_messaging_attachment_cleanup_failure(uuid, text) TO service_role;

-- Expired rows are hidden immediately by RLS and physically purged in bounded
-- batches by the service-role cleanup worker. The DELETE trigger queues media.
CREATE OR REPLACE FUNCTION public.cleanup_expired_messages(p_batch_size integer DEFAULT 500)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_deleted integer;
  v_limit integer := least(greatest(coalesce(p_batch_size, 500), 1), 1000);
BEGIN
  WITH due AS (
    SELECT m.id
    FROM public.messages m
    WHERE m.expires_at IS NOT NULL
      AND m.expires_at <= now()
    ORDER BY m.expires_at ASC
    LIMIT v_limit
    FOR UPDATE SKIP LOCKED
  )
  DELETE FROM public.messages m
  USING due
  WHERE m.id = due.id;

  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  RETURN v_deleted;
END;
$function$;

REVOKE ALL ON FUNCTION public.cleanup_expired_messages(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_expired_messages(integer) TO service_role;

-- A group creator or group admin may remove ordinary members. Only the creator
-- may remove another admin; nobody can remove the creator through this RPC.
CREATE OR REPLACE FUNCTION public.remove_group_member(
  p_conversation_id uuid,
  p_user_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_creator uuid;
  v_actor_is_admin boolean;
  v_target_is_admin boolean;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_user) THEN
    RAISE EXCEPTION 'Age approval is required before managing group members';
  END IF;
  IF p_conversation_id IS NULL OR p_user_id IS NULL THEN
    RAISE EXCEPTION 'Group and member are required';
  END IF;
  IF p_user_id = v_user THEN
    RAISE EXCEPTION 'Use Leave Group to remove your own account';
  END IF;

  SELECT c.created_by, actor.is_admin, target.is_admin
    INTO v_creator, v_actor_is_admin, v_target_is_admin
  FROM public.conversations c
  JOIN public.conversation_members actor
    ON actor.conversation_id = c.id AND actor.user_id = v_user
  JOIN public.conversation_members target
    ON target.conversation_id = c.id AND target.user_id = p_user_id
  WHERE c.id = p_conversation_id AND c.kind = 'group'
  FOR UPDATE OF c;

  IF v_creator IS NULL THEN RAISE EXCEPTION 'Group or member not found'; END IF;
  IF v_creator <> v_user AND NOT coalesce(v_actor_is_admin, false) THEN
    RAISE EXCEPTION 'Group admin access required';
  END IF;
  IF p_user_id = v_creator THEN RAISE EXCEPTION 'The group creator cannot be removed'; END IF;
  IF coalesce(v_target_is_admin, false) AND v_creator <> v_user THEN
    RAISE EXCEPTION 'Only the group creator can remove another group admin';
  END IF;

  DELETE FROM public.conversation_members
  WHERE conversation_id = p_conversation_id AND user_id = p_user_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.remove_group_member(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.remove_group_member(uuid, uuid) TO authenticated;

-- Expired messages are not readable even if an ordinary conversation-member
-- or support-linked administrator SELECT policy would otherwise allow access.
DROP POLICY IF EXISTS "members can read messages" ON public.messages;
CREATE POLICY "members can read messages"
ON public.messages
AS PERMISSIVE
FOR SELECT TO authenticated
USING (
  (expires_at IS NULL OR expires_at > now())
  AND EXISTS (
    SELECT 1
    FROM public.conversation_members cm
    WHERE cm.conversation_id = messages.conversation_id
      AND cm.user_id = (SELECT auth.uid())
  )
);

-- Message edits and global deletes must pass through the server RPCs. The
-- legacy row DELETE policy would otherwise bypass the 15-minute tombstone flow.
DROP POLICY IF EXISTS "senders can delete their own messages" ON public.messages;
REVOKE DELETE ON public.messages FROM PUBLIC, anon, authenticated;

-- Restrictive SELECT guard also applies when another permissive policy (such as
-- the generic super-admin access policy) would otherwise grant visibility.
DROP POLICY IF EXISTS "messages expiry visibility guard" ON public.messages;
CREATE POLICY "messages expiry visibility guard"
ON public.messages
AS RESTRICTIVE
FOR SELECT TO authenticated
USING (expires_at IS NULL OR expires_at > now());

DROP POLICY IF EXISTS "support-linked admin message read" ON public.messages;
CREATE POLICY "support-linked admin message read"
ON public.messages
FOR SELECT TO authenticated
USING (
  (expires_at IS NULL OR expires_at > now())
  AND public.is_platform_admin()
  AND EXISTS (
    SELECT 1
    FROM public.support_tickets st
    WHERE st.conversation_id = messages.conversation_id
      AND st.status <> 'closed'
  )
);

-- A Storage object is readable only while a live message references it and the
-- caller remains a member of that conversation. Signed URLs cannot outlive the
-- short signed-URL TTL already used by both clients, but already-issued URLs may
-- remain valid until their own expiry.
DROP POLICY IF EXISTS "message attachment read by conversation member" ON storage.objects;
CREATE POLICY "message attachment read by conversation member"
ON storage.objects
FOR SELECT TO authenticated
USING (
  bucket_id = 'message-attachments'
  AND EXISTS (
    SELECT 1
    FROM public.messages m
    JOIN public.conversation_members cm
      ON cm.conversation_id = m.conversation_id
     AND cm.user_id = (SELECT auth.uid())
    WHERE m.attachment_path = objects.name
      AND m.deleted_for_everyone_at IS NULL
      AND (m.expires_at IS NULL OR m.expires_at > now())
  )
);

-- A member can leave a group. A creator must transfer ownership to a
-- current member when anyone else remains; an empty group is deleted.
CREATE OR REPLACE FUNCTION public.leave_group_conversation(
  p_conversation_id uuid,
  p_transfer_to_user_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_creator uuid;
  v_kind text;
  v_other_member_count integer;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_age_approved(v_user) THEN
    RAISE EXCEPTION 'Age approval is required before leaving a group';
  END IF;
  IF p_conversation_id IS NULL THEN RAISE EXCEPTION 'Group is required'; END IF;

  SELECT c.created_by, c.kind
    INTO v_creator, v_kind
  FROM public.conversations c
  JOIN public.conversation_members cm
    ON cm.conversation_id = c.id AND cm.user_id = v_user
  WHERE c.id = p_conversation_id
  FOR UPDATE OF c;

  IF v_kind IS DISTINCT FROM 'group' THEN
    RAISE EXCEPTION 'Group not found or membership access denied';
  END IF;

  IF v_creator = v_user THEN
    SELECT count(*) INTO v_other_member_count
    FROM public.conversation_members cm
    WHERE cm.conversation_id = p_conversation_id
      AND cm.user_id <> v_user;

    IF v_other_member_count = 0 THEN
      IF p_transfer_to_user_id IS NOT NULL THEN
        RAISE EXCEPTION 'There is no other member to receive group ownership';
      END IF;
      DELETE FROM public.conversations WHERE id = p_conversation_id;
      RETURN;
    END IF;

    IF p_transfer_to_user_id IS NULL OR p_transfer_to_user_id = v_user
       OR NOT EXISTS (
         SELECT 1 FROM public.conversation_members cm
         WHERE cm.conversation_id = p_conversation_id
           AND cm.user_id = p_transfer_to_user_id
       ) THEN
      RAISE EXCEPTION 'Choose a current group member to receive ownership before leaving';
    END IF;

    UPDATE public.conversations
    SET created_by = p_transfer_to_user_id
    WHERE id = p_conversation_id;

    UPDATE public.conversation_members
    SET is_admin = true
    WHERE conversation_id = p_conversation_id
      AND user_id = p_transfer_to_user_id;
  ELSIF p_transfer_to_user_id IS NOT NULL THEN
    RAISE EXCEPTION 'Only the group creator can transfer ownership';
  END IF;

  DELETE FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND user_id = v_user;
END;
$function$;

REVOKE ALL ON FUNCTION public.leave_group_conversation(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.leave_group_conversation(uuid, uuid) TO authenticated;

-- An uploader may clean up an orphaned upload, but cannot remove an object
-- while any message row still references it. Message lifecycle RPCs queue the
-- removal and clear the reference first.
DROP POLICY IF EXISTS "message attachment delete by uploader" ON storage.objects;
CREATE POLICY "message attachment delete by uploader when unreferenced"
ON storage.objects
FOR DELETE TO authenticated
USING (
  bucket_id = 'message-attachments'
  AND owner_id = (SELECT auth.uid())::text
  AND NOT EXISTS (
    SELECT 1
    FROM public.messages m
    WHERE m.attachment_path = objects.name
  )
);

COMMENT ON COLUMN public.conversations.disappearing_messages_after_seconds IS
  'Expiry policy for newly inserted messages: 0, 86400, 604800, 2592000, or 7776000 seconds.';
COMMENT ON COLUMN public.messages.expires_at IS
  'Server-assigned expiry timestamp derived from the conversation TTL at message insertion.';
COMMENT ON TABLE public.messaging_attachment_cleanup_queue IS
  'Private service-role work queue for removing attachment objects after global deletion or TTL expiry.';

-- <<< supabase/migrations/20261124160000_messaging_lifecycle_and_disappearing_messages.sql


-- >>> supabase/migrations/20261124170000_expo_push_ticket_and_receipt_tracking.sql
-- Durable Expo push ticket/receipt tracking and invalid-device-token cleanup.
-- Candidate migration only. Reconcile migration history and replay in isolated staging.
-- Push payloads retain the existing generic-by-default lock-screen privacy policy.

CREATE TABLE IF NOT EXISTS public.push_delivery_attempts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  notification_id uuid NOT NULL REFERENCES public.notifications(id) ON DELETE CASCADE,
  recipient_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  device_push_token_id uuid REFERENCES public.device_push_tokens(id) ON DELETE SET NULL,
  pg_net_request_id bigint UNIQUE,
  expo_ticket_id text UNIQUE,
  delivery_status text NOT NULL DEFAULT 'queued'
    CHECK (delivery_status IN (
      'queued',
      'enqueue_error',
      'request_error',
      'ticket_error',
      'ticketed',
      'handed_off',
      'receipt_error',
      'receipt_unavailable'
    )),
  ticket_status text,
  ticket_error_code text,
  ticket_error_message text,
  receipt_status text,
  receipt_error_code text,
  receipt_error_message text,
  ticket_received_at timestamptz,
  receipt_last_checked_at timestamptz,
  receipt_received_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS push_delivery_attempts_notification_device_uidx
  ON public.push_delivery_attempts(notification_id, device_push_token_id)
  WHERE device_push_token_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS push_delivery_attempts_net_pending_idx
  ON public.push_delivery_attempts(created_at)
  WHERE delivery_status = 'queued' AND pg_net_request_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS push_delivery_attempts_receipt_pending_idx
  ON public.push_delivery_attempts(ticket_received_at)
  WHERE delivery_status = 'ticketed';

ALTER TABLE public.push_delivery_attempts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.push_delivery_attempts FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.push_delivery_attempts TO service_role;

-- Keep the original message-preview opt-in behavior, but store the pg_net request
-- identifier for each registered Expo token so a service worker can inspect it.
CREATE OR REPLACE FUNCTION public.dispatch_notification_push()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  token_row record;
  push_body jsonb;
  v_sender_name text;
  v_message_body text;
  v_conversation_id uuid;
  v_preview_enabled boolean := false;
  v_title text;
  v_body text;
  v_attempt_id uuid;
  v_request_id bigint;
BEGIN
  IF NEW.notification_type = 'message' AND NEW.message_id IS NOT NULL THEN
    SELECT
      coalesce(nullif(btrim(p.full_name), ''), 'AthleteN member'),
      m.body,
      m.conversation_id,
      coalesce(np.message_preview, false)
    INTO v_sender_name, v_message_body, v_conversation_id, v_preview_enabled
    FROM public.messages m
    LEFT JOIN public.profiles p ON p.user_id = m.sender_id
    LEFT JOIN public.notification_preferences np ON np.user_id = NEW.user_id
    WHERE m.id = NEW.message_id;

    v_title := CASE WHEN v_preview_enabled
      THEN 'New message from ' || coalesce(v_sender_name, 'AthleteN member')
      ELSE 'New message'
    END;
    v_body := CASE
      WHEN v_preview_enabled AND nullif(btrim(v_message_body), '') IS NOT NULL THEN v_message_body
      WHEN v_preview_enabled THEN 'You received an attachment.'
      ELSE 'Open AthleteN to view your new message.'
    END;
  ELSE
    v_title := coalesce(NEW.title, 'AthleteN');
    v_body := coalesce(NEW.body, '');
  END IF;

  FOR token_row IN
    SELECT dpt.id, dpt.token
    FROM public.device_push_tokens dpt
    WHERE dpt.user_id = NEW.user_id
      AND (
        dpt.token LIKE 'ExponentPushToken[%'
        OR dpt.token LIKE 'ExpoPushToken[%'
      )
  LOOP
    v_attempt_id := NULL;
    BEGIN
      INSERT INTO public.push_delivery_attempts (
        notification_id, recipient_user_id, device_push_token_id, delivery_status
      )
      VALUES (NEW.id, NEW.user_id, token_row.id, 'queued')
      ON CONFLICT (notification_id, device_push_token_id)
        WHERE device_push_token_id IS NOT NULL
      DO NOTHING
      RETURNING id INTO v_attempt_id;

      IF v_attempt_id IS NULL THEN
        CONTINUE;
      END IF;

      push_body := jsonb_build_object(
        'to', token_row.token,
        'title', v_title,
        'body', v_body,
        'sound', 'default',
        'priority', 'high',
        'channelId', 'athleten-default-v2',
        'data', jsonb_build_object(
          'notificationId', NEW.id::text,
          'notificationType', coalesce(NEW.notification_type, 'general'),
          'messageId', NEW.message_id::text,
          'conversationId', v_conversation_id::text,
          'route', coalesce(NEW.action_route, '/notifications')
        )
      );

      v_request_id := net.http_post(
        url := 'https://exp.host/--/api/v2/push/send',
        body := push_body,
        headers := '{"Content-Type":"application/json"}'::jsonb,
        timeout_milliseconds := 5000
      );

      UPDATE public.push_delivery_attempts
      SET pg_net_request_id = v_request_id,
          updated_at = now()
      WHERE id = v_attempt_id;
    EXCEPTION WHEN OTHERS THEN
      IF v_attempt_id IS NOT NULL THEN
        UPDATE public.push_delivery_attempts
        SET delivery_status = 'enqueue_error',
            ticket_error_message = left(SQLERRM, 500),
            updated_at = now()
        WHERE id = v_attempt_id;
      END IF;
      RAISE WARNING 'AthleteN push enqueue failed for notification % (SQLSTATE %)',
        NEW.id, SQLSTATE;
    END;
  END LOOP;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.dispatch_notification_push() FROM PUBLIC, anon, authenticated;

-- Convert completed pg_net HTTP responses into Expo tickets. A successful ticket
-- means Expo accepted the request, not that a device received the notification.
CREATE OR REPLACE FUNCTION public.process_expo_push_ticket_responses(
  p_batch_size integer DEFAULT 200
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_attempt record;
  v_response jsonb;
  v_ticket jsonb;
  v_error_code text;
  v_processed integer := 0;
  v_limit integer := least(greatest(coalesce(p_batch_size, 200), 1), 500);
BEGIN
  FOR v_attempt IN
    SELECT
      p.id,
      p.device_push_token_id,
      p.pg_net_request_id,
      r.status_code,
      r.content,
      r.error_msg
    FROM public.push_delivery_attempts p
    LEFT JOIN net._http_response r ON r.id = p.pg_net_request_id
    WHERE p.delivery_status = 'queued'
      AND p.pg_net_request_id IS NOT NULL
      AND (
        r.id IS NOT NULL
        OR p.created_at < now() - interval '15 minutes'
      )
    ORDER BY p.created_at
    LIMIT v_limit
    FOR UPDATE OF p SKIP LOCKED
  LOOP
    IF v_attempt.status_code IS NULL AND v_attempt.error_msg IS NULL THEN
      UPDATE public.push_delivery_attempts
      SET delivery_status = 'request_error',
          ticket_error_message = 'No pg_net response was available within 15 minutes',
          updated_at = now()
      WHERE id = v_attempt.id;
      v_processed := v_processed + 1;
      CONTINUE;
    END IF;

    IF v_attempt.status_code IS NULL OR v_attempt.status_code < 200 OR v_attempt.status_code >= 300 THEN
      UPDATE public.push_delivery_attempts
      SET delivery_status = 'request_error',
          ticket_error_message = left(coalesce(v_attempt.error_msg, 'Expo HTTP request failed'), 500),
          updated_at = now()
      WHERE id = v_attempt.id;
      v_processed := v_processed + 1;
      CONTINUE;
    END IF;

    BEGIN
      v_response := coalesce(v_attempt.content, '{}')::jsonb;
      v_ticket := v_response->'data'->0;
    EXCEPTION WHEN OTHERS THEN
      v_ticket := NULL;
    END;

    IF coalesce(v_ticket->>'status', '') = 'ok'
       AND nullif(v_ticket->>'id', '') IS NOT NULL THEN
      UPDATE public.push_delivery_attempts
      SET delivery_status = 'ticketed',
          ticket_status = 'ok',
          expo_ticket_id = v_ticket->>'id',
          ticket_received_at = now(),
          ticket_error_code = NULL,
          ticket_error_message = NULL,
          updated_at = now()
      WHERE id = v_attempt.id;
    ELSE
      v_error_code := nullif(v_ticket->'details'->>'error', '');
      UPDATE public.push_delivery_attempts
      SET delivery_status = 'ticket_error',
          ticket_status = coalesce(v_ticket->>'status', 'error'),
          ticket_error_code = v_error_code,
          ticket_error_message = left(coalesce(v_ticket->>'message', v_attempt.error_msg, 'Expo rejected the push ticket'), 500),
          updated_at = now()
      WHERE id = v_attempt.id;

      IF v_error_code = 'DeviceNotRegistered' AND v_attempt.device_push_token_id IS NOT NULL THEN
        DELETE FROM public.device_push_tokens
        WHERE id = v_attempt.device_push_token_id;
      END IF;
    END IF;

    v_processed := v_processed + 1;
  END LOOP;

  RETURN v_processed;
END;
$function$;

-- Claim receipts at least 15 minutes after the ticket. Missing receipts remain
-- retryable; Expo may omit them while provider handoff is still being processed.
CREATE OR REPLACE FUNCTION public.get_expo_push_receipt_batch(
  p_batch_size integer DEFAULT 100
)
RETURNS TABLE(attempt_id uuid, ticket_id text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_limit integer := least(greatest(coalesce(p_batch_size, 100), 1), 100);
BEGIN
  UPDATE public.push_delivery_attempts p
  SET delivery_status = 'receipt_unavailable',
      receipt_status = 'unavailable',
      updated_at = now()
  WHERE p.delivery_status = 'ticketed'
    AND p.ticket_received_at < now() - interval '23 hours';

  RETURN QUERY
  WITH due AS (
    SELECT p.id
    FROM public.push_delivery_attempts p
    WHERE p.delivery_status = 'ticketed'
      AND p.ticket_received_at <= now() - interval '15 minutes'
      AND (
        p.receipt_last_checked_at IS NULL
        OR p.receipt_last_checked_at <= now() - interval '15 minutes'
      )
    ORDER BY p.ticket_received_at
    LIMIT v_limit
    FOR UPDATE SKIP LOCKED
  )
  UPDATE public.push_delivery_attempts p
  SET receipt_last_checked_at = now(),
      updated_at = now()
  FROM due
  WHERE p.id = due.id
  RETURNING p.id, p.expo_ticket_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.record_expo_push_receipt_results(
  p_results jsonb
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_result jsonb;
  v_code text;
  v_attempt_id uuid;
  v_device_push_token_id uuid;
  v_changed integer := 0;
BEGIN
  IF jsonb_typeof(p_results) <> 'array' THEN
    RAISE EXCEPTION 'Receipt results must be a JSON array';
  END IF;
  IF jsonb_array_length(p_results) > 100 THEN
    RAISE EXCEPTION 'At most 100 receipt results may be processed at once';
  END IF;

  FOR v_result IN SELECT value FROM jsonb_array_elements(p_results)
  LOOP
    v_code := nullif(v_result->>'error_code', '');
    UPDATE public.push_delivery_attempts
    SET receipt_status = coalesce(v_result->>'status', 'error'),
        receipt_error_code = v_code,
        receipt_error_message = left(coalesce(v_result->>'message', ''), 500),
        delivery_status = CASE
          WHEN v_result->>'status' = 'ok' THEN 'handed_off'
          ELSE 'receipt_error'
        END,
        receipt_received_at = now(),
        updated_at = now()
    WHERE expo_ticket_id = v_result->>'ticket_id'
      AND delivery_status = 'ticketed'
    RETURNING id, device_push_token_id INTO v_attempt_id, v_device_push_token_id;

    IF FOUND THEN
      v_changed := v_changed + 1;
      IF v_code = 'DeviceNotRegistered' THEN
        DELETE FROM public.device_push_tokens
        WHERE id = v_device_push_token_id;
      END IF;
    END IF;
  END LOOP;

  RETURN v_changed;
END;
$function$;

REVOKE ALL ON FUNCTION public.process_expo_push_ticket_responses(integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_expo_push_receipt_batch(integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_expo_push_receipt_results(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_expo_push_ticket_responses(integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_expo_push_receipt_batch(integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.record_expo_push_receipt_results(jsonb) TO service_role;

COMMENT ON TABLE public.push_delivery_attempts IS
  'Private service-role-only ledger of pg_net requests, Expo tickets, and Expo receipts. Handed-off means Expo reports provider acceptance, not device receipt.';

-- <<< supabase/migrations/20261124170000_expo_push_ticket_and_receipt_tracking.sql


-- >>> supabase/migrations/20261124180000_private_saved_messages.sql
-- Per-user private message bookmarks with personal organization metadata.
-- Saved messages are visible only to the saving account and never expose message
-- content through this table. The referenced message is read through normal RLS.
CREATE TABLE IF NOT EXISTS public.messaging_saved_messages (
  owner_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  message_id uuid NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  label text NOT NULL DEFAULT 'Saved',
  note text,
  saved_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (owner_user_id, message_id),
  CONSTRAINT messaging_saved_messages_label_length
    CHECK (char_length(btrim(label)) BETWEEN 1 AND 40),
  CONSTRAINT messaging_saved_messages_note_length
    CHECK (note IS NULL OR char_length(note) <= 500)
);

CREATE INDEX IF NOT EXISTS messaging_saved_messages_owner_recent_idx
  ON public.messaging_saved_messages(owner_user_id, saved_at DESC);

ALTER TABLE public.messaging_saved_messages ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.messaging_saved_messages FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.messaging_saved_messages TO authenticated;

DROP POLICY IF EXISTS "Users read their own saved messages" ON public.messaging_saved_messages;
CREATE POLICY "Users read their own saved messages"
ON public.messaging_saved_messages
FOR SELECT TO authenticated
USING (
  owner_user_id = (SELECT auth.uid())
  AND EXISTS (
    SELECT 1
    FROM public.messages m
    JOIN public.conversation_members cm
      ON cm.conversation_id = m.conversation_id
     AND cm.user_id = (SELECT auth.uid())
    WHERE m.id = messaging_saved_messages.message_id
      AND m.deleted_for_everyone_at IS NULL
      AND (m.expires_at IS NULL OR m.expires_at > now())
  )
);

DROP POLICY IF EXISTS "Users save messages in their conversations" ON public.messaging_saved_messages;
CREATE POLICY "Users save messages in their conversations"
ON public.messaging_saved_messages
FOR INSERT TO authenticated
WITH CHECK (
  owner_user_id = (SELECT auth.uid())
  AND public.is_age_approved((SELECT auth.uid()))
  AND EXISTS (
    SELECT 1
    FROM public.messages m
    JOIN public.conversation_members cm
      ON cm.conversation_id = m.conversation_id
     AND cm.user_id = (SELECT auth.uid())
    WHERE m.id = messaging_saved_messages.message_id
      AND m.deleted_for_everyone_at IS NULL
      AND (m.expires_at IS NULL OR m.expires_at > now())
  )
);

DROP POLICY IF EXISTS "Users update their saved message labels" ON public.messaging_saved_messages;
CREATE POLICY "Users update their saved message labels"
ON public.messaging_saved_messages
FOR UPDATE TO authenticated
USING (
  owner_user_id = (SELECT auth.uid())
  AND public.is_age_approved((SELECT auth.uid()))
  AND EXISTS (
    SELECT 1
    FROM public.messages m
    JOIN public.conversation_members cm
      ON cm.conversation_id = m.conversation_id
     AND cm.user_id = (SELECT auth.uid())
    WHERE m.id = messaging_saved_messages.message_id
      AND m.deleted_for_everyone_at IS NULL
      AND (m.expires_at IS NULL OR m.expires_at > now())
  )
)
WITH CHECK (
  owner_user_id = (SELECT auth.uid())
  AND public.is_age_approved((SELECT auth.uid()))
  AND EXISTS (
    SELECT 1
    FROM public.messages m
    JOIN public.conversation_members cm
      ON cm.conversation_id = m.conversation_id
     AND cm.user_id = (SELECT auth.uid())
    WHERE m.id = messaging_saved_messages.message_id
      AND m.deleted_for_everyone_at IS NULL
      AND (m.expires_at IS NULL OR m.expires_at > now())
  )
);

DROP POLICY IF EXISTS "Users unsave their own messages" ON public.messaging_saved_messages;
CREATE POLICY "Users unsave their own messages"
ON public.messaging_saved_messages
FOR DELETE TO authenticated
USING (owner_user_id = (SELECT auth.uid()));

-- A global tombstone must also retire private bookmarks so they cannot
-- remain as inaccessible orphan rows after a user cannot view the source.
CREATE OR REPLACE FUNCTION public.remove_saved_message_bookmarks_on_global_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF OLD.deleted_for_everyone_at IS NULL
     AND NEW.deleted_for_everyone_at IS NOT NULL THEN
    DELETE FROM public.messaging_saved_messages
    WHERE message_id = NEW.id;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.remove_saved_message_bookmarks_on_global_delete() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS messages_remove_saved_bookmarks_after_global_delete ON public.messages;
CREATE TRIGGER messages_remove_saved_bookmarks_after_global_delete
AFTER UPDATE OF deleted_for_everyone_at ON public.messages
FOR EACH ROW
WHEN (OLD.deleted_for_everyone_at IS NULL AND NEW.deleted_for_everyone_at IS NOT NULL)
EXECUTE FUNCTION public.remove_saved_message_bookmarks_on_global_delete();

COMMENT ON TABLE public.messaging_saved_messages IS
  'Private per-user bookmarks and labels. It contains no message plaintext and is cascaded when its source message is deleted.';

-- <<< supabase/migrations/20261124180000_private_saved_messages.sql


-- >>> supabase/migrations/20261124190000_group_conversation_push_notifications.sql
-- Group native push alerts by conversation without exposing message contents.
-- Expo maps collapseId to Android FCM collapse_key and iOS apns-collapse-id;
-- tag replaces an already displayed Android notification and threadId groups
-- related iOS notifications in Notification Center.
-- Candidate migration only; apply after the documented staging replay.

CREATE OR REPLACE FUNCTION public.dispatch_notification_push()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  token_row record;
  push_body jsonb;
  v_sender_name text;
  v_message_body text;
  v_conversation_id uuid;
  v_conversation_group text;
  v_preview_enabled boolean := false;
  v_title text;
  v_body text;
  v_attempt_id uuid;
  v_request_id bigint;
BEGIN
  IF NEW.notification_type = 'message' AND NEW.message_id IS NOT NULL THEN
    SELECT
      coalesce(nullif(btrim(p.full_name), ''), 'AthleteN member'),
      m.body,
      m.conversation_id,
      coalesce(np.message_preview, false)
    INTO v_sender_name, v_message_body, v_conversation_id, v_preview_enabled
    FROM public.messages m
    LEFT JOIN public.profiles p ON p.user_id = m.sender_id
    LEFT JOIN public.notification_preferences np ON np.user_id = NEW.user_id
    WHERE m.id = NEW.message_id;

    v_title := CASE WHEN v_preview_enabled
      THEN 'New message from ' || coalesce(v_sender_name, 'AthleteN member')
      ELSE 'New message'
    END;
    v_body := CASE
      WHEN v_preview_enabled AND nullif(btrim(v_message_body), '') IS NOT NULL THEN v_message_body
      WHEN v_preview_enabled THEN 'You received an attachment.'
      ELSE 'Open AthleteN to view your new message.'
    END;
    v_conversation_group := CASE
      WHEN v_conversation_id IS NOT NULL THEN 'athleten-conversation-' || v_conversation_id::text
      ELSE NULL
    END;
  ELSE
    v_title := coalesce(NEW.title, 'AthleteN');
    v_body := coalesce(NEW.body, '');
    v_conversation_group := NULL;
  END IF;

  FOR token_row IN
    SELECT dpt.id, dpt.token
    FROM public.device_push_tokens dpt
    WHERE dpt.user_id = NEW.user_id
      AND (
        dpt.token LIKE 'ExponentPushToken[%'
        OR dpt.token LIKE 'ExpoPushToken[%'
      )
  LOOP
    v_attempt_id := NULL;
    BEGIN
      INSERT INTO public.push_delivery_attempts (
        notification_id, recipient_user_id, device_push_token_id, delivery_status
      )
      VALUES (NEW.id, NEW.user_id, token_row.id, 'queued')
      ON CONFLICT (notification_id, device_push_token_id)
        WHERE device_push_token_id IS NOT NULL
      DO NOTHING
      RETURNING id INTO v_attempt_id;

      IF v_attempt_id IS NULL THEN
        CONTINUE;
      END IF;

      push_body := jsonb_build_object(
        'to', token_row.token,
        'title', v_title,
        'body', v_body,
        'sound', 'default',
        'priority', 'high',
        'channelId', 'athleten-default-v2',
        'collapseId', v_conversation_group,
        'tag', v_conversation_group,
        'threadId', v_conversation_group,
        'data', jsonb_build_object(
          'notificationId', NEW.id::text,
          'notificationType', coalesce(NEW.notification_type, 'general'),
          'messageId', NEW.message_id::text,
          'conversationId', v_conversation_id::text,
          'route', coalesce(NEW.action_route, '/notifications')
        )
      );

      v_request_id := net.http_post(
        url := 'https://exp.host/--/api/v2/push/send',
        body := push_body,
        headers := '{"Content-Type":"application/json"}'::jsonb,
        timeout_milliseconds := 5000
      );

      UPDATE public.push_delivery_attempts
      SET pg_net_request_id = v_request_id,
          updated_at = now()
      WHERE id = v_attempt_id;
    EXCEPTION WHEN OTHERS THEN
      IF v_attempt_id IS NOT NULL THEN
        UPDATE public.push_delivery_attempts
        SET delivery_status = 'enqueue_error',
            ticket_error_message = left(SQLERRM, 500),
            updated_at = now()
        WHERE id = v_attempt_id;
      END IF;
      RAISE WARNING 'AthleteN push enqueue failed for notification % (SQLSTATE %)',
        NEW.id, SQLSTATE;
    END;
  END LOOP;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.dispatch_notification_push() FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION public.dispatch_notification_push() IS
  'Dispatches privacy-aware Expo push messages and groups message alerts by conversation using collapse, tag, and thread identifiers.';


-- <<< supabase/migrations/20261124190000_group_conversation_push_notifications.sql
