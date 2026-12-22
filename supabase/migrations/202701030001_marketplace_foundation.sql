-- Marketplace tables and transactional order workflow. Apply only after local validation.
begin;
create type public.marketplace_listing_status as enum ('DRAFT','PUBLISHED','UNPUBLISHED','SUSPENDED','UNAVAILABLE');
create type public.marketplace_order_status as enum ('SUBMITTED','ACCEPTED','REJECTED','PREPARING','READY_FOR_COLLECTION','READY_FOR_DELIVERY','COMPLETED','CANCELLED');
create type public.marketplace_fulfilment as enum ('COLLECTION','DELIVERY');
create type public.marketplace_payment_status as enum ('NOT_RECORDED','PENDING','PAID','REFUNDED');

create table public.marketplace_listings(
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete restrict,
 title text not null check(char_length(trim(title)) between 3 and 120), species text not null check(char_length(trim(species)) between 2 and 80),
 description text not null check(char_length(trim(description)) between 10 and 4000), price_per_kg numeric(12,2) not null check(price_per_kg>0),
 available_kg numeric(12,2) not null check(available_kg>=0), min_order_kg numeric(12,2) not null default 1 check(min_order_kg>0),
 availability_date date not null, collection_available boolean not null default true, delivery_available boolean not null default false,
 status public.marketplace_listing_status not null default 'DRAFT', moderation_note text, created_by uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 check(collection_available or delivery_available)
);
create index marketplace_listings_public_idx on public.marketplace_listings(availability_date,created_at desc) where status='PUBLISHED';
create index marketplace_listings_farm_idx on public.marketplace_listings(farm_id,status,updated_at desc);
create index marketplace_listings_species_idx on public.marketplace_listings(lower(species));
create function private.marketplace_validate_species() returns trigger language plpgsql security definer set search_path=''
as $$ begin
 if not exists(select 1 from public.fish_species s where s.farm_id=new.farm_id and s.is_active and lower(btrim(s.common_name))=lower(btrim(new.species))) then
  raise exception 'Fish species must match an active species registered to this farm' using errcode='23514';
 end if;return new;
end; $$;
revoke all on function private.marketplace_validate_species() from public,anon,authenticated,service_role;
create trigger marketplace_listing_species_check before insert or update of farm_id,species on public.marketplace_listings for each row execute function private.marketplace_validate_species();
create function private.marketplace_guard_listing_owner_fields() returns trigger language plpgsql security invoker set search_path=''
as $$ begin
 if tg_op='INSERT' and new.created_by is distinct from auth.uid() and not private.is_platform_admin() then raise exception 'Listing creator must be the authenticated user' using errcode='42501'; end if;
 if tg_op='UPDATE' and (new.id is distinct from old.id or new.farm_id is distinct from old.farm_id or new.created_by is distinct from old.created_by) then raise exception 'Listing identity and ownership cannot be changed' using errcode='42501'; end if;
 if tg_op='UPDATE' and new.moderation_note is distinct from old.moderation_note and not private.is_platform_admin() then raise exception 'Only platform administrators can set moderation notes' using errcode='42501'; end if;
 return new;
end; $$;
revoke all on function private.marketplace_guard_listing_owner_fields() from public,anon,authenticated,service_role;
create trigger marketplace_listing_owner_guard before insert or update on public.marketplace_listings for each row execute function private.marketplace_guard_listing_owner_fields();
create table public.marketplace_listing_images(
 id uuid primary key default gen_random_uuid(), listing_id uuid not null references public.marketplace_listings(id) on delete cascade,
 storage_path text not null unique, alt_text text not null default '' check(char_length(alt_text)<=240), sort_order smallint not null default 0 check(sort_order between 0 and 20),
 created_at timestamptz not null default now()
);
create index marketplace_listing_images_listing_idx on public.marketplace_listing_images(listing_id,sort_order);

