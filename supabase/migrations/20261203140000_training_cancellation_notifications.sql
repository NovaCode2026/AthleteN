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
  v_session_ids uuid[] := '{}';
  v_reason text := coalesce(nullif(left(trim(p_reason), 240), ''), 'Training cancelled');
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_age_approved(v_user) then
    raise exception 'Account approval is required before managing training sessions';
  end if;
  if p_date is null then raise exception 'Training date is required'; end if;

  with cancelled as (
    update public.training_group_sessions s
       set status = 'cancelled', notes = v_reason, updated_at = now()
      from public.training_groups g
     where s.group_id = g.id
       and g.coach_user_id = v_user
       and s.session_date = p_date
       and s.status <> 'cancelled'
       and (p_group_id is null or s.group_id = p_group_id)
    returning s.id
  )
  select coalesce(array_agg(id), '{}'), count(*)::integer
    into v_session_ids, v_count
    from cancelled;

  if v_count = 0 then return 0; end if;

  insert into public.notifications(
    user_id, title, body, notification_type, training_group_session_id, action_route
  )
  select distinct recipients.user_id,
         'Training session cancelled',
         s.title || ' on ' || to_char(s.session_date, 'DD Mon YYYY') || ' was cancelled. ' || v_reason,
         'training_update',
         s.id,
         '/notifications'
    from public.training_group_sessions s
    join public.training_group_members m
      on m.group_id = s.group_id and m.status = 'active'
    cross join lateral (select m.athlete_user_id as user_id) recipients
   where s.id = any(v_session_ids);

  insert into public.notifications(
    user_id, title, body, notification_type, training_group_session_id, action_route
  )
  select v_user,
         'Training sessions cancelled',
         v_count::text || ' training session(s) on ' || to_char(p_date, 'DD Mon YYYY') || ' were cancelled. ' || v_reason,
         'training_update',
         null,
         '/notifications'
   where not exists (
     select 1 from public.training_group_members m
     join public.training_group_sessions s on s.group_id = m.group_id
    where s.id = any(v_session_ids) and m.athlete_user_id = v_user and m.status = 'active'
   );

  return v_count;
end;
$function$;

revoke all on function public.cancel_coach_training_date(date, uuid, text) from public, anon;
grant execute on function public.cancel_coach_training_date(date, uuid, text) to authenticated;
