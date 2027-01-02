begin;

-- Operational equipment keeps fixed asset values in farm_fixed_assets. Harvest
-- and sales extend the existing cohort costing workflow and never create a
-- second production cost ledger.
create or replace function private.valid_staff_permissions(p_permissions jsonb)
returns boolean language sql immutable set search_path=''
as $$ select coalesce(jsonb_typeof(p_permissions)='object' and not exists(
 select 1 from jsonb_each(p_permissions) e
 where e.key not in ('ponds.manage','species.read','species.write','stocking.read','stocking.write','feeding.read','feeding.write','inventory.write','water_quality.read','water_quality.write','water_quality.manage','mortality.read','mortality.write','harvest.read','harvest.write','population.read','population.manage','production_cost.write','reports.read','financial_reports.read','cash_transactions.read','cash_transactions.write','assets.read','assets.write','capital_recovery.manage','equipment.read','equipment.write','sales.read','sales.write','customers.manage')
  or jsonb_typeof(e.value)<>'boolean'),false); $$;
revoke all on function private.valid_staff_permissions(jsonb) from public,anon,authenticated;

create table public.farm_equipment (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete restrict,
 asset_id uuid unique references public.farm_fixed_assets(id) on delete restrict,
 equipment_name text not null check(char_length(trim(equipment_name)) between 1 and 160),
 category text not null check(category in ('Water Pumps','Aerators','Generators','Water Filters','Pipes & Fittings','Testing Equipment','Electrical Equipment','Other Equipment')),
 custom_category text, location_type text not null check(location_type in ('FARM','POND')),
 pond_id uuid references public.ponds(id) on delete restrict,
 status text not null default 'Operational' check(status in ('Operational','Under Maintenance','Damaged','Retired')),
 installed_at date, next_maintenance_at date, operational_notes text not null default '' check(char_length(operational_notes)<=2000),
 created_by uuid references auth.users(id) on delete set null, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 check((location_type='FARM' and pond_id is null) or (location_type='POND' and pond_id is not null)),
 check(category<>'Other Equipment' or nullif(trim(custom_category),'') is not null)
);
create index farm_equipment_farm_status_idx on public.farm_equipment(farm_id,status,created_at desc);
create table public.equipment_maintenance_records (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete restrict,
 equipment_id uuid not null references public.farm_equipment(id) on delete restrict,
 asset_maintenance_id uuid references public.farm_asset_maintenance(id) on delete restrict,
 maintained_at date not null, maintenance_type text not null check(maintenance_type in ('Routine Maintenance','Repair','Inspection','Replacement','Other')),
 description text not null check(char_length(trim(description)) between 2 and 500), cost numeric(14,2) not null default 0 check(cost>=0),
 next_maintenance_at date, technician text, notes text not null default '' check(char_length(notes)<=2000),
 payment_status text not null default 'UNPAID' check(payment_status in ('PAID','UNPAID')),
 idempotency_key uuid not null, created_by uuid references auth.users(id) on delete set null, created_at timestamptz not null default now(),
 unique(farm_id,idempotency_key), check(next_maintenance_at is null or next_maintenance_at>=maintained_at)
);
create index equipment_maintenance_farm_equipment_date_idx on public.equipment_maintenance_records(farm_id,equipment_id,maintained_at desc);

create table public.farm_customers (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete restrict,
 customer_number bigint generated always as identity, name text not null check(char_length(trim(name)) between 1 and 160),
 phone text not null check(char_length(trim(phone)) between 2 and 80), email text, address text, notes text not null default '',
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(), created_by uuid references auth.users(id) on delete set null,
 unique(farm_id,customer_number), check(email is null or char_length(email)<=254), check(char_length(address)<=500), check(char_length(notes)<=2000)
);
create index farm_customers_farm_name_idx on public.farm_customers(farm_id,name);

alter table public.harvest_events add column if not exists harvest_type text not null default 'Partial' check(harvest_type in ('Partial','Final'));
alter table public.harvest_events add column if not exists idempotency_key uuid;
create unique index if not exists harvest_events_farm_idempotency_idx on public.harvest_events(farm_id,idempotency_key) where idempotency_key is not null;

create table public.harvested_stock (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete restrict,
 harvest_id uuid not null unique references public.harvest_events(id) on delete restrict,
 species_id uuid not null references public.fish_species(id) on delete restrict,
 original_fish integer not null check(original_fish>0), remaining_fish integer not null check(remaining_fish>=0),
 original_weight_kg numeric(14,3) not null check(original_weight_kg>0), remaining_weight_kg numeric(14,3) not null check(remaining_weight_kg>=0),
 production_cost numeric(14,2), remaining_cost numeric(14,2), created_at timestamptz not null default now(),
 check(remaining_fish<=original_fish),check(remaining_weight_kg<=original_weight_kg),
 check((production_cost is null)=(remaining_cost is null)),check(production_cost is null or (production_cost>=0 and remaining_cost between 0 and production_cost))
);
create index harvested_stock_farm_species_idx on public.harvested_stock(farm_id,species_id,remaining_weight_kg desc);