create table public.marketplace_contact_settings(
 farm_id uuid primary key references public.farms(id) on delete cascade,
 public_phone text check(public_phone is null or char_length(public_phone) between 6 and 30),
 public_whatsapp text check(public_whatsapp is null or char_length(public_whatsapp) between 6 and 30),
 show_phone boolean not null default false, show_whatsapp boolean not null default false,
 updated_at timestamptz not null default now(), updated_by uuid not null references auth.users(id) on delete restrict
);

create table public.marketplace_checkouts(
 id uuid primary key default gen_random_uuid(), customer_id uuid not null references auth.users(id) on delete restrict,
 idempotency_key uuid not null, customer_name text not null check(char_length(trim(customer_name)) between 2 and 120),
 customer_phone text not null check(char_length(trim(customer_phone)) between 6 and 30), customer_email text check(customer_email is null or char_length(customer_email)<=254),
 created_at timestamptz not null default now(), unique(customer_id,idempotency_key)
);
create table public.marketplace_orders(
 id uuid primary key default gen_random_uuid(), checkout_id uuid not null references public.marketplace_checkouts(id) on delete restrict,
 farm_id uuid not null references public.farms(id) on delete restrict, order_number text not null unique,
 status public.marketplace_order_status not null default 'SUBMITTED', fulfilment public.marketplace_fulfilment not null,
 delivery_notes text check(delivery_notes is null or char_length(delivery_notes)<=500), payment_status public.marketplace_payment_status not null default 'NOT_RECORDED',
 total_gmd numeric(14,2) not null check(total_gmd>0), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(checkout_id,farm_id)
);
create index marketplace_orders_farm_idx on public.marketplace_orders(farm_id,created_at desc);
create index marketplace_orders_customer_idx on public.marketplace_orders(checkout_id,created_at desc);
create table public.marketplace_order_items(
 id uuid primary key default gen_random_uuid(), order_id uuid not null references public.marketplace_orders(id) on delete restrict,
 listing_id uuid not null references public.marketplace_listings(id) on delete restrict,
 product_title text not null, fish_species text not null, unit_price_gmd numeric(12,2) not null check(unit_price_gmd>0),
 quantity_kg numeric(12,2) not null check(quantity_kg>0), line_total_gmd numeric(14,2) not null check(line_total_gmd>0), created_at timestamptz not null default now()
 , stock_released_at timestamptz
);
create index marketplace_order_items_order_idx on public.marketplace_order_items(order_id);
create table public.marketplace_order_status_history(
 id bigint generated always as identity primary key, order_id uuid not null references public.marketplace_orders(id) on delete restrict,
 actor_user_id uuid references auth.users(id) on delete set null, old_status public.marketplace_order_status,
 new_status public.marketplace_order_status not null, note text check(note is null or char_length(note)<=500), created_at timestamptz not null default now()
);
create index marketplace_order_history_idx on public.marketplace_order_status_history(order_id,created_at);
create table public.marketplace_reports(
 id uuid primary key default gen_random_uuid(), listing_id uuid not null references public.marketplace_listings(id) on delete restrict,
 reporter_id uuid references auth.users(id) on delete set null, reason text not null check(char_length(trim(reason)) between 5 and 1000),
 status text not null default 'OPEN' check(status in ('OPEN','REVIEWED','DISMISSED','ACTIONED')), reviewed_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), reviewed_at timestamptz
);

create function private.marketplace_farm_eligible(target_farm uuid) returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.farms f join public.farm_applications a on a.id=f.application_id where f.id=target_farm and f.status='ACTIVE' and a.status='APPROVED'); $$;
create function private.marketplace_farm_manager(target_farm uuid) returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.farm_id=target_farm and m.user_id=auth.uid() and m.is_active and f.status='ACTIVE' and (m.role='OWNER' or (m.role='MANAGER' and m.permissions->>'marketplace.manage'='true'))); $$;
create function private.marketplace_farm_owner(target_farm uuid) returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.farm_id=target_farm and m.user_id=auth.uid() and m.role='OWNER' and m.is_active and f.status='ACTIVE'); $$;
grant usage on schema private to anon;
revoke all on function private.marketplace_farm_eligible(uuid),private.marketplace_farm_manager(uuid),private.marketplace_farm_owner(uuid) from public,anon;
grant execute on function private.marketplace_farm_eligible(uuid) to anon,authenticated,service_role;
grant execute on function private.marketplace_farm_manager(uuid),private.marketplace_farm_owner(uuid) to authenticated,service_role;

