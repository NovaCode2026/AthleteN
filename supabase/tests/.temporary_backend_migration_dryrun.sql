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

-- >>> supabase/migrations/20261124200000_reward_wallet_summary_rpc.sql
-- Aggregate the complete wallet in PostgreSQL and provide stable keyset history pages.
-- Candidate migration only: reconcile migration history and replay in isolated staging first.

CREATE OR REPLACE FUNCTION public.get_reward_wallet_summary(
  p_user_id uuid
)
RETURNS TABLE (
  balance integer,
  daily_ads_used integer,
  daily_ads_limit integer,
  monthly_ad_credits_earned integer,
  monthly_ad_credits_limit integer
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_balance integer := 0;
  v_daily_ads_used integer := 0;
  v_monthly_ad_credits integer := 0;
  v_day_start timestamptz := date_trunc('day', now() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
  v_month_start timestamptz := date_trunc('month', now() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
  v_month_end timestamptz := (date_trunc('month', now() AT TIME ZONE 'UTC') + interval '1 month') AT TIME ZONE 'UTC';
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;
  IF p_user_id IS NULL THEN
    RETURN;
  END IF;

  SELECT
    coalesce(sum(l.amount) FILTER (
      WHERE l.expires_at IS NULL OR l.expires_at > now()
    ), 0)::integer,
    count(*) FILTER (
      WHERE l.provider = 'admob'
        AND l.event_type = 'earned'
        AND l.created_at >= v_day_start
    )::integer,
    coalesce(sum(l.amount) FILTER (
      WHERE l.provider = 'admob'
        AND l.event_type = 'earned'
        AND l.created_at >= v_month_start
        AND l.created_at < v_month_end
    ), 0)::integer
  INTO v_balance, v_daily_ads_used, v_monthly_ad_credits
  FROM public.reward_ledger l
  WHERE l.user_id = p_user_id;

  RETURN QUERY
  SELECT greatest(v_balance, 0), v_daily_ads_used, 3, v_monthly_ad_credits, 30;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_reward_wallet_summary(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_reward_wallet_summary(uuid)
  TO service_role;

COMMENT ON FUNCTION public.get_reward_wallet_summary(uuid) IS
  'Returns an aggregate across the complete server-owned reward ledger; callable only by service_role.';

-- <<< supabase/migrations/20261124200000_reward_wallet_summary_rpc.sql


-- >>> supabase/migrations/20261124210000_rewarded_ad_admin_controls.sql
-- Admin visibility and an irreversible emergency pause for new rewarded-ad sessions.
-- This is a candidate migration: replay only in isolated staging after migration-history review.

CREATE TABLE IF NOT EXISTS public.reward_ad_controls (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton = true),
  paused_at timestamptz,
  paused_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  pause_reason text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT reward_ad_controls_pause_reason_length CHECK (
    pause_reason IS NULL OR char_length(pause_reason) <= 300
  )
);

INSERT INTO public.reward_ad_controls(singleton)
VALUES (true)
ON CONFLICT (singleton) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.reward_ad_admin_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  action text NOT NULL CHECK (action IN ('paused')),
  reason text NOT NULL CHECK (char_length(reason) BETWEEN 1 AND 300),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS reward_ad_admin_audit_created_idx
  ON public.reward_ad_admin_audit(created_at DESC);

ALTER TABLE public.reward_ad_controls ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reward_ad_admin_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.reward_ad_controls FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.reward_ad_admin_audit FROM PUBLIC, anon, authenticated, service_role;

-- Netlify server functions can only read the pause state; they cannot clear it.
CREATE OR REPLACE FUNCTION public.is_rewarded_ads_paused()
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_paused boolean;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;
  SELECT c.paused_at IS NOT NULL INTO v_paused
  FROM public.reward_ad_controls c
  WHERE c.singleton = true;
  RETURN coalesce(v_paused, false);
END;
$function$;

REVOKE ALL ON FUNCTION public.is_rewarded_ads_paused() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.is_rewarded_ads_paused() TO service_role;

-- Admins can pause new sessions. There is deliberately no client-facing unpause
-- operation: resuming ads requires a separate adult-owned release review.
CREATE OR REPLACE FUNCTION public.pause_rewarded_ads(p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_reason text := left(trim(coalesce(p_reason, '')), 300);
  v_paused_at timestamptz;
  v_was_paused boolean;
BEGIN
  IF v_actor IS NULL OR coalesce(auth.role(), '') <> 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.user_id = v_actor AND p.role IN ('admin', 'super_admin')
  ) THEN
    RAISE EXCEPTION 'Administrator access required';
  END IF;
  IF char_length(v_reason) < 5 THEN
    RAISE EXCEPTION 'Provide a pause reason of at least five characters';
  END IF;

  SELECT paused_at IS NOT NULL INTO v_was_paused
  FROM public.reward_ad_controls
  WHERE singleton = true
  FOR UPDATE;

  UPDATE public.reward_ad_controls
  SET paused_at = coalesce(paused_at, now()),
      paused_by = coalesce(paused_by, v_actor),
      pause_reason = coalesce(pause_reason, v_reason),
      updated_at = now()
  WHERE singleton = true
  RETURNING paused_at INTO v_paused_at;

  IF NOT coalesce(v_was_paused, false) THEN
    INSERT INTO public.reward_ad_admin_audit(actor_user_id, action, reason)
    VALUES (v_actor, 'paused', v_reason);
  END IF;

  RETURN jsonb_build_object('paused', true, 'pausedAt', v_paused_at);
END;
$function$;

REVOKE ALL ON FUNCTION public.pause_rewarded_ads(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pause_rewarded_ads(text) TO authenticated;

-- One authenticated, admin-checked read model for the console. Raw ledger tables
-- remain inaccessible to browser roles.
CREATE OR REPLACE FUNCTION public.get_reward_admin_overview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_control public.reward_ad_controls%ROWTYPE;
  v_today_start timestamptz := date_trunc('day', now() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
  v_month_start timestamptz := date_trunc('month', now() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
  v_month_end timestamptz := (date_trunc('month', now() AT TIME ZONE 'UTC') + interval '1 month') AT TIME ZONE 'UTC';
  v_earned_today integer := 0;
  v_credits_earned_month integer := 0;
  v_credits_redeemed_month integer := 0;
  v_recent_events jsonb := '[]'::jsonb;
  v_recent_actions jsonb := '[]'::jsonb;
BEGIN
  IF v_actor IS NULL OR coalesce(auth.role(), '') <> 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.user_id = v_actor AND p.role IN ('admin', 'super_admin')
  ) THEN
    RAISE EXCEPTION 'Administrator access required';
  END IF;

  SELECT * INTO v_control FROM public.reward_ad_controls WHERE singleton = true;
  SELECT
    count(*) FILTER (WHERE provider = 'admob' AND event_type = 'earned' AND created_at >= v_today_start)::integer,
    coalesce(sum(amount) FILTER (WHERE provider = 'admob' AND event_type = 'earned' AND created_at >= v_month_start AND created_at < v_month_end), 0)::integer,
    coalesce(sum(-amount) FILTER (WHERE event_type = 'redeemed' AND created_at >= v_month_start AND created_at < v_month_end), 0)::integer
  INTO v_earned_today, v_credits_earned_month, v_credits_redeemed_month
  FROM public.reward_ledger;

  SELECT coalesce(jsonb_agg(item ORDER BY created_at DESC), '[]'::jsonb)
  INTO v_recent_events
  FROM (
    SELECT jsonb_build_object(
      'id', l.id, 'userId', l.user_id, 'provider', l.provider,
      'transactionId', l.provider_transaction_id, 'amount', l.amount,
      'eventType', l.event_type, 'createdAt', l.created_at, 'expiresAt', l.expires_at
    ) AS item, l.created_at
    FROM public.reward_ledger l
    ORDER BY l.created_at DESC
    LIMIT 50
  ) recent;

  SELECT coalesce(jsonb_agg(item ORDER BY created_at DESC), '[]'::jsonb)
  INTO v_recent_actions
  FROM (
    SELECT jsonb_build_object(
      'id', a.id, 'actorUserId', a.actor_user_id, 'action', a.action,
      'reason', a.reason, 'createdAt', a.created_at
    ) AS item, a.created_at
    FROM public.reward_ad_admin_audit a
    ORDER BY a.created_at DESC
    LIMIT 20
  ) recent;

  RETURN jsonb_build_object(
    'paused', coalesce(v_control.paused_at IS NOT NULL, false),
    'pausedAt', v_control.paused_at,
    'pausedBy', v_control.paused_by,
    'pauseReason', v_control.pause_reason,
    'earnedToday', v_earned_today,
    'creditsEarnedThisMonth', v_credits_earned_month,
    'creditsRedeemedThisMonth', v_credits_redeemed_month,
    'recentEvents', v_recent_events,
    'recentAdminActions', v_recent_actions
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_reward_admin_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_reward_admin_overview() TO authenticated;

COMMENT ON FUNCTION public.get_reward_admin_overview() IS
  'Admin-only aggregate and recent reward audit view; raw reward tables remain private.';
COMMENT ON FUNCTION public.pause_rewarded_ads(text) IS
  'One-way emergency pause for new rewarded-ad sessions. Resume requires separate adult-owned release review.';

-- <<< supabase/migrations/20261124210000_rewarded_ad_admin_controls.sql


-- >>> supabase/migrations/20261124220000_athlete_quest_away_mode.sql
-- Athlete-owned quest check-ins and private competition travel planning.
-- These records are personal workspace data. They are never shared with coaches,
-- academies, leaderboard participants or advertising providers.

CREATE TABLE IF NOT EXISTS public.athlete_quest_completions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  quest_key text NOT NULL,
  period_key text NOT NULL,
  completed_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT athlete_quest_completions_key_check CHECK (
    quest_key IN (
      'daily-plan-check',
      'daily-reflection',
      'weekly-goal-review',
      'weekly-readiness-check',
      'monthly-season-review'
    )
  ),
  CONSTRAINT athlete_quest_completions_period_check CHECK (
    period_key ~ '^[0-9]{4}-([0-9]{2}-[0-9]{2}|W[0-9]{2}|[0-9]{2})$'
  ),
  CONSTRAINT athlete_quest_completions_unique UNIQUE (user_id, quest_key, period_key)
);

CREATE INDEX IF NOT EXISTS athlete_quest_completions_user_period_idx
  ON public.athlete_quest_completions(user_id, period_key);

ALTER TABLE public.athlete_quest_completions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.athlete_quest_completions FROM PUBLIC, anon;
GRANT SELECT, INSERT, DELETE ON TABLE public.athlete_quest_completions TO authenticated;

DROP POLICY IF EXISTS "Athletes read their own quest completions" ON public.athlete_quest_completions;
CREATE POLICY "Athletes read their own quest completions"
ON public.athlete_quest_completions
FOR SELECT TO authenticated
USING (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS "Athletes complete their own quests" ON public.athlete_quest_completions;
CREATE POLICY "Athletes complete their own quests"
ON public.athlete_quest_completions
FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS "Athletes undo their own quest completions" ON public.athlete_quest_completions;
CREATE POLICY "Athletes undo their own quest completions"
ON public.athlete_quest_completions
FOR DELETE TO authenticated
USING (user_id = (SELECT auth.uid()));

CREATE TABLE IF NOT EXISTS public.athlete_away_plans (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  event_name text NOT NULL,
  event_date date,
  venue text,
  departure_date date,
  return_date date,
  packing_items jsonb NOT NULL DEFAULT '[]'::jsonb,
  itinerary_items jsonb NOT NULL DEFAULT '[]'::jsonb,
  notes text,
  status text NOT NULL DEFAULT 'planning',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT athlete_away_plans_event_name_length CHECK (
    char_length(btrim(event_name)) BETWEEN 2 AND 120
  ),
  CONSTRAINT athlete_away_plans_venue_length CHECK (
    venue IS NULL OR char_length(venue) <= 180
  ),
  CONSTRAINT athlete_away_plans_notes_length CHECK (
    notes IS NULL OR char_length(notes) <= 1200
  ),
  CONSTRAINT athlete_away_plans_date_order CHECK (
    departure_date IS NULL OR return_date IS NULL OR departure_date <= return_date
  ),
  CONSTRAINT athlete_away_plans_packing_array CHECK (
    jsonb_typeof(packing_items) = 'array'
    AND jsonb_array_length(packing_items) <= 40
    AND octet_length(packing_items::text) <= 12000
  ),
  CONSTRAINT athlete_away_plans_itinerary_array CHECK (
    jsonb_typeof(itinerary_items) = 'array'
    AND jsonb_array_length(itinerary_items) <= 40
    AND octet_length(itinerary_items::text) <= 12000
  ),
  CONSTRAINT athlete_away_plans_status_check CHECK (
    status IN ('planning', 'ready', 'completed')
  )
);

CREATE INDEX IF NOT EXISTS athlete_away_plans_user_event_idx
  ON public.athlete_away_plans(user_id, event_date);

ALTER TABLE public.athlete_away_plans ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.athlete_away_plans FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.athlete_away_plans TO authenticated;

DROP POLICY IF EXISTS "Athletes read their own away plans" ON public.athlete_away_plans;
CREATE POLICY "Athletes read their own away plans"
ON public.athlete_away_plans
FOR SELECT TO authenticated
USING (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS "Athletes create their own away plans" ON public.athlete_away_plans;
CREATE POLICY "Athletes create their own away plans"
ON public.athlete_away_plans
FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS "Athletes update their own away plans" ON public.athlete_away_plans;
CREATE POLICY "Athletes update their own away plans"
ON public.athlete_away_plans
FOR UPDATE TO authenticated
USING (user_id = (SELECT auth.uid()))
WITH CHECK (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS "Athletes delete their own away plans" ON public.athlete_away_plans;
CREATE POLICY "Athletes delete their own away plans"
ON public.athlete_away_plans
FOR DELETE TO authenticated
USING (user_id = (SELECT auth.uid()));

COMMENT ON TABLE public.athlete_quest_completions IS
  'Private, non-monetary athlete quest check-ins. Missed quests do not modify training streaks or leaderboard scores.';
COMMENT ON TABLE public.athlete_away_plans IS
  'Private athlete travel planning records with no live location tracking or coach/academy sharing.';

CREATE OR REPLACE FUNCTION public.set_athlete_away_plan_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.set_athlete_away_plan_updated_at() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS athlete_away_plans_set_updated_at ON public.athlete_away_plans;
CREATE TRIGGER athlete_away_plans_set_updated_at
BEFORE UPDATE ON public.athlete_away_plans
FOR EACH ROW
EXECUTE FUNCTION public.set_athlete_away_plan_updated_at();

-- <<< supabase/migrations/20261124220000_athlete_quest_away_mode.sql


-- >>> supabase/migrations/20261124233000_harden_academy_workspace_management.sql
-- Harden Coach and Academy management.
-- Candidate migration only: reconcile migration history and replay in staging before production.

CREATE OR REPLACE FUNCTION private.user_is_approved_academy_admin(p_academy_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles p
    WHERE p.user_id = (SELECT auth.uid())
      AND p.role IN ('academy_admin', 'academy')
      AND (
        EXISTS (
          SELECT 1 FROM public.academies a
          WHERE a.id = p_academy_id AND a.owner_user_id = (SELECT auth.uid())
        )
        OR EXISTS (
          SELECT 1 FROM public.academy_memberships m
          WHERE m.academy_id = p_academy_id
            AND m.user_id = (SELECT auth.uid())
            AND m.role = 'academy_admin'
            AND m.status = 'active'
        )
      )
  );
$function$;

REVOKE ALL ON FUNCTION private.user_is_approved_academy_admin(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.user_is_approved_academy_admin(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION private.user_is_academy_admin(p_academy_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT private.user_is_approved_academy_admin(p_academy_id);
$function$;

REVOKE ALL ON FUNCTION private.user_is_academy_admin(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.user_is_academy_admin(uuid) TO authenticated;

-- Setup is an atomic server operation for an already-approved Academy Admin.
-- Contact verification and subscription checks remain separate release gates.
CREATE OR REPLACE FUNCTION public.create_academy_workspace(
  p_name text,
  p_city text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_country text DEFAULT 'India'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_role text;
  v_academy_id uuid;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT p.role INTO v_role
  FROM public.profiles p
  WHERE p.user_id = v_user_id
  FOR UPDATE;

  IF v_role IS DISTINCT FROM 'academy_admin' AND v_role IS DISTINCT FROM 'academy' THEN
    RAISE EXCEPTION 'Approved Academy Admin role required';
  END IF;

  IF p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 2 AND 100 THEN
    RAISE EXCEPTION 'Academy name must contain between 2 and 100 characters';
  END IF;
  IF length(coalesce(p_city, '')) > 120
     OR length(coalesce(p_state, '')) > 120
     OR length(coalesce(p_country, '')) > 120 THEN
    RAISE EXCEPTION 'Academy location fields are too long';
  END IF;

  INSERT INTO public.academies (
    owner_user_id, name, city, state, country, status, setup_completed
  )
  VALUES (
    v_user_id,
    btrim(p_name),
    nullif(btrim(coalesce(p_city, '')), ''),
    nullif(btrim(coalesce(p_state, '')), ''),
    nullif(btrim(coalesce(p_country, '')), ''),
    'active',
    false
  )
  RETURNING id INTO v_academy_id;

  INSERT INTO public.academy_memberships (academy_id, user_id, role, status)
  VALUES (v_academy_id, v_user_id, 'academy_admin', 'active')
  ON CONFLICT (academy_id, user_id) DO NOTHING;

  INSERT INTO public.academy_coach_seats (
    academy_id, coach_user_id, seat_type, activation_fee, monthly_fee, status
  )
  VALUES (v_academy_id, v_user_id, 'included', 0, 0, 'active')
  ON CONFLICT (academy_id, coach_user_id) DO NOTHING;

  UPDATE public.profiles
  SET academy_id = v_academy_id, updated_at = now()
  WHERE user_id = v_user_id;

  RETURN v_academy_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_academy_workspace(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_academy_workspace(text, text, text, text) TO authenticated;


-- Bind Academy verification to Supabase Auth's actual confirmation timestamp.
-- No client-supplied email or timestamp is accepted by this RPC.
CREATE OR REPLACE FUNCTION public.sync_verified_academy_contact_email(
  p_academy_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_email text;
  v_confirmed_at timestamptz;
  v_updated integer;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT private.user_is_approved_academy_admin(p_academy_id) THEN
    RAISE EXCEPTION 'Approved Academy Admin access required';
  END IF;

  SELECT lower(btrim(u.email)), u.email_confirmed_at
    INTO v_email, v_confirmed_at
  FROM auth.users u
  WHERE u.id = v_user_id;

  IF v_email IS NULL OR position('@' IN v_email) < 2 OR v_confirmed_at IS NULL THEN
    RAISE EXCEPTION 'Academy contact email must be verified in Auth';
  END IF;

  UPDATE public.academies
     SET contact_email = v_email,
         contact_email_verified_at = v_confirmed_at,
         updated_at = now()
   WHERE id = p_academy_id;
  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated <> 1 THEN
    RAISE EXCEPTION 'Academy workspace was not found';
  END IF;
  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.sync_verified_academy_contact_email(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_verified_academy_contact_email(uuid) TO authenticated;

-- Complete setup only from a confirmed Auth email. Verification and completion
-- timestamps are produced by the database; clients cannot assert either state.
CREATE OR REPLACE FUNCTION public.complete_academy_setup(
  p_academy_id uuid,
  p_name text,
  p_city text,
  p_state text,
  p_country text,
  p_contact_phone text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_email text;
  v_confirmed_at timestamptz;
  v_updated integer;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT private.user_is_approved_academy_admin(p_academy_id) THEN
    RAISE EXCEPTION 'Approved Academy Admin access required';
  END IF;

  SELECT lower(btrim(u.email)), u.email_confirmed_at
    INTO v_email, v_confirmed_at
  FROM auth.users u
  WHERE u.id = v_user_id;

  IF v_email IS NULL OR position('@' IN v_email) < 2 OR v_confirmed_at IS NULL THEN
    RAISE EXCEPTION 'Academy contact email must be verified in Auth';
  END IF;
  IF p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 2 AND 100 THEN
    RAISE EXCEPTION 'Academy name must contain between 2 and 100 characters';
  END IF;
  IF p_city IS NULL OR length(btrim(p_city)) NOT BETWEEN 1 AND 120
     OR p_state IS NULL OR length(btrim(p_state)) NOT BETWEEN 1 AND 120
     OR p_country IS NULL OR length(btrim(p_country)) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'Academy city, state and country are required';
  END IF;
  IF length(regexp_replace(coalesce(p_contact_phone, ''), '[^0-9]', '', 'g')) < 10
     OR length(p_contact_phone) > 40 THEN
    RAISE EXCEPTION 'A valid Academy contact phone is required';
  END IF;

  UPDATE public.academies
     SET name = btrim(p_name),
         city = btrim(p_city),
         state = btrim(p_state),
         country = btrim(p_country),
         contact_email = v_email,
         contact_phone = btrim(p_contact_phone),
         contact_email_verified_at = v_confirmed_at,
         setup_completed = true,
         setup_completed_at = now(),
         updated_at = now()
   WHERE id = p_academy_id;
  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated <> 1 THEN
    RAISE EXCEPTION 'Academy workspace was not found';
  END IF;
  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.complete_academy_setup(uuid, text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_academy_setup(uuid, text, text, text, text, text) TO authenticated;

-- Re-link a legacy Academy only when the authenticated caller is an approved
-- administrator of that exact active workspace.
CREATE OR REPLACE FUNCTION public.link_owned_academy_workspace(
  p_academy_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_updated integer;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT private.user_is_approved_academy_admin(p_academy_id)
     OR NOT EXISTS (
       SELECT 1 FROM public.academies a
       WHERE a.id = p_academy_id AND a.status = 'active'
     ) THEN
    RAISE EXCEPTION 'Approved Academy Admin access required';
  END IF;

  UPDATE public.profiles
     SET academy_id = p_academy_id, updated_at = now()
   WHERE user_id = v_user_id;
  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated <> 1 THEN
    RAISE EXCEPTION 'Academy Admin profile was not found';
  END IF;
  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.link_owned_academy_workspace(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.link_owned_academy_workspace(uuid) TO authenticated;

-- Keep the legacy RPC for older clients, with its original subscription gate.
CREATE OR REPLACE FUNCTION public.create_academy(
  p_name text,
  p_city text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_country text DEFAULT 'India'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.subscriptions s
    WHERE s.user_id = (SELECT auth.uid())
      AND s.plan_id = 'academy'
      AND s.status IN ('active', 'trialing')
  ) THEN
    RAISE EXCEPTION 'An active Academy plan is required';
  END IF;

  RETURN public.create_academy_workspace(p_name, p_city, p_state, p_country);
END;
$function$;

REVOKE ALL ON FUNCTION public.create_academy(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_academy(text, text, text, text) TO authenticated;

-- Prevent direct Academy creation and ownership transfer from client sessions.
DROP POLICY IF EXISTS "academies owner read" ON public.academies;
DROP POLICY IF EXISTS "academies owner insert" ON public.academies;
DROP POLICY IF EXISTS "academies owner update" ON public.academies;

CREATE POLICY "academies owner read"
  ON public.academies FOR SELECT TO authenticated
  USING (private.user_is_approved_academy_admin(id) OR public.is_platform_admin());

CREATE POLICY "academies owner update"
  ON public.academies FOR UPDATE TO authenticated
  USING (private.user_is_approved_academy_admin(id) OR public.is_platform_admin())
  WITH CHECK (private.user_is_approved_academy_admin(id) OR public.is_platform_admin());

REVOKE INSERT ON public.academies FROM PUBLIC, anon, authenticated;
REVOKE UPDATE ON public.academies FROM PUBLIC, anon, authenticated;
REVOKE DELETE ON public.academies FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.academies TO authenticated;
-- Clients may edit descriptive workspace fields only. Verified contact and
-- setup-completion state are written exclusively by the Auth-backed RPCs below.
GRANT UPDATE (
  name, city, state, country, contact_phone
) ON public.academies TO authenticated;

-- Memberships are created only by SECURITY DEFINER code-redemption/bootstrap
-- RPCs. Admin clients may suspend/activate members but cannot add or promote them.
DROP POLICY IF EXISTS "academy memberships participant read" ON public.academy_memberships;
DROP POLICY IF EXISTS "academy memberships admin write" ON public.academy_memberships;
DROP POLICY IF EXISTS "Academy admins can create memberships" ON public.academy_memberships;
DROP POLICY IF EXISTS "Academy owners can bootstrap admin membership" ON public.academy_memberships;
DROP POLICY IF EXISTS "Academy owners can bootstrap own admin membership" ON public.academy_memberships;
DROP POLICY IF EXISTS "academy memberships admin update" ON public.academy_memberships;
DROP POLICY IF EXISTS "academy memberships admin delete" ON public.academy_memberships;

CREATE POLICY "academy memberships participant read"
  ON public.academy_memberships FOR SELECT TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    OR private.user_is_approved_academy_admin(academy_id)
    OR public.is_platform_admin()
  );

CREATE POLICY "academy memberships admin update"
  ON public.academy_memberships FOR UPDATE TO authenticated
  USING (private.user_is_approved_academy_admin(academy_id) OR public.is_platform_admin())
  WITH CHECK (private.user_is_approved_academy_admin(academy_id) OR public.is_platform_admin());

CREATE POLICY "academy memberships admin delete"
  ON public.academy_memberships FOR DELETE TO authenticated
  USING (private.user_is_approved_academy_admin(academy_id) OR public.is_platform_admin());

REVOKE INSERT ON public.academy_memberships FROM PUBLIC, anon, authenticated;
REVOKE UPDATE ON public.academy_memberships FROM PUBLIC, anon, authenticated;
REVOKE DELETE ON public.academy_memberships FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.academy_memberships TO authenticated;
GRANT UPDATE (status, updated_at) ON public.academy_memberships TO authenticated;

-- <<< supabase/migrations/20261124233000_harden_academy_workspace_management.sql


-- >>> supabase/migrations/20261124235000_academy_management_suite.sql
-- AthleteN Academy Management Suite
-- Additive candidate migration. Reconcile migration history and replay in isolated
-- staging before production. No payment provider, email sender, or live push gateway
-- is configured by this migration.

create schema if not exists private;

-- Staff access is granted as explicit capabilities, not by changing the core
-- academy_memberships role values. This avoids silently promoting a Coach.
create table if not exists public.academy_staff_assignments (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role_key text not null check (role_key in ('manager','operations','finance','communications')),
  permissions text[] not null default '{}',
  assigned_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (academy_id,user_id),
  check (permissions <@ array[
    'fees.manage','coaches.manage','attendance.manage','transfers.review',
    'announcements.publish','guardians.manage','reports.export','seats.manage',
    'members.manage','audit.read','notifications.manage'
  ]::text[])
);

create or replace function private.user_has_academy_permission(p_academy_id uuid,p_permission text)
returns boolean language sql stable security definer set search_path=''
as $function$
  select
    private.user_is_approved_academy_admin(p_academy_id)
    or exists (
      select 1
      from public.academy_staff_assignments s
      join public.academy_memberships m
        on m.academy_id=s.academy_id and m.user_id=s.user_id
      where s.academy_id=p_academy_id
        and s.user_id=(select auth.uid())
        and m.status='active'
        and m.role in ('coach','academy_admin')
        and s.permissions @> array[p_permission]::text[]
    );
$function$;
revoke all on function private.user_has_academy_permission(uuid,text) from public,anon;
grant execute on function private.user_has_academy_permission(uuid,text) to authenticated;

-- 1. Fee management. Payment rows are manual records only; no gateway settlement
-- or payment verification is claimed by this feature.
create table if not exists public.academy_fee_invoices (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  athlete_user_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (length(btrim(title)) between 2 and 120),
  description text,
  amount numeric(12,2) not null check (amount > 0 and amount <= 10000000),
  due_date date,
  status text not null default 'issued'
    check (status in ('draft','issued','part_paid','paid','overdue','cancelled')),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists academy_fee_invoices_academy_due_idx
  on public.academy_fee_invoices(academy_id,due_date,status);
create index if not exists academy_fee_invoices_athlete_idx
  on public.academy_fee_invoices(athlete_user_id,created_at desc);

create table if not exists public.academy_fee_payments (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  invoice_id uuid not null references public.academy_fee_invoices(id) on delete cascade,
  amount numeric(12,2) not null check (amount > 0 and amount <= 10000000),
  method text not null check (method in ('cash','bank_transfer','upi_manual','other')),
  reference text,
  received_by uuid not null references auth.users(id),
  received_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index if not exists academy_fee_payments_invoice_idx
  on public.academy_fee_payments(invoice_id,received_at desc);

create or replace function private.user_can_view_academy_invoice(p_invoice_id uuid)
returns boolean language sql stable security definer set search_path=''
as $function$
  select exists (
    select 1 from public.academy_fee_invoices i
    where i.id=p_invoice_id
      and (
        i.athlete_user_id=(select auth.uid())
        or private.user_has_academy_permission(i.academy_id,'fees.manage')
        or exists (
          select 1 from public.coach_athlete_links l
          where l.academy_id=i.academy_id
            and l.athlete_user_id=i.athlete_user_id
            and l.coach_user_id=(select auth.uid())
            and l.status='active'
        )
      )
  );
$function$;
revoke all on function private.user_can_view_academy_invoice(uuid) from public,anon;
grant execute on function private.user_can_view_academy_invoice(uuid) to authenticated;

create or replace function public.academy_create_fee_invoice(
  p_academy_id uuid,p_athlete_user_id uuid,p_title text,p_amount numeric,
  p_due_date date default null,p_description text default null
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
  if auth.uid() is null or not private.user_has_academy_permission(p_academy_id,'fees.manage') then
    raise exception 'Academy fee-management permission required';
  end if;
  if not exists(select 1 from public.academy_memberships m
    where m.academy_id=p_academy_id and m.user_id=p_athlete_user_id
      and m.role='athlete' and m.status='active') then
    raise exception 'Athlete must be an active member of this Academy';
  end if;
  if p_title is null or length(btrim(p_title)) not between 2 and 120
     or p_amount is null or p_amount<=0 or p_amount>10000000
     or length(coalesce(p_description,''))>1000 then
    raise exception 'Invalid fee invoice details';
  end if;
  insert into public.academy_fee_invoices(academy_id,athlete_user_id,title,description,amount,due_date,status,created_by)
  values(p_academy_id,p_athlete_user_id,btrim(p_title),nullif(btrim(coalesce(p_description,'')),''),p_amount,p_due_date,'issued',auth.uid())
  returning id into v_id;
  return v_id;
end;
$function$;
revoke all on function public.academy_create_fee_invoice(uuid,uuid,text,numeric,date,text) from public,anon;
grant execute on function public.academy_create_fee_invoice(uuid,uuid,text,numeric,date,text) to authenticated;

create or replace function public.academy_record_fee_payment(
  p_invoice_id uuid,p_amount numeric,p_method text,p_reference text default null
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_invoice public.academy_fee_invoices%rowtype; v_paid numeric(12,2); v_id uuid;
begin
  select * into v_invoice from public.academy_fee_invoices where id=p_invoice_id for update;
  if not found then raise exception 'Invoice not found'; end if;
  if not private.user_has_academy_permission(v_invoice.academy_id,'fees.manage') then
    raise exception 'Academy fee-management permission required';
  end if;
  if v_invoice.status='cancelled' or v_invoice.status='draft' then
    raise exception 'This invoice cannot accept a payment';
  end if;
  if p_amount is null or p_amount<=0 or p_amount>v_invoice.amount
    or p_method not in ('cash','bank_transfer','upi_manual','other')
    or length(coalesce(p_reference,''))>160 then
    raise exception 'Invalid payment details';
  end if;
  select coalesce(sum(amount),0) into v_paid
    from public.academy_fee_payments where invoice_id=p_invoice_id;
  if v_paid+p_amount>v_invoice.amount then raise exception 'Payment exceeds invoice balance'; end if;
  insert into public.academy_fee_payments(academy_id,invoice_id,amount,method,reference,received_by)
  values(v_invoice.academy_id,p_invoice_id,p_amount,p_method,nullif(btrim(coalesce(p_reference,'')),''),auth.uid())
  returning id into v_id;
  v_paid:=v_paid+p_amount;
  update public.academy_fee_invoices
    set status=case when v_paid>=amount then 'paid' else 'part_paid' end,updated_at=now()
    where id=p_invoice_id;
  return v_id;
end;
$function$;
revoke all on function public.academy_record_fee_payment(uuid,numeric,text,text) from public,anon;
grant execute on function public.academy_record_fee_payment(uuid,numeric,text,text) to authenticated;

-- 2. Coach attendance and availability.
create table if not exists public.academy_coach_attendance (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  coach_user_id uuid not null references auth.users(id) on delete cascade,
  attendance_date date not null,
  status text not null check (status in ('present','absent','late','leave')),
  note text,
  recorded_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (academy_id,coach_user_id,attendance_date)
);
create table if not exists public.academy_coach_availability (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  coach_user_id uuid not null references auth.users(id) on delete cascade,
  weekday smallint not null check (weekday between 0 and 6),
  starts_at time not null,
  ends_at time not null,
  availability_type text not null default 'available' check (availability_type in ('available','unavailable')),
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at > starts_at),
  unique (academy_id,coach_user_id,weekday,starts_at,ends_at)
);
create index if not exists academy_coach_attendance_date_idx on public.academy_coach_attendance(academy_id,attendance_date desc);

-- 3. Athlete-requested Coach transfers. Both Coaches and the Academy must approve.
create table if not exists public.academy_athlete_transfer_requests (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  athlete_user_id uuid not null references auth.users(id) on delete cascade,
  from_coach_user_id uuid not null references auth.users(id),
  to_coach_user_id uuid not null references auth.users(id),
  reason text,
  status text not null default 'pending_current_coach'
    check (status in ('pending_current_coach','pending_target_coach','pending_academy_review','approved','rejected','withdrawn')),
  current_coach_reviewed_at timestamptz,
  target_coach_reviewed_at timestamptz,
  academy_reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (from_coach_user_id<>to_coach_user_id)
);
create index if not exists academy_transfer_queue_idx on public.academy_athlete_transfer_requests(academy_id,status,created_at desc);
create unique index if not exists academy_transfer_one_open_per_athlete_idx
  on public.academy_athlete_transfer_requests(academy_id,athlete_user_id)
  where status in ('pending_current_coach','pending_target_coach','pending_academy_review');

create or replace function public.academy_request_athlete_transfer(
  p_academy_id uuid,p_to_coach_user_id uuid,p_reason text default null
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_old_coach uuid; v_id uuid;
begin
  if auth.uid() is null or length(coalesce(p_reason,''))>500 then raise exception 'Invalid transfer request'; end if;
  if not exists(select 1 from public.academy_memberships m where m.academy_id=p_academy_id
      and m.user_id=auth.uid() and m.role='athlete' and m.status='active') then
    raise exception 'Only an active Academy athlete can request a transfer';
  end if;
  if not exists(select 1 from public.academy_memberships m where m.academy_id=p_academy_id
      and m.user_id=p_to_coach_user_id and m.role='coach' and m.status='active') then
    raise exception 'Target must be an active Coach in this Academy';
  end if;
  select l.coach_user_id into v_old_coach from public.coach_athlete_links l
    where l.academy_id=p_academy_id and l.athlete_user_id=auth.uid() and l.status='active'
    order by l.created_at desc limit 1;
  if v_old_coach is null then raise exception 'No active Coach relationship was found'; end if;
  if v_old_coach=p_to_coach_user_id then raise exception 'Choose a different Coach'; end if;
  if exists(select 1 from public.academy_athlete_transfer_requests r
    where r.academy_id=p_academy_id and r.athlete_user_id=auth.uid()
      and r.status in ('pending_current_coach','pending_target_coach','pending_academy_review')) then
    raise exception 'An active transfer request already exists';
  end if;
  insert into public.academy_athlete_transfer_requests(academy_id,athlete_user_id,from_coach_user_id,to_coach_user_id,reason)
  values(p_academy_id,auth.uid(),v_old_coach,p_to_coach_user_id,nullif(btrim(coalesce(p_reason,'')),'')) returning id into v_id;
  return v_id;
end;
$function$;
revoke all on function public.academy_request_athlete_transfer(uuid,uuid,text) from public,anon;
grant execute on function public.academy_request_athlete_transfer(uuid,uuid,text) to authenticated;

create or replace function public.academy_review_athlete_transfer(
  p_request_id uuid,p_action text
) returns text language plpgsql security definer set search_path=''
as $function$
declare v public.academy_athlete_transfer_requests%rowtype;
begin
  select * into v from public.academy_athlete_transfer_requests where id=p_request_id for update;
  if not found then raise exception 'Transfer request not found'; end if;
  if p_action not in ('release','accept','approve','reject','withdraw') then raise exception 'Invalid transfer action'; end if;

  if p_action='withdraw' then
    if auth.uid()<>v.athlete_user_id or v.status not in ('pending_current_coach','pending_target_coach','pending_academy_review') then
      raise exception 'Only the requesting athlete can withdraw this request';
    end if;
    update public.academy_athlete_transfer_requests set status='withdrawn',updated_at=now() where id=v.id;
    return 'withdrawn';
  elsif p_action='release' then
    if auth.uid()<>v.from_coach_user_id or v.status<>'pending_current_coach' then raise exception 'Current Coach review required'; end if;
    update public.academy_athlete_transfer_requests set status='pending_target_coach',current_coach_reviewed_at=now(),updated_at=now() where id=v.id;
    return 'pending_target_coach';
  elsif p_action='accept' then
    if auth.uid()<>v.to_coach_user_id or v.status<>'pending_target_coach' then raise exception 'Target Coach acceptance required'; end if;
    update public.academy_athlete_transfer_requests set status='pending_academy_review',target_coach_reviewed_at=now(),updated_at=now() where id=v.id;
    return 'pending_academy_review';
  elsif p_action='approve' then
    if not private.user_has_academy_permission(v.academy_id,'transfers.review') or v.status<>'pending_academy_review' then
      raise exception 'Academy transfer-review permission required';
    end if;
    if not exists(select 1 from public.academy_memberships m
      where m.academy_id=v.academy_id and m.user_id=v.athlete_user_id and m.role='athlete' and m.status='active')
      or not exists(select 1 from public.academy_memberships m
      where m.academy_id=v.academy_id and m.user_id=v.from_coach_user_id and m.role='coach' and m.status='active')
      or not exists(select 1 from public.academy_memberships m
      where m.academy_id=v.academy_id and m.user_id=v.to_coach_user_id and m.role='coach' and m.status='active')
      or not exists(select 1 from public.coach_athlete_links l
      where l.academy_id=v.academy_id and l.athlete_user_id=v.athlete_user_id
        and l.coach_user_id=v.from_coach_user_id and l.status='active') then
      raise exception 'Athlete and both Coach memberships must remain active before transfer approval';
    end if;
    update public.coach_athlete_links set status='ended',updated_at=now()
      where academy_id=v.academy_id and athlete_user_id=v.athlete_user_id
        and coach_user_id=v.from_coach_user_id and status='active';
    insert into public.coach_athlete_links(coach_user_id,athlete_user_id,academy_id,status)
      values(v.to_coach_user_id,v.athlete_user_id,v.academy_id,'active')
      on conflict (coach_user_id,athlete_user_id,academy_id)
      do update set status='active',updated_at=now();
    update public.academy_athlete_transfer_requests set status='approved',academy_reviewed_at=now(),reviewed_by=auth.uid(),updated_at=now() where id=v.id;
    return 'approved';
  else
    if v.status='pending_current_coach' and auth.uid()=v.from_coach_user_id then
      update public.academy_athlete_transfer_requests set status='rejected',current_coach_reviewed_at=now(),reviewed_by=auth.uid(),updated_at=now() where id=v.id;
    elsif v.status='pending_target_coach' and auth.uid()=v.to_coach_user_id then
      update public.academy_athlete_transfer_requests set status='rejected',target_coach_reviewed_at=now(),reviewed_by=auth.uid(),updated_at=now() where id=v.id;
    elsif v.status='pending_academy_review' and private.user_has_academy_permission(v.academy_id,'transfers.review') then
      update public.academy_athlete_transfer_requests set status='rejected',academy_reviewed_at=now(),reviewed_by=auth.uid(),updated_at=now() where id=v.id;
    else raise exception 'You cannot reject this transfer at its current stage';
    end if;
    return 'rejected';
  end if;
end;
$function$;
revoke all on function public.academy_review_athlete_transfer(uuid,text) from public,anon;
grant execute on function public.academy_review_athlete_transfer(uuid,text) to authenticated;

-- 4. Academy-only announcements. Existing global announcements remain separate.
create table if not exists public.academy_announcements (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  group_id uuid references public.training_groups(id) on delete set null,
  audience text not null default 'all' check (audience in ('all','athletes','coaches')),
  title text not null check (length(btrim(title)) between 2 and 120),
  body text not null check (length(btrim(body)) between 2 and 3000),
  created_by uuid not null references auth.users(id),
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists academy_announcements_feed_idx on public.academy_announcements(academy_id,published_at desc);

create or replace function public.academy_publish_announcement(
  p_academy_id uuid,p_title text,p_body text,p_audience text default 'all',p_group_id uuid default null
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid; v_group_name text;
begin
  if auth.uid() is null or not private.user_has_academy_permission(p_academy_id,'announcements.publish') then
    raise exception 'Academy announcement permission required';
  end if;
  if p_title is null or length(btrim(p_title)) not between 2 and 120
     or p_body is null or length(btrim(p_body)) not between 2 and 3000
     or p_audience not in ('all','athletes','coaches') then
    raise exception 'Invalid announcement content or audience';
  end if;
  if p_group_id is not null and not exists(
    select 1 from public.training_groups g
    join public.academy_memberships m on m.academy_id=p_academy_id and m.user_id=g.coach_user_id
    where g.id=p_group_id and m.role='coach' and m.status='active'
  ) then raise exception 'Group must belong to an active Academy Coach'; end if;
  insert into public.academy_announcements(academy_id,group_id,audience,title,body,created_by,published_at)
    values(p_academy_id,p_group_id,p_audience,btrim(p_title),btrim(p_body),auth.uid(),now())
    returning id into v_id;

  insert into public.notifications(user_id,title,body,notification_type,action_route,created_at,updated_at)
  select m.user_id,btrim(p_title),left(btrim(p_body),240),'announcement','/notifications',now(),now()
    from public.academy_memberships m
    left join public.notification_preferences np on np.user_id=m.user_id
    where m.academy_id=p_academy_id and m.status='active'
      and coalesce(np.coach_academy,true)=true
      and (p_audience='all' or (p_audience='athletes' and m.role='athlete') or (p_audience='coaches' and m.role='coach'))
      and (
        p_group_id is null
        or exists(select 1 from public.training_group_members gm where gm.group_id=p_group_id and gm.athlete_user_id=m.user_id)
      );
  return v_id;
end;
$function$;
revoke all on function public.academy_publish_announcement(uuid,text,text,text,uuid) from public,anon;
grant execute on function public.academy_publish_announcement(uuid,text,text,text,uuid) to authenticated;

-- 5. Guardian portal. Guardian accounts must already exist. Guardian acceptance
-- and athlete approval are both required, and athlete-selected scopes are limited
-- to safe, non-medical summaries.
create table if not exists public.academy_guardian_links (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  athlete_user_id uuid not null references auth.users(id) on delete cascade,
  guardian_user_id uuid not null references auth.users(id) on delete cascade,
  relationship text not null check (relationship in ('parent','legal_guardian','caregiver')),
  scopes text[] not null default '{}',
  status text not null default 'pending_guardian' check (status in ('pending_guardian','pending_athlete','active','revoked','rejected')),
  initiated_by uuid not null references auth.users(id),
  guardian_accepted_at timestamptz,
  athlete_approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (academy_id,athlete_user_id,guardian_user_id),
  check (scopes <@ array['announcements','calendar','attendance_summary','fee_status']::text[])
);

create or replace function public.academy_create_guardian_link(
  p_academy_id uuid,p_athlete_user_id uuid,p_guardian_user_id uuid,p_relationship text
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
  if auth.uid() is null or not private.user_has_academy_permission(p_academy_id,'guardians.manage') then
    raise exception 'Academy guardian-management permission required';
  end if;
  if p_guardian_user_id=p_athlete_user_id or p_relationship not in ('parent','legal_guardian','caregiver')
    or not exists(select 1 from public.academy_memberships m where m.academy_id=p_academy_id
      and m.user_id=p_athlete_user_id and m.role='athlete' and m.status='active') then
    raise exception 'Invalid athlete or guardian link';
  end if;
  insert into public.academy_guardian_links(academy_id,athlete_user_id,guardian_user_id,relationship,initiated_by)
  values(p_academy_id,p_athlete_user_id,p_guardian_user_id,p_relationship,auth.uid())
  on conflict(academy_id,athlete_user_id,guardian_user_id)
  do update set status='pending_guardian',scopes='{}',guardian_accepted_at=null,athlete_approved_at=null,updated_at=now()
  returning id into v_id;
  insert into public.notifications(user_id,title,body,notification_type,action_route,created_at,updated_at)
  select p_guardian_user_id,'Academy guardian invitation','An Academy requested that you review a parent/guardian access invitation.','coach_academy','/notifications',now(),now()
  where coalesce((select coach_academy from public.notification_preferences where user_id=p_guardian_user_id),true)=true;
  insert into public.notifications(user_id,title,body,notification_type,action_route,created_at,updated_at)
  select p_athlete_user_id,'Guardian access requested','An Academy has invited a guardian account. No athlete data is shared until you approve the selected scopes.','coach_academy','/notifications',now(),now()
  where coalesce((select coach_academy from public.notification_preferences where user_id=p_athlete_user_id),true)=true;
  return v_id;
end;
$function$;
revoke all on function public.academy_create_guardian_link(uuid,uuid,uuid,text) from public,anon;
grant execute on function public.academy_create_guardian_link(uuid,uuid,uuid,text) to authenticated;

create or replace function public.academy_accept_guardian_link(p_link_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v public.academy_guardian_links%rowtype;
begin
  update public.academy_guardian_links set status='pending_athlete',guardian_accepted_at=now(),updated_at=now()
    where id=p_link_id and guardian_user_id=auth.uid() and status='pending_guardian'
    returning * into v;
  if not found then raise exception 'Guardian invitation is unavailable'; end if;
  insert into public.notifications(user_id,title,body,notification_type,action_route,created_at,updated_at)
  select v.athlete_user_id,'Guardian invitation accepted','The invited guardian has accepted. Review and approve only the data scopes you choose.','coach_academy','/notifications',now(),now()
  where coalesce((select coach_academy from public.notification_preferences where user_id=v.athlete_user_id),true)=true;
  return true;
end;
$function$;
revoke all on function public.academy_accept_guardian_link(uuid) from public,anon;
grant execute on function public.academy_accept_guardian_link(uuid) to authenticated;

create or replace function public.academy_approve_guardian_link(p_link_id uuid,p_scopes text[])
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_allowed text[]:=array['announcements','calendar','attendance_summary','fee_status']::text[]; v public.academy_guardian_links%rowtype;
begin
  if p_scopes is null or not (p_scopes <@ v_allowed) then raise exception 'Invalid guardian access scopes'; end if;
  update public.academy_guardian_links set status='active',scopes=p_scopes,athlete_approved_at=now(),updated_at=now()
    where id=p_link_id and athlete_user_id=auth.uid() and status='pending_athlete' and guardian_accepted_at is not null
    returning * into v;
  if not found then raise exception 'Athlete approval is unavailable'; end if;
  insert into public.notifications(user_id,title,body,notification_type,action_route,created_at,updated_at)
  select v.guardian_user_id,'Guardian access approved','The athlete approved your access to: '||array_to_string(p_scopes,', '),'coach_academy','/notifications',now(),now()
  where coalesce((select coach_academy from public.notification_preferences where user_id=v.guardian_user_id),true)=true;
  return true;
end;
$function$;
revoke all on function public.academy_approve_guardian_link(uuid,text[]) from public,anon;
grant execute on function public.academy_approve_guardian_link(uuid,text[]) to authenticated;

create or replace function public.academy_revoke_guardian_link(p_link_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v public.academy_guardian_links%rowtype;
begin
  select * into v from public.academy_guardian_links where id=p_link_id for update;
  if not found or v.athlete_user_id<>auth.uid() or v.status not in ('pending_guardian','pending_athlete','active') then
    raise exception 'Only the athlete can revoke a pending or active guardian link';
  end if;
  update public.academy_guardian_links
    set status='revoked',scopes='{}',updated_at=now()
    where id=p_link_id;
  insert into public.notifications(user_id,title,body,notification_type,action_route,created_at,updated_at)
  select v.guardian_user_id,'Guardian access revoked','The athlete has revoked this Academy data-sharing link.','coach_academy','/notifications',now(),now()
    where coalesce((select coach_academy from public.notification_preferences where user_id=v.guardian_user_id),true)=true;
  return true;
end;
$function$;
revoke all on function public.academy_revoke_guardian_link(uuid) from public,anon;
grant execute on function public.academy_revoke_guardian_link(uuid) to authenticated;

create or replace function public.academy_guardian_portal_summary(p_link_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v public.academy_guardian_links%rowtype; v_result jsonb:='{}'::jsonb;
begin
  select * into v from public.academy_guardian_links where id=p_link_id and guardian_user_id=auth.uid() and status='active';
  if not found then raise exception 'Active guardian approval required'; end if;
  if 'announcements'=any(v.scopes) then
    v_result:=v_result||jsonb_build_object('announcements',coalesce((
      select jsonb_agg(jsonb_build_object('title',a.title,'body',a.body,'published_at',a.published_at) order by a.published_at desc)
      from public.academy_announcements a
      where a.academy_id=v.academy_id and a.published_at is not null
        and a.audience in ('all','athletes')
        and (a.group_id is null or exists(
          select 1 from public.training_group_members gm
          where gm.group_id=a.group_id and gm.athlete_user_id=v.athlete_user_id and gm.status='active'
        ))
    ),'[]'::jsonb));
  end if;
  if 'calendar'=any(v.scopes) then
    v_result:=v_result||jsonb_build_object('calendar',coalesce((
      select jsonb_agg(jsonb_build_object('title',e.title,'event_type',e.event_type,'event_date',e.event_date) order by e.event_date)
      from public.calendar_events e where e.user_id=v.athlete_user_id and e.event_date>=now() and e.event_type not in ('medical','recovery')
    ),'[]'::jsonb));
  end if;
  if 'attendance_summary'=any(v.scopes) then
    v_result:=v_result||jsonb_build_object('attendance',jsonb_build_object(
      'present_90d',(select count(*) from public.attendance_records a where a.user_id=v.athlete_user_id and a.academy_id=v.academy_id and a.status in ('present','late') and a.attended_at>=now()-interval '90 days'),
      'marked_90d',(select count(*) from public.attendance_records a where a.user_id=v.athlete_user_id and a.academy_id=v.academy_id and a.attended_at>=now()-interval '90 days')
    ));
  end if;
  if 'fee_status'=any(v.scopes) then
    v_result:=v_result||jsonb_build_object('fees',coalesce((
      select jsonb_agg(jsonb_build_object('title',i.title,'amount',i.amount,'status',i.status,'due_date',i.due_date) order by i.due_date)
      from public.academy_fee_invoices i where i.athlete_user_id=v.athlete_user_id and i.academy_id=v.academy_id and i.status<>'cancelled'
    ),'[]'::jsonb));
  end if;
  return v_result;
end;
$function$;
revoke all on function public.academy_guardian_portal_summary(uuid) from public,anon;
grant execute on function public.academy_guardian_portal_summary(uuid) to authenticated;

-- 6. Report export audit. Actual CSV/PDF rendering is performed by the client
-- from data it is already authorized to read; this table records the export event.
create table if not exists public.academy_report_exports (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  report_type text not null check (report_type in ('athletes','coaches','attendance','competitions','finance','fees','achievements')),
  format text not null check (format in ('csv','json')),
  filters jsonb not null default '{}'::jsonb check (jsonb_typeof(filters)='object'),
  exported_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create or replace function public.academy_record_report_export(p_academy_id uuid,p_report_type text,p_format text,p_filters jsonb default '{}'::jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
  if auth.uid() is null or not private.user_has_academy_permission(p_academy_id,'reports.export') then
    raise exception 'Academy report-export permission required';
  end if;
  if p_report_type not in ('athletes','coaches','attendance','competitions','finance','fees','achievements')
    or p_format not in ('csv','json') or jsonb_typeof(coalesce(p_filters,'{}'::jsonb))<>'object' then
    raise exception 'Invalid report export request';
  end if;
  insert into public.academy_report_exports(academy_id,report_type,format,filters,exported_by)
  values(p_academy_id,p_report_type,p_format,coalesce(p_filters,'{}'::jsonb),auth.uid())
  returning id into v_id;
  return v_id;
end;
$function$;
revoke all on function public.academy_record_report_export(uuid,text,text,jsonb) from public,anon;
grant execute on function public.academy_record_report_export(uuid,text,text,jsonb) to authenticated;

-- 7. Coach seat request / approval lifecycle. Paid seats remain payment_pending
-- until a verified payment-provider webhook activates them.
create table if not exists public.academy_seat_requests (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  coach_user_id uuid not null references auth.users(id) on delete cascade,
  request_type text not null default 'additional' check (request_type in ('additional','remove')),
  status text not null default 'pending' check (status in ('pending','payment_pending','active','rejected','cancelled')),
  decided_by uuid references auth.users(id),
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists academy_seat_requests_idx on public.academy_seat_requests(academy_id,status,created_at desc);

create or replace function public.academy_request_coach_seat(p_academy_id uuid,p_request_type text default 'additional')
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
  if auth.uid() is null or p_request_type not in ('additional','remove')
    or not exists(select 1 from public.academy_memberships m where m.academy_id=p_academy_id
       and m.user_id=auth.uid() and m.role='coach' and m.status='active') then
    raise exception 'Active Academy Coach required';
  end if;
  if p_request_type='additional' and exists(
    select 1 from public.academy_coach_seats s
    where s.academy_id=p_academy_id and s.coach_user_id=auth.uid() and s.status='active'
  ) then raise exception 'This Coach already has an active Academy seat'; end if;
  if p_request_type='remove' and not exists(
    select 1 from public.academy_coach_seats s
    where s.academy_id=p_academy_id and s.coach_user_id=auth.uid() and s.status='active'
  ) then raise exception 'There is no active Academy seat to remove'; end if;
  if exists(select 1 from public.academy_seat_requests r where r.academy_id=p_academy_id and r.coach_user_id=auth.uid() and r.status in ('pending','payment_pending')) then
    raise exception 'A seat request is already open';
  end if;
  insert into public.academy_seat_requests(academy_id,coach_user_id,request_type)
  values(p_academy_id,auth.uid(),p_request_type) returning id into v_id;
  return v_id;
end;
$function$;
revoke all on function public.academy_request_coach_seat(uuid,text) from public,anon;
grant execute on function public.academy_request_coach_seat(uuid,text) to authenticated;

create or replace function public.academy_review_coach_seat_request(p_request_id uuid,p_approve boolean)
returns text language plpgsql security definer set search_path=''
as $function$
declare v public.academy_seat_requests%rowtype; v_included integer;
begin
  select * into v from public.academy_seat_requests where id=p_request_id for update;
  if not found or not private.user_has_academy_permission(v.academy_id,'seats.manage') then
    raise exception 'Academy seat-management permission required';
  end if;
  if v.status<>'pending' then raise exception 'Seat request has already been processed'; end if;
  if not p_approve then
    update public.academy_seat_requests set status='rejected',decided_by=auth.uid(),decided_at=now(),updated_at=now() where id=v.id;
    return 'rejected';
  end if;
  if v.request_type='remove' then
    if exists(select 1 from public.coach_athlete_links
      where academy_id=v.academy_id and coach_user_id=v.coach_user_id and status='active')
      or exists(select 1 from public.training_groups
      where coach_user_id=v.coach_user_id and active=true) then
      raise exception 'Reassign active athletes and training groups before removing this Coach seat';
    end if;
    update public.academy_coach_seats set status='canceled',deactivated_at=now(),updated_at=now()
      where academy_id=v.academy_id and coach_user_id=v.coach_user_id and status='active';
    update public.academy_memberships set status='suspended',updated_at=now()
      where academy_id=v.academy_id and user_id=v.coach_user_id and role='coach' and status='active';
    update public.academy_seat_requests set status='cancelled',decided_by=auth.uid(),decided_at=now(),updated_at=now() where id=v.id;
    return 'cancelled';
  end if;
  select count(*) into v_included from public.academy_coach_seats
    where academy_id=v.academy_id and seat_type='included' and status='active';
  if v_included<2 then
    insert into public.academy_coach_seats(academy_id,coach_user_id,seat_type,activation_fee,monthly_fee,status)
    values(v.academy_id,v.coach_user_id,'included',0,0,'active')
    on conflict(academy_id,coach_user_id) do update set status='active',updated_at=now(),deactivated_at=null;
    update public.academy_seat_requests set status='active',decided_by=auth.uid(),decided_at=now(),updated_at=now() where id=v.id;
    return 'active';
  end if;
  update public.academy_seat_requests set status='payment_pending',decided_by=auth.uid(),decided_at=now(),updated_at=now() where id=v.id;
  return 'payment_pending';
end;
$function$;
revoke all on function public.academy_review_coach_seat_request(uuid,boolean) from public,anon;
grant execute on function public.academy_review_coach_seat_request(uuid,boolean) to authenticated;

-- 8. Per-user Academy notification preferences.
create table if not exists public.academy_notification_preferences (
  academy_id uuid not null references public.academies(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  announcements boolean not null default true,
  fees boolean not null default true,
  transfers boolean not null default true,
  seat_updates boolean not null default true,
  reports boolean not null default true,
  staff_updates boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key(academy_id,user_id)
);

-- Central in-app alert fan-out. Each event checks Academy membership, the
-- per-Academy preference and AthleteN's existing Coach/Academy notification toggle.
create or replace function private.enqueue_academy_notification(
  p_academy_id uuid,p_user_id uuid,p_title text,p_body text,p_category text
) returns void language plpgsql security definer set search_path=''
as $function$
declare v_category_enabled boolean; v_global_enabled boolean;
begin
  if p_academy_id is null or p_user_id is null or not exists(
    select 1 from public.academy_memberships m
    where m.academy_id=p_academy_id and m.user_id=p_user_id and m.status='active'
  ) then return; end if;
  select
    case p_category
      when 'fees' then coalesce(ap.fees,true)
      when 'transfers' then coalesce(ap.transfers,true)
      when 'seat_updates' then coalesce(ap.seat_updates,true)
      when 'reports' then coalesce(ap.reports,true)
      when 'staff_updates' then coalesce(ap.staff_updates,true)
      when 'announcements' then coalesce(ap.announcements,true)
      else true
    end,
    coalesce(np.coach_academy,true)
  into v_category_enabled,v_global_enabled
  from (select 1) seed
  left join public.academy_notification_preferences ap
    on ap.academy_id=p_academy_id and ap.user_id=p_user_id
  left join public.notification_preferences np on np.user_id=p_user_id;
  if coalesce(v_category_enabled,true) and coalesce(v_global_enabled,true) then
    insert into public.notifications(user_id,title,body,notification_type,action_route,created_at,updated_at)
    values(p_user_id,left(coalesce(p_title,'Academy update'),120),left(coalesce(p_body,''),240),
      'coach_academy','/notifications',now(),now());
  end if;
end;
$function$;
revoke all on function private.enqueue_academy_notification(uuid,uuid,text,text,text) from public,anon,authenticated;

create or replace function public.academy_management_notify_event()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare
  v_row jsonb;
  v_old jsonb;
  v_academy uuid;
  v_status text;
  v_old_status text;
  v_user uuid;
  v_invoice public.academy_fee_invoices%rowtype;
  v_payment_total numeric(12,2);
  r record;
begin
  if tg_op='DELETE' then v_row:=to_jsonb(old); else v_row:=to_jsonb(new); end if;
  v_academy:=nullif(v_row->>'academy_id','')::uuid;

  if tg_table_name='academy_fee_invoices' and tg_op='INSERT' then
    perform private.enqueue_academy_notification(v_academy,(v_row->>'athlete_user_id')::uuid,
      'New Academy fee invoice',coalesce(v_row->>'title','Academy fee')||' · ₹'||coalesce(v_row->>'amount','0')||
      case when v_row->>'due_date' is not null then ' · Due '||(v_row->>'due_date') else '' end,'fees');

  elsif tg_table_name='academy_fee_payments' and tg_op='INSERT' then
    select * into v_invoice from public.academy_fee_invoices where id=(v_row->>'invoice_id')::uuid;
    select coalesce(sum(amount),0) into v_payment_total from public.academy_fee_payments where invoice_id=v_invoice.id;
    perform private.enqueue_academy_notification(v_invoice.academy_id,v_invoice.athlete_user_id,
      'Academy fee payment recorded','Recorded ₹'||coalesce(v_row->>'amount','0')||' · Total received ₹'||v_payment_total,'fees');

  elsif tg_table_name='academy_athlete_transfer_requests' then
    v_status:=v_row->>'status';
    if tg_op='UPDATE' then v_old:=to_jsonb(old); v_old_status:=v_old->>'status'; end if;
    if tg_op='INSERT' or v_status is distinct from v_old_status then
      if v_status='pending_current_coach' then
        perform private.enqueue_academy_notification(v_academy,(v_row->>'from_coach_user_id')::uuid,
          'Athlete Coach transfer requested','An athlete requested a change of Coach. Review the transfer request.','transfers');
      elsif v_status='pending_target_coach' then
        perform private.enqueue_academy_notification(v_academy,(v_row->>'to_coach_user_id')::uuid,
          'Coach transfer awaiting acceptance','An athlete transfer has been released by the current Coach.','transfers');
      elsif v_status='pending_academy_review' then
        for r in select m.user_id from public.academy_memberships m
          where m.academy_id=v_academy and m.role='academy_admin' and m.status='active'
        loop
          perform private.enqueue_academy_notification(v_academy,r.user_id,
            'Athlete transfer needs Academy review','Both Coaches have reviewed the transfer. Academy review is next.','transfers');
        end loop;
        for r in select a.user_id from public.academy_staff_assignments a
          join public.academy_memberships m on m.academy_id=a.academy_id and m.user_id=a.user_id and m.status='active'
          where a.academy_id=v_academy and a.permissions @> array['transfers.review']::text[]
        loop
          perform private.enqueue_academy_notification(v_academy,r.user_id,
            'Athlete transfer needs Academy review','Both Coaches have reviewed the transfer. Academy review is next.','transfers');
        end loop;
      elsif v_status in ('approved','rejected','withdrawn') then
        perform private.enqueue_academy_notification(v_academy,(v_row->>'athlete_user_id')::uuid,
          'Athlete transfer updated','Your Coach transfer request is now '||replace(v_status,'_',' ')||'.','transfers');
        perform private.enqueue_academy_notification(v_academy,(v_row->>'from_coach_user_id')::uuid,
          'Athlete transfer updated','A Coach transfer request is now '||replace(v_status,'_',' ')||'.','transfers');
        perform private.enqueue_academy_notification(v_academy,(v_row->>'to_coach_user_id')::uuid,
          'Athlete transfer updated','A Coach transfer request is now '||replace(v_status,'_',' ')||'.','transfers');
      end if;
    end if;

  elsif tg_table_name='academy_seat_requests' then
    v_status:=v_row->>'status';
    if tg_op='UPDATE' then v_old:=to_jsonb(old); v_old_status:=v_old->>'status'; end if;
    if tg_op='INSERT' then
      for r in select m.user_id from public.academy_memberships m
        where m.academy_id=v_academy and m.role='academy_admin' and m.status='active'
      loop
        perform private.enqueue_academy_notification(v_academy,r.user_id,
          'Coach seat request','A Coach submitted a seat request for Academy review.','seat_updates');
      end loop;
    elsif v_status is distinct from v_old_status then
      perform private.enqueue_academy_notification(v_academy,(v_row->>'coach_user_id')::uuid,
        'Coach seat request updated','Your Coach seat request is now '||replace(v_status,'_',' ')||'.','seat_updates');
    end if;

  elsif tg_table_name='academy_staff_assignments' then
    v_user:=nullif(v_row->>'user_id','')::uuid;
    if v_user is not null then
      perform private.enqueue_academy_notification(v_academy,v_user,
        'Academy staff permissions updated','Your Academy staff permissions were changed. Review your current access.','staff_updates');
    end if;

  elsif tg_table_name='academy_report_exports' and tg_op='INSERT' then
    perform private.enqueue_academy_notification(v_academy,(v_row->>'exported_by')::uuid,
      'Academy report is ready','Your Academy '||coalesce(v_row->>'report_type','activity')||' report export is ready to share.','reports');
  end if;

  if tg_op='DELETE' then return old; else return new; end if;
end;
$function$;
revoke all on function public.academy_management_notify_event() from public,anon,authenticated;

drop trigger if exists academy_fee_invoice_notify on public.academy_fee_invoices;
create trigger academy_fee_invoice_notify after insert on public.academy_fee_invoices
for each row execute function public.academy_management_notify_event();
drop trigger if exists academy_fee_payment_notify on public.academy_fee_payments;
create trigger academy_fee_payment_notify after insert on public.academy_fee_payments
for each row execute function public.academy_management_notify_event();
drop trigger if exists academy_transfer_notify on public.academy_athlete_transfer_requests;
create trigger academy_transfer_notify after insert or update of status on public.academy_athlete_transfer_requests
for each row execute function public.academy_management_notify_event();
drop trigger if exists academy_seat_request_notify on public.academy_seat_requests;
create trigger academy_seat_request_notify after insert or update of status on public.academy_seat_requests
for each row execute function public.academy_management_notify_event();
drop trigger if exists academy_staff_assignment_notify on public.academy_staff_assignments;
create trigger academy_staff_assignment_notify after insert or update or delete on public.academy_staff_assignments
for each row execute function public.academy_management_notify_event();
drop trigger if exists academy_report_export_notify on public.academy_report_exports;
create trigger academy_report_export_notify after insert on public.academy_report_exports
for each row execute function public.academy_management_notify_event();

-- Apply the per-Academy announcement preference at fan-out time. Missing
-- preferences default to enabled; the account-wide coach_academy switch still
-- remains respected.
create or replace function public.academy_publish_announcement(
  p_academy_id uuid,p_title text,p_body text,p_audience text default 'all',p_group_id uuid default null
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
  if auth.uid() is null or not private.user_has_academy_permission(p_academy_id,'announcements.publish') then
    raise exception 'Academy announcement permission required';
  end if;
  if p_title is null or length(btrim(p_title)) not between 2 and 120
     or p_body is null or length(btrim(p_body)) not between 2 and 3000
     or p_audience not in ('all','athletes','coaches') then
    raise exception 'Invalid announcement content or audience';
  end if;
  if p_group_id is not null and not exists(
    select 1 from public.training_groups g
    join public.academy_memberships m on m.academy_id=p_academy_id and m.user_id=g.coach_user_id
    where g.id=p_group_id and m.role='coach' and m.status='active'
  ) then raise exception 'Group must belong to an active Academy Coach'; end if;
  insert into public.academy_announcements(academy_id,group_id,audience,title,body,created_by,published_at)
    values(p_academy_id,p_group_id,p_audience,btrim(p_title),btrim(p_body),auth.uid(),now())
    returning id into v_id;
  insert into public.notifications(user_id,title,body,notification_type,action_route,created_at,updated_at)
  select m.user_id,btrim(p_title),left(btrim(p_body),240),'announcement','/notifications',now(),now()
    from public.academy_memberships m
    left join public.notification_preferences np on np.user_id=m.user_id
    left join public.academy_notification_preferences anp on anp.academy_id=p_academy_id and anp.user_id=m.user_id
    where m.academy_id=p_academy_id and m.status='active'
      and coalesce(np.coach_academy,true)=true
      and coalesce(anp.announcements,true)=true
      and (p_audience='all' or (p_audience='athletes' and m.role='athlete') or (p_audience='coaches' and m.role='coach'))
      and (
        p_group_id is null
        or exists(select 1 from public.training_group_members gm where gm.group_id=p_group_id and gm.athlete_user_id=m.user_id and gm.status='active')
      );
  return v_id;
end;
$function$;
revoke all on function public.academy_publish_announcement(uuid,text,text,text,uuid) from public,anon;
grant execute on function public.academy_publish_announcement(uuid,text,text,text,uuid) to authenticated;

-- 9. Explicit Academy permissions and 10. append-only audit trail.
create table if not exists public.academy_audit_log (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  actor_user_id uuid references auth.users(id) on delete set null,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  changed_fields text[] not null default '{}',
  created_at timestamptz not null default now()
);
create index if not exists academy_audit_log_recent_idx on public.academy_audit_log(academy_id,created_at desc);

create or replace function public.academy_set_staff_assignment(
  p_academy_id uuid,p_user_id uuid,p_role_key text,p_permissions text[]
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid; v_allowed text[]:=array[
  'fees.manage','coaches.manage','attendance.manage','transfers.review',
  'announcements.publish','guardians.manage','reports.export','seats.manage',
  'members.manage','audit.read','notifications.manage'
]::text[];
begin
  if auth.uid() is null or not private.user_is_approved_academy_admin(p_academy_id) then
    raise exception 'Academy Admin permission required';
  end if;
  if p_role_key not in ('manager','operations','finance','communications')
     or p_permissions is null or not (p_permissions <@ v_allowed)
     or not exists(select 1 from public.academy_memberships m where m.academy_id=p_academy_id
       and m.user_id=p_user_id and m.role='coach' and m.status='active') then
    raise exception 'Only an active Academy Coach can be assigned a staff permission set';
  end if;
  insert into public.academy_staff_assignments(academy_id,user_id,role_key,permissions,assigned_by)
  values(p_academy_id,p_user_id,p_role_key,p_permissions,auth.uid())
  on conflict(academy_id,user_id) do update set role_key=excluded.role_key,permissions=excluded.permissions,assigned_by=excluded.assigned_by,updated_at=now()
  returning id into v_id;
  return v_id;
end;
$function$;
revoke all on function public.academy_set_staff_assignment(uuid,uuid,text,text[]) from public,anon;
grant execute on function public.academy_set_staff_assignment(uuid,uuid,text,text[]) to authenticated;

create or replace function public.academy_remove_staff_assignment(p_academy_id uuid,p_user_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $function$
begin
  if auth.uid() is null or not private.user_is_approved_academy_admin(p_academy_id) then raise exception 'Academy Admin permission required'; end if;
  delete from public.academy_staff_assignments where academy_id=p_academy_id and user_id=p_user_id;
  return found;
end;
$function$;
revoke all on function public.academy_remove_staff_assignment(uuid,uuid) from public,anon;
grant execute on function public.academy_remove_staff_assignment(uuid,uuid) to authenticated;

create or replace function public.academy_audit_sensitive_change()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_new jsonb; v_old jsonb; v_source jsonb; v_academy uuid; v_id uuid; v_fields text[];
begin
  if tg_op='DELETE' then v_source:=to_jsonb(old); else v_source:=to_jsonb(new); end if;
  v_academy:=nullif(v_source->>'academy_id','')::uuid;
  v_id:=nullif(v_source->>'id','')::uuid;
  if tg_op='INSERT' then
    select coalesce(array_agg(k),'{}'::text[]) into v_fields from jsonb_object_keys(v_source) k;
  elsif tg_op='DELETE' then
    select coalesce(array_agg(k),'{}'::text[]) into v_fields from jsonb_object_keys(to_jsonb(old)) k;
  else
    v_old:=to_jsonb(old); v_new:=to_jsonb(new);
    select coalesce(array_agg(n.key),'{}'::text[]) into v_fields
    from jsonb_each(v_new) n
    where n.value is distinct from v_old->n.key;
  end if;
  insert into public.academy_audit_log(academy_id,actor_user_id,action,entity_type,entity_id,changed_fields)
  values(v_academy,auth.uid(),lower(tg_op),tg_table_name,v_id,v_fields);
  if tg_op='DELETE' then return old; else return new; end if;
end;
$function$;
revoke all on function public.academy_audit_sensitive_change() from public,anon,authenticated;

do $triggers$
declare t text;
begin
  foreach t in array array[
    'academy_fee_invoices','academy_fee_payments','academy_coach_attendance',
    'academy_coach_availability','academy_athlete_transfer_requests',
    'academy_announcements','academy_guardian_links','academy_seat_requests',
    'academy_staff_assignments'
  ] loop
    execute format('drop trigger if exists academy_audit_%I on public.%I',t,t);
    execute format('create trigger academy_audit_%I after insert or update or delete on public.%I for each row execute function public.academy_audit_sensitive_change()',t,t);
  end loop;
end;
$triggers$;

-- Enable RLS and keep client access narrow. Writes to money, transfers, announcements,
-- guardian state, seat state and staff permissions go through validated RPCs.
alter table public.academy_staff_assignments enable row level security;
alter table public.academy_fee_invoices enable row level security;
alter table public.academy_fee_payments enable row level security;
alter table public.academy_coach_attendance enable row level security;
alter table public.academy_coach_availability enable row level security;
alter table public.academy_athlete_transfer_requests enable row level security;
alter table public.academy_announcements enable row level security;
alter table public.academy_guardian_links enable row level security;
alter table public.academy_report_exports enable row level security;
alter table public.academy_seat_requests enable row level security;
alter table public.academy_notification_preferences enable row level security;
alter table public.academy_audit_log enable row level security;

revoke all on public.academy_staff_assignments,public.academy_fee_invoices,public.academy_fee_payments,
  public.academy_coach_attendance,public.academy_coach_availability,
  public.academy_athlete_transfer_requests,public.academy_announcements,
  public.academy_guardian_links,public.academy_report_exports,public.academy_seat_requests,
  public.academy_notification_preferences,public.academy_audit_log from public,anon,authenticated;
grant select on public.academy_staff_assignments,public.academy_fee_invoices,public.academy_fee_payments,
  public.academy_coach_attendance,public.academy_coach_availability,
  public.academy_athlete_transfer_requests,public.academy_announcements,
  public.academy_guardian_links,public.academy_report_exports,public.academy_seat_requests,
  public.academy_notification_preferences,public.academy_audit_log to authenticated;
grant insert,update on public.academy_coach_attendance,public.academy_coach_availability,public.academy_notification_preferences to authenticated;

drop policy if exists academy_staff_assignments_read on public.academy_staff_assignments;
create policy academy_staff_assignments_read on public.academy_staff_assignments for select to authenticated
using (user_id=auth.uid() or private.user_is_approved_academy_admin(academy_id));
drop policy if exists academy_fee_invoices_read on public.academy_fee_invoices;
create policy academy_fee_invoices_read on public.academy_fee_invoices for select to authenticated
using (athlete_user_id=auth.uid() or private.user_has_academy_permission(academy_id,'fees.manage')
  or exists(select 1 from public.coach_athlete_links l where l.academy_id=academy_fee_invoices.academy_id and l.athlete_user_id=academy_fee_invoices.athlete_user_id and l.coach_user_id=auth.uid() and l.status='active'));
drop policy if exists academy_fee_payments_read on public.academy_fee_payments;
create policy academy_fee_payments_read on public.academy_fee_payments for select to authenticated
using (private.user_can_view_academy_invoice(invoice_id));
drop policy if exists academy_coach_attendance_read on public.academy_coach_attendance;
create policy academy_coach_attendance_read on public.academy_coach_attendance for select to authenticated
using (coach_user_id=auth.uid() or private.user_has_academy_permission(academy_id,'attendance.manage'));
drop policy if exists academy_coach_attendance_insert on public.academy_coach_attendance;
create policy academy_coach_attendance_insert on public.academy_coach_attendance for insert to authenticated
with check (
  recorded_by=auth.uid()
  and exists(select 1 from public.academy_memberships m where m.academy_id=academy_coach_attendance.academy_id and m.user_id=academy_coach_attendance.coach_user_id and m.role='coach' and m.status='active')
  and (
    (coach_user_id=auth.uid() and recorded_by=auth.uid())
    or private.user_has_academy_permission(academy_id,'attendance.manage')
  )
);
drop policy if exists academy_coach_attendance_update on public.academy_coach_attendance;
create policy academy_coach_attendance_update on public.academy_coach_attendance for update to authenticated
using (coach_user_id=auth.uid() or private.user_has_academy_permission(academy_id,'attendance.manage'))
with check (
  exists(select 1 from public.academy_memberships m where m.academy_id=academy_coach_attendance.academy_id and m.user_id=academy_coach_attendance.coach_user_id and m.role='coach' and m.status='active')
  and (coach_user_id=auth.uid() or private.user_has_academy_permission(academy_id,'attendance.manage'))
);
drop policy if exists academy_coach_availability_read on public.academy_coach_availability;
create policy academy_coach_availability_read on public.academy_coach_availability for select to authenticated
using (coach_user_id=auth.uid() or private.user_has_academy_permission(academy_id,'coaches.manage'));
drop policy if exists academy_coach_availability_write on public.academy_coach_availability;
create policy academy_coach_availability_write on public.academy_coach_availability for all to authenticated
using (
  (coach_user_id=auth.uid() and exists(select 1 from public.academy_memberships m where m.academy_id=academy_coach_availability.academy_id and m.user_id=auth.uid() and m.role='coach' and m.status='active'))
  or (private.user_has_academy_permission(academy_id,'coaches.manage') and exists(select 1 from public.academy_memberships m where m.academy_id=academy_coach_availability.academy_id and m.user_id=academy_coach_availability.coach_user_id and m.role='coach' and m.status='active'))
)
with check (
  exists(select 1 from public.academy_memberships m where m.academy_id=academy_coach_availability.academy_id and m.user_id=academy_coach_availability.coach_user_id and m.role='coach' and m.status='active')
  and (
    (coach_user_id=auth.uid() and exists(select 1 from public.academy_memberships m where m.academy_id=academy_coach_availability.academy_id and m.user_id=auth.uid() and m.role='coach' and m.status='active'))
    or private.user_has_academy_permission(academy_id,'coaches.manage')
  )
);
drop policy if exists academy_transfers_read on public.academy_athlete_transfer_requests;
create policy academy_transfers_read on public.academy_athlete_transfer_requests for select to authenticated
using (athlete_user_id=auth.uid() or from_coach_user_id=auth.uid() or to_coach_user_id=auth.uid()
  or private.user_has_academy_permission(academy_id,'transfers.review'));
drop policy if exists academy_announcements_read on public.academy_announcements;
create policy academy_announcements_read on public.academy_announcements for select to authenticated
using (
  private.user_is_approved_academy_admin(academy_id)
  or exists(
    select 1 from public.academy_memberships m
    where m.academy_id=academy_announcements.academy_id and m.user_id=auth.uid() and m.status='active'
      and (
        academy_announcements.audience='all'
        or (academy_announcements.audience='athletes' and m.role='athlete')
        or (academy_announcements.audience='coaches' and m.role='coach')
      )
      and (
        academy_announcements.group_id is null
        or (m.role='coach' and exists(select 1 from public.training_groups tg where tg.id=academy_announcements.group_id and tg.coach_user_id=auth.uid()))
        or (m.role='athlete' and exists(select 1 from public.training_group_members gm where gm.group_id=academy_announcements.group_id and gm.athlete_user_id=auth.uid() and gm.status='active'))
      )
  )
  or exists(
    select 1 from public.academy_guardian_links g
    where g.academy_id=academy_announcements.academy_id and g.guardian_user_id=auth.uid()
      and g.status='active' and 'announcements'=any(g.scopes)
      and academy_announcements.audience in ('all','athletes')
      and (
        academy_announcements.group_id is null
        or exists(select 1 from public.training_group_members gm where gm.group_id=academy_announcements.group_id and gm.athlete_user_id=g.athlete_user_id and gm.status='active')
      )
  )
);
drop policy if exists academy_guardian_links_read on public.academy_guardian_links;
create policy academy_guardian_links_read on public.academy_guardian_links for select to authenticated
using (guardian_user_id=auth.uid() or athlete_user_id=auth.uid() or private.user_has_academy_permission(academy_id,'guardians.manage'));
drop policy if exists academy_reports_read on public.academy_report_exports;
create policy academy_reports_read on public.academy_report_exports for select to authenticated
using (exported_by=auth.uid() or private.user_has_academy_permission(academy_id,'reports.export'));
drop policy if exists academy_seat_requests_read on public.academy_seat_requests;
create policy academy_seat_requests_read on public.academy_seat_requests for select to authenticated
using (coach_user_id=auth.uid() or private.user_has_academy_permission(academy_id,'seats.manage'));
drop policy if exists academy_notification_preferences_read on public.academy_notification_preferences;
create policy academy_notification_preferences_read on public.academy_notification_preferences for select to authenticated
using (user_id=auth.uid() or private.user_is_approved_academy_admin(academy_id));
drop policy if exists academy_notification_preferences_write on public.academy_notification_preferences;
create policy academy_notification_preferences_write on public.academy_notification_preferences for all to authenticated
using (user_id=auth.uid() and exists(
  select 1 from public.academy_memberships m where m.academy_id=academy_notification_preferences.academy_id and m.user_id=auth.uid() and m.status='active'
))
with check (user_id=auth.uid() and exists(
  select 1 from public.academy_memberships m where m.academy_id=academy_notification_preferences.academy_id and m.user_id=auth.uid() and m.status='active'
));
drop policy if exists academy_audit_log_read on public.academy_audit_log;
create policy academy_audit_log_read on public.academy_audit_log for select to authenticated
using (private.user_has_academy_permission(academy_id,'audit.read'));
grant insert,update on public.academy_coach_attendance,public.academy_coach_availability,public.academy_notification_preferences to authenticated;

-- There are intentionally no direct INSERT/UPDATE/DELETE policies for the audit log.

-- <<< supabase/migrations/20261124235000_academy_management_suite.sql


-- >>> supabase/migrations/20261125000000_platform_admin_control_centre.sql
-- AthleteN Platform Admin Control Centre.
-- Additive candidate migration: do not apply to production until migration
-- history is reconciled and the complete chain is replayed in isolated staging.

begin;

create table if not exists public.platform_admin_assignments (
  admin_user_id uuid primary key references auth.users(id) on delete cascade,
  permission_role text not null check (permission_role in ('support','verification','finance','operations')),
  assigned_by uuid references auth.users(id) on delete set null,
  assigned_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.platform_account_access_controls (
  user_id uuid primary key references auth.users(id) on delete cascade,
  status text not null check (status in ('active','restricted','suspended')),
  reason text not null check (char_length(btrim(reason)) between 5 and 500),
  expires_at timestamptz,
  changed_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint platform_account_access_expiry_check check (
    status <> 'restricted' or expires_at is not null
  )
);

create table if not exists public.platform_admin_audit_log (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid references auth.users(id) on delete set null,
  target_user_id uuid references auth.users(id) on delete set null,
  action text not null,
  reason text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists platform_admin_audit_log_recent_idx
  on public.platform_admin_audit_log(created_at desc);
create index if not exists platform_account_access_status_idx
  on public.platform_account_access_controls(status, updated_at desc);

alter table public.platform_admin_assignments enable row level security;
alter table public.platform_account_access_controls enable row level security;
alter table public.platform_admin_audit_log enable row level security;

revoke all on public.platform_admin_assignments,
  public.platform_account_access_controls,
  public.platform_admin_audit_log from public, anon, authenticated;

-- Existing Support Admin accounts receive the least-privilege Support scope.
insert into public.platform_admin_assignments(admin_user_id, permission_role, assigned_by)
select p.user_id, 'support', null
from public.profiles p
where p.role = 'support_admin'
on conflict (admin_user_id) do nothing;

create or replace function private.platform_admin_permissions_for(p_user_id uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_role text;
  v_scope text;
begin
  if p_user_id is null then return '{}'::text[]; end if;
  if exists (
    select 1 from public.platform_account_access_controls c
    where c.user_id=p_user_id
      and c.status in ('restricted','suspended')
      and (c.expires_at is null or c.expires_at>pg_catalog.now())
  ) then return '{}'::text[]; end if;

  select p.role into v_role
  from public.profiles p
  where p.user_id = p_user_id;

  if v_role = 'super_admin' then return array['*']::text[]; end if;
  if v_role not in ('admin','support_admin') then return '{}'::text[]; end if;

  select a.permission_role into v_scope
  from public.platform_admin_assignments a
  where a.admin_user_id = p_user_id;

  -- Existing full Admin accounts retain their current capabilities until a
  -- Super Admin explicitly assigns a narrower permission set.
  if v_scope is null and v_role = 'admin' then return array['*']::text[]; end if;
  if v_scope is null and v_role = 'support_admin' then v_scope := 'support'; end if;

  case v_scope
    when 'support' then
      return array['support.read','support.manage','message_reports.read','message_reports.manage','audit.read']::text[];
    when 'verification' then
      return array['verification.read','verification.review','verification.athlete.manage','audit.read']::text[];
    when 'finance' then
      return array['billing.read','payments.read','reports.read','audit.read']::text[];
    when 'operations' then
      return array['platform.read','analytics.read','flags.manage','announcements.manage',
        'account.manage','security.read','audit.read']::text[];
    else
      return '{}'::text[];
  end case;
end;
$function$;

create or replace function private.platform_admin_has_permission(p_permission text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select coalesce(
    '*' = any(private.platform_admin_permissions_for((select auth.uid())))
    or p_permission = any(private.platform_admin_permissions_for((select auth.uid()))),
    false
  );
$function$;

create or replace function private.platform_account_is_active()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select (select auth.uid()) is not null
    and not exists (
      select 1
      from public.platform_account_access_controls c
      where c.user_id = (select auth.uid())
        and c.status in ('restricted','suspended')
        and (c.expires_at is null or c.expires_at > pg_catalog.now())
    );
$function$;

revoke all on function private.platform_admin_permissions_for(uuid) from public, anon, authenticated;
revoke all on function private.platform_admin_has_permission(text) from public, anon;
revoke all on function private.platform_account_is_active() from public, anon;
grant execute on function private.platform_admin_has_permission(text) to authenticated;
grant execute on function private.platform_account_is_active() to authenticated;

create or replace function public.get_my_platform_admin_permissions()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_role text;
  v_scope text;
  v_permissions text[];
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  select p.role into v_role from public.profiles p where p.user_id = (select auth.uid());
  select a.permission_role into v_scope
  from public.platform_admin_assignments a where a.admin_user_id = (select auth.uid());
  v_permissions := private.platform_admin_permissions_for((select auth.uid()));
  return jsonb_build_object(
    'base_role', coalesce(v_role,''),
    'permission_role', coalesce(v_scope, case when v_role='admin' then 'full' when v_role='support_admin' then 'support' else 'none' end),
    'permissions', to_jsonb(v_permissions)
  );
end;
$function$;

create or replace function public.get_platform_admin_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  if not (
    private.platform_admin_has_permission('platform.read')
    or private.platform_admin_has_permission('analytics.read')
    or private.platform_admin_has_permission('billing.read')
    or private.platform_admin_has_permission('verification.read')
    or private.platform_admin_has_permission('support.read')
  ) then
    raise exception 'Platform overview permission required';
  end if;

  return jsonb_build_object(
    'users', case when private.platform_admin_has_permission('platform.read') or private.platform_admin_has_permission('analytics.read')
      then (select count(*) from public.profiles) else null end,
    'athletes', case when private.platform_admin_has_permission('platform.read') or private.platform_admin_has_permission('analytics.read')
      then (select count(*) from public.profiles where role='athlete') else null end,
    'coaches', case when private.platform_admin_has_permission('platform.read') or private.platform_admin_has_permission('analytics.read')
      then (select count(*) from public.profiles where role='coach') else null end,
    'academies', case when private.platform_admin_has_permission('platform.read') or private.platform_admin_has_permission('analytics.read')
      then (select count(*) from public.academies) else null end,
    'admins', case when private.platform_admin_has_permission('platform.roles.manage') or private.platform_admin_has_permission('analytics.read')
      then (select count(*) from public.profiles where role in ('support_admin','admin','super_admin')) else null end,
    'pending_student_verifications', case when private.platform_admin_has_permission('verification.read')
      then (select count(*) from public.student_verifications where status='pending') else null end,
    'active_subscriptions', case when private.platform_admin_has_permission('billing.read')
      then (select count(*) from public.subscriptions where status='active') else null end,
    'open_support_tickets', case when private.platform_admin_has_permission('support.read')
      then (select count(*) from public.support_tickets where status in ('open','pending')) else null end,
    'restricted_accounts', case when private.platform_admin_has_permission('account.manage') or private.platform_admin_has_permission('analytics.read')
      then (select count(*) from public.platform_account_access_controls where status in ('restricted','suspended') and (expires_at is null or expires_at > pg_catalog.now())) else null end,
    'verified_athletes', case when private.platform_admin_has_permission('verification.read')
      then (select count(*) from public.profiles where role='athlete' and verified_athlete=true) else null end,
    'verified_coaches', case when private.platform_admin_has_permission('verification.read')
      then (select count(*) from auth.users u join public.profiles p on p.user_id=u.id where p.role='coach' and u.email_confirmed_at is not null) else null end,
    'verified_academies', case when private.platform_admin_has_permission('verification.read')
      then (select count(*) from public.academies a where a.status='active' and a.setup_completed=true and a.contact_email_verified_at is not null) else null end
  );
end;
$function$;

create or replace function public.get_student_verification_queue()
returns table (
  id uuid,
  user_id uuid,
  full_name text,
  username text,
  document_type text,
  file_path text,
  status text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  if not private.platform_admin_has_permission('verification.read') then
    raise exception 'Verification review permission required';
  end if;
  return query
  select sv.id,sv.user_id,p.full_name,p.username,sv.document_type,sv.file_path,sv.status,sv.created_at
  from public.student_verifications sv
  join public.profiles p on p.user_id=sv.user_id and p.role='athlete'
  where sv.status='pending'
  order by sv.created_at asc
  limit 100;
end;
$function$;

create or replace function public.get_age_verification_admin_queue()
returns table (
  id uuid,
  user_id uuid,
  status text,
  approved_at timestamptz,
  rejected_at timestamptz,
  created_at timestamptz,
  updated_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null
     or not ('*' = any(private.platform_admin_permissions_for((select auth.uid())))) then
    raise exception 'Full platform administrator access required';
  end if;
  return query
  select av.id,av.user_id,av.status,av.approved_at,av.rejected_at,av.created_at,av.updated_at
  from public.age_verifications av
  order by av.created_at desc
  limit 100;
end;
$function$;

revoke all on function public.get_age_verification_admin_queue() from public, anon;
grant execute on function public.get_age_verification_admin_queue() to authenticated;

create or replace function public.search_platform_accounts(p_query text,p_limit integer default 20)
returns table (
  user_id uuid,
  full_name text,
  username text,
  role text,
  plan_id text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_query text;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  if not private.platform_admin_has_permission('account.manage') then
    raise exception 'Account management permission required';
  end if;
  v_query:=left(replace(replace(btrim(coalesce(p_query,'')),'%',''),'_',''),80);
  if char_length(v_query)<2 then raise exception 'Enter at least two search characters'; end if;
  return query
  select p.user_id,p.full_name,p.username,p.role,p.plan_id,p.created_at
  from public.profiles p
  where p.full_name ilike '%'||v_query||'%'
     or coalesce(p.username,'') ilike '%'||v_query||'%'
     or p.user_id::text like v_query||'%'
  order by p.created_at desc
  limit greatest(1,least(coalesce(p_limit,20),30));
end;
$function$;

create or replace function public.enforce_profile_entitlement_projection()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_plan text;
  v_role text;
  v_privileged_profile_mutation boolean;
begin
  v_privileged_profile_mutation :=
    coalesce(pg_catalog.current_setting('athleten.privileged_profile_mutation',true),'')='1';

  select ae.selected_plan_id into v_plan
  from public.account_entitlements ae
  where ae.user_id=new.user_id
  limit 1;

  if v_plan is not null and not v_privileged_profile_mutation then
    new.plan_id := v_plan;
    if coalesce(old.role::text,'athlete') not in ('support_admin','admin','super_admin') then
      v_role := case v_plan when 'champion' then 'coach' when 'academy' then 'academy_admin' else 'athlete' end;
      new.role := v_role;
    end if;
  end if;
  return new;
end;
$function$;

create or replace function public.enforce_profile_entitlement_security()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_privileged_profile_mutation boolean;
  v_athlete_verification_mutation boolean;
begin
  if (select auth.uid()) is null then
    return new;
  end if;

  v_privileged_profile_mutation :=
    coalesce(pg_catalog.current_setting('athleten.privileged_profile_mutation',true),'')='1';
  v_athlete_verification_mutation :=
    coalesce(pg_catalog.current_setting('athleten.platform_athlete_verification_mutation',true),'')='1';

  if tg_op='INSERT' and not (select private.is_super_admin()) then
    new.role := 'athlete';
    new.plan_id := 'free';
    new.verified_athlete := false;
    new.founder_badge := false;
  elsif tg_op='UPDATE' and not (select private.is_super_admin()) then
    if not v_privileged_profile_mutation then
      new.role := old.role;
      new.plan_id := old.plan_id;
    end if;
    if not v_athlete_verification_mutation then
      new.verified_athlete := old.verified_athlete;
    end if;
    new.founder_badge := old.founder_badge;
  end if;
  return new;
end;
$function$;

revoke all on function public.enforce_profile_entitlement_security() from public, anon, authenticated;
drop trigger if exists enforce_profile_entitlement_security on public.profiles;
create trigger enforce_profile_entitlement_security
before insert or update on public.profiles
for each row execute function public.enforce_profile_entitlement_security();

create or replace function public.search_athlete_verification_reviews(
  p_query text,
  p_limit integer default 20
)
returns table (
  user_id uuid,
  full_name text,
  username text,
  verified_athlete boolean,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_query text;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  if not private.platform_admin_has_permission('verification.read') then
    raise exception 'Athlete verification read permission required';
  end if;
  v_query:=left(replace(replace(btrim(coalesce(p_query,'')),'%',''),'_',''),80);
  if char_length(v_query)<2 then raise exception 'Enter at least two characters to search Athlete accounts'; end if;

  return query
  select p.user_id,p.full_name,p.username,p.verified_athlete,p.created_at
  from public.profiles p
  where p.role='athlete'
    and (p.full_name ilike '%'||v_query||'%'
      or coalesce(p.username,'') ilike '%'||v_query||'%'
      or p.user_id::text like v_query||'%')
  order by p.verified_athlete asc,p.created_at desc
  limit greatest(1,least(coalesce(p_limit,20),30));
end;
$function$;

-- Preserve the existing profile entitlement protection while allowing
-- only the reason-required verification RPC below to mutate verified_athlete.
create or replace function public.enforce_profile_entitlement_security()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if auth.uid() is null then return new; end if;

  if tg_op='INSERT' and not private.is_super_admin() then
    new.role:='athlete';
    new.plan_id:='free';
    new.verified_athlete:=false;
    new.founder_badge:=false;
  end if;

  if tg_op='UPDATE' and not private.is_super_admin() then
    new.role:=old.role;
    new.plan_id:=old.plan_id;
    if coalesce(current_setting('athleten.verified_athlete_mutation',true),'') <> '1' then
      new.verified_athlete:=old.verified_athlete;
    end if;
    new.founder_badge:=old.founder_badge;
  end if;
  return new;
end;
$function$;

revoke execute on function public.enforce_profile_entitlement_security() from public, anon, authenticated;

create or replace function public.admin_set_athlete_verified(
  p_user_id uuid,
  p_verified boolean,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_name text;
  v_old boolean;
begin
  if (select auth.uid()) is null
     or not private.platform_admin_has_permission('verification.athlete.manage') then
    raise exception 'Athlete verification management permission required';
  end if;
  if p_user_id is null or p_verified is null
     or p_reason is null
     or char_length(btrim(p_reason)) not between 5 and 500 then
    raise exception 'A verification decision and evidence-review reason (5–500 characters) are required';
  end if;
  select p.full_name,p.verified_athlete into v_name,v_old
  from public.profiles p
  where p.user_id=p_user_id and p.role='athlete'
  for update;
  if not found then raise exception 'Athlete account not found'; end if;

  perform pg_catalog.set_config('athleten.platform_athlete_verification_mutation','1',true);
  perform pg_catalog.set_config('athleten.verified_athlete_mutation','1',true);
  update public.profiles
    set verified_athlete=p_verified,updated_at=pg_catalog.now()
  where user_id=p_user_id and role='athlete';
  perform pg_catalog.set_config('athleten.verified_athlete_mutation','',true);
  perform pg_catalog.set_config('athleten.platform_athlete_verification_mutation','',true);

  insert into public.platform_admin_audit_log(actor_user_id,target_user_id,action,reason,metadata)
  values((select auth.uid()),p_user_id,
    case when p_verified then 'verification.athlete.verified' else 'verification.athlete.revoked' end,
    btrim(p_reason),
    jsonb_build_object('from',v_old,'to',p_verified,'athlete_name',v_name));

  insert into public.notifications(user_id,title,body,notification_type,created_at,updated_at)
  values(p_user_id,
    case when p_verified then 'Athlete profile verified' else 'Athlete verification updated' end,
    case when p_verified then 'AthleteN has verified your athlete profile.' else 'Your AthleteN athlete verification status was changed. Contact support for details.' end,
    'verification',pg_catalog.now(),pg_catalog.now());

  return jsonb_build_object('user_id',p_user_id,'verified_athlete',p_verified,'updated_at',pg_catalog.now());
end;
$function$;

create or replace function public.get_platform_admin_assignments()
returns table (
  admin_user_id uuid,
  full_name text,
  username text,
  base_role text,
  permission_role text,
  assigned_by uuid,
  updated_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  if not private.platform_admin_has_permission('platform.roles.manage') then
    raise exception 'Super Admin role-management permission required';
  end if;
  return query
  select p.user_id, p.full_name, p.username, p.role,
         a.permission_role, a.assigned_by, coalesce(a.updated_at,p.updated_at)
  from public.profiles p
  left join public.platform_admin_assignments a on a.admin_user_id=p.user_id
  where p.role in ('admin','support_admin','super_admin')
  order by case when p.role='super_admin' then 0 else 1 end, p.full_name;
end;
$function$;

drop function if exists public.admin_assign_platform_role(uuid,text);
create or replace function public.admin_assign_platform_role(
  p_admin_user_id uuid,
  p_permission_role text,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_base_role text;
begin
  if (select auth.uid()) is null
     or not private.platform_admin_has_permission('platform.roles.manage')
     or not exists(select 1 from public.profiles where user_id=(select auth.uid()) and role='super_admin') then
    raise exception 'Super Admin access required';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 5 and 500 then
    raise exception 'A permission-scope reason between 5 and 500 characters is required';
  end if;
  if p_admin_user_id is null or p_admin_user_id=(select auth.uid()) then
    raise exception 'Choose another administrator account';
  end if;
  select p.role into v_base_role from public.profiles p where p.user_id=p_admin_user_id for update;
  if v_base_role not in ('admin','support_admin') then
    raise exception 'Permission scopes can only be assigned to existing Admin or Support Admin accounts';
  end if;

  if p_permission_role is null or p_permission_role='full' then
    delete from public.platform_admin_assignments where admin_user_id=p_admin_user_id;
  elsif p_permission_role in ('support','verification','finance','operations') then
    insert into public.platform_admin_assignments(admin_user_id,permission_role,assigned_by)
    values(p_admin_user_id,p_permission_role,(select auth.uid()))
    on conflict(admin_user_id) do update
      set permission_role=excluded.permission_role,
          assigned_by=excluded.assigned_by,
          updated_at=pg_catalog.now();
  else
    raise exception 'Invalid platform permission scope';
  end if;

  insert into public.platform_admin_audit_log(actor_user_id,target_user_id,action,reason,metadata)
  values((select auth.uid()),p_admin_user_id,'admin.permission_scope_changed',
    btrim(p_reason),
    jsonb_build_object('permission_role',coalesce(p_permission_role,'full')));
end;
$function$;

create or replace function public.get_platform_admin_audit(p_limit integer default 30)
returns table (
  id uuid,
  actor_user_id uuid,
  target_user_id uuid,
  action text,
  reason text,
  metadata jsonb,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  if not private.platform_admin_has_permission('audit.read') then
    raise exception 'Audit read permission required';
  end if;
  return query
  select l.id,l.actor_user_id,l.target_user_id,l.action,l.reason,l.metadata,l.created_at
  from public.platform_admin_audit_log l
  order by l.created_at desc
  limit greatest(1,least(coalesce(p_limit,30),100));
end;
$function$;

create or replace function public.admin_review_student_verification(
  p_request_id uuid,
  p_status text,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request public.student_verifications;
begin
  if (select auth.uid()) is null
     or not private.platform_admin_has_permission('verification.review') then
    raise exception 'Student verification review permission required';
  end if;
  if p_status is null or p_status not in ('approved','rejected')
     or p_reason is null
     or char_length(btrim(p_reason)) not between 5 and 500 then
    raise exception 'Choose approve or reject and provide a reason of 5 to 500 characters';
  end if;

  select sv.* into v_request
  from public.student_verifications sv
  join public.profiles p on p.user_id=sv.user_id and p.role='athlete'
  where sv.id=p_request_id and sv.status='pending'
  for update of sv;

  if not found then raise exception 'Pending Athlete verification request not found'; end if;

  update public.student_verifications
    set status=p_status,
        reviewer_notes=btrim(p_reason),
        reviewed_by=(select auth.uid()),
        reviewed_at=pg_catalog.now(),
        updated_at=pg_catalog.now()
  where id=p_request_id;

  insert into public.platform_admin_audit_log(actor_user_id,target_user_id,action,reason,metadata)
  values((select auth.uid()),v_request.user_id,'verification.student.'||p_status,btrim(p_reason),
    jsonb_build_object('request_id',p_request_id,'document_type',v_request.document_type));

  insert into public.notifications(user_id,title,body,notification_type,created_at,updated_at)
  values(v_request.user_id,
    case when p_status='approved' then 'Student verification approved' else 'Student verification needs attention' end,
    case when p_status='approved' then 'Your Student proof was approved. You can continue to the Student plan checkout when available.'
         else 'Your Student proof was not approved. Review the feedback and submit updated proof.' end,
    'verification',pg_catalog.now(),pg_catalog.now());

  return jsonb_build_object('request_id',p_request_id,'status',p_status,'reviewed_at',pg_catalog.now());
end;
$function$;

create or replace function public.admin_set_platform_account_access(
  p_user_id uuid,
  p_status text,
  p_reason text,
  p_expires_at timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_target_role text;
begin
  if (select auth.uid()) is null
     or not private.platform_admin_has_permission('account.manage') then
    raise exception 'Account-access management permission required';
  end if;
  if p_user_id is null or p_user_id=(select auth.uid()) then
    raise exception 'Administrators cannot change their own access status';
  end if;
  if p_status is null or p_status not in ('active','restricted','suspended')
     or p_reason is null
     or char_length(btrim(p_reason)) not between 5 and 500 then
    raise exception 'Invalid access status or reason';
  end if;
  if p_expires_at is not null and p_expires_at<=pg_catalog.now() then
    raise exception 'An account-access expiry must be in the future';
  end if;
  if p_status='restricted' and p_expires_at is null then
    raise exception 'A temporary restriction must have an expiry';
  end if;
  if p_status<>'active' and p_expires_at is not null and p_expires_at<=pg_catalog.now() then
    raise exception 'An account restriction expiry must be in the future';
  end if;

  select p.role into v_target_role from public.profiles p where p.user_id=p_user_id for update;
  if v_target_role is null then raise exception 'Target account not found'; end if;
  if v_target_role='super_admin' then raise exception 'A Super Admin account cannot be restricted here'; end if;

  insert into public.platform_account_access_controls(user_id,status,reason,expires_at,changed_by)
  values(p_user_id,p_status,btrim(p_reason),case when p_status='active' then null else p_expires_at end,(select auth.uid()))
  on conflict(user_id) do update
    set status=excluded.status,
        reason=excluded.reason,
        expires_at=excluded.expires_at,
        changed_by=excluded.changed_by,
        updated_at=pg_catalog.now();

  insert into public.platform_admin_audit_log(actor_user_id,target_user_id,action,reason,metadata)
  values((select auth.uid()),p_user_id,'account.access.'||p_status,btrim(p_reason),
    jsonb_build_object('expires_at',case when p_status='active' then null else p_expires_at end));

  return jsonb_build_object('user_id',p_user_id,'status',p_status,'expires_at',case when p_status='active' then null else p_expires_at end);
end;
$function$;

create or replace function public.get_platform_account_access_controls()
returns table (
  user_id uuid,
  full_name text,
  username text,
  status text,
  reason text,
  expires_at timestamptz,
  changed_by uuid,
  updated_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  if not private.platform_admin_has_permission('account.manage') then
    raise exception 'Account-access management permission required';
  end if;
  return query
  select c.user_id,p.full_name,p.username,c.status,c.reason,c.expires_at,c.changed_by,c.updated_at
  from public.platform_account_access_controls c
  join public.profiles p on p.user_id=c.user_id
  order by c.updated_at desc
  limit 100;
end;
$function$;

create or replace function public.get_my_platform_account_access()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  return jsonb_build_object(
    'status',coalesce((select c.status from public.platform_account_access_controls c
       where c.user_id=(select auth.uid())
         and (c.expires_at is null or c.expires_at>pg_catalog.now())
       limit 1),'active'),
    'expires_at',(select c.expires_at from public.platform_account_access_controls c
       where c.user_id=(select auth.uid())
         and (c.expires_at is null or c.expires_at>pg_catalog.now())
       limit 1)
  );
end;
$function$;

-- Restrictive RLS layer: a restricted/suspended account retains its profile and
-- support channels but cannot use the core athlete, team, messaging or billing data.
do $policies$
declare
  t text;
  v_tables text[] := array[
    'training_sessions','training_plans','attendance_records','tournaments','matches',
    'medals','certificates','documents','weight_logs','calendar_events',
    'competition_checklists','injuries','goals','student_verifications',
    'tournament_scans','subscriptions','subscription_usage','account_entitlements',
    'payment_orders','payment_events','conversations','conversation_members',
    'messages','message_reports','user_blocks','athlete_badges','ai_usage_events',
    'academies','academy_memberships','coach_athlete_links','coach_approval_requests',
    'academy_fee_invoices','academy_fee_payments','academy_athlete_transfer_requests',
    'academy_guardian_links','academy_seat_requests','academy_staff_assignments',
    'academy_announcements','academy_report_exports'
  ];
begin
  foreach t in array v_tables loop
    if pg_catalog.to_regclass('public.'||t) is not null then
      execute pg_catalog.format('alter table public.%I enable row level security',t);
      execute pg_catalog.format('drop policy if exists platform_account_access_gate on public.%I',t);
      execute pg_catalog.format(
        'create policy platform_account_access_gate on public.%I as restrictive for all to authenticated using ((select private.platform_account_is_active()) or (select private.is_super_admin())) with check ((select private.platform_account_is_active()) or (select private.is_super_admin()))',
        t
      );
    end if;
  end loop;
end;
$policies$;

drop policy if exists platform_account_access_gate on storage.objects;
create policy platform_account_access_gate on storage.objects
as restrictive for all to authenticated
using ((select private.platform_account_is_active()) or (select private.is_super_admin()))
with check ((select private.platform_account_is_active()) or (select private.is_super_admin()));

create or replace function private.platform_admin_can_read_pending_verification_proof(p_path text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select (select auth.uid()) is not null
    and private.platform_admin_has_permission('verification.review')
    and exists (
      select 1
      from public.student_verifications sv
      join public.profiles p on p.user_id=sv.user_id and p.role='athlete'
      where sv.file_path=p_path
        and sv.status='pending'
    );
$function$;

revoke all on function private.platform_admin_can_read_pending_verification_proof(text) from public, anon;
grant execute on function private.platform_admin_can_read_pending_verification_proof(text) to authenticated;

-- Private proof files remain owner-only unless the caller has the dedicated
-- Student verification review permission.
drop policy if exists platform_verification_review_read on storage.objects;
create policy platform_verification_review_read
  on storage.objects for select to authenticated
  using (
    bucket_id='verification-proofs'
    and (select private.platform_admin_can_read_pending_verification_proof(name))
  );

create or replace function private.audit_platform_configuration_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_entity_id uuid;
  v_action text;
  v_metadata jsonb;
begin
  if tg_table_name='feature_flags' then
    if tg_op='DELETE' then
      v_entity_id:=old.id;
      v_action:='platform.feature_flag.deleted';
      v_metadata:=jsonb_build_object('flag_key',old.flag_key,'enabled',old.enabled);
    else
      v_entity_id:=new.id;
      v_action:=case when tg_op='INSERT' then 'platform.feature_flag.created' else 'platform.feature_flag.updated' end;
      v_metadata:=jsonb_build_object('flag_key',new.flag_key,'enabled',new.enabled,'audience',new.audience);
    end if;
  elsif tg_table_name='announcements' then
    if tg_op='DELETE' then
      v_entity_id:=old.id;
      v_action:='platform.announcement.deleted';
      v_metadata:=jsonb_build_object('title',old.title,'audience',old.audience);
    else
      v_entity_id:=new.id;
      v_action:=case when tg_op='INSERT' then 'platform.announcement.published' else 'platform.announcement.updated' end;
      v_metadata:=jsonb_build_object('title',new.title,'audience',new.audience,'published_at',new.published_at);
    end if;
  else
    return null;
  end if;

  insert into public.platform_admin_audit_log(actor_user_id,action,reason,metadata)
  values(v_actor,v_action,'Platform configuration changed through an authorised database write.',
    v_metadata||jsonb_build_object('entity_id',v_entity_id,'table',tg_table_name));

  if tg_op='DELETE' then return old; end if;
  return new;
end;
$function$;

drop trigger if exists platform_feature_flags_audit on public.feature_flags;
create trigger platform_feature_flags_audit
after insert or update or delete on public.feature_flags
for each row execute function private.audit_platform_configuration_change();

drop trigger if exists platform_announcements_audit on public.announcements;
create trigger platform_announcements_audit
after insert or update or delete on public.announcements
for each row execute function private.audit_platform_configuration_change();

revoke all on function private.audit_platform_configuration_change() from public, anon, authenticated;

create or replace function private.audit_platform_support_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid;
  v_row_id uuid;
  v_action text;
  v_fields jsonb;
begin
  if tg_op='UPDATE' and (select auth.uid()) is not null then
    if not private.platform_admin_has_permission('support.manage') then
      raise exception 'Support management permission required';
    end if;
    if tg_table_name='support_tickets' then
      if new.assigned_to is distinct from old.assigned_to
         and new.assigned_to is not null
         and new.assigned_to<>(select auth.uid()) then
        raise exception 'Support Admins may assign tickets only to themselves';
      end if;
    end if;
  end if;

  if tg_table_name='support_tickets' then
    if tg_op='DELETE' then
      v_user_id:=old.user_id; v_row_id:=old.id; v_action:='support.ticket.deleted';
      v_fields:=jsonb_build_object('status',old.status,'priority',old.priority,'assigned_to',old.assigned_to);
    elsif tg_op='INSERT' then
      v_user_id:=new.user_id; v_row_id:=new.id; v_action:='support.ticket.created';
      v_fields:=jsonb_build_object('status',new.status,'priority',new.priority,'assigned_to',new.assigned_to);
    else
      v_user_id:=new.user_id; v_row_id:=new.id; v_action:='support.ticket.updated';
      v_fields:=jsonb_build_object('status',new.status,'priority',new.priority,'assigned_to',new.assigned_to);
    end if;
  elsif tg_table_name='feedback_items' then
    if tg_op='DELETE' then
      v_user_id:=old.user_id; v_row_id:=old.id; v_action:='support.feedback.deleted';
      v_fields:=jsonb_build_object('status',old.status,'priority',old.priority);
    elsif tg_op='INSERT' then
      v_user_id:=new.user_id; v_row_id:=new.id; v_action:='support.feedback.created';
      v_fields:=jsonb_build_object('status',new.status,'priority',new.priority);
    else
      v_user_id:=new.user_id; v_row_id:=new.id; v_action:='support.feedback.updated';
      v_fields:=jsonb_build_object('status',new.status,'priority',new.priority);
    end if;
  else
    return null;
  end if;

  insert into public.platform_admin_audit_log(actor_user_id,target_user_id,action,reason,metadata)
  values((select auth.uid()),v_user_id,v_action,
    'Support record changed through the authenticated support workflow.',
    v_fields||jsonb_build_object('record_id',v_row_id,'table',tg_table_name));

  if tg_op='DELETE' then return old; end if;
  return new;
end;
$function$;

drop trigger if exists platform_support_ticket_audit on public.support_tickets;
create trigger platform_support_ticket_audit
after insert or update or delete on public.support_tickets
for each row execute function private.audit_platform_support_change();

drop trigger if exists platform_feedback_audit on public.feedback_items;
create trigger platform_feedback_audit
after insert or update or delete on public.feedback_items
for each row execute function private.audit_platform_support_change();

revoke all on function private.audit_platform_support_change() from public, anon, authenticated;

-- Scoped administrators are restricted at the database boundary. Regular users
-- retain their existing owner/team RLS paths; full Admin/Super Admin retains
-- existing platform-wide capabilities. Sensitive mutation remains RPC-only.
create or replace function private.platform_admin_resource_allowed(p_table text,p_action text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_permissions text[];
  v_full_access boolean;
begin
  if not private.is_platform_admin() then return true; end if;
  v_permissions := private.platform_admin_permissions_for((select auth.uid()));
  v_full_access := '*' = any(v_permissions);

  -- These records are append-only or provider/consent-controlled even for
  -- Super Admin. Dedicated audited RPCs are the only mutation path.
  if p_table='student_verifications' then
    return false;
  elsif p_table='age_verifications' then
    return false;
  elsif p_table in ('support_tickets','feedback_items') then
    return (p_action='select' and (v_full_access or private.platform_admin_has_permission('support.read')))
      or (p_action='update' and (v_full_access or private.platform_admin_has_permission('support.manage')));
  elsif p_table in ('subscriptions','subscription_usage','account_entitlements','payment_orders','payment_events') then
    return p_action='select' and (v_full_access or private.platform_admin_has_permission('billing.read'));
  elsif p_table='ai_usage_events' then
    return p_action='select' and (v_full_access or private.platform_admin_has_permission('analytics.read') or private.platform_admin_has_permission('platform.read'));
  elsif p_table='audit_logs' then
    return p_action='select' and (v_full_access or private.platform_admin_has_permission('audit.read'));
  end if;

  if v_full_access then return true; end if;

  case p_table
    when 'message_reports' then
      return (p_action='select' and private.platform_admin_has_permission('message_reports.read'))
        or (p_action='update' and private.platform_admin_has_permission('message_reports.manage'));
    when 'feature_flags' then
      return p_action in ('select','update') and private.platform_admin_has_permission('flags.manage');
    when 'announcements' then
      return p_action in ('select','insert','update') and private.platform_admin_has_permission('announcements.manage');
    when 'roadmap_items','roadmap_votes','reserved_usernames' then
      return p_action='select' and private.platform_admin_has_permission('platform.read');
    else
      return false;
  end case;
end;
$function$;
revoke all on function private.platform_admin_resource_allowed(text,text) from public, anon;
grant execute on function private.platform_admin_resource_allowed(text,text) to authenticated;

do $scope_policies$
declare
  t text;
  v_tables text[] := array[
    'profiles','academies','academy_memberships','academy_coach_seats','coach_athlete_links','coach_approval_requests',
    'training_sessions','training_plans','attendance_records','tournaments','matches','medals','certificates',
    'documents','weight_logs','calendar_events','competition_checklists','injuries','goals',
    'student_verifications','age_verifications','feedback_items','roadmap_items','roadmap_votes','tournament_scans',
    'referrals','athlete_badges','ai_usage_events','subscriptions','subscription_usage','account_entitlements',
    'payment_orders','payment_events','support_tickets','conversations','conversation_members','messages',
    'message_reports','user_blocks','notifications','announcements','feature_flags','reserved_usernames','audit_logs',
    'academy_fee_invoices','academy_fee_payments','academy_coach_attendance','academy_coach_availability',
    'academy_athlete_transfer_requests','academy_announcements','academy_guardian_links','academy_report_exports',
    'academy_seat_requests','academy_staff_assignments','academy_notification_preferences'
  ];
begin
  foreach t in array v_tables loop
    if pg_catalog.to_regclass('public.'||t) is not null then
      execute pg_catalog.format('alter table public.%I enable row level security',t);
      execute pg_catalog.format('drop policy if exists platform_admin_scope_select on public.%I',t);
      execute pg_catalog.format(
        'create policy platform_admin_scope_select on public.%I as restrictive for select to authenticated using (private.platform_admin_resource_allowed(%L,''select'')%s)',
        t,t,case when t in ('profiles','notifications','support_tickets','feedback_items') then ' or user_id=(select auth.uid())' else '' end
      );
      execute pg_catalog.format('drop policy if exists platform_admin_scope_insert on public.%I',t);
      execute pg_catalog.format(
        'create policy platform_admin_scope_insert on public.%I as restrictive for insert to authenticated with check (private.platform_admin_resource_allowed(%L,''insert'')%s)',
        t,t,case when t='profiles' then ' or user_id=(select auth.uid())' else '' end
      );
      execute pg_catalog.format('drop policy if exists platform_admin_scope_update on public.%I',t);
      execute pg_catalog.format(
        'create policy platform_admin_scope_update on public.%I as restrictive for update to authenticated using (private.platform_admin_resource_allowed(%L,''update'')%s) with check (private.platform_admin_resource_allowed(%L,''update'')%s)',
        t,t,case when t in ('profiles','notifications') then ' or user_id=(select auth.uid())' else '' end,
        t,case when t in ('profiles','notifications') then ' or user_id=(select auth.uid())' else '' end
      );
      execute pg_catalog.format('drop policy if exists platform_admin_scope_delete on public.%I',t);
      execute pg_catalog.format(
        'create policy platform_admin_scope_delete on public.%I as restrictive for delete to authenticated using (private.platform_admin_resource_allowed(%L,''delete''))',
        t,t
      );
    end if;
  end loop;
end;
$scope_policies$;

drop function if exists public.admin_set_user_role(uuid,text);
create or replace function public.admin_set_user_role(p_user_id uuid,p_role text,p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_old text;
  v_name text;
  v_target_profile_id uuid;
begin
  if (select auth.uid()) is null
     or not exists(select 1 from public.profiles where user_id=(select auth.uid()) and role='super_admin')
     or not private.platform_admin_has_permission('platform.roles.manage') then
    raise exception 'Super Admin role-management permission required';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 5 and 500 then
    raise exception 'A role-change reason between 5 and 500 characters is required';
  end if;
  if p_role is null or p_role not in ('athlete','coach','academy_admin','support_admin','admin','super_admin') then
    raise exception 'Invalid role';
  end if;
  if p_user_id is null then raise exception 'Target user is required'; end if;
  if p_user_id=(select auth.uid()) and p_role<>'super_admin' then
    raise exception 'Super Admin cannot demote itself';
  end if;

  select p.role,p.full_name,p.id
    into v_old,v_name,v_target_profile_id
  from public.profiles p
  where p.user_id=p_user_id
  for update;
  if v_old is null then raise exception 'User profile not found'; end if;

  perform pg_catalog.set_config('athleten.privileged_profile_mutation','1',true);
  update public.profiles set role=p_role,updated_at=pg_catalog.now() where user_id=p_user_id;
  perform pg_catalog.set_config('athleten.privileged_profile_mutation','',true);
  if p_role not in ('admin','support_admin') then
    delete from public.platform_admin_assignments where admin_user_id=p_user_id;
  end if;

  insert into public.audit_logs(actor_user_id,action,entity_table,entity_id,metadata)
  values((select auth.uid()),'user.role_change','profiles',v_target_profile_id,
    jsonb_build_object('target_user_id',p_user_id,'target_name',v_name,'from',v_old,'to',p_role,'reason',btrim(p_reason)));

  insert into public.platform_admin_audit_log(actor_user_id,target_user_id,action,reason,metadata)
  values((select auth.uid()),p_user_id,'user.role_change',btrim(p_reason),
    jsonb_build_object('from',v_old,'to',p_role));

  if p_role in ('support_admin','admin','super_admin') then
    insert into public.athlete_badges(user_id,badge_key,badge_label)
    values(p_user_id,'administrator','Administrator')
    on conflict(user_id,badge_key) do update
      set badge_label=excluded.badge_label;
  else
    delete from public.athlete_badges
    where user_id=p_user_id and badge_key='administrator';
  end if;
end;
$function$;

revoke all on function public.admin_set_user_role(uuid,text,text) from public, anon;
grant execute on function public.admin_set_user_role(uuid,text,text) to authenticated;

-- Support staff may update only operational fields. Ticket/feedback content and
-- ownership remain immutable through the staff-facing REST surface.
revoke update on public.support_tickets, public.feedback_items from public, anon, authenticated;
grant update (status,priority,assigned_to) on public.support_tickets to authenticated;
grant update (status,priority) on public.feedback_items to authenticated;

create or replace function private.touch_support_workspace_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  new.updated_at:=pg_catalog.now();
  return new;
end;
$function$;
revoke all on function private.touch_support_workspace_updated_at() from public, anon, authenticated;
drop trigger if exists support_tickets_touch_updated_at on public.support_tickets;
create trigger support_tickets_touch_updated_at
before update on public.support_tickets
for each row execute function private.touch_support_workspace_updated_at();
drop trigger if exists feedback_items_touch_updated_at on public.feedback_items;
create trigger feedback_items_touch_updated_at
before update on public.feedback_items
for each row execute function private.touch_support_workspace_updated_at();

-- Only the RPCs below can mutate role assignments, moderation state and reviews.
revoke all on function public.get_my_platform_admin_permissions() from public, anon;
revoke all on function public.get_platform_admin_overview() from public, anon;
revoke all on function public.get_platform_admin_assignments() from public, anon;
revoke all on function public.search_athlete_verification_reviews(text,integer) from public, anon;
revoke all on function public.admin_set_athlete_verified(uuid,boolean,text) from public, anon;
revoke all on function public.get_student_verification_queue() from public, anon;
revoke all on function public.search_platform_accounts(text,integer) from public, anon;
revoke all on function public.admin_assign_platform_role(uuid,text,text) from public, anon;
revoke all on function public.get_platform_admin_audit(integer) from public, anon;
revoke all on function public.admin_review_student_verification(uuid,text,text) from public, anon;
revoke all on function public.admin_set_platform_account_access(uuid,text,text,timestamptz) from public, anon;
revoke all on function public.get_platform_account_access_controls() from public, anon;
revoke all on function public.get_my_platform_account_access() from public, anon;

grant execute on function public.get_my_platform_admin_permissions() to authenticated;
grant execute on function public.get_platform_admin_overview() to authenticated;
grant execute on function public.get_platform_admin_assignments() to authenticated;
grant execute on function public.search_athlete_verification_reviews(text,integer) to authenticated;
grant execute on function public.admin_set_athlete_verified(uuid,boolean,text) to authenticated;
grant execute on function public.get_student_verification_queue() to authenticated;
grant execute on function public.search_platform_accounts(text,integer) to authenticated;
grant execute on function public.admin_assign_platform_role(uuid,text,text) to authenticated;
grant execute on function public.get_platform_admin_audit(integer) to authenticated;
grant execute on function public.admin_review_student_verification(uuid,text,text) to authenticated;
grant execute on function public.admin_set_platform_account_access(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.get_platform_account_access_controls() to authenticated;
grant execute on function public.get_my_platform_account_access() to authenticated;

commit;

-- <<< supabase/migrations/20261125000000_platform_admin_control_centre.sql


-- >>> supabase/migrations/20261125090000_enable_taekwondo_realtime_sync.sql
-- Keep shared athlete records in sync between Web and Mobile.
-- Realtime is only delivered for tables included in supabase_realtime.
do $$
declare
  t text;
begin
  foreach t in array array[
    'taekwondo_training_logs',
    'taekwondo_kyorugi_bouts',
    'taekwondo_poomsae_performances',
    'student_verifications',
    'subscription_usage',
    'athlete_seasons',
    'competition_journals',
    'fight_iq_entries',
    'technique_progress',
    'athlete_challenges',
    'personal_records',
    'athlete_milestones',
    'athlete_timeline_events'
  ] loop
    if to_regclass('public.' || t) is not null
      and not exists (
        select 1
        from pg_publication_tables
        where pubname = 'supabase_realtime'
          and schemaname = 'public'
          and tablename = t
      ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- <<< supabase/migrations/20261125090000_enable_taekwondo_realtime_sync.sql


-- >>> supabase/migrations/20261125100000_notification_system_reliability.sql
-- AthleteN notification system reliability and event coverage.
-- Candidate migration: reconcile the complete migration ledger and replay in isolated staging
-- before applying to production. No live production database is changed by this file.

-- Give attendance alerts a stable source record so clients can open the exact attendance entry.
ALTER TABLE public.notifications
  ADD COLUMN IF NOT EXISTS attendance_record_id uuid;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'notifications_attendance_record_id_fkey'
      AND conrelid = 'public.notifications'::regclass
  ) THEN
    ALTER TABLE public.notifications
      ADD CONSTRAINT notifications_attendance_record_id_fkey
      FOREIGN KEY (attendance_record_id)
      REFERENCES public.attendance_records(id)
      ON DELETE SET NULL;
  END IF;
END;
$$;

CREATE INDEX IF NOT EXISTS notifications_attendance_record_id_idx
  ON public.notifications(attendance_record_id)
  WHERE attendance_record_id IS NOT NULL;

ALTER TABLE public.notifications
  ADD COLUMN IF NOT EXISTS training_group_session_id uuid;

DO $training_group_session_fk$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'notifications_training_group_session_id_fkey'
      AND conrelid = 'public.notifications'::regclass
  ) THEN
    ALTER TABLE public.notifications
      ADD CONSTRAINT notifications_training_group_session_id_fkey
      FOREIGN KEY (training_group_session_id)
      REFERENCES public.training_group_sessions(id)
      ON DELETE SET NULL;
  END IF;
END;
$training_group_session_fk$;

CREATE INDEX IF NOT EXISTS notifications_training_group_session_id_idx
  ON public.notifications(training_group_session_id)
  WHERE training_group_session_id IS NOT NULL;

-- Keep the notification linked to the precise attendance change.
CREATE OR REPLACE FUNCTION public.athleten_notify_attendance_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_status text;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;

  v_status := coalesce(nullif(btrim(NEW.status), ''), 'updated');

  INSERT INTO public.notifications (
    user_id,
    title,
    body,
    notification_type,
    action_route,
    attendance_record_id,
    created_at,
    updated_at
  )
  VALUES (
    NEW.user_id,
    'Training attendance updated',
    'Your coach marked your attendance: ' || replace(v_status, '_', ' ') || '.',
    'training',
    '/attendance',
    NEW.id,
    now(),
    now()
  );

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.athleten_notify_attendance_change()
  FROM PUBLIC, anon, authenticated;

-- Training cancellation already creates a training-category alert. Do not create a
-- second message-category alert for the companion group-chat announcement.
CREATE OR REPLACE FUNCTION public.create_message_delivery_records()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  INSERT INTO public.message_receipts(message_id, user_id)
  SELECT NEW.id, cm.user_id
  FROM public.conversation_members cm
  WHERE cm.conversation_id = NEW.conversation_id
    AND cm.user_id <> NEW.sender_id
  ON CONFLICT (message_id, user_id) DO NOTHING;

  IF coalesce(NEW.message_type, '') <> 'training_schedule' THEN
    INSERT INTO public.notifications(
      user_id, title, body, notification_type, action_route, message_id
    )
    SELECT
      cm.user_id,
      'New message',
      CASE
        WHEN nullif(btrim(NEW.body), '') IS NOT NULL
          THEN 'Open AthleteN to view your new message.'
        ELSE 'You received an attachment in AthleteN.'
      END,
      'message',
      '/messages',
      NEW.id
    FROM public.conversation_members cm
    LEFT JOIN public.notification_preferences np ON np.user_id = cm.user_id
    WHERE cm.conversation_id = NEW.conversation_id
      AND cm.user_id <> NEW.sender_id
      AND coalesce(np.messages, true) = true;
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_message_delivery_records()
  FROM PUBLIC, anon, authenticated;

-- Achievement notifications are generated from server-assigned badge records only.
CREATE OR REPLACE FUNCTION public.notify_athlete_badge_awarded()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route
  )
  VALUES (
    NEW.user_id,
    'Achievement unlocked',
    'You earned the ' || coalesce(nullif(btrim(NEW.badge_label), ''), 'AthleteN') || ' badge.',
    'achievement',
    '/badges'
  );
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.notify_athlete_badge_awarded()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS athlete_badge_notification ON public.athlete_badges;
CREATE TRIGGER athlete_badge_notification
  AFTER INSERT ON public.athlete_badges
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_athlete_badge_awarded();

-- Student verification decisions are private system notifications to the submitting athlete.
CREATE OR REPLACE FUNCTION public.notify_student_verification_decision()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_title text;
  v_body text;
BEGIN
  IF NEW.status NOT IN ('approved', 'rejected') THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;

  IF NEW.status = 'approved' THEN
    v_title := 'Student verification approved';
    v_body := 'Your student verification was approved. Student-plan eligibility is now available.';
  ELSE
    v_title := 'Student verification needs attention';
    v_body := 'Your student verification was not approved. Review the verification page for next steps.';
  END IF;

  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route
  )
  VALUES (NEW.user_id, v_title, v_body, 'system', '/plans');

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.notify_student_verification_decision()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS student_verification_notification ON public.student_verifications;
CREATE TRIGGER student_verification_notification
  AFTER INSERT OR UPDATE OF status ON public.student_verifications
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_student_verification_decision();

-- Notify both sides after a Coach–athlete connection becomes active.
CREATE OR REPLACE FUNCTION public.notify_coach_athlete_link_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF NEW.status <> 'active' THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND OLD.status = 'active' THEN
    RETURN NEW;
  END IF;
  IF NEW.coach_user_id = NEW.athlete_user_id THEN
    RETURN NEW;
  END IF;

  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route
  )
  VALUES (
    NEW.athlete_user_id,
    'Coach connection active',
    'Your Coach connection is now active in AthleteN.',
    'coach_academy',
    '/team'
  );

  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route
  )
  VALUES (
    NEW.coach_user_id,
    'Athlete connection active',
    'An athlete connection is now active in your Coach workspace.',
    'coach_academy',
    '/coach-athletes'
  );

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.notify_coach_athlete_link_change()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS coach_athlete_link_notification ON public.coach_athlete_links;
CREATE TRIGGER coach_athlete_link_notification
  AFTER INSERT OR UPDATE OF status ON public.coach_athlete_links
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_coach_athlete_link_change();

-- Notify an invited or newly activated Academy member once per status transition.
CREATE OR REPLACE FUNCTION public.notify_academy_membership_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_academy_name text;
  v_title text;
  v_body text;
BEGIN
  IF NEW.status NOT IN ('invited', 'active') THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;

  SELECT a.name
  INTO v_academy_name
  FROM public.academies a
  WHERE a.id = NEW.academy_id;

  IF NEW.status = 'invited' THEN
    v_title := 'Academy invitation';
    v_body := 'You have been invited to join ' || coalesce(nullif(btrim(v_academy_name), ''), 'an AthleteN academy') || '.';
  ELSE
    v_title := 'Academy membership active';
    v_body := 'Your membership in ' || coalesce(nullif(btrim(v_academy_name), ''), 'your AthleteN academy') || ' is now active.';
  END IF;

  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route
  )
  VALUES (NEW.user_id, v_title, v_body, 'academy', '/academy');

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.notify_academy_membership_change()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS academy_membership_notification ON public.academy_memberships;
CREATE TRIGGER academy_membership_notification
  AFTER INSERT OR UPDATE OF status ON public.academy_memberships
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_academy_membership_change();

-- Only announce actual plan/status changes; unchanged webhook retries remain quiet.
CREATE OR REPLACE FUNCTION public.notify_subscription_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_plan text;
  v_title text;
  v_body text;
BEGIN
  IF coalesce(NEW.plan_id, 'free') = 'free' THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE'
     AND NEW.plan_id IS NOT DISTINCT FROM OLD.plan_id
     AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;

  v_plan := initcap(replace(coalesce(NEW.plan_id, 'AthleteN'), '_', ' '));
  v_title := CASE
    WHEN NEW.status = 'past_due' THEN 'Subscription payment needs attention'
    WHEN NEW.status IN ('cancelled', 'canceled') THEN 'Subscription cancelled'
    ELSE 'Subscription updated'
  END;
  v_body := 'Your ' || v_plan || ' subscription status is ' || replace(coalesce(NEW.status, 'updated'), '_', ' ') || '.';

  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route
  )
  VALUES (NEW.user_id, v_title, v_body, 'system', '/plans');

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.notify_subscription_change()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS subscription_notification ON public.subscriptions;
CREATE TRIGGER subscription_notification
  AFTER INSERT OR UPDATE OF plan_id, status ON public.subscriptions
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_subscription_change();

-- Improve delivery state: distinguish permanent failures and bounded, retryable send errors.
ALTER TABLE public.push_delivery_attempts
  ADD COLUMN IF NOT EXISTS send_attempt_count integer NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS next_attempt_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS last_attempt_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS last_http_status integer;

ALTER TABLE public.push_delivery_attempts
  DROP CONSTRAINT IF EXISTS push_delivery_attempts_delivery_status_check;

ALTER TABLE public.push_delivery_attempts
  ADD CONSTRAINT push_delivery_attempts_delivery_status_check
  CHECK (delivery_status IN (
    'queued',
    'enqueue_error',
    'request_error',
    'ticket_error',
    'ticketed',
    'handed_off',
    'receipt_error',
    'receipt_unavailable',
    'failed'
  ));

ALTER TABLE public.push_delivery_attempts
  DROP CONSTRAINT IF EXISTS push_delivery_attempts_send_attempt_count_check;

ALTER TABLE public.push_delivery_attempts
  ADD CONSTRAINT push_delivery_attempts_send_attempt_count_check
  CHECK (send_attempt_count BETWEEN 1 AND 5);

CREATE INDEX IF NOT EXISTS push_delivery_attempts_retry_idx
  ON public.push_delivery_attempts(next_attempt_at, created_at)
  WHERE delivery_status IN ('enqueue_error', 'request_error');

CREATE TABLE IF NOT EXISTS public.push_receipt_poll_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  pg_net_request_id bigint NOT NULL UNIQUE,
  ticket_ids text[] NOT NULL,
  poll_status text NOT NULL DEFAULT 'queued'
    CHECK (poll_status IN ('queued', 'processed', 'failed')),
  error_message text,
  created_at timestamptz NOT NULL DEFAULT now(),
  processed_at timestamptz
);

ALTER TABLE public.push_receipt_poll_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.push_receipt_poll_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.push_receipt_poll_requests TO service_role;

-- One push request is one token, so Expo may return data as either a single object
-- or a one-element array. Handle both forms.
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
  v_data jsonb;
  v_ticket jsonb;
  v_error_code text;
  v_error_message text;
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
        OR p.last_attempt_at < now() - interval '15 minutes'
      )
    ORDER BY p.last_attempt_at
    LIMIT v_limit
    FOR UPDATE OF p SKIP LOCKED
  LOOP
    IF v_attempt.status_code IS NULL AND v_attempt.error_msg IS NULL THEN
      UPDATE public.push_delivery_attempts
      SET delivery_status = CASE WHEN send_attempt_count >= 5 THEN 'failed' ELSE 'request_error' END,
          ticket_error_message = 'No pg_net response was available within 15 minutes',
          next_attempt_at = now() + interval '1 minute',
          updated_at = now()
      WHERE id = v_attempt.id;
      v_processed := v_processed + 1;
      CONTINUE;
    END IF;

    IF v_attempt.error_msg IS NOT NULL
       OR v_attempt.status_code = 429
       OR v_attempt.status_code >= 500 THEN
      UPDATE public.push_delivery_attempts
      SET delivery_status = CASE WHEN send_attempt_count >= 5 THEN 'failed' ELSE 'request_error' END,
          last_http_status = v_attempt.status_code,
          ticket_error_message = left(coalesce(v_attempt.error_msg, 'Expo push service temporarily unavailable'), 500),
          next_attempt_at = now() + interval '1 minute',
          updated_at = now()
      WHERE id = v_attempt.id;
      v_processed := v_processed + 1;
      CONTINUE;
    END IF;

    IF v_attempt.status_code IS NULL
       OR v_attempt.status_code < 200
       OR v_attempt.status_code >= 300 THEN
      UPDATE public.push_delivery_attempts
      SET delivery_status = 'ticket_error',
          last_http_status = v_attempt.status_code,
          ticket_status = 'error',
          ticket_error_message = left(coalesce(v_attempt.error_msg, 'Expo rejected the push request'), 500),
          updated_at = now()
      WHERE id = v_attempt.id;
      v_processed := v_processed + 1;
      CONTINUE;
    END IF;

    BEGIN
      v_response := coalesce(v_attempt.content, '{}')::jsonb;
      v_data := v_response->'data';
      IF jsonb_typeof(v_data) = 'array' THEN
        v_ticket := v_data->0;
      ELSIF jsonb_typeof(v_data) = 'object' THEN
        v_ticket := v_data;
      ELSE
        v_ticket := NULL;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      v_ticket := NULL;
      v_response := '{}'::jsonb;
    END;

    IF coalesce(v_ticket->>'status', '') = 'ok'
       AND nullif(v_ticket->>'id', '') IS NOT NULL THEN
      UPDATE public.push_delivery_attempts
      SET delivery_status = 'ticketed',
          last_http_status = v_attempt.status_code,
          ticket_status = 'ok',
          expo_ticket_id = v_ticket->>'id',
          ticket_received_at = now(),
          ticket_error_code = NULL,
          ticket_error_message = NULL,
          updated_at = now()
      WHERE id = v_attempt.id;
    ELSE
      v_error_code := coalesce(
        nullif(v_ticket->'details'->>'error', ''),
        nullif(v_response->'errors'->0->>'code', '')
      );
      v_error_message := coalesce(
        nullif(v_ticket->>'message', ''),
        nullif(v_response->'errors'->0->>'message', ''),
        'Expo rejected the push ticket'
      );

      UPDATE public.push_delivery_attempts
      SET delivery_status = CASE
            WHEN v_error_code IN ('TOO_MANY_REQUESTS', 'SERVER_ERROR')
                 AND send_attempt_count < 5 THEN 'request_error'
            WHEN v_error_code IN ('TOO_MANY_REQUESTS', 'SERVER_ERROR') THEN 'failed'
            ELSE 'ticket_error'
          END,
          last_http_status = v_attempt.status_code,
          ticket_status = coalesce(v_ticket->>'status', 'error'),
          ticket_error_code = v_error_code,
          ticket_error_message = left(v_error_message, 500),
          next_attempt_at = now() + interval '1 minute',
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

-- Bounded exponential retry for transient network/Expo rate-limit failures.
CREATE OR REPLACE FUNCTION public.retry_expo_push_delivery_attempts(
  p_batch_size integer DEFAULT 100
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_attempt record;
  v_sender_name text;
  v_message_body text;
  v_conversation_id uuid;
  v_preview_enabled boolean;
  v_title text;
  v_body text;
  v_group text;
  v_payload jsonb;
  v_request_id bigint;
  v_next_count integer;
  v_delay_seconds integer;
  v_processed integer := 0;
  v_limit integer := least(greatest(coalesce(p_batch_size, 100), 1), 200);
BEGIN
  UPDATE public.push_delivery_attempts p
  SET delivery_status = 'failed',
      ticket_error_message = coalesce(ticket_error_message, 'Push token is no longer registered'),
      updated_at = now()
  WHERE p.delivery_status IN ('enqueue_error', 'request_error')
    AND p.next_attempt_at <= now()
    AND p.device_push_token_id IS NULL;

  UPDATE public.push_delivery_attempts p
  SET delivery_status = 'failed',
      ticket_error_message = coalesce(ticket_error_message, 'Maximum retry attempts reached'),
      updated_at = now()
  WHERE p.delivery_status IN ('enqueue_error', 'request_error')
    AND p.next_attempt_at <= now()
    AND p.send_attempt_count >= 5;

  FOR v_attempt IN
    SELECT
      p.id,
      p.notification_id,
      p.device_push_token_id,
      p.send_attempt_count,
      dpt.token,
      n.user_id,
      n.title,
      n.body,
      n.notification_type,
      n.action_route,
      n.message_id,
      n.announcement_id,
      n.attendance_record_id,
      n.training_group_session_id
    FROM public.push_delivery_attempts p
    JOIN public.notifications n ON n.id = p.notification_id
    JOIN public.device_push_tokens dpt ON dpt.id = p.device_push_token_id
    WHERE p.delivery_status IN ('enqueue_error', 'request_error')
      AND p.next_attempt_at <= now()
      AND p.send_attempt_count < 5
      AND (
        dpt.token LIKE 'ExponentPushToken[%'
        OR dpt.token LIKE 'ExpoPushToken[%'
      )
    ORDER BY p.next_attempt_at, p.created_at
    LIMIT v_limit
    FOR UPDATE OF p SKIP LOCKED
  LOOP
    v_sender_name := NULL;
    v_message_body := NULL;
    v_conversation_id := NULL;
    v_preview_enabled := false;
    v_title := coalesce(v_attempt.title, 'AthleteN');
    v_body := coalesce(v_attempt.body, '');
    v_group := NULL;

    IF v_attempt.notification_type = 'message' AND v_attempt.message_id IS NOT NULL THEN
      SELECT
        coalesce(nullif(btrim(profile.full_name), ''), 'AthleteN member'),
        message.body,
        message.conversation_id,
        coalesce(preference.message_preview, false)
      INTO v_sender_name, v_message_body, v_conversation_id, v_preview_enabled
      FROM public.messages message
      LEFT JOIN public.profiles profile ON profile.user_id = message.sender_id
      LEFT JOIN public.notification_preferences preference ON preference.user_id = v_attempt.user_id
      WHERE message.id = v_attempt.message_id;

      v_title := CASE
        WHEN v_preview_enabled THEN 'New message from ' || coalesce(v_sender_name, 'AthleteN member')
        ELSE 'New message'
      END;
      v_body := CASE
        WHEN v_preview_enabled AND nullif(btrim(v_message_body), '') IS NOT NULL THEN v_message_body
        WHEN v_preview_enabled THEN 'You received an attachment.'
        ELSE 'Open AthleteN to view your new message.'
      END;
      v_group := CASE
        WHEN v_conversation_id IS NOT NULL THEN 'athleten-conversation-' || v_conversation_id::text
        ELSE NULL
      END;
    END IF;

    v_payload := jsonb_build_object(
      'to', v_attempt.token,
      'title', v_title,
      'body', v_body,
      'sound', 'default',
      'priority', 'high',
      'channelId', 'athleten-default-v2',
      'collapseId', v_group,
      'tag', v_group,
      'threadId', v_group,
      'data', jsonb_build_object(
        'notificationId', v_attempt.notification_id::text,
        'notificationType', coalesce(v_attempt.notification_type, 'general'),
        'messageId', v_attempt.message_id::text,
        'conversationId', v_conversation_id::text,
        'announcementId', v_attempt.announcement_id::text,
        'attendanceRecordId', v_attempt.attendance_record_id::text,
        'trainingGroupSessionId', v_attempt.training_group_session_id::text,
        'route', coalesce(v_attempt.action_route, '/notifications')
      )
    );

    v_next_count := v_attempt.send_attempt_count + 1;
    v_delay_seconds := least((60 * power(2, v_attempt.send_attempt_count - 1))::integer, 1800);

    BEGIN
      v_request_id := net.http_post(
        url := 'https://exp.host/--/api/v2/push/send',
        body := v_payload,
        headers := '{"Content-Type":"application/json"}'::jsonb,
        timeout_milliseconds := 5000
      );

      UPDATE public.push_delivery_attempts
      SET pg_net_request_id = v_request_id,
          delivery_status = 'queued',
          send_attempt_count = v_next_count,
          last_attempt_at = now(),
          next_attempt_at = now() + make_interval(secs => v_delay_seconds),
          last_http_status = NULL,
          ticket_status = NULL,
          ticket_error_code = NULL,
          ticket_error_message = NULL,
          updated_at = now()
      WHERE id = v_attempt.id;
    EXCEPTION WHEN OTHERS THEN
      UPDATE public.push_delivery_attempts
      SET send_attempt_count = v_next_count,
          last_attempt_at = now(),
          delivery_status = CASE WHEN v_next_count >= 5 THEN 'failed' ELSE 'enqueue_error' END,
          next_attempt_at = now() + make_interval(secs => v_delay_seconds),
          ticket_error_message = left(SQLERRM, 500),
          updated_at = now()
      WHERE id = v_attempt.id;
    END;

    v_processed := v_processed + 1;
  END LOOP;

  RETURN v_processed;
END;
$function$;

-- The receipt API returns an object keyed by ticket ID. Batch no more than 100 IDs here.
CREATE OR REPLACE FUNCTION public.enqueue_expo_push_receipt_poll()
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_ticket_ids text[];
  v_request_id bigint;
BEGIN
  SELECT coalesce(array_agg(batch.ticket_id), ARRAY[]::text[])
  INTO v_ticket_ids
  FROM public.get_expo_push_receipt_batch(100) AS batch;

  IF coalesce(cardinality(v_ticket_ids), 0) = 0 THEN
    RETURN NULL;
  END IF;

  v_request_id := net.http_post(
    url := 'https://exp.host/--/api/v2/push/getReceipts',
    body := jsonb_build_object('ids', to_jsonb(v_ticket_ids)),
    headers := '{"Content-Type":"application/json"}'::jsonb,
    timeout_milliseconds := 5000
  );

  INSERT INTO public.push_receipt_poll_requests(pg_net_request_id, ticket_ids)
  VALUES (v_request_id, v_ticket_ids)
  ON CONFLICT (pg_net_request_id) DO NOTHING;

  RETURN v_request_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.process_expo_push_receipt_poll_responses(
  p_batch_size integer DEFAULT 100
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_poll record;
  v_response jsonb;
  v_results jsonb;
  v_updated integer;
  v_processed integer := 0;
  v_limit integer := least(greatest(coalesce(p_batch_size, 100), 1), 200);
BEGIN
  FOR v_poll IN
    SELECT
      poll.id,
      poll.pg_net_request_id,
      response.status_code,
      response.content,
      response.error_msg
    FROM public.push_receipt_poll_requests poll
    LEFT JOIN net._http_response response ON response.id = poll.pg_net_request_id
    WHERE poll.poll_status = 'queued'
      AND (
        response.id IS NOT NULL
        OR poll.created_at < now() - interval '10 minutes'
      )
    ORDER BY poll.created_at
    LIMIT v_limit
    FOR UPDATE OF poll SKIP LOCKED
  LOOP
    IF v_poll.status_code IS NULL OR v_poll.status_code < 200 OR v_poll.status_code >= 300 THEN
      UPDATE public.push_receipt_poll_requests
      SET poll_status = 'failed',
          error_message = left(coalesce(v_poll.error_msg, 'Expo receipt request failed or timed out'), 500),
          processed_at = now()
      WHERE id = v_poll.id;
      v_processed := v_processed + 1;
      CONTINUE;
    END IF;

    BEGIN
      v_response := coalesce(v_poll.content, '{}')::jsonb;
      IF jsonb_typeof(v_response->'data') = 'object' THEN
        SELECT coalesce(
          jsonb_agg(jsonb_build_object(
            'ticket_id', item.key,
            'status', coalesce(item.value->>'status', 'error'),
            'message', coalesce(item.value->>'message', ''),
            'error_code', coalesce(item.value->'details'->>'error', '')
          )),
          '[]'::jsonb
        )
        INTO v_results
        FROM jsonb_each(v_response->'data') AS item;
      ELSE
        v_results := '[]'::jsonb;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      v_results := '[]'::jsonb;
    END;

    IF jsonb_array_length(v_results) > 0 THEN
      SELECT public.record_expo_push_receipt_results(v_results)
      INTO v_updated;
    ELSE
      v_updated := 0;
    END IF;

    UPDATE public.push_receipt_poll_requests
    SET poll_status = 'processed',
        error_message = NULL,
        processed_at = now()
    WHERE id = v_poll.id;

    v_processed := v_processed + 1;
  END LOOP;

  RETURN v_processed;
END;
$function$;

-- One minute cycle: ticket reconciliation, retry transient sends, process receipts,
-- then request the next receipt batch. All operations stay inside the database.
CREATE OR REPLACE FUNCTION public.run_push_delivery_cycle()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_tickets integer;
  v_retries integer;
  v_receipt_results integer;
  v_receipt_request bigint;
BEGIN
  v_tickets := public.process_expo_push_ticket_responses(200);
  v_retries := public.retry_expo_push_delivery_attempts(100);
  v_receipt_results := public.process_expo_push_receipt_poll_responses(100);
  v_receipt_request := public.enqueue_expo_push_receipt_poll();

  RETURN jsonb_build_object(
    'tickets_processed', v_tickets,
    'send_retries_queued', v_retries,
    'receipt_polls_processed', v_receipt_results,
    'receipt_request_id', v_receipt_request
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.retry_expo_push_delivery_attempts(integer)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enqueue_expo_push_receipt_poll()
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.process_expo_push_receipt_poll_responses(integer)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.run_push_delivery_cycle()
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.retry_expo_push_delivery_attempts(integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.enqueue_expo_push_receipt_poll() TO service_role;
GRANT EXECUTE ON FUNCTION public.process_expo_push_receipt_poll_responses(integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.run_push_delivery_cycle() TO service_role;

-- Enable pg_cron where the managed database makes it available, then install one
-- idempotently named server-side job. Local Postgres test images may not ship pg_cron.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_cron') THEN
    EXECUTE 'CREATE EXTENSION IF NOT EXISTS pg_cron';
  END IF;

  IF to_regnamespace('cron') IS NOT NULL THEN
    EXECUTE $schedule$
      SELECT cron.schedule(
        'athleten-push-delivery-cycle',
        '* * * * *',
        'SELECT public.run_push_delivery_cycle();'
      )
    $schedule$;
  END IF;
END;
$$;

COMMENT ON TABLE public.push_receipt_poll_requests IS
  'Private pg_net request ledger for scheduled Expo push receipt polling.';
COMMENT ON FUNCTION public.run_push_delivery_cycle() IS
  'Scheduled server-side worker for Expo ticket processing, bounded send retries and receipt polling.';


-- Keep the existing attendance notification trigger attached to the refreshed source-link function.
DROP TRIGGER IF EXISTS athleten_attendance_notification ON public.attendance_records;
CREATE TRIGGER athleten_attendance_notification
  AFTER INSERT OR UPDATE OF status ON public.attendance_records
  FOR EACH ROW
  EXECUTE FUNCTION public.athleten_notify_attendance_change();

-- Competition changes made by a Coach/admin are pushed to the athlete whose record changed.
CREATE OR REPLACE FUNCTION public.notify_tournament_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_title text;
  v_body text;
  v_changed boolean := true;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    v_changed :=
      NEW.starts_at IS DISTINCT FROM OLD.starts_at
      OR NEW.status IS DISTINCT FROM OLD.status
      OR NEW.result IS DISTINCT FROM OLD.result;
  END IF;

  IF NOT v_changed OR NEW.user_id IS NULL OR NEW.user_id = auth.uid() THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    v_title := 'Competition added';
    v_body := coalesce(nullif(btrim(NEW.name), ''), 'A competition') || ' was added to your AthleteN calendar.';
  ELSIF NEW.result IS DISTINCT FROM OLD.result AND nullif(btrim(coalesce(NEW.result, '')), '') IS NOT NULL THEN
    v_title := 'Competition result updated';
    v_body := coalesce(nullif(btrim(NEW.name), ''), 'Your competition') || ' result: ' || NEW.result || '.';
  ELSIF NEW.starts_at IS DISTINCT FROM OLD.starts_at THEN
    v_title := 'Competition schedule updated';
    v_body := coalesce(nullif(btrim(NEW.name), ''), 'Your competition') || ' date was updated to ' || coalesce(to_char(NEW.starts_at, 'DD Mon YYYY'), 'a new date') || '.';
  ELSE
    v_title := 'Competition status updated';
    v_body := coalesce(nullif(btrim(NEW.name), ''), 'Your competition') || ' status: ' || coalesce(replace(NEW.status, '_', ' '), 'updated') || '.';
  END IF;

  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route
  )
  VALUES (NEW.user_id, v_title, v_body, 'competition', '/compete');

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.notify_tournament_change()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS tournament_notification ON public.tournaments;
CREATE TRIGGER tournament_notification
  AFTER INSERT OR UPDATE OF starts_at, status, result ON public.tournaments
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_tournament_change();

-- New and rescheduled group sessions notify active athletes. Cancellation is
-- deliberately excluded because the existing cancellation trigger sends its own
-- dedicated training alert and group-chat notice.
CREATE OR REPLACE FUNCTION public.notify_training_group_session_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_group_name text;
  v_body text;
  v_title text;
  v_changed boolean := true;
BEGIN
  IF NEW.status = 'cancelled' THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    v_changed :=
      NEW.session_date IS DISTINCT FROM OLD.session_date
      OR NEW.start_time IS DISTINCT FROM OLD.start_time
      OR NEW.title IS DISTINCT FROM OLD.title
      OR NEW.venue IS DISTINCT FROM OLD.venue
      OR NEW.status IS DISTINCT FROM OLD.status;
  END IF;

  IF NOT v_changed THEN
    RETURN NEW;
  END IF;

  SELECT g.name INTO v_group_name
  FROM public.training_groups g
  WHERE g.id = NEW.group_id;

  v_title := CASE WHEN TG_OP = 'INSERT'
    THEN 'New training session'
    ELSE 'Training session updated'
  END;
  v_body := coalesce(nullif(btrim(v_group_name), ''), 'Your training group')
    || ' · ' || to_char(NEW.session_date, 'DD Mon')
    || CASE WHEN NEW.start_time IS NOT NULL THEN ' at ' || to_char(NEW.start_time, 'HH12:MI AM') ELSE '' END
    || '.';

  INSERT INTO public.notifications(
    user_id, title, body, notification_type, action_route, training_group_session_id
  )
  SELECT
    m.athlete_user_id,
    v_title,
    v_body,
    'training',
    '/notifications?trainingGroupSessionId=' || NEW.id::text,
    NEW.id
  FROM public.training_group_members m
  WHERE m.group_id = NEW.group_id
    AND m.status = 'active';

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.notify_training_group_session_change()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS training_group_session_notification ON public.training_group_sessions;
CREATE TRIGGER training_group_session_notification
  AFTER INSERT OR UPDATE OF session_date, start_time, title, venue, status
  ON public.training_group_sessions
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_training_group_session_change();

COMMENT ON FUNCTION public.notify_tournament_change() IS
  'Creates private competition notifications for athlete-visible tournament changes made by their Coach/admin.';
COMMENT ON FUNCTION public.notify_training_group_session_change() IS
  'Notifies active group members of new or rescheduled sessions; cancellation uses the dedicated cancellation notification.';


-- Keep source-record identifiers in push data so notification taps can open the
-- exact attendance row or original announcement without exposing message content.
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
          'announcementId', NEW.announcement_id::text,
          'attendanceRecordId', NEW.attendance_record_id::text,
          'trainingGroupSessionId', NEW.training_group_session_id::text,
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
  'Dispatches privacy-aware Expo pushes, conversation grouping and safe source-record deep-link identifiers.';

-- Keep cancellation alerts linked to the exact group session. The companion
-- training_schedule chat message remains non-duplicating in the message trigger.
CREATE OR REPLACE FUNCTION public.announce_training_cancellation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_group_name text;
  v_coach uuid;
  v_conversation uuid;
  v_reason text;
  v_body text;
BEGIN
  IF NEW.status = 'cancelled' AND coalesce(OLD.status, '') <> 'cancelled' THEN
    SELECT g.name, g.coach_user_id, g.conversation_id
    INTO v_group_name, v_coach, v_conversation
    FROM public.training_groups g
    WHERE g.id = NEW.group_id;

    v_reason := nullif(trim(NEW.notes), '');
    v_body := 'Training update' || E'\n' || 'Today''s training is cancelled.';
    IF v_reason IS NOT NULL THEN
      v_body := v_body || E'\n' || 'Reason: ' || v_reason;
    END IF;
    v_body := v_body || E'\n' || 'No attendance will be recorded for this session.';

    IF v_conversation IS NOT NULL AND v_coach IS NOT NULL THEN
      INSERT INTO public.messages(conversation_id, sender_id, body, message_type)
      VALUES (v_conversation, v_coach, v_body, 'training_schedule');
    END IF;

    INSERT INTO public.notifications(
      user_id, title, body, notification_type, action_route, training_group_session_id
    )
    SELECT
      m.athlete_user_id,
      'Training cancelled',
      coalesce(v_group_name, 'Training group') || ' · ' ||
        to_char(NEW.session_date, 'DD Mon') || E'\n' ||
        coalesce(v_reason, 'Training is cancelled today.'),
      'training',
      '/notifications?trainingGroupSessionId=' || NEW.id::text,
      NEW.id
    FROM public.training_group_members m
    WHERE m.group_id = NEW.group_id
      AND m.status = 'active';
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.announce_training_cancellation()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS training_cancellation_announce_trigger
  ON public.training_group_sessions;
CREATE TRIGGER training_cancellation_announce_trigger
  AFTER UPDATE ON public.training_group_sessions
  FOR EACH ROW
  EXECUTE FUNCTION public.announce_training_cancellation();

-- <<< supabase/migrations/20261125100000_notification_system_reliability.sql


-- >>> supabase/migrations/20261127000000_academy_assignment_and_self_leave.sql
-- PR #76: Academy-controlled athlete Coach assignment and athlete self-exit.
-- Candidate migration only. Reconcile production migration history and replay in staging.

CREATE OR REPLACE FUNCTION public.academy_assign_athlete_coach(
  p_academy_id uuid,
  p_athlete_user_id uuid,
  p_coach_user_id uuid
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_link_id uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT private.user_is_approved_academy_admin(p_academy_id) THEN
    RAISE EXCEPTION 'Only this Academy Admin may assign an athlete Coach';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.academy_memberships m
    WHERE m.academy_id=p_academy_id
      AND m.user_id=p_athlete_user_id
      AND m.role='athlete' AND m.status='active'
  ) THEN
    RAISE EXCEPTION 'Athlete must be an active member of this Academy';
  END IF;

  -- A Coach membership or the Academy Admin/owner may coach within their own Academy.
  IF NOT (
    EXISTS (
      SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id=p_academy_id
        AND m.user_id=p_coach_user_id
        AND m.role='coach' AND m.status='active'
    )
    OR EXISTS (
      SELECT 1 FROM public.academy_memberships m
      WHERE m.academy_id=p_academy_id
        AND m.user_id=p_coach_user_id
        AND m.role='academy_admin' AND m.status='active'
    )
    OR EXISTS (
      SELECT 1 FROM public.academies a
      WHERE a.id=p_academy_id AND a.owner_user_id=p_coach_user_id
    )
  ) THEN
    RAISE EXCEPTION 'Target must be an active Academy Coach or the Academy Admin acting as Coach';
  END IF;

  -- End the previous active assignment first; the Academy is the sole authority.
  UPDATE public.coach_athlete_links
  SET status='ended',updated_at=now()
  WHERE academy_id=p_academy_id
    AND athlete_user_id=p_athlete_user_id
    AND status='active'
    AND coach_user_id<>p_coach_user_id;

  INSERT INTO public.coach_athlete_links(coach_user_id,athlete_user_id,academy_id,status)
  VALUES(p_coach_user_id,p_athlete_user_id,p_academy_id,'active')
  ON CONFLICT (coach_user_id,athlete_user_id,academy_id)
  DO UPDATE SET status='active',updated_at=now()
  RETURNING id INTO v_link_id;

  UPDATE public.profiles
  SET coach_user_id=p_coach_user_id,updated_at=now()
  WHERE user_id=p_athlete_user_id
    AND academy_id=p_academy_id;

  RETURN v_link_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_assign_athlete_coach(uuid,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.academy_assign_athlete_coach(uuid,uuid,uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.academy_leave_self(p_academy_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_user uuid := (SELECT auth.uid());
BEGIN
  IF v_user IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.academy_memberships m
    WHERE m.academy_id=p_academy_id
      AND m.user_id=v_user
      AND m.role='athlete'
      AND m.status='active'
  ) THEN
    RAISE EXCEPTION 'Only an active athlete may leave their linked Academy';
  END IF;

  -- Preserve history: suspend membership, end Coach link and cancel open transfers.
  UPDATE public.academy_memberships
  SET status='suspended',updated_at=now()
  WHERE academy_id=p_academy_id AND user_id=v_user AND role='athlete' AND status='active';

  UPDATE public.coach_athlete_links
  SET status='ended',updated_at=now()
  WHERE academy_id=p_academy_id AND athlete_user_id=v_user AND status='active';

  UPDATE public.academy_athlete_transfer_requests
  SET status='withdrawn',updated_at=now()
  WHERE academy_id=p_academy_id AND athlete_user_id=v_user
    AND status IN ('pending_current_coach','pending_target_coach','pending_academy_review');

  UPDATE public.profiles
  SET academy_id=NULL,coach_user_id=NULL,updated_at=now()
  WHERE user_id=v_user AND academy_id=p_academy_id;

  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_leave_self(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.academy_leave_self(uuid) TO authenticated;

-- <<< supabase/migrations/20261127000000_academy_assignment_and_self_leave.sql


-- >>> supabase/migrations/20261127010000_academy_application_approval_workflow.sql
-- PR #76: explicit Athlete -> Academy application and Academy approval workflow.
-- Candidate migration only. Replay in isolated staging after migration-history reconciliation.
CREATE TABLE IF NOT EXISTS public.academy_application_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  academy_id uuid NOT NULL REFERENCES public.academies(id) ON DELETE CASCADE,
  athlete_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  message text CHECK (message IS NULL OR length(message) <= 2000),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','accepted','rejected','withdrawn')),
  reviewed_by uuid REFERENCES auth.users(id),
  reviewed_at timestamptz,
  review_note text CHECK (review_note IS NULL OR length(review_note) <= 1000),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (academy_id, athlete_user_id, id)
);
CREATE UNIQUE INDEX IF NOT EXISTS academy_application_one_pending_per_athlete
  ON public.academy_application_requests(academy_id,athlete_user_id)
  WHERE status='pending';
CREATE INDEX IF NOT EXISTS academy_application_academy_status_created
  ON public.academy_application_requests(academy_id,status,created_at DESC);
CREATE INDEX IF NOT EXISTS academy_application_athlete_created
  ON public.academy_application_requests(athlete_user_id,created_at DESC);
ALTER TABLE public.academy_application_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.academy_application_requests FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.academy_application_requests TO authenticated;

CREATE OR REPLACE FUNCTION public.academy_apply_to_join(
  p_academy_id uuid,
  p_message text DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE v_user uuid := (SELECT auth.uid()); v_id uuid;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_message IS NOT NULL AND length(p_message)>2000 THEN RAISE EXCEPTION 'Application message too long'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.user_id=v_user AND p.role='athlete') THEN
    RAISE EXCEPTION 'Only Athlete accounts may apply to an Academy';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.academies a WHERE a.id=p_academy_id AND a.status='active') THEN
    RAISE EXCEPTION 'Academy is not accepting applications';
  END IF;
  IF EXISTS (SELECT 1 FROM public.academy_memberships m WHERE m.academy_id=p_academy_id AND m.user_id=v_user AND m.role='athlete' AND m.status='active') THEN
    RAISE EXCEPTION 'Already an active Academy member';
  END IF;
  IF EXISTS (SELECT 1 FROM public.academy_memberships m WHERE m.user_id=v_user AND m.role='athlete' AND m.status='active') THEN
    RAISE EXCEPTION 'Already linked to an active Academy';
  END IF;
  INSERT INTO public.academy_application_requests(academy_id,athlete_user_id,message)
  VALUES(p_academy_id,v_user,nullif(btrim(p_message),''))
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_apply_to_join(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.academy_apply_to_join(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.academy_review_application(
  p_request_id uuid,
  p_decision text,
  p_review_note text DEFAULT NULL
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE v_req public.academy_application_requests%ROWTYPE; v_user uuid := (SELECT auth.uid());
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_decision NOT IN ('accepted','rejected') THEN RAISE EXCEPTION 'Decision must be accepted or rejected'; END IF;
  IF p_review_note IS NOT NULL AND length(p_review_note)>1000 THEN RAISE EXCEPTION 'Review note too long'; END IF;
  SELECT * INTO v_req FROM public.academy_application_requests WHERE id=p_request_id FOR UPDATE;
  IF NOT FOUND OR NOT private.user_is_approved_academy_admin(v_req.academy_id) THEN
    RAISE EXCEPTION 'Only this Academy Admin can review applications';
  END IF;
  IF v_req.status<>'pending' THEN RAISE EXCEPTION 'Application is no longer pending'; END IF;
  IF p_decision='accepted' THEN
    -- Serialize acceptance decisions and enforce the profile's single Academy link.
    PERFORM 1 FROM public.profiles p WHERE p.user_id=v_req.athlete_user_id FOR UPDATE;
    IF EXISTS (
      SELECT 1 FROM public.academy_memberships m
      WHERE m.user_id=v_req.athlete_user_id AND m.role='athlete' AND m.status='active'
        AND m.academy_id<>v_req.academy_id
    ) THEN
      RAISE EXCEPTION 'Athlete is already linked to another active Academy';
    END IF;
    INSERT INTO public.academy_memberships(academy_id,user_id,role,status)
    VALUES(v_req.academy_id,v_req.athlete_user_id,'athlete','active')
    ON CONFLICT (academy_id,user_id) DO UPDATE SET role='athlete',status='active',updated_at=now();
    UPDATE public.profiles SET academy_id=v_req.academy_id,updated_at=now()
    WHERE user_id=v_req.athlete_user_id;
  END IF;
  UPDATE public.academy_application_requests
  SET status=p_decision,reviewed_by=v_user,reviewed_at=now(),review_note=nullif(btrim(p_review_note),''),updated_at=now()
  WHERE id=p_request_id;
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_review_application(uuid,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.academy_review_application(uuid,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.academy_withdraw_application(p_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE v_user uuid := (SELECT auth.uid());
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  UPDATE public.academy_application_requests SET status='withdrawn',updated_at=now()
  WHERE id=p_request_id AND athlete_user_id=v_user AND status='pending';
  IF NOT FOUND THEN RAISE EXCEPTION 'Pending application not found'; END IF;
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION public.academy_withdraw_application(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.academy_withdraw_application(uuid) TO authenticated;

CREATE POLICY academy_application_select_own_or_admin
ON public.academy_application_requests FOR SELECT TO authenticated
USING (athlete_user_id=auth.uid() OR private.user_is_approved_academy_admin(academy_id));

-- <<< supabase/migrations/20261127010000_academy_application_approval_workflow.sql


-- >>> supabase/migrations/20261129190000_global_account_directory_selector.sql
-- Global AthleteN account directory for reusable people/account selectors.
-- Exposes only public-to-the-app profile identity fields; never returns email,
-- phone, DOB, or private contact data.
create or replace function public.search_athleten_accounts(p_query text)
returns table(
  user_id uuid,
  username text,
  full_name text,
  account_code text,
  academy text,
  role text,
  profile_image_path text
)
language sql
security definer
set search_path = ''
as $$
  select p.user_id,p.username,p.full_name,p.account_code,p.academy,p.role,p.profile_image_path
  from public.profiles p
  where (select auth.uid()) is not null
    and public.is_age_approved((select auth.uid()))
    and p.user_id <> (select auth.uid())
    and length(btrim(coalesce(p_query,''))) >= 2
    and coalesce(p.username,'') <> ''
    and public.is_age_approved(p.user_id)
    and not exists (
      select 1 from public.user_blocks b
      where (b.blocker_user_id=(select auth.uid()) and b.blocked_user_id=p.user_id)
         or (b.blocker_user_id=p.user_id and b.blocked_user_id=(select auth.uid()))
    )
    and (
      lower(coalesce(p.username,'')) like '%'||lower(left(btrim(p_query),40))||'%'
      or lower(coalesce(p.full_name,'')) like '%'||lower(left(btrim(p_query),40))||'%'
      or lower(coalesce(p.account_code,'')) like '%'||lower(left(btrim(p_query),40))||'%'
    )
  order by
    case when lower(coalesce(p.username,''))=lower(btrim(p_query)) then 0
         when lower(coalesce(p.account_code,''))=lower(btrim(p_query)) then 1
         else 2 end,
    p.full_name nulls last,
    p.username
  limit 30;
$$;
revoke all on function public.search_athleten_accounts(text) from public, anon;
grant execute on function public.search_athleten_accounts(text) to authenticated;

-- <<< supabase/migrations/20261129190000_global_account_directory_selector.sql


-- >>> supabase/migrations/20261129191500_academy_postgrest_schema_reload.sql
-- Refresh PostgREST after Academy Management Suite schema changes.
-- This candidate migration must only run after migration-history reconciliation
-- and staging replay. It does not create the Academy tables itself.
notify pgrst, 'reload schema';

-- <<< supabase/migrations/20261129191500_academy_postgrest_schema_reload.sql