create table public.farm_sales (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete restrict,
 sale_number bigint generated always as identity, customer_id uuid references public.farm_customers(id) on delete restrict,
 sold_at date not null, species_id uuid not null references public.fish_species(id) on delete restrict,
 fish_quantity integer check(fish_quantity is null or fish_quantity>0), weight_kg numeric(14,3) not null check(weight_kg>0),
 price_per_kg numeric(14,2) not null check(price_per_kg>0), total_amount numeric(14,2) not null check(total_amount>0),
 allocated_cost numeric(14,2), notes text not null default '' check(char_length(notes)<=2000),
 status text not null default 'OPEN' check(status in ('OPEN','REVERSED')),
 paid_amount numeric(14,2) not null default 0 check(paid_amount>=0), payment_status text not null default 'UNPAID' check(payment_status in ('PAID','PARTIALLY_PAID','UNPAID')),
 idempotency_key uuid not null, created_by uuid references auth.users(id) on delete set null, created_at timestamptz not null default now(),
 unique(farm_id,sale_number),unique(farm_id,idempotency_key),check(allocated_cost is null or allocated_cost>=0),check(paid_amount<=total_amount)
);
create index farm_sales_farm_date_idx on public.farm_sales(farm_id,sold_at desc);
create table public.farm_sale_allocations (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete restrict,
 sale_id uuid not null references public.farm_sales(id) on delete restrict,
 harvest_id uuid not null references public.harvest_events(id) on delete restrict,
 fish_quantity integer check(fish_quantity is null or fish_quantity>0), weight_kg numeric(14,3) not null check(weight_kg>0),
 revenue numeric(14,2) not null check(revenue>0), allocated_cost numeric(14,2),
 unique(sale_id,harvest_id),check(allocated_cost is null or allocated_cost>=0)
);
create index farm_sale_allocations_farm_harvest_idx on public.farm_sale_allocations(farm_id,harvest_id);
create table public.farm_sale_payments (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete restrict,
 sale_id uuid not null references public.farm_sales(id) on delete restrict, paid_at date not null,
 amount numeric(14,2) not null check(amount>0), method text not null check(method in ('Cash','Bank Transfer','Mobile Money','Other')),
 reference text, notes text not null default '', cash_transaction_id uuid unique references public.farm_cash_transactions(id) on delete restrict,
 reversed_at timestamptz, idempotency_key uuid not null, created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), unique(farm_id,idempotency_key), check(char_length(coalesce(reference,''))<=160),check(char_length(notes)<=2000)
);
create index farm_sale_payments_farm_sale_idx on public.farm_sale_payments(farm_id,sale_id,paid_at desc);
create table public.farm_sale_stock_movements (
 id bigint generated always as identity primary key, farm_id uuid not null references public.farms(id) on delete restrict,
 harvest_id uuid not null references public.harvest_events(id) on delete restrict, sale_id uuid references public.farm_sales(id) on delete restrict,
 movement_type text not null check(movement_type in ('HARVESTED','SOLD','SALE_REVERSED')),
 fish_delta integer not null, weight_delta_kg numeric(14,3) not null, cost_delta numeric(14,2), created_by uuid references auth.users(id) on delete set null, created_at timestamptz not null default now()
);
create index farm_sale_stock_movements_farm_harvest_idx on public.farm_sale_stock_movements(farm_id,harvest_id,created_at);

alter table public.farm_cash_transactions drop constraint if exists farm_cash_transactions_linked_type_check;
alter table public.farm_cash_transactions add constraint farm_cash_transactions_linked_type_check
 check(linked_type is null or linked_type in ('FEED_PURCHASE','DIRECT_EXPENSE','HARVEST','MARKETPLACE_ORDER','ASSET_ACQUISITION','SALE_PAYMENT'));

