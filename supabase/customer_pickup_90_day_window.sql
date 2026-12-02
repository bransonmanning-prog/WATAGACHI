-- Customer pickup booking guard: accept requested dates from today through
-- today + 90 days. This updates the existing RPC only; it adds no tables,
-- columns, sample orders, or inventory changes.
begin;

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
  for v_line in
    select jsonb_build_object('product_id',value->>'product_id','quantity',sum(coalesce((value->>'quantity')::numeric,0)))
    from jsonb_array_elements(p_lines) group by value->>'product_id'
  loop
    v_product_id:=v_line->>'product_id'; v_qty:=coalesce((v_line->>'quantity')::numeric,0);
    if v_qty<=0 then raise exception 'Item quantities must be greater than zero'; end if;
    select value into v_product
      from jsonb_array_elements(coalesce(v_state->'products','[]'::jsonb)) x(value)
      where x.value->>'id'=v_product_id and coalesce((x.value->>'active')::boolean,true) limit 1;
    if v_product is null then raise exception 'A selected item is no longer available'; end if;
    select coalesce(sum(greatest(0,coalesce((i.value->>'onHand')::numeric,0)-coalesce((i.value->>'committed')::numeric,0))),0)
      into v_available
      from jsonb_array_elements(coalesce(v_state->'inventory','[]'::jsonb)) i(value)
      where i.value->>'itemId'=v_product_id and i.value->>'locationId'=p_location_id;
    select v_available-coalesce(sum((line.value->>'quantity')::numeric),0) into v_available
      from public.customer_pickup_orders o
      cross join lateral jsonb_array_elements(o.lines) line(value)
      where o.location_id=p_location_id and o.status in ('order_placed','confirmed')
        and line.value->>'product_id'=v_product_id;
    if v_available<v_qty then raise exception 'Insufficient stock for % at this location',v_product->>'name'; end if;
    v_price:=coalesce((v_product->>'price')::numeric,0);
    v_saved_lines:=v_saved_lines||jsonb_build_array(jsonb_build_object(
      'product_id',v_product_id,'product_name',v_product->>'name','sku',v_product->>'sku',
      'quantity',v_qty,'unit_price',v_price));
  end loop;
  select coalesce(p.display_name,u.email) into v_customer_label
    from auth.users u left join public.profiles p on p.user_id=u.id where u.id=auth.uid();
  v_id:=gen_random_uuid();
  v_number:='PU-'||to_char(current_date,'YYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,6));
  insert into public.customer_pickup_orders(id,order_number,customer_id,customer_label,location_id,lines,required_at,status)
  values(v_id,v_number,auth.uid(),coalesce(v_customer_label,'Customer'),p_location_id,v_saved_lines,coalesce(p_required_at,current_date),'order_placed');
  return jsonb_build_object('id',v_id,'order_number',v_number);
end;
$$;

revoke all on function public.place_pickup_order(text,date,jsonb) from public, anon;
grant execute on function public.place_pickup_order(text,date,jsonb) to authenticated;

commit;
