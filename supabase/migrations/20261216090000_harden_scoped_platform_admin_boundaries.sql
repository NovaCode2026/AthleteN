-- Candidate hardening for scoped platform administrators.
-- Do not apply this migration until production migration history is reconciled
-- and the complete chain has passed isolated replay and role-matrix tests.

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

  -- These records remain RPC-only even for full platform administrators.
  if p_table in ('student_verifications','age_verifications') then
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
    when 'support_ticket_messages' then
      return (p_action='select' and private.platform_admin_has_permission('support.read'))
        or (p_action='insert' and private.platform_admin_has_permission('support.manage'));
    when 'messages','conversations','conversation_members' then
      return p_action='select' and private.platform_admin_has_permission('support.read');
    when 'feature_flags' then
      return p_action in ('select','update') and private.platform_admin_has_permission('flags.manage');
    when 'announcements' then
      return p_action in ('select','insert','update') and private.platform_admin_has_permission('announcements.manage');
    when 'finance_accounts','finance_transactions' then
      return p_action='select' and private.platform_admin_has_permission('billing.read');
    when 'athlete_record_verifications' then
      return p_action='select' and private.platform_admin_has_permission('verification.read');
    when 'roadmap_items','roadmap_votes','reserved_usernames' then
      return p_action='select' and private.platform_admin_has_permission('platform.read');
    else
      return false;
  end case;
end;
$function$;
revoke all on function private.platform_admin_resource_allowed(text,text) from public, anon;
grant execute on function private.platform_admin_resource_allowed(text,text) to authenticated;

-- Finance transaction RLS previously delegated to a legacy helper that treated
-- every platform-admin role as full finance access. Keep only full platform
-- admins and actual account owners in that write-capable helper; scoped Finance
-- admins receive read-only rows through the permission-specific policy below.
create or replace function public.can_manage_finance_account(account uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null
    and (
      '*' = any(private.platform_admin_permissions_for((select auth.uid())))
      or (
        public.is_age_approved((select auth.uid()))
        and exists (
          select 1 from public.finance_accounts f
          where f.id=account
            and (
              (f.owner_type='coach' and f.owner_user_id=(select auth.uid())
                and exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.role='coach'))
              or
              (f.owner_type='academy'
                and exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.role='academy_admin')
                and (
                  exists(select 1 from public.academy_memberships am
                    where am.academy_id=f.academy_id and am.user_id=(select auth.uid())
                      and am.role='academy_admin' and am.status='active')
                  or exists(select 1 from public.academies a
                    where a.id=f.academy_id and a.owner_user_id=(select auth.uid()))
                ))
            )
        )
      )
    );
$function$;
revoke all on function public.can_manage_finance_account(uuid) from public, anon;
grant execute on function public.can_manage_finance_account(uuid) to authenticated, service_role;

-- The previous scope migration added restrictive policies to only a subset of
-- tables with legacy admin policies. Add overlays to the remaining tables.
do $scope_missing_tables$
declare
  t text;
  v_tables text[] := array[
    'athlete_challenges','athlete_milestones','athlete_record_verifications','athlete_seasons',
    'athlete_timeline_events','competition_journals','connection_codes','dashboard_widgets',
    'fight_iq_entries','finance_accounts','finance_transactions','hydration_logs','instagram_connections',
    'instagram_discovery_connections','instagram_discovery_oauth_states','instagram_oauth_states',
    'kyorugi_bouts','kyorugi_training_metrics','nutrition_logs','personal_records',
    'poomsae_performances','poomsae_training_metrics','support_ticket_messages',
    'taekwondo_belt_history','taekwondo_training_logs','taekwondo_weight_category_decisions',
    'technique_progress','user_navigation_preferences'
  ];
  v_self_select text;
  v_self_insert text;
  v_self_update text;
  v_self_delete text;
begin
  foreach t in array v_tables loop
    if pg_catalog.to_regclass('public.'||t) is not null then
      v_self_select := '';
      v_self_insert := '';
      v_self_update := '';
      v_self_delete := '';

      if t in (
        'athlete_challenges','athlete_milestones','athlete_seasons','athlete_timeline_events',
        'competition_journals','dashboard_widgets','fight_iq_entries','hydration_logs',
        'instagram_connections','instagram_discovery_connections','instagram_discovery_oauth_states',
        'instagram_oauth_states','kyorugi_bouts','kyorugi_training_metrics','nutrition_logs',
        'personal_records','poomsae_performances','poomsae_training_metrics',
        'taekwondo_training_logs','technique_progress','user_navigation_preferences'
      ) then
        v_self_select := ' or user_id=(select auth.uid())';
        v_self_insert := ' or user_id=(select auth.uid())';
        v_self_update := ' or user_id=(select auth.uid())';
        v_self_delete := ' or user_id=(select auth.uid())';
      elsif t='connection_codes' then
        v_self_select := ' or owner_user_id=(select auth.uid())';
        v_self_insert := ' or owner_user_id=(select auth.uid())';
        v_self_update := ' or owner_user_id=(select auth.uid())';
        v_self_delete := ' or owner_user_id=(select auth.uid())';
      elsif t='athlete_record_verifications' then
        v_self_select := ' or athlete_user_id=(select auth.uid()) or submitted_by=(select auth.uid())';
      elsif t in ('taekwondo_belt_history','taekwondo_weight_category_decisions') then
        v_self_select := ' or athlete_user_id=(select auth.uid())';
      elsif t='support_ticket_messages' then
        v_self_select := ' or exists(select 1 from public.support_tickets st where st.id=support_ticket_messages.ticket_id and (st.user_id=(select auth.uid()) or st.visibility=''public''))';
        v_self_insert := ' or (sender_id=(select auth.uid()) and exists(select 1 from public.support_tickets st where st.id=support_ticket_messages.ticket_id and st.user_id=(select auth.uid())))';
      end if;

      execute pg_catalog.format('alter table public.%I enable row level security',t);
      execute pg_catalog.format('drop policy if exists platform_admin_scope_select on public.%I',t);
      execute pg_catalog.format(
        'create policy platform_admin_scope_select on public.%I as restrictive for select to authenticated using (private.platform_admin_resource_allowed(%L,''select'')%s)',
        t,t,v_self_select
      );
      execute pg_catalog.format('drop policy if exists platform_admin_scope_insert on public.%I',t);
      execute pg_catalog.format(
        'create policy platform_admin_scope_insert on public.%I as restrictive for insert to authenticated with check (private.platform_admin_resource_allowed(%L,''insert'')%s)',
        t,t,v_self_insert
      );
      execute pg_catalog.format('drop policy if exists platform_admin_scope_update on public.%I',t);
      execute pg_catalog.format(
        'create policy platform_admin_scope_update on public.%I as restrictive for update to authenticated using (private.platform_admin_resource_allowed(%L,''update'')%s) with check (private.platform_admin_resource_allowed(%L,''update'')%s)',
        t,t,v_self_update,t,v_self_update
      );
      execute pg_catalog.format('drop policy if exists platform_admin_scope_delete on public.%I',t);
      execute pg_catalog.format(
        'create policy platform_admin_scope_delete on public.%I as restrictive for delete to authenticated using (private.platform_admin_resource_allowed(%L,''delete'')%s)',
        t,t,v_self_delete
      );
    end if;
  end loop;