do $$ declare t text;begin
 foreach t in array array['farm_equipment','equipment_maintenance_records','farm_customers','harvested_stock','farm_sales','farm_sale_allocations','farm_sale_payments','farm_sale_stock_movements'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from anon,authenticated',t);
 end loop;
end $$;
create policy farm_equipment_read on public.farm_equipment for select to authenticated using(private.has_farm_permission(farm_id,'equipment.read'));
create policy equipment_maintenance_read on public.equipment_maintenance_records for select to authenticated using(private.has_farm_permission(farm_id,'equipment.read'));
create policy farm_customers_read on public.farm_customers for select to authenticated using(private.has_farm_permission(farm_id,'sales.read'));
create policy harvested_stock_read on public.harvested_stock for select to authenticated using(private.has_farm_permission(farm_id,'harvest.read') or private.has_farm_permission(farm_id,'sales.read'));
create policy farm_sales_read on public.farm_sales for select to authenticated using(private.has_farm_permission(farm_id,'sales.read'));
create policy farm_sale_allocations_read on public.farm_sale_allocations for select to authenticated using(private.has_farm_permission(farm_id,'sales.read'));
create policy farm_sale_payments_read on public.farm_sale_payments for select to authenticated using(private.has_farm_permission(farm_id,'sales.read'));
create policy farm_sale_stock_movements_read on public.farm_sale_stock_movements for select to authenticated using(private.has_farm_permission(farm_id,'sales.read') or private.has_farm_permission(farm_id,'harvest.read'));
grant select on public.farm_equipment,public.equipment_maintenance_records,public.farm_customers,public.harvested_stock,public.farm_sales,public.farm_sale_allocations,public.farm_sale_payments,public.farm_sale_stock_movements to authenticated;

create function private.capture_harvested_stock() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.total_weight_kg is not null then
  insert into public.harvested_stock(farm_id,harvest_id,species_id,original_fish,remaining_fish,original_weight_kg,remaining_weight_kg,production_cost,remaining_cost)
  values(new.farm_id,new.id,new.species_id,new.quantity,new.quantity,new.total_weight_kg,new.total_weight_kg,new.production_cost,new.production_cost)
  on conflict(harvest_id) do update set production_cost=excluded.production_cost,remaining_cost=case when public.harvested_stock.remaining_weight_kg=public.harvested_stock.original_weight_kg then excluded.production_cost else public.harvested_stock.remaining_cost end;
  if tg_op='INSERT' then insert into public.farm_sale_stock_movements(farm_id,harvest_id,movement_type,fish_delta,weight_delta_kg,cost_delta,created_by) values(new.farm_id,new.id,'HARVESTED',new.quantity,new.total_weight_kg,new.production_cost,new.created_by);end if;
 end if;
 return new;
end $$;
revoke all on function private.capture_harvested_stock() from public,anon,authenticated,service_role;
create trigger harvest_events_stock_capture after insert or update of total_weight_kg,production_cost on public.harvest_events for each row execute function private.capture_harvested_stock();
insert into public.harvested_stock(farm_id,harvest_id,species_id,original_fish,remaining_fish,original_weight_kg,remaining_weight_kg,production_cost,remaining_cost)
 select h.farm_id,h.id,h.species_id,h.quantity,h.quantity,h.total_weight_kg,h.total_weight_kg,h.production_cost,h.production_cost from public.harvest_events h where h.total_weight_kg>0
 on conflict(harvest_id) do nothing;
insert into public.farm_sale_stock_movements(farm_id,harvest_id,movement_type,fish_delta,weight_delta_kg,cost_delta,created_by)
 select h.farm_id,h.id,'HARVESTED',h.quantity,h.total_weight_kg,h.production_cost,h.created_by from public.harvest_events h where h.total_weight_kg>0
 and not exists(select 1 from public.farm_sale_stock_movements x where x.harvest_id=h.id and x.movement_type='HARVESTED');

create function public.record_aqua_harvest(p_pond_id uuid,p_quantity integer,p_harvested_at timestamptz,p_total_weight_kg numeric,p_harvest_type text,p_notes text,p_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;batch public.production_batches%rowtype;existing public.harvest_events%rowtype;hid uuid;avg_weight numeric;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'harvest.write') then raise exception 'Harvest write permission required' using errcode='42501';end if;
 if p_key is null or p_quantity is null or p_quantity<=0 or p_total_weight_kg is null or p_total_weight_kg<=0 or p_harvested_at is null or p_harvest_type not in ('Partial','Final') or char_length(coalesce(p_notes,''))>2000 then raise exception 'Invalid harvest details' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_key::text,0));select * into existing from public.harvest_events where farm_id=fid and idempotency_key=p_key;if found then return existing.id;end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid and status='ACTIVE' for update;if not found then raise exception 'Active pond not found' using errcode='P0002';end if;
 select * into batch from public.production_batches where farm_id=fid and pond_id=p_pond_id and live_quantity>0 and not is_closed order by stocked_at desc,batch_number desc limit 1 for update;
 if not found then raise exception 'This pond has no active batch with fish' using errcode='23514';end if;
 if p_quantity>batch.live_quantity then raise exception 'Harvest exceeds the batch live population' using errcode='23514';end if;
 if p_harvest_type='Final' and p_quantity<>batch.live_quantity then raise exception 'Final harvest requires harvesting all remaining fish' using errcode='23514';end if;
 avg_weight:=p_total_weight_kg*1000/p_quantity;if avg_weight<=0 or avg_weight>100000 then raise exception 'Average fish weight is invalid' using errcode='22023';end if;
 hid:=public.record_costed_harvest(p_pond_id,batch.species_id,p_quantity,p_harvested_at,p_notes,batch.id,avg_weight,p_total_weight_kg,null);
 update public.harvest_events set harvest_type=p_harvest_type,idempotency_key=p_key where id=hid;
 return hid;
