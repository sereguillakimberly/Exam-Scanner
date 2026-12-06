-- Exam Scanner teacher and administrator roles.
-- Run after phase2.sql. Existing accounts become teachers; the owner email is the initial administrator.

create table if not exists public.exam_scanner_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text not null default '',
  role text not null default 'teacher' check (role in ('teacher','admin')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function public.is_exam_scanner_admin()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.exam_scanner_profiles p
    where p.id = (select auth.uid()) and p.role = 'admin'
  );
$$;

revoke all on function public.is_exam_scanner_admin() from public, anon;
grant execute on function public.is_exam_scanner_admin() to authenticated;

create or replace function public.sync_exam_scanner_profile()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.exam_scanner_profiles (id,email,full_name,role)
  values (
    new.id,
    lower(coalesce(new.email,'')),
    coalesce(new.raw_user_meta_data->>'full_name',''),
    case when lower(coalesce(new.email,'')) = 'sereguillakimberly98@gmail.com' then 'admin' else 'teacher' end
  )
  on conflict (id) do update set
    email = excluded.email,
    full_name = case when excluded.full_name <> '' then excluded.full_name else public.exam_scanner_profiles.full_name end,
    role = case when excluded.email = 'sereguillakimberly98@gmail.com' then 'admin' else public.exam_scanner_profiles.role end,
    updated_at = now();
  return new;
end;
$$;

drop trigger if exists on_auth_user_exam_scanner_profile on auth.users;
create trigger on_auth_user_exam_scanner_profile
after insert or update of email, raw_user_meta_data on auth.users
for each row execute function public.sync_exam_scanner_profile();

-- Backfill all existing accounts without changing previously assigned non-owner roles.
insert into public.exam_scanner_profiles (id,email,full_name,role)
select
  u.id,
  lower(coalesce(u.email,'')),
  coalesce(u.raw_user_meta_data->>'full_name',''),
  case when lower(coalesce(u.email,'')) = 'sereguillakimberly98@gmail.com' then 'admin' else 'teacher' end
from auth.users u
on conflict (id) do update set
  email = excluded.email,
  full_name = case when excluded.full_name <> '' then excluded.full_name else public.exam_scanner_profiles.full_name end,
  role = case when excluded.email = 'sereguillakimberly98@gmail.com' then 'admin' else public.exam_scanner_profiles.role end,
  updated_at = now();

alter table public.exam_scanner_profiles enable row level security;
drop policy if exists "Users read own profile or admins read all" on public.exam_scanner_profiles;
create policy "Users read own profile or admins read all"
on public.exam_scanner_profiles for select to authenticated
using ((select auth.uid()) = id or (select public.is_exam_scanner_admin()));

revoke all on public.exam_scanner_profiles from anon, authenticated;
grant select on public.exam_scanner_profiles to authenticated;

-- No client-side INSERT/UPDATE/DELETE policies are provided. Role changes and invitations
-- are performed only by the manage-accounts Edge Function after checking the caller's role.
