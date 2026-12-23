-- Delivery fees are configured per listing and snapshotted per order line.
-- Collection always records a zero fee. Checkout continues to reserve stock atomically.
alter table public.marketplace_listings
  add column delivery_fee_gmd numeric(12,2) not null default 0
  check (delivery_fee_gmd >= 0 and (delivery_available or delivery_fee_gmd=0));
alter table public.marketplace_orders
  add column delivery_fee_gmd numeric(12,2) not null default 0
  check (delivery_fee_gmd >= 0);
alter table public.marketplace_order_items
  add column delivery_fee_gmd numeric(12,2) not null default 0
  check (delivery_fee_gmd >= 0);

create or replace function public.marketplace_submit_checkout(p_idempotency_key uuid,p_customer_name text,p_customer_phone text,p_customer_email text,p_fulfilment text,p_delivery_notes text,p_items jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare uid uuid:=auth.uid(); line jsonb; listing public.marketplace_listings%rowtype; v_checkout_id uuid; farm_order_id uuid; qty numeric; line_fee numeric; made jsonb:='[]'::jsonb; requested_count integer:=0;
begin
 if uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_idempotency_key is null or p_customer_name is null or char_length(btrim(p_customer_name)) not between 2 and 120 or p_customer_phone is null or char_length(btrim(p_customer_phone)) not between 6 and 30 or p_fulfilment is null or p_fulfilment not in ('COLLECTION','DELIVERY') or p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items) not between 1 and 20 then raise exception 'Invalid checkout' using errcode='22023'; end if;
 select c.id into v_checkout_id from public.marketplace_checkouts c where c.customer_id=uid and c.idempotency_key=p_idempotency_key;
 if v_checkout_id is not null then return jsonb_build_object('checkoutId',v_checkout_id,'duplicate',true); end if;
 insert into public.marketplace_checkouts(customer_id,idempotency_key,customer_name,customer_phone,customer_email) values(uid,p_idempotency_key,btrim(p_customer_name),btrim(p_customer_phone),nullif(btrim(p_customer_email),'')) returning id into v_checkout_id;
 for line in select value from jsonb_array_elements(p_items) order by (value->>'listingId') loop
  if (line->>'listingId') !~* '^[0-9a-f-]{36}$' or (line->>'quantityKg') !~ '^[0-9]+(\.[0-9]{1,2})?$' then raise exception 'Invalid order item' using errcode='22023'; end if;
  qty:=(line->>'quantityKg')::numeric;
  select * into listing from public.marketplace_listings where id=(line->>'listingId')::uuid for update;
  if not found or listing.status<>'PUBLISHED' or not private.marketplace_farm_eligible(listing.farm_id) then raise exception 'A product is no longer available' using errcode='P0002'; end if;
  if qty<listing.min_order_kg or qty>listing.available_kg then raise exception 'Requested quantity is unavailable' using errcode='23514'; end if;
  if (p_fulfilment='COLLECTION' and not listing.collection_available) or (p_fulfilment='DELIVERY' and not listing.delivery_available) then raise exception 'Selected fulfilment is unavailable' using errcode='23514'; end if;
  line_fee:=case when p_fulfilment='DELIVERY' then listing.delivery_fee_gmd else 0 end;
  select o.id into farm_order_id from public.marketplace_orders o where o.checkout_id=v_checkout_id and o.farm_id=listing.farm_id;
  if farm_order_id is null then
   insert into public.marketplace_orders(checkout_id,farm_id,order_number,fulfilment,delivery_notes,total_gmd,delivery_fee_gmd)
   values(v_checkout_id,listing.farm_id,'AQ-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,12)),p_fulfilment::public.marketplace_fulfilment,nullif(btrim(p_delivery_notes),''),listing.price_per_kg*qty+line_fee,line_fee) returning id into farm_order_id;
   insert into public.marketplace_order_status_history(order_id,actor_user_id,new_status) values(farm_order_id,uid,'SUBMITTED');
  else
   update public.marketplace_orders set total_gmd=total_gmd+listing.price_per_kg*qty+line_fee,delivery_fee_gmd=delivery_fee_gmd+line_fee where id=farm_order_id;
  end if;
  insert into public.marketplace_order_items(order_id,listing_id,product_title,fish_species,unit_price_gmd,quantity_kg,line_total_gmd,delivery_fee_gmd) values(farm_order_id,listing.id,listing.title,listing.species,listing.price_per_kg,qty,listing.price_per_kg*qty,line_fee);
  update public.marketplace_listings set available_kg=available_kg-qty,status=case when available_kg-qty<min_order_kg then 'UNAVAILABLE'::public.marketplace_listing_status else status end where id=listing.id;
  requested_count:=requested_count+1;
  made:=made||jsonb_build_array(jsonb_build_object('orderId',farm_order_id,'farmId',listing.farm_id));
 end loop;
 return jsonb_build_object('checkoutId',v_checkout_id,'orders',made,'itemCount',requested_count,'duplicate',false);
exception when unique_violation then
 select c.id into v_checkout_id from public.marketplace_checkouts c where c.customer_id=uid and c.idempotency_key=p_idempotency_key;
 if v_checkout_id is not null then return jsonb_build_object('checkoutId',v_checkout_id,'duplicate',true); end if;
 raise;
end; $$;

revoke all on function public.marketplace_submit_checkout(uuid,text,text,text,text,text,jsonb) from public,anon;
grant execute on function public.marketplace_submit_checkout(uuid,text,text,text,text,text,jsonb) to authenticated;
