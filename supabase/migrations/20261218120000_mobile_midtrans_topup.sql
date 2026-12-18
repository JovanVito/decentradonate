create table public.mobile_topup_orders (
  id uuid primary key,
  user_id uuid not null references public.mobile_profiles(id) on delete cascade,
  amount bigint not null check (amount in (10000, 50000, 100000, 500000)),
  checkout_url text not null,
  status text not null default 'pending' check (status in ('pending', 'credited', 'failed')),
  created_at timestamptz not null default now()
);
alter table public.mobile_topup_orders enable row level security;
revoke all on public.mobile_topup_orders from public, anon, authenticated;
grant select on public.mobile_topup_orders to authenticated;
grant select, insert, update on public.mobile_topup_orders to service_role;
create policy own_topup_orders on public.mobile_topup_orders
  for select to authenticated using (user_id = (select auth.uid()));
create index mobile_topup_orders_user_created on public.mobile_topup_orders(user_id, created_at desc);

create function public.mobile_credit_midtrans_topup(p_order uuid)
returns text language plpgsql security invoker set search_path = '' as $$
declare
  v_order public.mobile_topup_orders%rowtype;
begin
  select * into v_order from public.mobile_topup_orders where id = p_order for update;
  if not found then raise exception 'Top up tidak ditemukan'; end if;
  if v_order.status = 'credited' then return 'credited'; end if;
  insert into public.mobile_topups(id, user_id, amount) values (p_order, v_order.user_id, v_order.amount);
  update public.mobile_profiles set balance = balance + v_order.amount where id = v_order.user_id;
  if not found then raise exception 'Profil top up tidak ditemukan'; end if;
  update public.mobile_topup_orders set status = 'credited' where id = p_order;
  return 'credited';
end $$;
revoke all on function public.mobile_credit_midtrans_topup(uuid) from public, anon, authenticated;
grant execute on function public.mobile_credit_midtrans_topup(uuid) to service_role;
