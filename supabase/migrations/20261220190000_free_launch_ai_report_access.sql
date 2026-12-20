-- Free-launch access for saved AI reports.
-- Reports remain private to their owner. Coach and Academy access still depends
-- on the verified profile role; Academy owners must have a verified active setup.
-- No paid plan or active subscription is required.

drop policy if exists "AI reports are readable by their owner" on public.ai_intelligence_reports;
drop policy if exists "AI reports require active paid entitlement to read" on public.ai_intelligence_reports;
drop policy if exists "AI reports require active matching paid entitlement" on public.ai_intelligence_reports;
drop policy if exists "AI reports are readable by their owner during free launch" on public.ai_intelligence_reports;
drop policy if exists "AI reports can be created by their owner during free launch" on public.ai_intelligence_reports;

create policy "AI reports are readable by their owner during free launch"
  on public.ai_intelligence_reports
  for select
  to authenticated
  using (
    (select auth.uid()) = user_id
    and exists (
      select 1 from public.profiles p
      where p.user_id = (select auth.uid())
        and p.role in ('athlete', 'coach', 'academy_admin')
        and (
          p.role <> 'academy_admin'
          or (
            p.academy_id is not null
            and exists (
              select 1 from public.academies a
              where a.id = p.academy_id
                and a.owner_user_id = p.user_id
                and a.status = 'active'
                and a.setup_completed = true
                and a.contact_email_verified_at is not null
            )
          )
        )
    )
  );

create policy "AI reports can be created by their owner during free launch"
  on public.ai_intelligence_reports
  for insert
  to authenticated
  with check (
    (select auth.uid()) = user_id
    and subject_role = (
      select case when p.role = 'academy' then 'academy_admin' else p.role end
      from public.profiles p
      where p.user_id = (select auth.uid())
      limit 1
    )
    and exists (
      select 1 from public.profiles p
      where p.user_id = (select auth.uid())
        and p.role in ('athlete', 'coach', 'academy_admin')
        and (
          p.role <> 'academy_admin'
          or (
            p.academy_id is not null
            and exists (
              select 1 from public.academies a
              where a.id = p.academy_id
                and a.owner_user_id = p.user_id
                and a.status = 'active'
                and a.setup_completed = true
                and a.contact_email_verified_at is not null
            )
          )
        )
    )
  );
