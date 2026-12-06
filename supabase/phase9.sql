-- Phase 9: secure owner/administrator billing summary.
-- Run after supabase/billing.sql and supabase/accounts.sql.

create or replace function public.get_exam_scanner_admin_billing_summary(p_admin_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_role text;
  v_email text;
  v_result jsonb;
begin
  select role, lower(email) into v_role, v_email
  from public.exam_scanner_profiles
  where id = p_admin_user_id;

  if not found or (v_role <> 'admin' and v_email <> 'sereguillakimberly98@gmail.com') then
    raise exception 'Administrator permission is required';
  end if;

  select jsonb_build_object(
    'total_accounts', (select count(*) from public.exam_scanner_profiles),
    'teacher_accounts', (select count(*) from public.exam_scanner_profiles where role = 'teacher'),
    'admin_accounts', (select count(*) from public.exam_scanner_profiles where role = 'admin'),
    'active_pro_accounts', (
      select count(*) from public.exam_scanner_billing
      where plan = 'pro' and status = 'active' and period_end > now()
    ) + (select count(*) from public.exam_scanner_profiles where lower(email) = 'sereguillakimberly98@gmail.com'),
    'total_paid_orders', (select count(*) from public.exam_scanner_payment_orders where status = 'paid'),
    'total_gross_centavos', coalesce((
      select sum(amount) from public.exam_scanner_payment_orders where status = 'paid'
    ), 0),
    'last_30_days_gross_centavos', coalesce((
      select sum(amount) from public.exam_scanner_payment_orders
      where status = 'paid' and paid_at >= now() - interval '30 days'
    ), 0)
  ) into v_result;

  return v_result;
end;
$$;

revoke all on function public.get_exam_scanner_admin_billing_summary(uuid) from public, anon, authenticated;
grant execute on function public.get_exam_scanner_admin_billing_summary(uuid) to service_role;
