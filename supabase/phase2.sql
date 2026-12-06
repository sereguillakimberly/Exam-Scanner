-- Exam Scanner Phase 2: per-user cloud workspace, automatic snapshots and audit trail.
-- Run this entire file in Supabase Dashboard > SQL Editor as a project administrator.

create table if not exists public.exam_scanner_data (
  user_id uuid primary key references auth.users(id) on delete cascade,
  data jsonb not null default '{}'::jsonb check (jsonb_typeof(data) = 'object'),
  updated_at timestamptz not null default now()
);

create table if not exists public.exam_scanner_backups (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  data jsonb not null check (jsonb_typeof(data) = 'object'),
  created_at timestamptz not null default now()
);

create table if not exists public.exam_scanner_audit (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  action text not null check (action in ('workspace_created', 'workspace_updated')),
  created_at timestamptz not null default now()
);

alter table public.exam_scanner_data enable row level security;
alter table public.exam_scanner_backups enable row level security;
alter table public.exam_scanner_audit enable row level security;

drop policy if exists "Users can read their own Exam Scanner data" on public.exam_scanner_data;
create policy "Users can read their own Exam Scanner data" on public.exam_scanner_data for select to authenticated using ((select auth.uid()) = user_id);
drop policy if exists "Users can create their own Exam Scanner data" on public.exam_scanner_data;
create policy "Users can create their own Exam Scanner data" on public.exam_scanner_data for insert to authenticated with check ((select auth.uid()) = user_id);
drop policy if exists "Users can update their own Exam Scanner data" on public.exam_scanner_data;
create policy "Users can update their own Exam Scanner data" on public.exam_scanner_data for update to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);

drop policy if exists "Users can read their own Exam Scanner backups" on public.exam_scanner_backups;
create policy "Users can read their own Exam Scanner backups" on public.exam_scanner_backups for select to authenticated using ((select auth.uid()) = user_id);
drop policy if exists "Users can read their own Exam Scanner activity" on public.exam_scanner_audit;
create policy "Users can read their own Exam Scanner activity" on public.exam_scanner_audit for select to authenticated using ((select auth.uid()) = user_id);

grant usage on schema public to authenticated;
grant select, insert, update on public.exam_scanner_data to authenticated;
grant select on public.exam_scanner_backups to authenticated;
grant select on public.exam_scanner_audit to authenticated;

create or replace function public.capture_exam_scanner_workspace_change()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE' then
    insert into public.exam_scanner_backups (user_id, data)
    values (old.user_id, old.data);
    insert into public.exam_scanner_audit (user_id, action)
    values (new.user_id, 'workspace_updated');
  else
    insert into public.exam_scanner_audit (user_id, action)
    values (new.user_id, 'workspace_created');
  end if;

  delete from public.exam_scanner_backups
  where user_id = new.user_id
    and id not in (
      select id from public.exam_scanner_backups
      where user_id = new.user_id
      order by created_at desc
      limit 50
    );
  return new;
end;
$$;

revoke all on function public.capture_exam_scanner_workspace_change() from public, anon, authenticated;
drop trigger if exists exam_scanner_workspace_backup on public.exam_scanner_data;
create trigger exam_scanner_workspace_backup
after insert or update on public.exam_scanner_data
for each row execute function public.capture_exam_scanner_workspace_change();

-- Clients cannot directly write backups or audit rows. The trigger above owns those writes.
revoke insert, update, delete on public.exam_scanner_backups from anon, authenticated;
revoke insert, update, delete on public.exam_scanner_audit from anon, authenticated;