alter table public.marketplace_listings enable row level security;
alter table public.marketplace_listing_images enable row level security;
alter table public.marketplace_contact_settings enable row level security;
alter table public.marketplace_checkouts enable row level security;
alter table public.marketplace_orders enable row level security;
alter table public.marketplace_order_items enable row level security;
alter table public.marketplace_order_status_history enable row level security;
alter table public.marketplace_reports enable row level security;
create policy marketplace_listing_public_read on public.marketplace_listings for select to anon,authenticated using(status='PUBLISHED' and available_kg>0 and private.marketplace_farm_eligible(farm_id));
create policy marketplace_listing_farm_manage on public.marketplace_listings for all to authenticated using(private.marketplace_farm_manager(farm_id)) with check(private.marketplace_farm_manager(farm_id) and (status<>'PUBLISHED' or (private.marketplace_farm_eligible(farm_id) and available_kg>=min_order_kg)));
create policy marketplace_listing_admin on public.marketplace_listings for all to authenticated using(private.is_platform_admin()) with check(private.is_platform_admin());
create policy marketplace_image_public_read on public.marketplace_listing_images for select to anon,authenticated using(exists(select 1 from public.marketplace_listings l where l.id=listing_id and l.status='PUBLISHED' and private.marketplace_farm_eligible(l.farm_id)));
create policy marketplace_image_farm_manage on public.marketplace_listing_images for all to authenticated using(exists(select 1 from public.marketplace_listings l where l.id=listing_id and private.marketplace_farm_manager(l.farm_id))) with check(exists(select 1 from public.marketplace_listings l where l.id=listing_id and private.marketplace_farm_manager(l.farm_id) and storage_path like l.farm_id::text||'/'||l.id::text||'/%'));
create policy marketplace_contact_owner_manage on public.marketplace_contact_settings for all to authenticated using(private.marketplace_farm_owner(farm_id)) with check(private.marketplace_farm_owner(farm_id));
create policy marketplace_checkout_customer_read on public.marketplace_checkouts for select to authenticated using(customer_id=auth.uid() or private.is_platform_admin());
create policy marketplace_order_customer_read on public.marketplace_orders for select to authenticated using(exists(select 1 from public.marketplace_checkouts c where c.id=checkout_id and c.customer_id=auth.uid()) or private.marketplace_farm_manager(farm_id) or private.is_platform_admin());
create policy marketplace_item_authorized_read on public.marketplace_order_items for select to authenticated using(exists(select 1 from public.marketplace_orders o where o.id=order_id and (private.marketplace_farm_manager(o.farm_id) or private.is_platform_admin() or exists(select 1 from public.marketplace_checkouts c where c.id=o.checkout_id and c.customer_id=auth.uid()))));
create policy marketplace_history_authorized_read on public.marketplace_order_status_history for select to authenticated using(exists(select 1 from public.marketplace_orders o where o.id=order_id and (private.marketplace_farm_manager(o.farm_id) or private.is_platform_admin() or exists(select 1 from public.marketplace_checkouts c where c.id=o.checkout_id and c.customer_id=auth.uid()))));
create policy marketplace_reports_insert on public.marketplace_reports for insert to authenticated with check(reporter_id=auth.uid());
create policy marketplace_reports_admin on public.marketplace_reports for all to authenticated using(private.is_platform_admin()) with check(private.is_platform_admin());