end $$;

create function public.set_aqua_equipment(p_id uuid,p_asset_id uuid,p_name text,p_category text,p_custom_category text,p_location_type text,p_pond_id uuid,p_status text,p_installed_at date,p_next_maintenance_at date,p_notes text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;asset public.farm_fixed_assets%rowtype;eid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'equipment.write') then raise exception 'Equipment write permission required' using errcode='42501';end if;
 if p_location_type not in ('FARM','POND') or p_status not in ('Operational','Under Maintenance','Damaged','Retired') or char_length(coalesce(p_notes,''))>2000 then raise exception 'Invalid equipment details' using errcode='22023';end if;
 if p_location_type='POND' and not exists(select 1 from public.ponds where id=p_pond_id and farm_id=fid) or p_location_type='FARM' and p_pond_id is not null then raise exception 'Equipment location is not valid for this farm' using errcode='23514';end if;
 if p_asset_id is not null then
  if not private.has_farm_permission(fid,'assets.read') then raise exception 'Asset read permission required to link a fixed asset' using errcode='42501';end if;
  select * into asset from public.farm_fixed_assets where id=p_asset_id and farm_id=fid and status in ('ACTIVE','DAMAGED') for update;
  if not found then raise exception 'Linked asset not found or retired' using errcode='P0002';end if;
  p_name:=asset.asset_name;p_category:=case asset.category when 'Pumps & Machinery' then 'Water Pumps' when 'Generators' then 'Generators' when 'Aerators' then 'Aerators' else 'Other Equipment' end;p_custom_category:=case when asset.category in ('Generators','Aerators','Pumps & Machinery') then null else asset.category end;
 end if;
 if p_name is null or char_length(trim(p_name)) not between 1 and 160 or p_category not in ('Water Pumps','Aerators','Generators','Water Filters','Pipes & Fittings','Testing Equipment','Electrical Equipment','Other Equipment') or p_category='Other Equipment' and nullif(trim(coalesce(p_custom_category,'')),'') is null or p_status is null then raise exception 'Invalid equipment details' using errcode='22023';end if;
 if p_id is null then insert into public.farm_equipment(farm_id,asset_id,equipment_name,category,custom_category,location_type,pond_id,status,installed_at,next_maintenance_at,operational_notes,created_by) values(fid,p_asset_id,trim(p_name),p_category,nullif(trim(p_custom_category),''),p_location_type,p_pond_id,p_status,p_installed_at,p_next_maintenance_at,trim(coalesce(p_notes,'')),auth.uid()) returning id into eid;
 else update public.farm_equipment set asset_id=p_asset_id,equipment_name=trim(p_name),category=p_category,custom_category=nullif(trim(p_custom_category),''),location_type=p_location_type,pond_id=p_pond_id,status=p_status,installed_at=p_installed_at,next_maintenance_at=p_next_maintenance_at,operational_notes=trim(coalesce(p_notes,'')),updated_at=now() where id=p_id and farm_id=fid returning id into eid;if eid is null then raise exception 'Equipment not found' using errcode='P0002';end if;end if;
 if p_asset_id is not null and p_status='Damaged' then update public.farm_fixed_assets set current_condition='Damaged',updated_at=now() where id=p_asset_id and farm_id=fid;end if;
 return eid;
end $$;

