-- Additive customer returns workflow. Run after supabase/schema.sql.
-- Requests do not issue refunds or change stock until staff inspects and processes them.
begin;

alter table public.customer_pickup_orders
  add column if not exists picked_up_at timestamptz;

create table if not exists public.customer_return_requests (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.customer_pickup_orders(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  product_id text not null,
  quantity integer not null check (quantity > 0),
  reason_code text not null,
  status text not null default 'pending' check (status in ('pending','processed','rejected')),
  created_at timestamptz not null default now(),
  processed_at timestamptz
);
create index if not exists customer_return_requests_order_idx
  on public.customer_return_requests(order_id, product_id, status);
create index if not exists customer_return_requests_owner_idx
  on public.customer_return_requests(customer_id, created_at desc);

alter table public.customer_return_requests enable row level security;
drop policy if exists "customers read own return requests" on public.customer_return_requests;
drop policy if exists "employees read return requests" on public.customer_return_requests;
create policy "customers read own return requests" on public.customer_return_requests
  for select to authenticated using (customer_id = auth.uid() and public.is_wat_customer());
create policy "employees read return requests" on public.customer_return_requests
  for select to authenticated using (public.is_wat_employee());
revoke all on public.customer_return_requests from anon, authenticated;
grant select on public.customer_return_requests to authenticated;

create or replace function public.complete_pickup_order(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.is_wat_customer() then raise exception 'Customer account required'; end if;
  update public.customer_pickup_orders
     set status = 'closed', picked_up_at = coalesce(picked_up_at, now())
   where id = p_order_id and customer_id = auth.uid() and status = 'fulfilled';
  if not found then raise exception 'This order is not ready for pickup or cannot be confirmed'; end if;
end;
$$;
revoke all on function public.complete_pickup_order(uuid) from public, anon;
grant execute on function public.complete_pickup_order(uuid) to authenticated;

create or replace function public.request_customer_return(
  p_order_id uuid,
  p_product_id text,
  p_quantity integer,
  p_reason_code text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_order public.customer_pickup_orders%rowtype;
  v_ordered_qty integer;
  v_already_requested integer;
  v_request_id uuid;
begin
  if not public.is_wat_customer() then raise exception 'Customer account required'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Return quantity must be at least one'; end if;
  if coalesce(length(trim(p_reason_code)), 0) = 0 then raise exception 'Choose a return reason'; end if;

  select * into v_order
    from public.customer_pickup_orders
   where id = p_order_id and customer_id = auth.uid()
   for update;
  if not found or v_order.status <> 'closed' or v_order.picked_up_at is null then
    raise exception 'Only picked-up orders can be returned';
  end if;
  if v_order.picked_up_at > now() or v_order.picked_up_at < now() - interval '30 days' then
    raise exception 'The 30-day return window has ended';
  end if;

  select coalesce(sum((line->>'quantity')::integer), 0)::integer into v_ordered_qty
    from jsonb_array_elements(v_order.lines) line
   where line->>'product_id' = p_product_id;
  if v_ordered_qty = 0 then raise exception 'This item is not on the selected order'; end if;

  select coalesce(sum(quantity), 0)::integer into v_already_requested
    from public.customer_return_requests
   where order_id = p_order_id and product_id = p_product_id
     and status in ('pending','processed');
  if v_already_requested + p_quantity > v_ordered_qty then
    raise exception 'Return quantity exceeds the remaining quantity on this order';
  end if;

  insert into public.customer_return_requests(order_id, customer_id, product_id, quantity, reason_code)
  values(p_order_id, auth.uid(), p_product_id, p_quantity, trim(p_reason_code))
  returning id into v_request_id;
  return v_request_id;
end;
$$;
revoke all on function public.request_customer_return(uuid,text,integer,text) from public, anon;
grant execute on function public.request_customer_return(uuid,text,integer,text) to authenticated;

create or replace function public.complete_customer_return_request(p_request_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.is_wat_employee() then raise exception 'Employee account required'; end if;
  update public.customer_return_requests
     set status = 'processed', processed_at = now()
   where id = p_request_id and status = 'pending';
  if not found then raise exception 'Return request is no longer pending'; end if;
end;
$$;
revoke all on function public.complete_customer_return_request(uuid) from public, anon;
grant execute on function public.complete_customer_return_request(uuid) to authenticated;

do $$ begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='customer_return_requests') then
    alter publication supabase_realtime add table public.customer_return_requests;
  end if;
end $$;

commit;
