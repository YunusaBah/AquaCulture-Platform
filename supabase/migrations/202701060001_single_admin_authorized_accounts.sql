begin;

-- The database trusts only the configured initial administrator identity.
create or replace function private.is_platform_admin()
returns boolean language sql stable security invoker set search_path=''
as $$
 select coalesce(
  auth.jwt()->'app_metadata'->>'platform_role'='PLATFORM_ADMIN'
  and lower(auth.jwt()->>'email')='aquagambia761@gmail.com',false
 );
$$;

create or replace function private.is_platform_admin_user(target_user_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from auth.users u where u.id=target_user_id
  and lower(u.email)='aquagambia761@gmail.com'
  and u.raw_app_meta_data->>'platform_role'='PLATFORM_ADMIN');
$$;
revoke all on function private.is_platform_admin_user(uuid) from public,anon,authenticated;

-- app_metadata is only writable with the server-side Auth admin API. A marker
-- alone is insufficient: the matching membership must also be active.
create or replace function private.is_authorized_account()
returns boolean language sql stable security definer set search_path=''
as $$
 select private.is_platform_admin() or (auth.uid() is not null
  and auth.jwt()->'app_metadata'->>'aquagambia_staff_authorized'='true'
  and exists(select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
   where m.user_id=auth.uid() and m.role in ('MANAGER','WORKER') and m.is_active and f.status='ACTIVE'));
$$;
revoke all on function private.is_authorized_account() from public,anon;
grant execute on function private.is_authorized_account() to authenticated;

