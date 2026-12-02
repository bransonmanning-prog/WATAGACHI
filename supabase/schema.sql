-- WATAGACHI class-project starter schema (illustrative; review before use).
-- Paste into a new Supabase project's SQL Editor after reviewing IDs and policy needs.

create extension if not exists pgcrypto;

create table if not exists public.items (
  id uuid primary key default gen_random_uuid(),
  sku text not null unique,
  name text not null,
  item_type text not null check (item_type in ('parent','component')),
  size_oz numeric,
  colors text[] not null default '{}',
  retail_price numeric(12,2),
  unit_cost numeric(12,4),
  lead_time_days integer not null default 0 check (lead_time_days >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.bom_lines (
  id uuid primary key default gen_random_uuid(),
  parent_item_id uuid not null references public.items(id) on delete cascade,
  component_item_id uuid not null references public.items(id),
  quantity_per numeric(12,4) not null check (quantity_per > 0),
  unique(parent_item_id, component_item_id),
  check (parent_item_id <> component_item_id)
);

create table if not exists public.locations (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null
);

create table if not exists public.inventory_balances (
  item_id uuid not null references public.items(id),
  location_id uuid not null references public.locations(id),
  quantity_on_hand numeric(12,3) not null default 0,
  average_unit_cost numeric(12,4) not null default 0,
  updated_at timestamptz not null default now(),
  primary key (item_id, location_id)
);

create table if not exists public.suppliers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  quoted_lead_time_days integer not null default 0,
  payment_terms text,
  created_at timestamptz not null default now()
);

create table if not exists public.purchase_orders (
  id uuid primary key default gen_random_uuid(),
  po_number text not null unique,
  supplier_id uuid references public.suppliers(id),
  status text not null check (status in ('draft','sent','partially_received','received','closed','cancelled')),
  ordered_at date,
  expected_at date,
  received_at date,
  created_at timestamptz not null default now()
);

create table if not exists public.purchase_order_lines (
  id uuid primary key default gen_random_uuid(),
  purchase_order_id uuid not null references public.purchase_orders(id) on delete cascade,
  item_id uuid not null references public.items(id),
  quantity_ordered numeric(12,3) not null check (quantity_ordered > 0),
  quantity_received numeric(12,3) not null default 0 check (quantity_received >= 0),
  unit_cost numeric(12,4) not null default 0
);

create table if not exists public.sales_orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null unique,
  customer_name text not null,
  required_at date not null,
  status text not null check (status in ('draft','confirmed','fulfilled','closed','cancelled')),
  created_at timestamptz not null default now()
);

create table if not exists public.sales_order_lines (
  id uuid primary key default gen_random_uuid(),
  sales_order_id uuid not null references public.sales_orders(id) on delete cascade,
  item_id uuid not null references public.items(id),
  quantity numeric(12,3) not null check (quantity > 0),
  unit_price numeric(12,2) not null default 0
);

create table if not exists public.financial_transactions (
  id uuid primary key default gen_random_uuid(),
  occurred_at timestamptz not null default now(),
  source_type text not null check (source_type in ('sale','return','receipt','adjustment','expense')),
  source_id uuid,
  account_code text not null,
  debit numeric(12,2) not null default 0,
  credit numeric(12,2) not null default 0,
  item_id uuid references public.items(id),
  location_id uuid references public.locations(id),
  note text
);

create index if not exists sales_orders_status_required_idx on public.sales_orders(status, required_at);
create index if not exists purchase_orders_status_expected_idx on public.purchase_orders(status, expected_at);
create index if not exists financial_transactions_occurred_idx on public.financial_transactions(occurred_at);

-- For a class demo, configure Supabase Auth and explicit RLS policies before sharing.
-- The schema intentionally does not enable broad public write access.

-- WATAGACHI additions for the integrated class-project preview.
-- The browser app can share its complete editable state through erp_state.
-- The normalized tables below are available for migration from the snapshot
-- once the team settles the final entities and RPCs.

