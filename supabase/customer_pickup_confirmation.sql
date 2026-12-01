-- Customer self-service pickup confirmation.
-- Additive change: preserves all existing orders and only permits the signed-in
-- customer to move their own fulfilled order to the existing `closed` status.
begin;

alter table public.customer_pickup_orders
  add column if not exists picked_up_at timestamptz;

create or replace function public.complete_pickup_order(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.is_wat_customer() then
    raise exception 'Customer account required';
  end if;

  update public.customer_pickup_orders
     set status = 'closed', picked_up_at = coalesce(picked_up_at, now())
   where id = p_order_id
     and customer_id = auth.uid()
     and status = 'fulfilled';

  if not found then
    raise exception 'This order is not ready for pickup or cannot be confirmed';
  end if;
end;
$$;

comment on function public.complete_pickup_order(uuid) is
  'Allows a customer to confirm pickup of their own fulfilled order; retains the order record and inventory/financial history.';

revoke all on function public.complete_pickup_order(uuid) from public, anon;
grant execute on function public.complete_pickup_order(uuid) to authenticated;

commit;