create function public.record_aqua_equipment_maintenance(p_equipment_id uuid,p_date date,p_type text,p_description text,p_cost numeric,p_next_date date,p_technician text,p_notes text,p_production_expense numeric,p_payment_status text,p_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;equip public.farm_equipment%rowtype;asset public.farm_fixed_assets%rowtype;mid uuid;existing public.equipment_maintenance_records%rowtype;asset_mid uuid;expense uuid;batch record;cnt integer;total_live bigint;remaining numeric;share numeric;idx integer:=0;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'equipment.write') then raise exception 'Equipment write permission required' using errcode='42501';end if;
 if p_key is null or p_date is null or p_date>current_date or p_type not in ('Routine Maintenance','Repair','Inspection','Replacement','Other') or nullif(trim(coalesce(p_description,'')),'') is null or p_cost is null or p_cost<0 or p_production_expense<0 or p_production_expense>p_cost or p_payment_status not in ('PAID','UNPAID') or p_next_date is not null and p_next_date<p_date or char_length(coalesce(p_notes,''))>2000 then raise exception 'Invalid equipment maintenance' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_key::text,0));select * into existing from public.equipment_maintenance_records where farm_id=fid and idempotency_key=p_key;if found then return existing.id;end if;
 select * into equip from public.farm_equipment where id=p_equipment_id and farm_id=fid and status<>'Retired' for update;if not found then raise exception 'Equipment not found or retired' using errcode='P0002';end if;
 insert into public.equipment_maintenance_records(farm_id,equipment_id,maintained_at,maintenance_type,description,cost,next_maintenance_at,technician,notes,payment_status,idempotency_key,created_by) values(fid,equip.id,p_date,p_type,trim(p_description),p_cost,p_next_date,nullif(trim(p_technician),''),trim(coalesce(p_notes,'')),p_payment_status,p_key,auth.uid()) returning id into mid;
 if equip.asset_id is not null then
  select * into asset from public.farm_fixed_assets where id=equip.asset_id and farm_id=fid for update;
  if found then update public.farm_fixed_assets set current_condition=case when equip.status='Damaged' then 'Needs Repair' else current_condition end,updated_at=now() where id=asset.id;end if;
 end if;
 if equip.asset_id is not null then
  if not private.has_farm_permission(fid,'assets.write') then raise exception 'Linked asset maintenance requires asset write permission' using errcode='42501';end if;
  asset_mid:=public.record_farm_asset_maintenance(equip.asset_id,p_date,trim(p_description),p_cost,p_notes,p_key);
  update public.equipment_maintenance_records set asset_maintenance_id=asset_mid where id=mid;
 elsif equip.asset_id is null and p_production_expense>0 then
  if not private.has_farm_permission(fid,'production_cost.write') then raise exception 'Production cost write permission required' using errcode='42501';end if;
  insert into public.farm_production_expenses(farm_id,occurred_at,category,description,amount,notes,idempotency_key,created_by) values(fid,p_date::timestamptz,'Maintenance','Equipment maintenance: '||trim(p_description),p_production_expense,trim(coalesce(p_notes,'')),p_key,auth.uid()) returning id into expense;
  select count(*),coalesce(sum(b.live_quantity),0) into cnt,total_live from public.production_batches b join public.ponds p on p.id=b.pond_id and p.farm_id=b.farm_id where b.farm_id=fid and b.live_quantity>0 and not b.is_closed and p.status='ACTIVE';
  remaining:=p_production_expense;
  for batch in select b.id,b.pond_id,b.live_quantity from public.production_batches b join public.ponds p on p.id=b.pond_id and p.farm_id=b.farm_id where b.farm_id=fid and b.live_quantity>0 and not b.is_closed and p.status='ACTIVE' order by b.pond_id,b.id for update of b loop
   idx:=idx+1;share:=case when idx=cnt then remaining else round(p_production_expense*batch.live_quantity/total_live,2) end;remaining:=remaining-share;
   if share>0 then insert into public.farm_production_expense_allocations(farm_id,expense_id,pond_id,batch_id,amount,live_fish_at_allocation) values(fid,expense,batch.pond_id,batch.id,share,batch.live_quantity);insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,source_type,source_id,description,actor_user_id,occurred_at) values(fid,batch.id,'DIRECT_EXPENSE',share,'farm_production_expenses',expense,'Equipment maintenance: '||trim(p_description),auth.uid(),p_date::timestamptz);update public.production_batches set remaining_cost=remaining_cost+share where id=batch.id;end if;
  end loop;
  update public.farm_production_expenses set allocated_amount=case when idx>0 then p_production_expense-remaining else 0 end,allocation_status=case when idx=0 then 'UNALLOCATED' when remaining=0 then 'ALLOCATED' else 'PARTIAL' end where id=expense;
 end if;
 return mid;
end $$;