alter table public.items add column if not exists barcode text unique;
alter table public.suppliers add column if not exists contact_name text;
alter table public.suppliers add column if not exists email text;
alter table public.suppliers add column if not exists payment_terms_days integer not null default 30;
alter table public.inventory_balances add column if not exists quantity_reserved numeric(12,3) not null default 0;
alter table public.purchase_orders add column if not exists invoice_date date;
alter table public.purchase_orders add column if not exists payment_status text not null default 'not_due';
alter table public.purchase_orders add column if not exists amount_paid numeric(12,2) not null default 0;
alter table public.sales_orders add column if not exists location_id uuid references public.locations(id);
alter table public.sales_orders add column if not exists fulfilled_at timestamptz;

create table if not exists public.production_orders (
  id uuid primary key default gen_random_uuid(),
  work_order_number text not null unique,
  parent_item_id uuid not null references public.items(id),
  location_id uuid not null references public.locations(id),
  quantity_started numeric(12,3) not null check (quantity_started > 0),
  quantity_good numeric(12,3) not null default 0,
  quantity_scrapped numeric(12,3) not null default 0,
  quantity_reworked numeric(12,3) not null default 0,
  quality_reason text,
  status text not null check (status in ('draft','issued','completed','cancelled')),
  started_at timestamptz,
  finished_at timestamptz,
  rolled_unit_cost numeric(12,4) not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.customer_returns (
  id uuid primary key default gen_random_uuid(),
  return_number text not null unique,
  sales_order_id uuid references public.sales_orders(id),
  item_id uuid not null references public.items(id),
  location_id uuid not null references public.locations(id),
  quantity numeric(12,3) not null check (quantity > 0),
  reason_code text not null,
  disposition text not null check (disposition in ('restock','scrap','rework')),
  exchange_item_id uuid references public.items(id),
  revenue_reversal numeric(12,2) not null default 0,
  cost_reversal numeric(12,2) not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.inventory_adjustments (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.items(id),
  location_id uuid not null references public.locations(id),
  quantity_delta numeric(12,3) not null,
  reason_code text not null,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.inventory_transfers (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.items(id),
  from_location_id uuid not null references public.locations(id),
  to_location_id uuid not null references public.locations(id),
  quantity numeric(12,3) not null check (quantity > 0),
  reason text not null,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  check (from_location_id <> to_location_id)
);

create table if not exists public.supplier_payment_events (
  id uuid primary key default gen_random_uuid(),
  purchase_order_id uuid not null references public.purchase_orders(id),
  amount numeric(12,2) not null check (amount >= 0),
  paid_at date,
  due_at date not null,
  payment_status text not null check (payment_status in ('unpaid','partial','paid')),
  reference text
);

create table if not exists public.inventory_ordering_settings (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null unique references public.items(id),
  ordering_cost numeric(12,2) not null default 0,
  annual_holding_rate numeric(8,5) not null default .22,
  review_period_days integer not null default 7,
  safety_stock_days integer not null default 5,
  last_reviewed_at date
);

create table if not exists public.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  role text not null default 'staff' check (role in ('admin','manager','staff','customer')),
  created_at timestamptz not null default now()
);

-- Employee and customer accounts have separate authorization roles.
-- Existing profile roles and the erp_state payload are preserved.
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check
  check (role in ('admin','manager','staff','customer'));
alter table public.profiles alter column role set default 'customer';

-- One shared WATAGACHI snapshot lets the static preview sync edits in real time.
-- Only signed-in Supabase users can read or write it; never enable anon writes.
create table if not exists public.erp_state (
  id text primary key check (id = 'watagachi'),
  payload jsonb not null check (jsonb_typeof(payload) = 'object'),
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);
create or replace function public.touch_erp_state_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end;
$$;
drop trigger if exists erp_state_touch_updated_at on public.erp_state;
create trigger erp_state_touch_updated_at before update on public.erp_state
for each row execute function public.touch_erp_state_updated_at();

alter table public.erp_state enable row level security;
drop policy if exists "team members can read WATAGACHI state" on public.erp_state;
drop policy if exists "team members can write WATAGACHI state" on public.erp_state;
create policy "team members can read WATAGACHI state" on public.erp_state
  for select to authenticated using (true);
create policy "team members can write WATAGACHI state" on public.erp_state
  for all to authenticated using (true) with check (true);
grant select, insert, update on public.erp_state to authenticated;

alter table public.profiles enable row level security;
drop policy if exists "users read own profile" on public.profiles;
drop policy if exists "users create own profile" on public.profiles;
create policy "users read own profile" on public.profiles
  for select to authenticated using (user_id = auth.uid());
create policy "users create own profile" on public.profiles
  for insert to authenticated with check (user_id = auth.uid() and role = 'staff');
grant select, insert on public.profiles to authenticated;

-- Enable row-level protection for future relational reads/writes. The prototype
-- currently writes only erp_state; use authenticated-only policies when you
-- migrate the app to direct table operations.
alter table public.production_orders enable row level security;
alter table public.customer_returns enable row level security;
alter table public.inventory_adjustments enable row level security;
alter table public.inventory_transfers enable row level security;
alter table public.supplier_payment_events enable row level security;
alter table public.inventory_ordering_settings enable row level security;

-- Realtime publication enables other signed-in tabs/devices to receive updates.
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'erp_state') then
    alter publication supabase_realtime add table public.erp_state;
  end if;
end $$;

-- Match the app's explicit order lifecycle while retaining the original draft state.
alter table public.sales_orders drop constraint if exists sales_orders_status_check;
alter table public.sales_orders add constraint sales_orders_status_check
  check (status in ('draft','order_placed','confirmed','fulfilled','closed','cancelled'));

-- Customer sign-ups remain customer-only. The employee sign-in and Create Logins
-- forms tag employee sign-ups explicitly so they can open the employee workspace.
-- Email confirmation remains controlled by the project's Supabase Auth settings.
create or replace function public.handle_new_wat_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (user_id, display_name, role)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1)),
    case when new.raw_user_meta_data->>'account_type' = 'employee' then 'staff' else 'customer' end
  )
  on conflict (user_id) do nothing;
  return new;
