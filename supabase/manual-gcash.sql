-- Manual GCash subscriptions: teachers submit reference + receipt; only the owner can review.
create table if not exists public.exam_scanner_manual_payments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  reference_number text not null,
  amount integer not null default 10000 check (amount = 10000),
  currency text not null default 'PHP' check (currency = 'PHP'),
  receipt_path text not null,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  admin_note text,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.exam_scanner_manual_payments alter column amount set default 10000;
alter table public.exam_scanner_manual_payments drop constraint if exists exam_scanner_manual_payments_amount_check;
alter table public.exam_scanner_manual_payments add constraint exam_scanner_manual_payments_amount_check check (amount in (29900,10000));
create unique index if not exists exam_scanner_manual_payments_reference_unique on public.exam_scanner_manual_payments (lower(reference_number));
create index if not exists exam_scanner_manual_payments_user_created on public.exam_scanner_manual_payments (user_id, created_at desc);
alter table public.exam_scanner_manual_payments enable row level security;
revoke all on public.exam_scanner_manual_payments from anon, authenticated;

create table if not exists public.exam_scanner_payment_settings (
  id boolean primary key default true check (id),
  gcash_number text not null default '',
  gcash_account_name text not null default '',
  updated_at timestamptz not null default now()
);
alter table public.exam_scanner_payment_settings enable row level security;
revoke all on public.exam_scanner_payment_settings from anon, authenticated;
insert into public.exam_scanner_payment_settings(id) values(true) on conflict(id) do nothing;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('gcash-receipts','gcash-receipts',false,5242880,array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict(id) do update set public=false,file_size_limit=5242880,allowed_mime_types=array['image/jpeg','image/png','image/webp','application/pdf'];

drop policy if exists "Teachers upload own GCash receipts" on storage.objects;
create policy "Teachers upload own GCash receipts" on storage.objects for insert to authenticated
with check (bucket_id='gcash-receipts' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Teachers and admin read GCash receipts" on storage.objects;
create policy "Teachers and admin read GCash receipts" on storage.objects for select to authenticated
using (bucket_id='gcash-receipts' and ((storage.foldername(name))[1]=auth.uid()::text or lower(coalesce(auth.jwt()->>'email',''))='sereguillakimberly98@gmail.com'));

create or replace function public.get_manual_gcash_settings()
returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
declare s public.exam_scanner_payment_settings%rowtype;
begin
  select * into s from public.exam_scanner_payment_settings where id=true;
  return jsonb_build_object('gcash_number',s.gcash_number,'gcash_account_name',s.gcash_account_name,'amount',299,'duration_days',90,'grading_limit',500);
end; $$;
revoke all on function public.get_manual_gcash_settings() from public,anon;
grant execute on function public.get_manual_gcash_settings() to authenticated;

create or replace function public.save_manual_gcash_settings(p_gcash_number text,p_gcash_account_name text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if lower(coalesce(auth.jwt()->>'email','')) <> 'sereguillakimberly98@gmail.com' then raise exception 'Administrator access required'; end if;
  if length(trim(coalesce(p_gcash_number,''))) > 32 or length(trim(coalesce(p_gcash_account_name,''))) > 100 then raise exception 'GCash details are too long'; end if;
  update public.exam_scanner_payment_settings set gcash_number=trim(coalesce(p_gcash_number,'')),gcash_account_name=trim(coalesce(p_gcash_account_name,'')),updated_at=now() where id=true;
  return public.get_manual_gcash_settings();
end; $$;
revoke all on function public.save_manual_gcash_settings(text,text) from public,anon;
grant execute on function public.save_manual_gcash_settings(text,text) to authenticated;

create or replace function public.submit_manual_gcash_payment(p_reference_number text,p_receipt_path text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_uid uuid := auth.uid(); v_id uuid;
begin
  if v_uid is null then raise exception 'Sign in before submitting payment'; end if;
  if length(trim(coalesce(p_reference_number,''))) < 5 or length(trim(p_reference_number)) > 80 then raise exception 'Enter a valid GCash reference number'; end if;
  if p_receipt_path is null or split_part(p_receipt_path,'/',1) <> v_uid::text then raise exception 'Invalid receipt upload'; end if;
  if not exists(select 1 from storage.objects where bucket_id='gcash-receipts' and name=p_receipt_path and owner_id=v_uid::text) then raise exception 'Upload your payment receipt before submitting'; end if;
  insert into public.exam_scanner_manual_payments(user_id,reference_number,receipt_path) values(v_uid,trim(p_reference_number),p_receipt_path) returning id into v_id;
  return jsonb_build_object('id',v_id,'status','pending');
end; $$;
revoke all on function public.submit_manual_gcash_payment(text,text) from public,anon;
grant execute on function public.submit_manual_gcash_payment(text,text) to authenticated;

create or replace function public.get_my_manual_gcash_payments()
returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Sign in required'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'reference_number',p.reference_number,'amount',p.amount,'status',p.status,'admin_note',p.admin_note,'created_at',p.created_at,'reviewed_at',p.reviewed_at) order by p.created_at desc) from public.exam_scanner_manual_payments p where p.user_id=auth.uid()),'[]'::jsonb);
end; $$;
revoke all on function public.get_my_manual_gcash_payments() from public,anon;
grant execute on function public.get_my_manual_gcash_payments() to authenticated;

create or replace function public.admin_list_manual_gcash_payments()
returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
begin
  if lower(coalesce(auth.jwt()->>'email','')) <> 'sereguillakimberly98@gmail.com' then raise exception 'Administrator access required'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'user_id',p.user_id,'email',u.email,'reference_number',p.reference_number,'amount',p.amount,'receipt_path',p.receipt_path,'status',p.status,'admin_note',p.admin_note,'created_at',p.created_at,'reviewed_at',p.reviewed_at) order by p.created_at desc) from public.exam_scanner_manual_payments p join auth.users u on u.id=p.user_id),'[]'::jsonb);