create function public.record_aqua_sale(p_sold_at date,p_customer_id uuid,p_price numeric,p_notes text,p_lines jsonb,p_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;sale_id uuid;species uuid;line jsonb;stock public.harvested_stock%rowtype;fish integer;weight numeric;line_revenue numeric;cost numeric;total_weight numeric:=0;total_fish integer:=0;revenue numeric:=0;total_cost numeric:=0;all_costed boolean:=true;seen integer:=0;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'sales.write') then raise exception 'Sales write permission required' using errcode='42501';end if;
 if p_key is null or p_sold_at is null or p_price is null or p_price<=0 or p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 or char_length(coalesce(p_notes,''))>2000 then raise exception 'Invalid sale details' using errcode='22023';end if;
 if p_customer_id is not null and not exists(select 1 from public.farm_customers where id=p_customer_id and farm_id=fid) then raise exception 'Customer not found' using errcode='P0002';end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_key::text,0));select id into sale_id from public.farm_sales where farm_id=fid and idempotency_key=p_key;if found then return sale_id;end if;
 if exists(select 1 from jsonb_array_elements(p_lines) x where (x->>'harvestId') is null or coalesce((x->>'weightKg')::numeric,0)<=0 or x ? 'fishQuantity' and coalesce((x->>'fishQuantity')::integer,0)<=0) then raise exception 'Each sale line needs a harvest and positive weight' using errcode='22023';end if;
 if (select count(*) from jsonb_array_elements(p_lines))<>(select count(distinct x->>'harvestId') from jsonb_array_elements(p_lines) x) then raise exception 'A harvest can only appear once per sale' using errcode='22023';end if;
 if exists(select 1 from jsonb_array_elements(p_lines) x left join public.harvested_stock h on h.harvest_id=(x->>'harvestId')::uuid where h.id is null or h.farm_id<>fid) then raise exception 'One or more harvest sources are unavailable' using errcode='P0002';end if;
 select h.species_id into species from public.harvested_stock h where h.harvest_id=(p_lines->0->>'harvestId')::uuid and h.farm_id=fid;
 if exists(select 1 from jsonb_array_elements(p_lines) x join public.harvested_stock h on h.harvest_id=(x->>'harvestId')::uuid where h.species_id<>species) then raise exception 'A sale cannot mix fish species' using errcode='22023';end if;
 insert into public.farm_sales(farm_id,customer_id,sold_at,species_id,fish_quantity,weight_kg,price_per_kg,total_amount,allocated_cost,notes,idempotency_key,created_by)
 values(fid,p_customer_id,p_sold_at,species,null,0.001,p_price,0.01,null,coalesce(p_notes,''),p_key,auth.uid()) returning id into sale_id;
 for stock in select h.* from public.harvested_stock h join jsonb_array_elements(p_lines) x on h.harvest_id=(x->>'harvestId')::uuid where h.farm_id=fid order by h.id for update of h loop
  select (x->>'weightKg')::numeric,case when x ? 'fishQuantity' then (x->>'fishQuantity')::integer else null end into weight,fish from jsonb_array_elements(p_lines) x where x->>'harvestId'=stock.harvest_id::text;
  if stock.remaining_weight_kg<=0 or weight>stock.remaining_weight_kg then raise exception 'Sale exceeds available harvested stock' using errcode='23514';end if;
  if fish is null then fish:=greatest(1,round(stock.remaining_fish*weight/stock.remaining_weight_kg)::integer);end if;
  if fish>stock.remaining_fish then raise exception 'Sale exceeds available fish count' using errcode='23514';end if;
  line_revenue:=round(weight*p_price,2);cost:=case when stock.remaining_cost is null then null when weight=stock.remaining_weight_kg then stock.remaining_cost else round(stock.remaining_cost*weight/stock.remaining_weight_kg,2) end;
  insert into public.farm_sale_allocations(farm_id,sale_id,harvest_id,fish_quantity,weight_kg,revenue,allocated_cost) values(fid,sale_id,stock.harvest_id,fish,weight,line_revenue,cost);
  update public.harvested_stock set remaining_weight_kg=remaining_weight_kg-weight,remaining_fish=remaining_fish-fish,remaining_cost=case when remaining_cost is null then null else greatest(0,remaining_cost-coalesce(cost,0)) end where id=stock.id;
  insert into public.farm_sale_stock_movements(farm_id,harvest_id,sale_id,movement_type,fish_delta,weight_delta_kg,cost_delta,created_by) values(fid,stock.harvest_id,sale_id,'SOLD',-fish,-weight,case when cost is null then null else -cost end,auth.uid());
  total_weight:=total_weight+weight;total_fish:=total_fish+fish;revenue:=revenue+line_revenue;if cost is null then all_costed:=false;else total_cost:=total_cost+cost;end if;seen:=seen+1;
 end loop;
 if seen<>jsonb_array_length(p_lines) then raise exception 'One or more harvest sources changed during sale' using errcode='23514';end if;
 update public.farm_sales set weight_kg=total_weight,fish_quantity=total_fish,total_amount=revenue,allocated_cost=case when all_costed then total_cost else null end where id=sale_id;
 return sale_id;
end $$;