end;
$$;
drop trigger if exists on_wat_user_created on auth.users;
create trigger on_wat_user_created after insert on auth.users
for each row execute function public.handle_new_wat_user();

create or replace function public.is_wat_employee()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where user_id=auth.uid() and role in ('admin','manager','staff'));
$$;
create or replace function public.is_wat_customer()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where user_id=auth.uid() and role='customer');
$$;
create or replace function public.is_wat_authenticated_user()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_wat_employee();
$$;
grant execute on function public.is_wat_authenticated_user() to authenticated;
grant execute on function public.is_wat_employee() to authenticated;
grant execute on function public.is_wat_customer() to authenticated;
drop policy if exists "team members can read WATAGACHI state" on public.erp_state;
drop policy if exists "team members can write WATAGACHI state" on public.erp_state;
create policy "team members can read WATAGACHI state" on public.erp_state
  for select to authenticated using (public.is_wat_authenticated_user());
create policy "team members can write WATAGACHI state" on public.erp_state
  for all to authenticated using (public.is_wat_authenticated_user()) with check (public.is_wat_authenticated_user());

drop policy if exists "users create own profile" on public.profiles;
revoke insert, update, delete on public.profiles from authenticated;
grant select on public.profiles to authenticated;

-- Private pickup orders are separate from the employee ERP snapshot. This migration
-- deliberately leaves public.erp_state.payload untouched.
create table if not exists public.customer_pickup_orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null unique,
  customer_id uuid not null references auth.users(id) on delete cascade,
  customer_label text not null,
  location_id text not null,
  lines jsonb not null check (jsonb_typeof(lines) = 'array' and jsonb_array_length(lines) > 0),
  required_at date not null default current_date,
  status text not null default 'order_placed' check (status in ('order_placed','confirmed','fulfilled','closed','cancelled')),
  picked_up_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.customer_pickup_orders add column if not exists picked_up_at timestamptz;
