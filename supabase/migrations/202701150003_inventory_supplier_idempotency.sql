begin;

create or replace function public.purchase_farm_inventory_with_supplier(
 p_item_id uuid,p_quantity numeric,p_unit text,p_unit_cost numeric,p_purchase_date timestamptz,
 p_notes text,p_idempotency_key uuid,p_supplier_name text default 'Unspecified supplier'
) returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; purchase_id uuid; purchase_row public.farm_inventory_purchases%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'inventory.write') then raise exception 'Inventory write permission required' using errcode='42501';end if;
 if char_length(trim(coalesce(p_supplier_name,''))) not between 1 and 160 then raise exception 'Supplier name is required' using errcode='22023';end if;
 purchase_id:=public.purchase_farm_inventory(p_item_id,p_quantity,p_unit,p_unit_cost,p_purchase_date,p_notes,p_idempotency_key);
 select * into purchase_row from public.farm_inventory_purchases where id=purchase_id and farm_id=fid for update;
 if not found then raise exception 'Inventory purchase not found' using errcode='P0002';end if;
 if purchase_row.supplier_name='Unspecified supplier' then
  update public.farm_inventory_purchases set supplier_name=trim(p_supplier_name) where id=purchase_id and farm_id=fid;
 elsif purchase_row.supplier_name is distinct from trim(p_supplier_name) then
  raise exception 'Purchase idempotency key was used with a different supplier' using errcode='23505';
 end if;
 if purchase_row.total_cost>0 then
  insert into public.farm_finance_payables(farm_id,payable_type,source_type,source_id,payee,description,total_amount,notes,idempotency_key,created_by)
  values(fid,'SUPPLIER','INVENTORY_PURCHASE',purchase_id,trim(p_supplier_name),
   'Inventory purchase: '||(select i.item_name from public.farm_inventory_items i where i.id=purchase_row.item_id and i.farm_id=fid),
   purchase_row.total_cost,coalesce(purchase_row.notes,''),p_idempotency_key,auth.uid())
  on conflict(farm_id,source_type,source_id) where source_id is not null do update
   set payee=excluded.payee,description=excluded.description
   where farm_finance_payables.total_amount=excluded.total_amount;
 end if;
 return purchase_id;
end $$;
revoke all on function public.purchase_farm_inventory_with_supplier(uuid,numeric,text,numeric,timestamptz,text,uuid,text) from public,anon;
grant execute on function public.purchase_farm_inventory_with_supplier(uuid,numeric,text,numeric,timestamptz,text,uuid,text) to authenticated;

notify pgrst,'reload schema';
commit;