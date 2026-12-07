-- Prepaid GCash wallet: one approved peso adds one answer-sheet credit.
create table if not exists public.exam_scanner_prepaid_wallets (
  user_id uuid primary key references auth.users(id) on delete cascade,
  balance integer not null default 0 check (balance >= 0),
  updated_at timestamptz not null default now()
);
create table if not exists public.exam_scanner_prepaid_topups (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  amount_pesos integer not null check (amount_pesos between 1 and 100000),
  reference_number text not null,
  receipt_path text not null,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  admin_note text,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz
);
create unique index if not exists exam_scanner_prepaid_topups_reference_unique on public.exam_scanner_prepaid_topups(lower(reference_number));
create index if not exists exam_scanner_prepaid_topups_user_created on public.exam_scanner_prepaid_topups(user_id,created_at desc);
create table if not exists public.exam_scanner_prepaid_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  amount integer not null,
  transaction_type text not null check (transaction_type in ('topup','scan')),
  topup_id uuid references public.exam_scanner_prepaid_topups(id),
  created_at timestamptz not null default now()
);
create index if not exists exam_scanner_prepaid_transactions_user_created on public.exam_scanner_prepaid_transactions(user_id,created_at desc);
alter table public.exam_scanner_prepaid_wallets enable row level security;
alter table public.exam_scanner_prepaid_topups enable row level security;
alter table public.exam_scanner_prepaid_transactions enable row level security;
drop policy if exists "Teachers read own prepaid wallet" on public.exam_scanner_prepaid_wallets;
create policy "Teachers read own prepaid wallet" on public.exam_scanner_prepaid_wallets for select to authenticated using ((select auth.uid())=user_id);
drop policy if exists "Teachers read own prepaid topups" on public.exam_scanner_prepaid_topups;
create policy "Teachers read own prepaid topups" on public.exam_scanner_prepaid_topups for select to authenticated using ((select auth.uid())=user_id);
drop policy if exists "Teachers read own prepaid transactions" on public.exam_scanner_prepaid_transactions;
create policy "Teachers read own prepaid transactions" on public.exam_scanner_prepaid_transactions for select to authenticated using ((select auth.uid())=user_id);
revoke all on public.exam_scanner_prepaid_wallets,public.exam_scanner_prepaid_topups,public.exam_scanner_prepaid_transactions from anon,authenticated;
grant select on public.exam_scanner_prepaid_wallets,public.exam_scanner_prepaid_topups,public.exam_scanner_prepaid_transactions to authenticated;

create or replace function public.get_my_prepaid_wallet()
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_balance integer:=0;
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 select balance into v_balance from public.exam_scanner_prepaid_wallets where user_id=auth.uid();
 return jsonb_build_object('balance',coalesce(v_balance,0),'price_per_sheet',1);
end; $$;
revoke all on function public.get_my_prepaid_wallet() from public,anon;
grant execute on function public.get_my_prepaid_wallet() to authenticated;

create or replace function public.submit_prepaid_topup(p_amount_pesos integer,p_reference_number text,p_receipt_path text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_uid uuid:=auth.uid(); v_id uuid; v_ref text:=trim(coalesce(p_reference_number,''));
begin
 if v_uid is null then raise exception 'Sign in before submitting a prepaid top-up'; end if;
 if p_amount_pesos is null or p_amount_pesos<1 or p_amount_pesos>100000 then raise exception 'Enter a top-up amount from ₱1 to ₱100,000'; end if;
 if length(v_ref)<5 or length(v_ref)>80 then raise exception 'Enter a valid GCash reference number'; end if;
 if p_receipt_path is null or split_part(p_receipt_path,'/',1)<>v_uid::text then raise exception 'Invalid receipt upload'; end if;
 if not exists(select 1 from storage.objects where bucket_id='gcash-receipts' and name=p_receipt_path and owner_id=v_uid::text) then raise exception 'Upload your GCash receipt before submitting'; end if;
 if exists(select 1 from public.exam_scanner_manual_payments where lower(reference_number)=lower(v_ref)) or exists(select 1 from public.exam_scanner_prepaid_topups where lower(reference_number)=lower(v_ref)) then raise exception 'This GCash reference number has already been submitted'; end if;
 insert into public.exam_scanner_prepaid_topups(user_id,amount_pesos,reference_number,receipt_path) values(v_uid,p_amount_pesos,v_ref,p_receipt_path) returning id into v_id;
 return jsonb_build_object('id',v_id,'status','pending','sheets',p_amount_pesos);
end; $$;
revoke all on function public.submit_prepaid_topup(integer,text,text) from public,anon;
grant execute on function public.submit_prepaid_topup(integer,text,text) to authenticated;

create or replace function public.get_my_prepaid_topups()
returns jsonb language sql stable security definer set search_path=public,pg_temp as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'amount_pesos',amount_pesos,'reference_number',reference_number,'status',status,'admin_note',admin_note,'created_at',created_at) order by created_at desc),'[]'::jsonb)
 from public.exam_scanner_prepaid_topups where user_id=auth.uid();
$$;
revoke all on function public.get_my_prepaid_topups() from public,anon;
grant execute on function public.get_my_prepaid_topups() to authenticated;

create or replace function public.admin_list_prepaid_topups()
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if lower(coalesce(auth.jwt()->>'email',''))<>'sereguillakimberly98@gmail.com' then raise exception 'Administrator access required'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'user_id',t.user_id,'email',u.email,'amount_pesos',t.amount_pesos,'reference_number',t.reference_number,'receipt_path',t.receipt_path,'status',t.status,'admin_note',t.admin_note,'created_at',t.created_at) order by t.created_at desc) from public.exam_scanner_prepaid_topups t join auth.users u on u.id=t.user_id),'[]'::jsonb);
end; $$;
revoke all on function public.admin_list_prepaid_topups() from public,anon;
grant execute on function public.admin_list_prepaid_topups() to authenticated;

