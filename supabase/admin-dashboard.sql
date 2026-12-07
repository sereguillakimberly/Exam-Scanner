-- Secure administrator overview for Exam Scanner.
-- Only the exact administrator identity can read account-level subscription metrics.
create or replace function public.admin_get_exam_scanner_overview(
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
  v_limit integer := least(greatest(coalesce(p_limit,25),1),100);
  v_offset integer := greatest(coalesce(p_offset,0),0);
  v_total integer := 0;
  v_teachers jsonb := '[]'::jsonb;
  v_summary jsonb;
begin
  if auth.uid() is null or v_email <> 'sereguillakimberly98@gmail.com' then
    raise exception 'Administrator access required';
  end if;

  select count(*)::integer
    into v_total
  from auth.users u
  where lower(coalesce(u.email,'')) not in ('sereguillakimberly98@gmail.com','sereguillak@gmail.com')
    and (
      nullif(trim(coalesce(p_search,'')),'') is null
      or u.email ilike '%' || trim(p_search) || '%'
    );

  select jsonb_build_object(
    'registered_teachers', count(*)::integer,
    'active_pro', count(*) filter (
      where b.plan='pro' and b.status='active' and b.period_end > now()
    )::integer,
    'expired_pro', count(*) filter (
      where b.plan='pro' and b.period_end <= now()
    )::integer,
    'inactive', count(*) filter (
      where b.status in ('past_due','cancelled')
    )::integer,
    'starter', count(*) filter (
      where b.user_id is null
         or b.plan='starter'
         or (b.plan='pro' and b.period_end > now() and b.status='active') is false
    )::integer,
    'pending_payments', (
      select count(*)::integer
      from public.exam_scanner_manual_payments mp
      where mp.status='pending'
    ),
    'approved_manual_payments', (
      select count(*)::integer
      from public.exam_scanner_manual_payments mp
      where mp.status='approved'
    ),
    'rejected_manual_payments', (
      select count(*)::integer
      from public.exam_scanner_manual_payments mp
      where mp.status='rejected'
    ),
    'revenue_php', round((
      coalesce((
        select sum(paid.amount)::numeric
        from (
          select mp.amount
          from public.exam_scanner_manual_payments mp
          where mp.status='approved'
          union all
          select po.amount
          from public.exam_scanner_payment_orders po
          where po.status='paid'
        ) paid
      ),0) / 100
    ),2),
    'paid_transactions', (
      (select count(*) from public.exam_scanner_manual_payments mp where mp.status='approved')
      + (select count(*) from public.exam_scanner_payment_orders po where po.status='paid')
    )::integer
  )
  into v_summary
  from auth.users u
  left join public.exam_scanner_billing b on b.user_id=u.id
  where lower(coalesce(u.email,'')) not in ('sereguillakimberly98@gmail.com','sereguillak@gmail.com');

  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc),'[]'::jsonb)
    into v_teachers
  from (
    select
      u.id as user_id,
      u.email,
      u.created_at,
      case
        when b.plan='pro' and b.status='active' and b.period_end > now() then 'Pro Teacher'
        when b.plan='pro' and b.period_end <= now() then 'Pro expired'
        when b.status in ('past_due','cancelled') then 'Inactive'
        else 'Starter'
      end as plan_label,
      case
        when b.plan='pro' and b.status='active' and b.period_end > now() then 'active'
        when b.plan='pro' and b.period_end <= now() then 'expired'
        when b.status in ('past_due','cancelled') then 'inactive'
        else 'starter'
      end as subscription_status,
      coalesce(b.monthly_graded_count,0)::integer as monthly_graded_count,
      case
        when b.plan='pro' and b.status='active' and b.period_end > now() then 500
        else 20
      end as grading_limit,
      b.period_end,
      b.last_payment_at
    from auth.users u
    left join public.exam_scanner_billing b on b.user_id=u.id
    where lower(coalesce(u.email,'')) not in ('sereguillakimberly98@gmail.com','sereguillak@gmail.com')
      and (
        nullif(trim(coalesce(p_search,'')),'') is null
        or u.email ilike '%' || trim(p_search) || '%'
      )
    order by u.created_at desc
    limit v_limit offset v_offset
  ) t;

  return jsonb_build_object(
    'summary', v_summary,
    'teachers', v_teachers,
    'pagination', jsonb_build_object(
      'offset', v_offset,
      'limit', v_limit,
      'total', v_total
    )
  );
end;
$$;

revoke all on function public.admin_get_exam_scanner_overview(text,integer,integer) from public, anon;
grant execute on function public.admin_get_exam_scanner_overview(text,integer,integer) to authenticated;
