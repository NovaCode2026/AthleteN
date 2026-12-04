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