create index if not exists customer_pickup_orders_owner_created_idx on public.customer_pickup_orders(customer_id,created_at desc);
alter table public.customer_pickup_orders enable row level security;
drop policy if exists "customers read own pickup orders" on public.customer_pickup_orders;
drop policy if exists "employees read pickup orders" on public.customer_pickup_orders;
drop policy if exists "employees update pickup orders" on public.customer_pickup_orders;
create policy "customers read own pickup orders" on public.customer_pickup_orders
  for select to authenticated using (customer_id=auth.uid() and public.is_wat_customer());
create policy "employees read pickup orders" on public.customer_pickup_orders
  for select to authenticated using (public.is_wat_employee());
create policy "employees update pickup orders" on public.customer_pickup_orders
  for update to authenticated using (public.is_wat_employee()) with check (public.is_wat_employee());
revoke all on public.customer_pickup_orders from anon, authenticated;
grant select, update on public.customer_pickup_orders to authenticated;

-- A boolean preflight keeps self-service signup disabled until this migration
-- and the shared catalog are ready, without exposing product or account data.
create or replace function public.customer_pickup_ready()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.erp_state
    where id='watagachi'
      and jsonb_typeof(payload->'products')='array'
      and jsonb_typeof(payload->'locations')='array'
      and jsonb_typeof(payload->'inventory')='array'
  );
$$;
revoke all on function public.customer_pickup_ready() from public, anon, authenticated;
grant execute on function public.customer_pickup_ready() to anon, authenticated;

