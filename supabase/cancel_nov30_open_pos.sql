-- Run as ONE query, after the three one-statement backup-table setup queries.
-- Keeps each PO and received quantity; marks qualifying unreceived quantities cancelled.
-- Saves the full pre-change shared ERP payload in erp_state_backups in this same atomic query.

with source_state as materialized (
  select id, payload, updated_at
  from public.erp_state
  where id = 'watagachi'
), rebuilt as materialized (
  select
    s.id,
    s.payload,
    s.updated_at,
    (
      select count(*)
      from jsonb_array_elements(coalesce(s.payload->'purchaseOrders', '[]'::jsonb)) as po(value)
      where po.value->>'orderDate' = '2026-11-30'
        and po.value->>'status' in ('Order Sent', 'Partially Received')
    ) as cancelled_count,
    coalesce((
      select jsonb_agg(po.value->>'id' order by po.ordinality)
      from jsonb_array_elements(coalesce(s.payload->'purchaseOrders', '[]'::jsonb))
           with ordinality as po(value, ordinality)
      where po.value->>'orderDate' = '2026-11-30'
        and po.value->>'status' in ('Order Sent', 'Partially Received')
    ), '[]'::jsonb) as cancelled_po_ids,
    coalesce((
      select jsonb_agg(
        case
          when po.value->>'orderDate' = '2026-11-30'
           and po.value->>'status' in ('Order Sent', 'Partially Received')
          then jsonb_set(
            po.value || jsonb_build_object(
              'status', 'Cancelled',
              'cancelledAt', now(),
              'cancelReason', 'Demo cleanup: cancel unreceived quantity for POs ordered 2026-11-30'
            ),
            '{lines}',
            coalesce((
              select jsonb_agg(
                line.value || jsonb_build_object(
                  'qtyCancelled', greatest(
                    0,
                    coalesce(nullif(line.value->>'qtyOrdered', '')::numeric, 0)
                    - coalesce(nullif(line.value->>'qtyReceived', '')::numeric, 0)
                  )
                )
                order by line.ordinality
              )
              from jsonb_array_elements(coalesce(po.value->'lines', '[]'::jsonb))
                   with ordinality as line(value, ordinality)
            ), '[]'::jsonb),
            true
          )
          else po.value
        end
        order by po.ordinality
      )
      from jsonb_array_elements(coalesce(s.payload->'purchaseOrders', '[]'::jsonb))
           with ordinality as po(value, ordinality)
    ), '[]'::jsonb) as purchase_orders
  from source_state as s
), backed_up as (
  insert into public.erp_state_backups
    (erp_state_id, reason, source_updated_at, payload)
  select
    r.id,
    'Before cancelling open POs ordered 2026-11-30',
    r.updated_at,
    r.payload
  from rebuilt as r
  where r.cancelled_count > 0
  returning backup_id
), backup_gate as (
  select count(*) as backup_count from backed_up
), updated as (
  update public.erp_state as target
  set payload = jsonb_set(target.payload, '{purchaseOrders}', rebuilt.purchase_orders, true),
      updated_at = now()
  from rebuilt
  cross join backup_gate
  where target.id = rebuilt.id
    and rebuilt.cancelled_count > 0
    and backup_gate.backup_count > 0
  returning target.id
)
select
  rebuilt.cancelled_count as open_pos_cancelled,
  rebuilt.cancelled_po_ids,
  (select count(*) from backed_up) as backups_created,
  (select count(*) from updated) as shared_state_rows_updated,
  'Existing PO rows retained; pre-change payload backed up when changes were needed' as result
from rebuilt;