create function public.post_aqua_sale_payment(p_sale_id uuid,p_date date,p_amount numeric,p_method text,p_reference text,p_notes text,p_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;sale public.farm_sales%rowtype;payment_id uuid;cash_id uuid;already numeric;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'sales.write') or not private.has_farm_cash_permission(fid,'cash_transactions.write') then raise exception 'Sales and cash write permissions are required' using errcode='42501';end if;
 if p_key is null or p_date is null or p_amount is null or p_amount<=0 or p_method not in ('Cash','Bank Transfer','Mobile Money','Other') or char_length(coalesce(p_reference,''))>160 or char_length(coalesce(p_notes,''))>2000 then raise exception 'Invalid sale payment' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_key::text,0));select id into payment_id from public.farm_sale_payments where farm_id=fid and idempotency_key=p_key;if found then return payment_id;end if;
 select * into sale from public.farm_sales where id=p_sale_id and farm_id=fid for update;if not found or sale.status<>'OPEN' then raise exception 'Open sale not found' using errcode='P0002';end if;
 select coalesce(sum(amount),0) into already from public.farm_sale_payments where sale_id=sale.id and farm_id=fid and reversed_at is null;
 if already+p_amount>sale.total_amount then raise exception 'Payment exceeds the outstanding sale balance' using errcode='23514';end if;
 insert into public.farm_sale_payments(farm_id,sale_id,paid_at,amount,method,reference,notes,idempotency_key,created_by) values(fid,sale.id,p_date,p_amount,p_method,nullif(trim(p_reference),''),coalesce(p_notes,''),p_key,auth.uid()) returning id into payment_id;
 insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,linked_type,linked_id,created_by) values(fid,'RECEIPT',p_date,p_amount,'Fish sales','Payment for sale '||sale.sale_number,nullif(trim(p_reference),''),'SALE_PAYMENT',payment_id,auth.uid()) returning id into cash_id;
 update public.farm_sale_payments set cash_transaction_id=cash_id where id=payment_id;
 update public.farm_sales set paid_amount=already+p_amount,payment_status=case when already+p_amount=total_amount then 'PAID' else 'PARTIALLY_PAID' end where id=sale.id;
 return payment_id;
end $$;

create function public.reverse_aqua_sale(p_sale_id uuid,p_reason text,p_date date)
returns void language plpgsql security definer set search_path='' as $$
declare fid uuid;sale public.farm_sales%rowtype;allocation public.farm_sale_allocations%rowtype;payment public.farm_sale_payments%rowtype;cash public.farm_cash_transactions%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'sales.write') or not private.has_farm_cash_permission(fid,'cash_transactions.write') then raise exception 'Sales and cash write permissions are required' using errcode='42501';end if;
 if nullif(trim(coalesce(p_reason,'')),'') is null or char_length(p_reason)>500 or p_date is null then raise exception 'A reason and date are required' using errcode='22023';end if;
 select * into sale from public.farm_sales where id=p_sale_id and farm_id=fid for update;if not found or sale.status<>'OPEN' then raise exception 'Open sale not found' using errcode='P0002';end if;
 for allocation in select * from public.farm_sale_allocations where sale_id=sale.id and farm_id=fid order by harvest_id for update loop
  update public.harvested_stock set remaining_weight_kg=remaining_weight_kg+allocation.weight_kg,remaining_fish=remaining_fish+coalesce(allocation.fish_quantity,round(original_fish*allocation.weight_kg/original_weight_kg)),remaining_cost=case when remaining_cost is null then null else remaining_cost+coalesce(allocation.allocated_cost,0) end where harvest_id=allocation.harvest_id and farm_id=fid;
  insert into public.farm_sale_stock_movements(farm_id,harvest_id,sale_id,movement_type,fish_delta,weight_delta_kg,cost_delta,created_by) values(fid,allocation.harvest_id,sale.id,'SALE_REVERSED',coalesce(allocation.fish_quantity,0),allocation.weight_kg,allocation.allocated_cost,auth.uid());
 end loop;
 for payment in select * from public.farm_sale_payments where sale_id=sale.id and farm_id=fid and reversed_at is null for update loop
  select * into cash from public.farm_cash_transactions where id=payment.cash_transaction_id and farm_id=fid for update;
  if found then update public.farm_cash_transactions set reversed_at=now() where id=cash.id;insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,reversal_of,created_by) values(fid,'REVERSAL',p_date,cash.amount,cash.category,'Sale reversal: '||trim(p_reason),cash.reference,cash.id,auth.uid());end if;
  update public.farm_sale_payments set reversed_at=now() where id=payment.id;
 end loop;
 update public.farm_sales set status='REVERSED',paid_amount=0,payment_status='UNPAID' where id=sale.id;
end $$;

create function public.aqua_sales_summary() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'sales.read') then raise exception 'Sales read permission required' using errcode='42501';end if;
 return jsonb_build_object('totalSales',(select count(*) from public.farm_sales where farm_id=fid and status='OPEN'),'revenue',(select coalesce(sum(total_amount),0) from public.farm_sales where farm_id=fid and status='OPEN'),'weightKg',(select coalesce(sum(weight_kg),0) from public.farm_sales where farm_id=fid and status='OPEN'),'outstanding',(select coalesce(sum(total_amount-paid_amount),0) from public.farm_sales where farm_id=fid and status='OPEN'),'grossProfit',(select coalesce(sum(total_amount-allocated_cost),0) from public.farm_sales where farm_id=fid and status='OPEN' and allocated_cost is not null));
end $$;