create or replace function public.get_pickup_catalog()
returns table(location_id text, location_name text, product_id text, sku text, name text, size text, barcode text, price numeric, available_qty numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_state jsonb;
begin
  if not public.is_wat_customer() then raise exception 'Customer account required'; end if;
  select payload into v_state from public.erp_state where id='watagachi';
  if v_state is null then raise exception 'Shared product catalog is not set up yet'; end if;
  return query
  select l.value->>'id', l.value->>'name', p.value->>'id', p.value->>'sku', p.value->>'name',
    p.value->>'size', p.value->>'barcode', coalesce((p.value->>'price')::numeric,0),
    greatest(0,coalesce((select sum(greatest(0,coalesce((i.value->>'onHand')::numeric,0)-coalesce((i.value->>'committed')::numeric,0)))
      from jsonb_array_elements(coalesce(v_state->'inventory','[]'::jsonb)) i(value)
      where i.value->>'itemId'=p.value->>'id' and i.value->>'locationId'=l.value->>'id'),0)
      - coalesce((select sum((line.value->>'quantity')::numeric) from public.customer_pickup_orders o
        cross join lateral jsonb_array_elements(o.lines) line(value)
        where o.location_id=l.value->>'id' and o.status in ('order_placed','confirmed')
          and line.value->>'product_id'=p.value->>'id'),0))
  from jsonb_array_elements(coalesce(v_state->'locations','[]'::jsonb)) l(value)
  cross join jsonb_array_elements(coalesce(v_state->'products','[]'::jsonb)) p(value)
  where coalesce((p.value->>'active')::boolean,true)
  order by l.value->>'name',p.value->>'name';
end;
$$;
revoke all on function public.get_pickup_catalog() from public, anon;
grant execute on function public.get_pickup_catalog() to authenticated;

create or replace function public.place_pickup_order(p_location_id text,p_required_at date,p_lines jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_state jsonb; v_line jsonb; v_product jsonb; v_saved_lines jsonb:='[]'::jsonb;
  v_product_id text; v_qty numeric; v_price numeric; v_available numeric;
  v_customer_label text; v_id uuid; v_number text;
begin
  if not public.is_wat_customer() then raise exception 'Customer account required'; end if;
  if coalesce(p_required_at,current_date)<current_date then raise exception 'Choose today or a future requested pickup date'; end if;
  if coalesce(p_required_at,current_date)>current_date+90 then raise exception 'Pickup dates are limited to the next 90 days'; end if;
  if jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'Add at least one item'; end if;
  select payload into v_state from public.erp_state where id='watagachi' for update;
  if v_state is null then raise exception 'Shared product catalog is not set up yet'; end if;
  if not exists(select 1 from jsonb_array_elements(coalesce(v_state->'locations','[]'::jsonb)) x(value) where x.value->>'id'=p_location_id) then raise exception 'Choose an available pickup location'; end if;
  for v_line in select jsonb_build_object('product_id',value->>'product_id','quantity',sum(coalesce((value->>'quantity')::numeric,0))) from jsonb_array_elements(p_lines) group by value->>'product_id' loop
    v_product_id:=v_line->>'product_id'; v_qty:=coalesce((v_line->>'quantity')::numeric,0);
    if v_qty<=0 then raise exception 'Item quantities must be greater than zero'; end if;
    select value into v_product from jsonb_array_elements(coalesce(v_state->'products','[]'::jsonb)) x(value) where x.value->>'id'=v_product_id and coalesce((x.value->>'active')::boolean,true) limit 1;
    if v_product is null then raise exception 'A selected item is no longer available'; end if;
    select coalesce(sum(greatest(0,coalesce((i.value->>'onHand')::numeric,0)-coalesce((i.value->>'committed')::numeric,0))),0)
      into v_available from jsonb_array_elements(coalesce(v_state->'inventory','[]'::jsonb)) i(value)
      where i.value->>'itemId'=v_product_id and i.value->>'locationId'=p_location_id;
    select v_available-coalesce(sum((line.value->>'quantity')::numeric),0) into v_available
      from public.customer_pickup_orders o cross join lateral jsonb_array_elements(o.lines) line(value)
      where o.location_id=p_location_id and o.status in ('order_placed','confirmed') and line.value->>'product_id'=v_product_id;
    if v_available<v_qty then raise exception 'Insufficient stock for % at this location',v_product->>'name'; end if;
    v_price:=coalesce((v_product->>'price')::numeric,0);
    v_saved_lines:=v_saved_lines||jsonb_build_array(jsonb_build_object('product_id',v_product_id,'product_name',v_product->>'name','sku',v_product->>'sku','quantity',v_qty,'unit_price',v_price));
  end loop;
  select coalesce(p.display_name,u.email) into v_customer_label from auth.users u left join public.profiles p on p.user_id=u.id where u.id=auth.uid();
  v_id:=gen_random_uuid(); v_number:='PU-'||to_char(current_date,'YYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,6));
  insert into public.customer_pickup_orders(id,order_number,customer_id,customer_label,location_id,lines,required_at,status)
  values(v_id,v_number,auth.uid(),coalesce(v_customer_label,'Customer'),p_location_id,v_saved_lines,coalesce(p_required_at,current_date),'order_placed');
  return jsonb_build_object('id',v_id,'order_number',v_number);
end;
$$;
revoke all on function public.place_pickup_order(text,date,jsonb) from public, anon;
grant execute on function public.place_pickup_order(text,date,jsonb) to authenticated;

create or replace function public.cancel_pickup_order(p_order_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_wat_customer() then raise exception 'Customer account required'; end if;
  update public.customer_pickup_orders set status='cancelled'
    where id=p_order_id and customer_id=auth.uid() and status in ('order_placed','confirmed');
  if not found then raise exception 'This order cannot be cancelled'; end if;
end;
$$;
revoke all on function public.cancel_pickup_order(uuid) from public, anon;
grant execute on function public.cancel_pickup_order(uuid) to authenticated;

do $$ begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='customer_pickup_orders') then
    alter publication supabase_realtime add table public.customer_pickup_orders;
  end if;
end $$;