create or replace function private.is_active_farm_member(target_farm_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select private.is_platform_admin() or (auth.uid() is not null
  and auth.jwt()->'app_metadata'->>'aquagambia_staff_authorized'='true'
  and exists(select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
   where m.farm_id=target_farm_id and m.user_id=auth.uid() and m.role in ('MANAGER','WORKER')
    and m.is_active and f.status='ACTIVE'));
$$;

-- Farm owners from old onboarding records are retained but have no account
-- access under the single-admin/admin-created-staff policy.
create or replace function private.is_active_farm_owner(target_farm_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select private.is_platform_admin(); $$;

create or replace function private.has_farm_permission(target_farm_id uuid, permission_key text)
returns boolean language sql stable security definer set search_path=''
as $$
 select (private.is_platform_admin() and exists(
   select 1 from public.farms f where f.id=target_farm_id and f.status='ACTIVE'
 )) or (auth.uid() is not null
  and auth.jwt()->'app_metadata'->>'aquagambia_staff_authorized'='true'
  and exists(select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
   where m.farm_id=target_farm_id and m.user_id=auth.uid() and m.role in ('MANAGER','WORKER')
    and m.is_active and f.status='ACTIVE'
    and (coalesce((m.permissions->>permission_key)::boolean,false)
     or (permission_key='operations.write' and (coalesce((m.permissions->>'species.write')::boolean,false) or coalesce((m.permissions->>'stocking.write')::boolean,false) or coalesce((m.permissions->>'feeding.write')::boolean,false) or coalesce((m.permissions->>'inventory.write')::boolean,false) or coalesce((m.permissions->>'mortality.write')::boolean,false) or coalesce((m.permissions->>'water_quality.write')::boolean,false) or coalesce((m.permissions->>'harvest.write')::boolean,false)))
     or (permission_key='operations.manage' and (coalesce((m.permissions->>'species.write')::boolean,false) or coalesce((m.permissions->>'inventory.write')::boolean,false) or coalesce((m.permissions->>'water_quality.manage')::boolean,false)))
     or (permission_key in ('stocking.read','feeding.read','mortality.read','harvest.read','population.read') and coalesce((m.permissions->>'financial_reports.read')::boolean,false))
     or (permission_key like '%.read' and permission_key not in ('financial_reports.read','staff.manage') and coalesce((m.permissions->>'reports.read')::boolean,false))
    ))
$$;
revoke all on function private.has_farm_permission(uuid,text) from public,anon;
grant execute on function private.has_farm_permission(uuid,text) to authenticated;

create or replace function private.valid_staff_permissions(p_permissions jsonb)
returns boolean language sql immutable set search_path=''
as $$ select coalesce(jsonb_typeof(p_permissions)='object' and not exists(
 select 1 from jsonb_each(p_permissions) e
 where e.key not in ('ponds.manage','species.read','species.write','stocking.read','stocking.write','feeding.read','feeding.write','inventory.write','water_quality.read','water_quality.write','water_quality.manage','mortality.read','mortality.write','harvest.read','harvest.write','population.read','population.manage','production_cost.write','reports.read','financial_reports.read','cash_transactions.read','cash_transactions.write','marketplace.manage')
  or jsonb_typeof(e.value)<>'boolean'),false); $$;
revoke all on function private.valid_staff_permissions(jsonb) from public,anon,authenticated;

create or replace function private.has_farm_cash_permission(target_farm_id uuid,permission_key text)
returns boolean language sql stable security definer set search_path=''
as $$
 select private.is_platform_admin() or (auth.uid() is not null
  and auth.jwt()->'app_metadata'->>'aquagambia_staff_authorized'='true'
  and exists(select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
   where m.farm_id=target_farm_id and m.user_id=auth.uid() and m.role in ('MANAGER','WORKER')
    and m.is_active and f.status='ACTIVE' and coalesce((m.permissions->>permission_key)::boolean,false)));
$$;

create or replace function private.marketplace_farm_manager(target_farm uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select private.is_platform_admin() or exists(select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.farm_id=target_farm and m.user_id=auth.uid() and m.role in ('MANAGER','WORKER') and m.is_active and f.status='ACTIVE'
  and auth.jwt()->'app_metadata'->>'aquagambia_staff_authorized'='true' and m.permissions->>'marketplace.manage'='true'); $$;
create or replace function private.marketplace_farm_owner(target_farm uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select private.is_platform_admin(); $$;

drop policy if exists memberships_select_access on public.farm_memberships;
drop policy if exists memberships_self_read on public.farm_memberships;
create policy memberships_select_access on public.farm_memberships for select to authenticated
 using(private.is_platform_admin() or (user_id=(select auth.uid()) and private.is_authorized_account()) or private.is_active_farm_owner(farm_id));
drop policy if exists farms_select_access on public.farms;
create policy farms_select_access on public.farms for select to authenticated
 using(private.is_platform_admin() or private.is_active_farm_member(id));

drop policy if exists customer_profiles_self_read on public.customer_profiles;
drop policy if exists customer_profiles_self_insert on public.customer_profiles;
drop policy if exists customer_profiles_self_update on public.customer_profiles;
drop policy if exists customer_profiles_authorized_read on public.customer_profiles;
drop policy if exists customer_profiles_authorized_insert on public.customer_profiles;
drop policy if exists customer_profiles_authorized_update on public.customer_profiles;
create policy customer_profiles_authorized_read on public.customer_profiles for select to authenticated
 using(user_id=auth.uid() and private.is_authorized_account());
create policy customer_profiles_authorized_insert on public.customer_profiles for insert to authenticated
 with check(user_id=auth.uid() and private.is_authorized_account());
create policy customer_profiles_authorized_update on public.customer_profiles for update to authenticated
 using(user_id=auth.uid() and private.is_authorized_account()) with check(user_id=auth.uid() and private.is_authorized_account());

drop policy if exists user_notifications_select_own on public.user_notifications;
drop policy if exists user_notifications_update_own on public.user_notifications;
drop policy if exists user_notifications_select_authorized on public.user_notifications;
drop policy if exists user_notifications_update_authorized on public.user_notifications;
create policy user_notifications_select_authorized on public.user_notifications for select to authenticated
 using(user_id=auth.uid() and private.is_authorized_account());
create policy user_notifications_update_authorized on public.user_notifications for update to authenticated
 using(user_id=auth.uid() and private.is_authorized_account()) with check(user_id=auth.uid() and private.is_authorized_account());

drop policy if exists marketplace_checkout_customer_read on public.marketplace_checkouts;
drop policy if exists marketplace_checkout_authorized_read on public.marketplace_checkouts;
create policy marketplace_checkout_authorized_read on public.marketplace_checkouts for select to authenticated
 using(private.is_platform_admin() or (customer_id=auth.uid() and private.is_authorized_account()));
drop policy if exists marketplace_order_customer_read on public.marketplace_orders;
drop policy if exists marketplace_order_authorized_read on public.marketplace_orders;
create policy marketplace_order_authorized_read on public.marketplace_orders for select to authenticated
 using(private.is_platform_admin() or private.marketplace_farm_manager(farm_id)
  or exists(select 1 from public.marketplace_checkouts c where c.id=checkout_id and c.customer_id=auth.uid() and private.is_authorized_account()));
drop policy if exists marketplace_item_authorized_read on public.marketplace_order_items;
create policy marketplace_item_authorized_read on public.marketplace_order_items for select to authenticated
 using(exists(select 1 from public.marketplace_orders o where o.id=order_id and (private.marketplace_farm_manager(o.farm_id) or private.is_platform_admin()
  or exists(select 1 from public.marketplace_checkouts c where c.id=o.checkout_id and c.customer_id=auth.uid() and private.is_authorized_account()))));
drop policy if exists marketplace_history_authorized_read on public.marketplace_order_status_history;
create policy marketplace_history_authorized_read on public.marketplace_order_status_history for select to authenticated
 using(exists(select 1 from public.marketplace_orders o where o.id=order_id and (private.marketplace_farm_manager(o.farm_id) or private.is_platform_admin()
  or exists(select 1 from public.marketplace_checkouts c where c.id=o.checkout_id and c.customer_id=auth.uid() and private.is_authorized_account()))));
drop policy if exists marketplace_reports_insert on public.marketplace_reports;
create policy marketplace_reports_insert on public.marketplace_reports for insert to authenticated
 with check(reporter_id=auth.uid() and private.is_authorized_account());

-- RLS protects rows, not columns. Published listings are public, but creator
-- identity and internal moderation notes must not be selectable directly.
revoke select on public.marketplace_listings from anon,authenticated;
grant select(id,farm_id,title,species,description,price_per_kg,available_kg,min_order_kg,availability_date,
 collection_available,delivery_available,delivery_fee_gmd,status,created_at,updated_at)
 on public.marketplace_listings to anon,authenticated;

-- Definer RPCs also enforce account authorization because they can bypass RLS.
create or replace function public.marketplace_submit_checkout(p_idempotency_key uuid,p_customer_name text,p_customer_phone text,p_customer_email text,p_fulfilment text,p_delivery_notes text,p_items jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare uid uuid:=auth.uid(); line jsonb; listing public.marketplace_listings%rowtype; v_checkout_id uuid; farm_order_id uuid; qty numeric; line_fee numeric; made jsonb:='[]'::jsonb; requested_count integer:=0;
begin
 if uid is null or not private.is_authorized_account() then raise exception 'Authorized account required' using errcode='42501'; end if;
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
   insert into public.marketplace_orders(checkout_id,farm_id,order_number,fulfilment,delivery_notes,total_gmd) values(v_checkout_id,listing.farm_id,'AQ-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,12)),p_fulfilment::public.marketplace_fulfilment,nullif(btrim(p_delivery_notes),''),listing.price_per_kg*qty+line_fee) returning id into farm_order_id;
   insert into public.marketplace_order_status_history(order_id,actor_user_id,new_status) values(farm_order_id,uid,'SUBMITTED');
  else update public.marketplace_orders set total_gmd=total_gmd+listing.price_per_kg*qty+line_fee where id=farm_order_id; end if;
  insert into public.marketplace_order_items(order_id,listing_id,product_title,fish_species,unit_price_gmd,quantity_kg,line_total_gmd,delivery_fee_gmd) values(farm_order_id,listing.id,listing.title,listing.species,listing.price_per_kg,qty,listing.price_per_kg*qty,line_fee);
  update public.marketplace_listings set available_kg=available_kg-qty,status=case when available_kg-qty<min_order_kg then 'UNAVAILABLE'::public.marketplace_listing_status else status end where id=listing.id;
  requested_count:=requested_count+1;made:=made||jsonb_build_array(jsonb_build_object('orderId',farm_order_id,'farmId',listing.farm_id));
 end loop;
 return jsonb_build_object('checkoutId',v_checkout_id,'orders',made,'itemCount',requested_count,'duplicate',false);
exception when unique_violation then
 select c.id into v_checkout_id from public.marketplace_checkouts c where c.customer_id=uid and c.idempotency_key=p_idempotency_key;
 if v_checkout_id is not null then return jsonb_build_object('checkoutId',v_checkout_id,'duplicate',true); end if; raise;
end; $$;

create or replace function public.marketplace_transition_order(p_order_id uuid,p_next_status text,p_note text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare o public.marketplace_orders%rowtype; customer uuid; allowed boolean:=false;
begin
 if auth.uid() is null or not private.is_authorized_account() then raise exception 'Authorized account required' using errcode='42501'; end if;
 select * into o from public.marketplace_orders where id=p_order_id for update;
 if not found then raise exception 'Order not found' using errcode='P0002'; end if;
 select customer_id into customer from public.marketplace_checkouts where id=o.checkout_id;
 if private.is_platform_admin() then raise exception 'Administrators cannot change order state' using errcode='42501'; end if;
 if private.marketplace_farm_manager(o.farm_id) then
  allowed:=case when o.status='SUBMITTED' then p_next_status in ('ACCEPTED','REJECTED') when o.status='ACCEPTED' then p_next_status='PREPARING' when o.status='PREPARING' then p_next_status in ('READY_FOR_COLLECTION','READY_FOR_DELIVERY') when o.status in ('READY_FOR_COLLECTION','READY_FOR_DELIVERY') then p_next_status='COMPLETED' else false end;
  if p_next_status='READY_FOR_COLLECTION' and o.fulfilment<>'COLLECTION' then allowed:=false; end if;
  if p_next_status='READY_FOR_DELIVERY' and o.fulfilment<>'DELIVERY' then allowed:=false; end if;
 elsif customer=auth.uid() then allowed:=o.status='SUBMITTED' and p_next_status='CANCELLED'; end if;
 if not allowed then raise exception 'Order transition is not permitted' using errcode='42501'; end if;
 update public.marketplace_orders set status=p_next_status::public.marketplace_order_status,updated_at=now() where id=o.id;
 if p_next_status in ('REJECTED','CANCELLED') and o.status not in ('REJECTED','CANCELLED') then
  with released as (update public.marketplace_order_items i set stock_released_at=now() where i.order_id=o.id and i.stock_released_at is null returning i.listing_id,i.quantity_kg)
  update public.marketplace_listings l set available_kg=l.available_kg+r.quantity_kg from released r where r.listing_id=l.id;
 end if;
 insert into public.marketplace_order_status_history(order_id,actor_user_id,old_status,new_status,note) values(o.id,auth.uid(),o.status,p_next_status::public.marketplace_order_status,nullif(btrim(p_note),''));
 return jsonb_build_object('id',o.id,'status',p_next_status);
end; $$;

create or replace function public.accept_farm_staff_invitation()
returns uuid language plpgsql security definer set search_path=''
as $$
declare inv public.farm_staff_invitations%rowtype; membership_id uuid; user_email text;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select lower(email) into user_email from auth.users where id=auth.uid();
 select i.* into inv from public.farm_staff_invitations i join public.farms f on f.id=i.farm_id and f.status='ACTIVE'
  where i.auth_user_id=auth.uid() and i.email=user_email and private.is_platform_admin_user(i.invited_by)
   and ((i.status='SENT' and i.expires_at>now()) or i.status='ACCEPTED') for update of i;
 if not found then raise exception 'No valid administrator staff invitation found' using errcode='P0002'; end if;
 if inv.status='ACCEPTED' then
  select id into membership_id from public.farm_memberships where farm_id=inv.farm_id and user_id=auth.uid() and is_active and role in ('MANAGER','WORKER');
  if membership_id is null then raise exception 'Accepted staff membership is inactive' using errcode='42501'; end if;
  return inv.farm_id;
 end if;
 if exists(select 1 from public.farm_memberships where user_id=auth.uid()) then raise exception 'Account already has farm membership' using errcode='23505'; end if;
 insert into public.farm_memberships(farm_id,user_id,email,role,is_active,permissions,created_by)
 values(inv.farm_id,auth.uid(),user_email,inv.role,true,inv.permissions,inv.invited_by) returning id into membership_id;
 update public.farm_staff_invitations set status='ACCEPTED',accepted_at=now() where id=inv.id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(inv.farm_id,auth.uid(),'STAFF_INVITATION_ACCEPTED','farm_membership',membership_id::text,jsonb_build_object('email',user_email,'role',inv.role));
 return inv.farm_id;
end $$;

create or replace function public.admin_authorize_existing_farm_staff(p_farm_id uuid,p_user_id uuid,p_role public.farm_member_role,p_permissions jsonb default '{}'::jsonb)
returns uuid language plpgsql security definer set search_path=''
as $$
declare membership_id uuid; target_email text;
begin
 if not private.is_platform_admin() then raise exception 'Platform administrator required' using errcode='42501'; end if;
 select lower(email) into target_email from auth.users where id=p_user_id and email_confirmed_at is not null;
 if target_email is null or p_farm_id is null or p_role is null or p_role not in ('MANAGER','WORKER')
  or exists(select 1 from auth.users where id=p_user_id and raw_app_meta_data->>'platform_role'='PLATFORM_ADMIN')
  or not exists(select 1 from public.farms where id=p_farm_id and status='ACTIVE')
  or not private.valid_staff_permissions(coalesce(p_permissions,'{}'::jsonb)) then raise exception 'Invalid staff account or permission set' using errcode='22023'; end if;
 select id into membership_id from public.farm_memberships where user_id=p_user_id;
 if membership_id is not null then
  if exists(select 1 from public.farm_memberships where id=membership_id and farm_id=p_farm_id and created_by=auth.uid() and role in ('MANAGER','WORKER')) then return membership_id; end if;
  raise exception 'Existing farm membership cannot be reassigned' using errcode='23505';
 end if;
 insert into public.farm_memberships(farm_id,user_id,email,role,is_active,permissions,created_by)
 values(p_farm_id,p_user_id,target_email,p_role,true,coalesce(p_permissions,'{}'::jsonb),auth.uid()) returning id into membership_id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(p_farm_id,auth.uid(),'STAFF_EXISTING_ACCOUNT_AUTHORIZED','farm_membership',membership_id::text,jsonb_build_object('user_id',p_user_id,'email',target_email,'role',p_role));
 return membership_id;
end $$;
revoke all on function public.admin_authorize_existing_farm_staff(uuid,uuid,public.farm_member_role,jsonb) from public,anon;
grant execute on function public.admin_authorize_existing_farm_staff(uuid,uuid,public.farm_member_role,jsonb) to authenticated;

-- The former owner-driven staff-management functions are no longer callable
-- by authenticated farm owners. Admin Staff & Access is the only creator.
revoke all on function public.create_farm_staff_invitation(text,public.farm_member_role,jsonb),
 public.attach_farm_invitation_user(uuid,uuid),public.cancel_farm_staff_invitation(uuid,text),
 public.set_farm_staff_permissions(uuid,jsonb),public.set_farm_staff_status(uuid,boolean)
 from public,anon,authenticated;
revoke all on function public.accept_farm_staff_invitation() from public,anon;
grant execute on function public.accept_farm_staff_invitation() to authenticated;

-- Older SECURITY DEFINER staff functions were moved to private by an earlier
-- migration and granted to authenticated for their former public wrappers.
-- The private schema is not exposed by the local PostgREST config, but revoke
-- these grants too so an exposed-schema setting cannot restore owner workflows.
do $$
begin
 if to_regprocedure('private.create_farm_staff_invitation(text,public.farm_member_role,jsonb)') is not null then
  execute 'revoke all on function private.create_farm_staff_invitation(text,public.farm_member_role,jsonb) from public,anon,authenticated';
 end if;
 if to_regprocedure('private.attach_farm_invitation_user(uuid,uuid)') is not null then
  execute 'revoke all on function private.attach_farm_invitation_user(uuid,uuid) from public,anon,authenticated';
 end if;
 if to_regprocedure('private.cancel_farm_staff_invitation(uuid,text)') is not null then
  execute 'revoke all on function private.cancel_farm_staff_invitation(uuid,text) from public,anon,authenticated';
 end if;
 if to_regprocedure('private.set_farm_staff_permissions(uuid,jsonb)') is not null then
  execute 'revoke all on function private.set_farm_staff_permissions(uuid,jsonb) from public,anon,authenticated';
 end if;
 if to_regprocedure('private.set_farm_staff_status(uuid,boolean)') is not null then
  execute 'revoke all on function private.set_farm_staff_status(uuid,boolean) from public,anon,authenticated';
 end if;
 if to_regprocedure('private.accept_farm_staff_invitation()') is not null then
  execute 'revoke all on function private.accept_farm_staff_invitation() from public,anon,authenticated';
 end if;
end $$;

commit;
