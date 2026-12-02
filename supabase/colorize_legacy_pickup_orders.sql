-- One-time, data-preserving allocation of older customer pickup lines to the
-- new color-specific parent variants. Run only AFTER an employee has opened
-- the updated ERP and its colorVariantMigrationVersion is saved to erp_state.
-- Each old colorless line keeps its quantity and price; a stable weighted
-- estimate chooses one color per legacy line and records the original product
-- ID so the allocation can be audited or reversed. No schema change is made.
with shared_state as (
  select payload
  from public.erp_state
  where id = 'watagachi'
), color_variants as (
  select
    product.value->>'baseProductId' as base_id,
    product.value->>'id' as variant_id,
    product.value->>'name' as product_name,
    product.value->>'sku' as sku,
    product.value->>'variantColorLabel' as color_label,
    case product.value->>'baseProductId'
      when 'P32' then case lower(product.value->>'variantColor')
        when 'arctic' then 34 when 'coral' then 24 when 'ink' then 42 else 0 end
      when 'P24' then case lower(product.value->>'variantColor')
        when 'sea glass' then 42 when 'sand' then 25 when 'berry' then 33 else 0 end
      when 'P40' then case lower(product.value->>'variantColor')
        when 'glacier' then 34 when 'forest' then 26 when 'graphite' then 40 else 0 end
      when 'P14' then case lower(product.value->>'variantColor')
        when 'lemon' then 25 when 'coral' then 31 when 'lagoon' then 44 else 0 end
      else 0
    end as color_weight,
    case lower(product.value->>'variantColor')
      when 'arctic' then 1 when 'sea glass' then 1 when 'glacier' then 1 when 'lemon' then 1
      when 'coral' then 2 when 'sand' then 2 when 'forest' then 2
      when 'ink' then 3 when 'berry' then 3 when 'graphite' then 3 when 'lagoon' then 3
      else 4
    end as color_order
  from shared_state
  cross join lateral jsonb_array_elements(coalesce(shared_state.payload->'products', '[]'::jsonb)) as product(value)
  where product.value->>'baseProductId' in ('P32','P24','P40','P14')
    and coalesce((product.value->>'active')::boolean, true)
    and coalesce((product.value->>'colorTemplate')::boolean, false) = false
), weighted_variants as (
  select color_variants.*,
    sum(color_weight) over (
      partition by base_id order by color_order rows between unbounded preceding and current row
    ) as cumulative_weight
  from color_variants
  where color_weight > 0
), expanded_lines as (
  select
    orders.id as order_id,
    orders.lines,
    line.ordinality,
    line.value as line,
    line.value->>'product_id' as old_product_id,
    mod(abs(hashtextextended(
      orders.id::text || ':' || line.ordinality::text || ':' || coalesce(line.value->>'product_id',''),
      0
    )), 100)::integer as color_pick
  from public.customer_pickup_orders as orders
  cross join lateral jsonb_array_elements(orders.lines) with ordinality as line(value, ordinality)
), mapped_lines as (
  select expanded_lines.*,
    chosen.variant_id,
    chosen.product_name,
    chosen.sku,
    chosen.color_label
  from expanded_lines
  left join lateral (
    select variants.variant_id, variants.product_name, variants.sku, variants.color_label
    from weighted_variants as variants
    where variants.base_id = expanded_lines.old_product_id
      and expanded_lines.color_pick < variants.cumulative_weight
    order by variants.color_order
    limit 1
  ) as chosen on true
), rewritten_orders as (
  select
    order_id,
    jsonb_agg(
      case when variant_id is null then line else
        line || jsonb_build_object(
          'legacy_product_id', old_product_id,
          'product_id', variant_id,
          'product_name', product_name,
          'sku', sku,
          'variant_color', color_label,
          'color_allocation', 'estimated weighted assignment for legacy colorless order'
        )
      end
      order by ordinality
    ) as lines
  from mapped_lines
  group by order_id
  having bool_or(variant_id is not null)
), updated_orders as (
  update public.customer_pickup_orders as orders
  set lines = rewritten_orders.lines
  from rewritten_orders
  where orders.id = rewritten_orders.order_id
  returning orders.id
)
select
  (select count(*) from updated_orders) as pickup_orders_updated,
  (select count(*) from weighted_variants) as color_variants_available;
