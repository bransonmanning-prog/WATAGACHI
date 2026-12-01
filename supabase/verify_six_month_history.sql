-- Read-only check of the shared ERP payload. Returns one row per month so
-- missing sales months are obvious, plus counts of old/new bottle-body PO lines.
with state as (
  select payload
  from public.erp_state
  where id = 'watagachi'
), sales as (
  select
    date_trunc('month', nullif(tx.value ->> 'date', '')::date)::date as month,
    coalesce(nullif(tx.value ->> 'qty', '')::numeric, 0) as qty
  from state s
  cross join lateral jsonb_array_elements(
    coalesce(s.payload -> 'transactions', '[]'::jsonb)
  ) as tx(value)
  where coalesce(nullif(tx.value ->> 'qty', '')::numeric, 0) > 0
), monthly_sales as (
  select month, count(*) as sale_transaction_lines, sum(qty) as units_sold
  from sales
  where month >= date_trunc('month', current_date) - interval '5 months'
    and month <= date_trunc('month', current_date)
  group by month
), months as (
  select generate_series(
    date_trunc('month', current_date) - interval '5 months',
    date_trunc('month', current_date),
    interval '1 month'
  )::date as month
), po_lines as (
  select line.value ->> 'itemId' as item_id
  from state s
  cross join lateral jsonb_array_elements(
    coalesce(s.payload -> 'purchaseOrders', '[]'::jsonb)
  ) as po(value)
  cross join lateral jsonb_array_elements(
    coalesce(po.value -> 'lines', '[]'::jsonb)
  ) as line(value)
), po_summary as (
  select
    count(*) filter (where item_id in ('shell', 'CMP-SS304')) as generic_body_po_lines,
    count(*) filter (where item_id in ('shell40', 'shell32', 'shell24', 'shell14')) as size_specific_body_po_lines
  from po_lines
)
select
  m.month,
  coalesce(ms.sale_transaction_lines, 0) as sale_transaction_lines,
  coalesce(ms.units_sold, 0) as units_sold,
  ps.generic_body_po_lines as remaining_generic_body_po_lines,
  ps.size_specific_body_po_lines
from months m
left join monthly_sales ms using (month)
cross join po_summary ps
order by m.month;
