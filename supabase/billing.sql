-- Exam Scanner billing and monthly grading quotas.
-- Run in Supabase Dashboard > SQL Editor. Uses server-side Edge Functions for all writes.

create table if not exists public.exam_scanner_billing (
  user_id uuid primary key references auth.users(id) on delete cascade,
  plan text not null default 'starter' check (plan in ('starter','pro')),
  status text not null default 'active' check (status in ('active','past_due','cancelled')),
  monthly_graded_count integer not null default 0 check (monthly_graded_count >= 0),
  period_start timestamptz not null default date_trunc('month', now()),
  period_end timestamptz not null default (date_trunc('month', now()) + interval '1 month'),
  paymongo_customer_id text,
  last_checkout_session_id text,
  last_payment_at timestamptz,
  updated_at timestamptz not null default now()
);

create table if not exists public.exam_scanner_payment_orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  reference_number text not null unique,
  checkout_session_id text unique,
  amount integer not null check (amount = 29900),
  currency text not null default 'PHP' check (currency = 'PHP'),
  status text not null default 'pending' check (status in ('pending','paid','failed')),
  created_at timestamptz not null default now(),
  paid_at timestamptz
);

create table if not exists public.exam_scanner_payment_events (
  event_id text primary key,
  event_type text not null,
  received_at timestamptz not null default now()
);

alter table public.exam_scanner_billing enable row level security;
alter table public.exam_scanner_payment_orders enable row level security;
alter table public.exam_scanner_payment_events enable row level security;

drop policy if exists "Users read own billing status" on public.exam_scanner_billing;
create policy "Users read own billing status" on public.exam_scanner_billing
  for select to authenticated using ((select auth.uid()) = user_id);
drop policy if exists "Users read own payment orders" on public.exam_scanner_payment_orders;
create policy "Users read own payment orders" on public.exam_scanner_payment_orders
  for select to authenticated using ((select auth.uid()) = user_id);

revoke all on public.exam_scanner_billing from anon, authenticated;
grant select on public.exam_scanner_billing to authenticated;
revoke all on public.exam_scanner_payment_orders from anon, authenticated;
grant select on public.exam_scanner_payment_orders to authenticated;
revoke all on public.exam_scanner_payment_events from anon, authenticated;

create or replace function public.consume_exam_scanner_credit(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_row public.exam_scanner_billing%rowtype;
  v_limit integer;
begin
  insert into public.exam_scanner_billing (user_id)
  values (p_user_id)
  on conflict (user_id) do nothing;

  select * into v_row
  from public.exam_scanner_billing
  where user_id = p_user_id
  for update;

  if v_row.period_end <= now() then
    update public.exam_scanner_billing
    set plan = 'starter',
        status = 'active',
        monthly_graded_count = 0,
        period_start = now(),
        period_end = now() + interval '1 month',
        updated_at = now()
    where user_id = p_user_id
    returning * into v_row;
  end if;

  if v_row.plan = 'pro' and v_row.status = 'active' and v_row.period_end > now() then
    v_limit := 500;
  else
    v_limit := 20;
  end if;

  if v_row.monthly_graded_count >= v_limit then
    return jsonb_build_object(
      'allowed', false,
      'plan', case when v_limit = 500 then 'pro' else 'starter' end,
      'used', v_row.monthly_graded_count,
      'limit', v_limit,
      'period_end', v_row.period_end
    );
  end if;

  update public.exam_scanner_billing
  set monthly_graded_count = monthly_graded_count + 1,
      updated_at = now()
  where user_id = p_user_id
  returning * into v_row;

  return jsonb_build_object(
    'allowed', true,
    'plan', v_row.plan,
    'used', v_row.monthly_graded_count,
    'limit', v_limit,
    'period_end', v_row.period_end
  );
end;
$$;

revoke all on function public.consume_exam_scanner_credit(uuid) from public, anon, authenticated;
grant execute on function public.consume_exam_scanner_credit(uuid) to service_role;

-- Only the webhook Edge Function (using the service-role key) may change plan entitlements.


-- Atomically deduplicate a paid event, mark its order paid, and activate Pro.
create or replace function public.activate_exam_scanner_pro_from_webhook(
  p_event_id text,
  p_event_type text,
  p_reference_number text,
  p_checkout_session_id text,
  p_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_order public.exam_scanner_payment_orders%rowtype;
  v_inserted integer;
  v_now timestamptz := now();
begin
  insert into public.exam_scanner_payment_events(event_id,event_type)
  values(p_event_id,p_event_type)
  on conflict(event_id) do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted = 0 then
    return jsonb_build_object('ok',true,'duplicate',true);
  end if;

  select * into v_order
  from public.exam_scanner_payment_orders
  where reference_number = p_reference_number
    and user_id = p_user_id
    and amount = 29900
  for update;

  if not found then
    raise exception 'Payment order not found or does not match';
  end if;
  if v_order.status = 'paid' then
    return jsonb_build_object('ok',true,'already_paid',true);
  end if;
  if v_order.status <> 'pending' then
    raise exception 'Payment order is not pending';
  end if;

  update public.exam_scanner_payment_orders
  set status = 'paid', paid_at = v_now, checkout_session_id = p_checkout_session_id
  where id = v_order.id;

  insert into public.exam_scanner_billing(
    user_id,plan,status,monthly_graded_count,period_start,period_end,
    last_checkout_session_id,last_payment_at,updated_at
  ) values(
    p_user_id,'pro','active',0,v_now,v_now + interval '30 days',
    p_checkout_session_id,v_now,v_now
  )
  on conflict(user_id) do update set
    plan='pro',status='active',monthly_graded_count=0,
    period_start=excluded.period_start,period_end=excluded.period_end,
    last_checkout_session_id=excluded.last_checkout_session_id,
    last_payment_at=excluded.last_payment_at,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'activated',true);
end;
$$;

revoke all on function public.activate_exam_scanner_pro_from_webhook(text,text,text,text,uuid) from public, anon, authenticated;
grant execute on function public.activate_exam_scanner_pro_from_webhook(text,text,text,text,uuid) to service_role;
