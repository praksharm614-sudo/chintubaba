create table public.payment_orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  provider_order_id text not null unique check (provider_order_id ~ '^FAM_[A-F0-9]{8}$'),
  amount numeric(8,2) not null check (amount >= 69),
  status text not null default 'PENDING' check (status in ('PENDING', 'PAID', 'CANCELLED', 'EXPIRED')),
  expires_at timestamptz not null,
  paid_at timestamptz,
  paid_until timestamptz,
  created_at timestamptz not null default now()
);

alter table public.payment_orders enable row level security;
revoke all on public.payment_orders from public, anon;
grant select on public.payment_orders to authenticated;
create policy "payment_orders_read_own"
  on public.payment_orders for select to authenticated
  using (auth.uid() = user_id);

create or replace function app_private.activate_match_subscription(
  p_user_id uuid,
  p_provider_order_id text,
  p_paid_at timestamptz
)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.payment_orders%rowtype;
  v_paid_until timestamptz;
begin
  if auth.role() <> 'service_role' then raise exception 'Service role required'; end if;
  select * into v_order from public.payment_orders
    where provider_order_id = p_provider_order_id and user_id = p_user_id
    for update;
  if not found then raise exception 'Payment order not found'; end if;
  if v_order.status = 'PAID' then return v_order.paid_until; end if;
  if v_order.status <> 'PENDING' then raise exception 'Payment order is not pending'; end if;

  select greatest(coalesce(paid_until, now()), now()) + interval '3 months'
    into v_paid_until
    from public.match_usage where user_id = p_user_id;
  if v_paid_until is null then v_paid_until := now() + interval '3 months'; end if;

  insert into public.match_usage(user_id, paid_until, updated_at)
    values (p_user_id, v_paid_until, now())
    on conflict (user_id) do update set paid_until = excluded.paid_until, updated_at = now();

  update public.payment_orders
    set status = 'PAID', paid_at = p_paid_at, paid_until = v_paid_until
    where id = v_order.id;
  return v_paid_until;
end;
$$;

revoke all on function app_private.activate_match_subscription(uuid, text, timestamptz) from public, anon, authenticated;
grant usage on schema app_private to service_role;
grant execute on function app_private.activate_match_subscription(uuid, text, timestamptz) to service_role;