grant select on public.marketplace_listings,public.marketplace_listing_images to anon,authenticated;
grant insert,update,delete on public.marketplace_listings,public.marketplace_listing_images to authenticated;
grant select,insert,update on public.marketplace_contact_settings to authenticated;
grant select,update on public.marketplace_reports to authenticated;
grant select on public.marketplace_checkouts,public.marketplace_orders,public.marketplace_order_items,public.marketplace_order_status_history to authenticated;
grant insert on public.marketplace_reports to authenticated;
grant all on public.marketplace_listings,public.marketplace_listing_images,public.marketplace_contact_settings,public.marketplace_checkouts,public.marketplace_orders,public.marketplace_order_items,public.marketplace_order_status_history,public.marketplace_reports to service_role;

create function public.marketplace_submit_checkout(p_idempotency_key uuid,p_customer_name text,p_customer_phone text,p_customer_email text,p_fulfilment text,p_delivery_notes text,p_items jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare uid uuid:=auth.uid(); line jsonb; listing public.marketplace_listings%rowtype; v_checkout_id uuid; farm_order_id uuid; qty numeric; made jsonb:='[]'::jsonb; requested_count integer:=0;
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
  select o.id into farm_order_id from public.marketplace_orders o where o.checkout_id=v_checkout_id and o.farm_id=listing.farm_id;
  if farm_order_id is null then
   insert into public.marketplace_orders(checkout_id,farm_id,order_number,fulfilment,delivery_notes,total_gmd)
   values(v_checkout_id,listing.farm_id,'AQ-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,12)),p_fulfilment::public.marketplace_fulfilment,nullif(btrim(p_delivery_notes),''),listing.price_per_kg*qty) returning id into farm_order_id;
   insert into public.marketplace_order_status_history(order_id,actor_user_id,new_status) values(farm_order_id,uid,'SUBMITTED');
  else
   update public.marketplace_orders set total_gmd=total_gmd+listing.price_per_kg*qty where id=farm_order_id;
  end if;
  insert into public.marketplace_order_items(order_id,listing_id,product_title,fish_species,unit_price_gmd,quantity_kg,line_total_gmd) values(farm_order_id,listing.id,listing.title,listing.species,listing.price_per_kg,qty,listing.price_per_kg*qty);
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

create function public.marketplace_transition_order(p_order_id uuid,p_next_status text,p_note text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare o public.marketplace_orders%rowtype; customer uuid; allowed boolean:=false;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select * into o from public.marketplace_orders where id=p_order_id for update;
 if not found then raise exception 'Order not found' using errcode='P0002'; end if;
 select customer_id into customer from public.marketplace_checkouts where id=o.checkout_id;
 if private.is_platform_admin() then raise exception 'Administrators cannot change order state' using errcode='42501'; end if;
 if private.marketplace_farm_manager(o.farm_id) then
  allowed:=case when o.status='SUBMITTED' then p_next_status in ('ACCEPTED','REJECTED') when o.status='ACCEPTED' then p_next_status='PREPARING' when o.status='PREPARING' then p_next_status in ('READY_FOR_COLLECTION','READY_FOR_DELIVERY') when o.status in ('READY_FOR_COLLECTION','READY_FOR_DELIVERY') then p_next_status='COMPLETED' else false end;
  if p_next_status='READY_FOR_COLLECTION' and o.fulfilment<>'COLLECTION' then allowed:=false; end if;
  if p_next_status='READY_FOR_DELIVERY' and o.fulfilment<>'DELIVERY' then allowed:=false; end if;
 elsif customer=auth.uid() then allowed:=o.status='SUBMITTED' and p_next_status='CANCELLED';
 end if;
 if not allowed then raise exception 'Order transition is not permitted' using errcode='42501'; end if;
 update public.marketplace_orders set status=p_next_status::public.marketplace_order_status,updated_at=now() where id=o.id;
 if p_next_status in ('REJECTED','CANCELLED') and o.status not in ('REJECTED','CANCELLED') then
  with released as (update public.marketplace_order_items i set stock_released_at=now() where i.order_id=o.id and i.stock_released_at is null returning i.listing_id,i.quantity_kg)
  update public.marketplace_listings l set available_kg=l.available_kg+r.quantity_kg from released r where r.listing_id=l.id;
 end if;
 insert into public.marketplace_order_status_history(order_id,actor_user_id,old_status,new_status,note) values(o.id,auth.uid(),o.status,p_next_status::public.marketplace_order_status,nullif(btrim(p_note),''));
 return jsonb_build_object('id',o.id,'status',p_next_status);
end; $$;

create function private.audit_marketplace_listing_change() returns trigger language plpgsql security definer set search_path=''
as $$ begin
 if tg_op='INSERT' then insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata) values(new.farm_id,auth.uid(),'MARKETPLACE_LISTING_CREATED','marketplace_listing',new.id::text,jsonb_build_object('status',new.status));return new; end if;
 if tg_op='UPDATE' and (old.status is distinct from new.status or old.price_per_kg is distinct from new.price_per_kg or old.available_kg is distinct from new.available_kg) then
  insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata) values(new.farm_id,auth.uid(),'MARKETPLACE_LISTING_UPDATED','marketplace_listing',new.id::text,jsonb_build_object('status',new.status,'priceChanged',old.price_per_kg is distinct from new.price_per_kg,'stockChanged',old.available_kg is distinct from new.available_kg,'moderationNote',new.moderation_note));
 end if;return new;
end; $$;
revoke all on function private.audit_marketplace_listing_change() from public,anon,authenticated,service_role;
create trigger marketplace_listing_audit after insert or update on public.marketplace_listings for each row execute function private.audit_marketplace_listing_change();
create function private.audit_marketplace_report_change() returns trigger language plpgsql security definer set search_path=''
as $$ begin
 if old.status is distinct from new.status then insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata) values(auth.uid(),'MARKETPLACE_REPORT_REVIEWED','marketplace_report',new.id::text,jsonb_build_object('status',new.status,'listingId',new.listing_id));end if;return new;
