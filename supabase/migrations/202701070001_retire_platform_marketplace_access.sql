begin;

-- Retire client-facing access to the former multi-farm marketplace without
-- dropping tables, deleting rows, or changing Auth users. Historical schema
-- remains available for a separately reviewed data-retention decision.
do $$
declare
  target_table text;
  policy_row record;
  function_row record;
begin
  foreach target_table in array array[
    'marketplace_listings',
    'marketplace_listing_images',
    'marketplace_contact_settings',
    'marketplace_checkouts',
    'marketplace_orders',
    'marketplace_order_items',
    'marketplace_order_status_history',
    'marketplace_reports',
    'customer_profiles',
    'user_notifications'
  ] loop
    if to_regclass(format('public.%I', target_table)) is not null then
      for policy_row in
        select policyname from pg_policies
        where schemaname='public' and tablename=target_table
      loop
        execute format('drop policy if exists %I on public.%I', policy_row.policyname, target_table);
      end loop;
      execute format('revoke all on table public.%I from anon, authenticated', target_table);
    end if;
  end loop;

  -- Remove the legacy public image-read and farm-upload policies while leaving
  -- the Storage objects and bucket contents untouched.
  for policy_row in
    select policyname from pg_policies
    where schemaname='storage' and tablename='objects'
      and policyname like 'marketplace\_%' escape '\'
  loop
    execute format('drop policy if exists %I on storage.objects', policy_row.policyname);
  end loop;

  -- No marketplace RPC should remain callable through an exposed schema.
  for function_row in
    select p.oid::regprocedure as signature
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname in ('public','private') and p.prokind='f'
      and p.proname like 'marketplace\_%' escape '\'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', function_row.signature);
  end loop;
end $$;

-- Existing cash transactions retain their historical linked_type values, but
-- new client RPC calls may only link to farm inventory, direct expenses, or
-- harvest records. This removes the last operational write path to orders.
create or replace function public.record_farm_cash_transaction(
 p_type text,p_date date,p_amount numeric,p_category text,p_description text,p_reference text default null,
 p_linked_type text default null,p_linked_id uuid default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare fid uuid; transaction_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE'
    and private.has_farm_cash_permission(m.farm_id,'cash_transactions.write');
 if fid is null then raise exception 'Cash transaction write permission required' using errcode='42501'; end if;
 if p_type is null or p_type not in ('EXPENSE','RECEIPT') or p_date is null or p_amount is null or p_amount<=0
  or char_length(btrim(coalesce(p_category,''))) not between 2 and 80
  or char_length(btrim(coalesce(p_description,''))) not between 2 and 500
  or p_reference is not null and char_length(p_reference)>160
  or (p_linked_type is null)<>(p_linked_id is null) then raise exception 'Invalid cash transaction' using errcode='22023'; end if;
 if p_linked_type is not null then
  if p_type='EXPENSE' and p_linked_type='FEED_PURCHASE' and exists(select 1 from public.feed_purchase_lots where id=p_linked_id and farm_id=fid) then null;
  elsif p_type='EXPENSE' and p_linked_type='DIRECT_EXPENSE' and exists(select 1 from public.production_cost_ledger where id=p_linked_id and farm_id=fid and entry_type='DIRECT_EXPENSE') then null;
  elsif p_type='RECEIPT' and p_linked_type='HARVEST' and exists(select 1 from public.harvest_events where id=p_linked_id and farm_id=fid) then null;
  else raise exception 'Linked farm record not found or not valid for this transaction' using errcode='P0002'; end if;
 end if;
 insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,linked_type,linked_id,created_by)
 values(fid,p_type,p_date,p_amount,btrim(p_category),btrim(p_description),nullif(btrim(p_reference),''),p_linked_type,p_linked_id,auth.uid()) returning id into transaction_id;
 return transaction_id;
end $$;

-- Create the initial single farm and its required owner membership atomically.
-- The owner row belongs to the existing administrator Auth user; no Auth user
-- is created or modified by this function.
create or replace function public.admin_initialize_aqua_gambia_farm()
returns uuid language plpgsql security definer set search_path=''
as $$
declare farm_id uuid; farm_count integer;
begin
 if not private.is_platform_admin() or auth.uid() is null then
  raise exception 'Platform administrator required' using errcode='42501';
 end if;
 perform pg_advisory_xact_lock(740202701070001::bigint);
 select count(*) into farm_count from public.farms;
 if farm_count=1 then select id into farm_id from public.farms limit 1; return farm_id; end if;
 if farm_count>1 then raise exception 'Multiple farm records require manual reconciliation' using errcode='23514'; end if;

 insert into public.farms(name,slug,location,status)
 values('Aqua Gambia','aqua-gambia','Kuloro, Kombo East District, The Gambia','ACTIVE')
 returning id into farm_id;
 insert into public.farm_memberships(farm_id,user_id,role,is_active,permissions,created_by)
 values(farm_id,auth.uid(),'OWNER',true,'{}'::jsonb,auth.uid());
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(farm_id,auth.uid(),'AQUA_GAMBIA_WORKSPACE_INITIALIZED','farm',farm_id::text,'{}'::jsonb);
 return farm_id;
end $$;
revoke all on function public.admin_initialize_aqua_gambia_farm() from public,anon;
grant execute on function public.admin_initialize_aqua_gambia_farm() to authenticated;

commit;