end;
$scope_missing_tables$;

-- Restore the explicit read path for scoped Finance admins. Writes still flow
-- only through can_manage_finance_account and the restrictive scope policies.
drop policy if exists platform_admin_finance_transactions_select on public.finance_transactions;
create policy platform_admin_finance_transactions_select
  on public.finance_transactions for select to authenticated
  using (private.platform_admin_has_permission('billing.read'));

-- Tighten legacy SECURITY DEFINER gates while preserving each function body.
-- If a live function has drifted from the reviewed source, fail instead of
-- silently leaving a scoped-role bypass in place.
do $scope_rpc_gates$
declare
  v_rule record;
  v_function oid;
  v_definition text;
  v_updated text;
  v_occurrences integer;
begin
  for v_rule in
    select * from (values
      ('public.admin_award_badge(uuid,text,jsonb)', 'not public.is_platform_admin()', 'not private.platform_admin_has_permission(''verification.athlete.manage'')'),
      ('public.admin_revoke_badge(uuid)', 'not public.is_platform_admin()', 'not private.platform_admin_has_permission(''verification.athlete.manage'')'),
      ('public.admin_set_user_plan(uuid,text)', 'not public.is_platform_admin()', 'not (''*'' = any(private.platform_admin_permissions_for((select auth.uid()))))'),
      ('public.admin_upsert_badge_definition(text,text,text,text,text,text,boolean)', 'not public.is_platform_admin()', 'not private.platform_admin_has_permission(''verification.athlete.manage'')'),
      ('public.evaluate_athlete_badges(uuid)', 'not public.is_platform_admin()', 'not private.platform_admin_has_permission(''verification.athlete.manage'')'),
      ('public.close_support_ticket(uuid,text)', 'private.is_platform_admin()', 'private.platform_admin_has_permission(''support.manage'')'),
      ('public.find_user_by_account_code(text)', 'public.is_platform_admin()', 'private.platform_admin_has_permission(''account.manage'')'),
      ('public.can_view_athlete(uuid)', 'public.is_platform_admin()', 'private.platform_admin_has_permission(''verification.read'')'),
      ('public.is_age_approved(uuid)', 'private.is_platform_admin()', 'private.platform_admin_has_permission(''verification.read'')'),
      ('public.publish_announcement(text,text)', 'private.is_platform_admin()', 'private.platform_admin_has_permission(''announcements.manage'')'),
      ('public.review_record_verification(uuid,text,text)', 'private.is_platform_admin()', 'private.platform_admin_has_permission(''verification.review'')'),
      ('public.review_weight_verification(uuid,text)', 'private.is_platform_admin()', 'private.platform_admin_has_permission(''verification.review'')'),
      ('public.get_reward_admin_overview()', 'p.role IN (''admin'', ''super_admin'')', '''*'' = any(private.platform_admin_permissions_for(v_actor))'),
      ('public.pause_rewarded_ads(text)', 'p.role IN (''admin'', ''super_admin'')', '''*'' = any(private.platform_admin_permissions_for(v_actor))')
    ) as rules(signature,old_gate,new_gate)
  loop
    v_function := pg_catalog.to_regprocedure(v_rule.signature);
    if v_function is null then
      raise exception 'Expected authorization function % is missing; reconcile migration history before applying',v_rule.signature;
    end if;

    v_definition := pg_catalog.pg_get_functiondef(v_function);
    v_occurrences := (length(v_definition)-length(replace(v_definition,v_rule.old_gate,''))) / length(v_rule.old_gate);
    if v_occurrences <> 1 then
      raise exception 'Expected exactly one reviewed authorization gate in %, found %; reconcile source before applying',v_rule.signature,v_occurrences;
    end if;

    v_updated := replace(v_definition,v_rule.old_gate,v_rule.new_gate);
    if v_updated=v_definition then
      raise exception 'Authorization gate update for % produced no change',v_rule.signature;
    end if;
    execute v_updated;
  end loop;
end;
$scope_rpc_gates$;