end; $$;
revoke all on function private.audit_marketplace_report_change() from public,anon,authenticated,service_role;
create trigger marketplace_report_audit after update on public.marketplace_reports for each row execute function private.audit_marketplace_report_change();
create trigger marketplace_listings_updated before update on public.marketplace_listings for each row execute function public.set_updated_at();
create trigger marketplace_orders_updated before update on public.marketplace_orders for each row execute function public.set_updated_at();
create trigger marketplace_contact_settings_updated before update on public.marketplace_contact_settings for each row execute function public.set_updated_at();

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('marketplace-products','marketplace-products',false,5242880,array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;
create policy marketplace_storage_read on storage.objects for select to anon,authenticated using(bucket_id='marketplace-products' and exists(select 1 from public.marketplace_listings l where l.farm_id::text=(storage.foldername(name))[1] and l.id::text=(storage.foldername(name))[2] and l.status='PUBLISHED' and private.marketplace_farm_eligible(l.farm_id)));
create policy marketplace_storage_farm_manage on storage.objects for all to authenticated using(bucket_id='marketplace-products' and exists(select 1 from public.marketplace_listings l where l.farm_id::text=(storage.foldername(name))[1] and l.id::text=(storage.foldername(name))[2] and private.marketplace_farm_manager(l.farm_id))) with check(bucket_id='marketplace-products' and exists(select 1 from public.marketplace_listings l where l.farm_id::text=(storage.foldername(name))[1] and l.id::text=(storage.foldername(name))[2] and private.marketplace_farm_manager(l.farm_id)));

revoke all on function public.marketplace_submit_checkout(uuid,text,text,text,text,text,jsonb) from public,anon;
grant execute on function public.marketplace_submit_checkout(uuid,text,text,text,text,text,jsonb) to authenticated;
revoke all on function public.marketplace_transition_order(uuid,text,text) from public,anon;
grant execute on function public.marketplace_transition_order(uuid,text,text) to authenticated;
commit;