create or replace function public.admin_review_prepaid_topup(p_topup_id uuid,p_decision text,p_admin_note text default null)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare t public.exam_scanner_prepaid_topups%rowtype; v_balance integer;
begin
 if lower(coalesce(auth.jwt()->>'email',''))<>'sereguillakimberly98@gmail.com' then raise exception 'Administrator access required'; end if;
 if p_decision not in ('approved','rejected') then raise exception 'Invalid review decision'; end if;
 select * into t from public.exam_scanner_prepaid_topups where id=p_topup_id for update;
 if not found then raise exception 'Prepaid top-up not found'; end if;
 if t.status<>'pending' then raise exception 'This top-up has already been reviewed'; end if;
 update public.exam_scanner_prepaid_topups set status=p_decision,admin_note=left(coalesce(p_admin_note,''),500),reviewed_at=now() where id=t.id;
 if p_decision='approved' then
  insert into public.exam_scanner_prepaid_wallets(user_id,balance,updated_at) values(t.user_id,t.amount_pesos,now())
  on conflict(user_id) do update set balance=public.exam_scanner_prepaid_wallets.balance+excluded.balance,updated_at=now() returning balance into v_balance;
  insert into public.exam_scanner_prepaid_transactions(user_id,amount,transaction_type,topup_id) values(t.user_id,t.amount_pesos,'topup',t.id);
 else select balance into v_balance from public.exam_scanner_prepaid_wallets where user_id=t.user_id;
 end if;
 return jsonb_build_object('ok',true,'status',p_decision,'credited_sheets',case when p_decision='approved' then t.amount_pesos else 0 end,'wallet_balance',coalesce(v_balance,0));
end; $$;
revoke all on function public.admin_review_prepaid_topup(uuid,text,text) from public,anon;
grant execute on function public.admin_review_prepaid_topup(uuid,text,text) to authenticated;

-- The teacher can choose prepaid-first mode; otherwise free/Pro monthly quota is used first.
drop function if exists public.consume_exam_scanner_credit(uuid);
create function public.consume_exam_scanner_credit(p_user_id uuid,p_prefer_prepaid boolean default false)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_row public.exam_scanner_billing%rowtype; v_limit integer; v_wallet integer:=0;
begin
 if p_user_id is null then raise exception 'User is required'; end if;
 insert into public.exam_scanner_billing(user_id) values(p_user_id) on conflict(user_id) do nothing;
 select * into v_row from public.exam_scanner_billing where user_id=p_user_id for update;
 if v_row.period_end<=now() then
  update public.exam_scanner_billing set plan='starter',status='active',monthly_graded_count=0,period_start=now(),period_end=now()+interval '1 month',updated_at=now() where user_id=p_user_id returning * into v_row;
 end if;
 if v_row.plan='pro' and v_row.status='active' and v_row.period_end>now() then v_limit:=500; else v_limit:=20; end if;
 if p_prefer_prepaid then
  insert into public.exam_scanner_prepaid_wallets(user_id,balance) values(p_user_id,0) on conflict(user_id) do nothing;
  select balance into v_wallet from public.exam_scanner_prepaid_wallets where user_id=p_user_id for update;
  if v_wallet>0 then
   update public.exam_scanner_prepaid_wallets set balance=balance-1,updated_at=now() where user_id=p_user_id returning balance into v_wallet;
   insert into public.exam_scanner_prepaid_transactions(user_id,amount,transaction_type) values(p_user_id,-1,'scan');
   return jsonb_build_object('allowed',true,'plan',v_row.plan,'used',v_row.monthly_graded_count,'limit',v_limit,'period_end',v_row.period_end,'billing_source','prepaid','wallet_balance',v_wallet);
  end if;
  return jsonb_build_object('allowed',false,'plan',v_row.plan,'used',v_row.monthly_graded_count,'limit',v_limit,'period_end',v_row.period_end,'wallet_balance',0,'prepaid_required',true);
 end if;
 if v_row.monthly_graded_count<v_limit then
  update public.exam_scanner_billing set monthly_graded_count=monthly_graded_count+1,updated_at=now() where user_id=p_user_id returning * into v_row;
  return jsonb_build_object('allowed',true,'plan',v_row.plan,'used',v_row.monthly_graded_count,'limit',v_limit,'period_end',v_row.period_end,'billing_source',case when v_limit=500 then 'pro' else 'starter' end);
 end if;
 insert into public.exam_scanner_prepaid_wallets(user_id,balance) values(p_user_id,0) on conflict(user_id) do nothing;
 select balance into v_wallet from public.exam_scanner_prepaid_wallets where user_id=p_user_id for update;
 if v_wallet>0 then
  update public.exam_scanner_prepaid_wallets set balance=balance-1,updated_at=now() where user_id=p_user_id returning balance into v_wallet;
  insert into public.exam_scanner_prepaid_transactions(user_id,amount,transaction_type) values(p_user_id,-1,'scan');
  return jsonb_build_object('allowed',true,'plan',v_row.plan,'used',v_row.monthly_graded_count,'limit',v_limit,'period_end',v_row.period_end,'billing_source','prepaid','wallet_balance',v_wallet);
 end if;
 return jsonb_build_object('allowed',false,'plan',v_row.plan,'used',v_row.monthly_graded_count,'limit',v_limit,'period_end',v_row.period_end,'wallet_balance',0,'prepaid_required',true);
end; $$;
revoke all on function public.consume_exam_scanner_credit(uuid,boolean) from public,anon,authenticated;
grant execute on function public.consume_exam_scanner_credit(uuid,boolean) to service_role;