end; $$;
revoke all on function public.admin_list_manual_gcash_payments() from public,anon;
grant execute on function public.admin_list_manual_gcash_payments() to authenticated;

create or replace function public.admin_review_manual_gcash_payment(p_payment_id uuid,p_decision text,p_admin_note text default null)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare p public.exam_scanner_manual_payments%rowtype; v_now timestamptz:=now();
begin
  if lower(coalesce(auth.jwt()->>'email','')) <> 'sereguillakimberly98@gmail.com' then raise exception 'Administrator access required'; end if;
  if p_decision not in ('approved','rejected') then raise exception 'Invalid review decision'; end if;
  select * into p from public.exam_scanner_manual_payments where id=p_payment_id for update;
  if not found then raise exception 'Payment submission not found'; end if;
  if p.status <> 'pending' then raise exception 'This payment has already been reviewed'; end if;
  update public.exam_scanner_manual_payments set status=p_decision,admin_note=left(coalesce(p_admin_note,''),500),reviewed_at=v_now where id=p_payment_id;
  if p_decision='approved' then
    insert into public.exam_scanner_billing(user_id,plan,status,monthly_graded_count,period_start,period_end,last_payment_at,updated_at)
    values(p.user_id,'pro','active',0,v_now,v_now+interval '90 days',v_now,v_now)
    on conflict(user_id) do update set plan='pro',status='active',monthly_graded_count=0,period_start=v_now,period_end=v_now+interval '30 days',last_payment_at=v_now,updated_at=v_now;
  end if;
  return jsonb_build_object('ok',true,'status',p_decision,'user_id',p.user_id);
end; $$;
revoke all on function public.admin_review_manual_gcash_payment(uuid,text,text) from public,anon;
grant execute on function public.admin_review_manual_gcash_payment(uuid,text,text) to authenticated;
