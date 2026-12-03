-- Candidate migration for PR #76. Do not apply to production before staging replay.
-- Make coach date cancellations produce durable per-recipient notifications in the same transaction.
create or replace function public.cancel_coach_training_date(
  p_date date,
  p_group_id uuid default null,
  p_reason text default 'Training cancelled'
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_count integer := 0;
  v_reason text := coalesce(nullif(left(trim(p_reason), 240), ''), 'Training cancelled');
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;
  if not public.is_age_approved(v_user) then
    raise exception 'Account approval is required before managing training sessions';
  end if;
  if p_date is null then
    raise exception 'Training date is required';
  end if;

  with cancelled as (
    update public.training_group_sessions s
       set status = 'cancelled',
           notes = v_reason,
           updated_at = now()
      from public.training_groups g
     where s.group_id = g.id
       and g.coach_user_id = v_user
       and s.session_date = p_date
       and s.status <> 'cancelled'
       and (p_group_id is null or s.group_id = p_group_id)
    returning s.id, s.group_id, s.session_date, s.title
  ),
  recipients as (
    select c.id as session_id, c.group_id, c.session_date, c.title, v_user as recipient_id
      from cancelled c
    union
    select c.id, c.group_id, c.session_date, c.title, m.athlete_user_id
      from cancelled c
      join public.training_group_members m on m.group_id = c.group_id
     where m.status = 'active'
  )
  insert into public.notifications(
    user_id, title, body, notification_type, training_group_session_id, action_route
  )
  select r.recipient_id,
         'Training session cancelled',
         r.title || ' on ' || to_char(r.session_date, 'DD Mon YYYY') || ' was cancelled. ' || v_reason,
         'training_update',
         r.session_id,
         '/notifications'
    from recipients r
   where r.recipient_id is not null;

  get diagnostics v_count = row_count;
  -- Return the number of sessions changed, not the number of notifications.
  return (
    select count(*)::integer
      from public.training_group_sessions s
      join public.training_groups g on g.id = s.group_id
     where g.coach_user_id = v_user
       and s.session_date = p_date
       and s.status = 'cancelled'
       and (p_group_id is null or s.group_id = p_group_id)
       and s.updated_at >= transaction_timestamp()
  );
end;
$function$;

revoke all on function public.cancel_coach_training_date(date, uuid, text) from public, anon;
grant execute on function public.cancel_coach_training_date(date, uuid, text) to authenticated;