create function public.aqua_equipment_summary() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'equipment.read') then raise exception 'Equipment read permission required' using errcode='42501';end if;
 return jsonb_build_object('total',(select count(*) from public.farm_equipment where farm_id=fid and status<>'Retired'),'operational',(select count(*) from public.farm_equipment where farm_id=fid and status='Operational'),'maintenance',(select count(*) from public.farm_equipment where farm_id=fid and status='Under Maintenance'),'damaged',(select count(*) from public.farm_equipment where farm_id=fid and status='Damaged'),'attention',(select count(*) from public.farm_equipment where farm_id=fid and status in ('Damaged','Under Maintenance') or farm_id=fid and next_maintenance_at<=current_date));
end $$;

create function public.aqua_harvest_summary() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'harvest.read') then raise exception 'Harvest read permission required' using errcode='42501';end if;
 return jsonb_build_object('totalHarvests',(select count(*) from public.harvest_events where farm_id=fid),'fish',(select coalesce(sum(quantity),0) from public.harvest_events where farm_id=fid),'weightKg',(select coalesce(sum(total_weight_kg),0) from public.harvest_events where farm_id=fid),'availableKg',(select coalesce(sum(remaining_weight_kg),0) from public.harvested_stock where farm_id=fid),'trend',(select coalesce(jsonb_agg(jsonb_build_object('date',harvest_day,'weightKg',weight_kg) order by harvest_day),'[]'::jsonb) from (select harvested_at::date harvest_day,sum(total_weight_kg) weight_kg from public.harvest_events where farm_id=fid group by harvested_at::date) h));
end $$;

create function public.get_aqua_harvest_batches() returns table(id uuid,pond_id uuid,batch_number integer,batch_code text,species_id uuid,species_name text,live_quantity integer)
language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'harvest.read') then raise exception 'Harvest read permission required' using errcode='42501';end if;
 return query select b.id,b.pond_id,b.batch_number,b.batch_code,b.species_id,s.common_name,b.live_quantity from public.production_batches b join public.fish_species s on s.id=b.species_id where b.farm_id=fid and b.live_quantity>0 and not b.is_closed order by b.stocked_at desc;
end $$;

create function public.save_aqua_customer(p_id uuid,p_name text,p_phone text,p_email text,p_address text,p_notes text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;cid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'customers.manage') then raise exception 'Customer management permission required' using errcode='42501';end if;
 if nullif(trim(coalesce(p_name,'')),'') is null or char_length(p_name)>160 or nullif(trim(coalesce(p_phone,'')),'') is null or char_length(p_phone)>80 or char_length(coalesce(p_email,''))>254 or char_length(coalesce(p_address,''))>500 or char_length(coalesce(p_notes,''))>2000 then raise exception 'Invalid customer details' using errcode='22023';end if;
 if p_id is null then insert into public.farm_customers(farm_id,name,phone,email,address,notes,created_by) values(fid,trim(p_name),trim(p_phone),nullif(trim(p_email),''),nullif(trim(p_address),''),trim(coalesce(p_notes,'')),auth.uid()) returning id into cid;
 else update public.farm_customers set name=trim(p_name),phone=trim(p_phone),email=nullif(trim(p_email),''),address=nullif(trim(p_address),''),notes=trim(coalesce(p_notes,'')),updated_at=now() where id=p_id and farm_id=fid returning id into cid;if cid is null then raise exception 'Customer not found' using errcode='P0002';end if;end if;
 return cid;
end $$;

revoke all on function public.record_aqua_harvest(uuid,integer,timestamptz,numeric,text,text,uuid),public.set_aqua_equipment(uuid,uuid,text,text,text,text,uuid,text,date,date,text),public.record_aqua_equipment_maintenance(uuid,date,text,text,numeric,date,text,text,numeric,text,uuid),public.record_aqua_sale(date,uuid,numeric,text,jsonb,uuid),public.post_aqua_sale_payment(uuid,date,numeric,text,text,text,uuid),public.reverse_aqua_sale(uuid,text,date),public.aqua_sales_summary(),public.aqua_harvest_summary(),public.aqua_equipment_summary(),public.get_aqua_harvest_batches(),public.save_aqua_customer(uuid,text,text,text,text,text) from public,anon;
grant execute on function public.record_aqua_harvest(uuid,integer,timestamptz,numeric,text,text,uuid),public.set_aqua_equipment(uuid,uuid,text,text,text,text,uuid,text,date,date,text),public.record_aqua_equipment_maintenance(uuid,date,text,text,numeric,date,text,text,numeric,text,uuid),public.record_aqua_sale(date,uuid,numeric,text,jsonb,uuid),public.post_aqua_sale_payment(uuid,date,numeric,text,text,text,uuid),public.reverse_aqua_sale(uuid,text,date),public.aqua_sales_summary(),public.aqua_harvest_summary(),public.aqua_equipment_summary(),public.get_aqua_harvest_batches(),public.save_aqua_customer(uuid,text,text,text,text,text) to authenticated;
commit;
