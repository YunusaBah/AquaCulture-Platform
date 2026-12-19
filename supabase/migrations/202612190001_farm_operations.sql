-- Farm operations: tenant-scoped operational history, population ledger and feed inventory.
-- Apply only after reviewing in an isolated/local Supabase database. Do not edit deployed migrations.
begin;

create table public.fish_species (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 common_name text not null check(char_length(trim(common_name)) between 1 and 100),
 scientific_name text check(scientific_name is null or char_length(scientific_name)<=160),
 description text not null default '' check(char_length(description)<=2000), farming_notes text not null default '' check(char_length(farming_notes)<=4000),
 is_active boolean not null default true, created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(), unique(farm_id,common_name)
);
create table public.feed_inventory (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 feed_type text not null check(char_length(trim(feed_type)) between 1 and 120), unit text not null check(unit in ('kg','g','lb','bag','litre')),
 quantity numeric(14,3) not null default 0 check(quantity>=0), unit_cost numeric(14,2) not null default 0 check(unit_cost>=0),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(), unique(farm_id,feed_type,unit)
);
create table public.operational_population_movements (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 pond_id uuid not null references public.ponds(id) on delete restrict, species_id uuid not null references public.fish_species(id) on delete restrict,
 movement_type text not null check(movement_type in ('STOCKING','MORTALITY','HARVEST','ADJUSTMENT')),
 quantity_delta integer not null check(quantity_delta<>0), source_id uuid not null, note text not null default '',
 actor_user_id uuid references auth.users(id) on delete set null, created_at timestamptz not null default now(),
 unique(movement_type,source_id)
);
create table public.stocking_events (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 pond_id uuid not null references public.ponds(id) on delete restrict, species_id uuid not null references public.fish_species(id) on delete restrict,
 quantity integer not null check(quantity>0), stocked_at timestamptz not null, initial_average_weight_g numeric(12,3) check(initial_average_weight_g is null or initial_average_weight_g>0),
 supplier text check(supplier is null or char_length(supplier)<=160), purchase_cost numeric(14,2) not null default 0 check(purchase_cost>=0),
 created_by uuid references auth.users(id) on delete set null, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table public.feeding_events (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 pond_id uuid not null references public.ponds(id) on delete restrict, feed_type text not null check(char_length(trim(feed_type)) between 1 and 120),
 quantity numeric(14,3) not null check(quantity>0), unit text not null check(unit in ('kg','g','lb','bag','litre')),
 fed_at timestamptz not null, cost numeric(14,2) not null default 0 check(cost>=0), observations text not null default '' check(char_length(observations)<=2000),
 inventory_id uuid references public.feed_inventory(id) on delete restrict, created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table public.water_quality_thresholds (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 metric text not null check(metric in ('ph','temperature_c','dissolved_oxygen_mg_l','ammonia_mg_l','nitrite_mg_l','nitrate_mg_l','conductivity_us_cm','salinity_ppt','turbidity_ntu','water_level_cm')),
 min_value numeric(14,4), max_value numeric(14,4), updated_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 check(min_value is not null or max_value is not null), check(min_value is null or max_value is null or min_value<=max_value), unique(farm_id,metric)
);
create table public.water_quality_readings (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 pond_id uuid not null references public.ponds(id) on delete restrict, measured_at timestamptz not null,
 ph numeric(8,3) check(ph between 0 and 14), temperature_c numeric(8,3) check(temperature_c between -5 and 60),
 dissolved_oxygen_mg_l numeric(10,3) check(dissolved_oxygen_mg_l between 0 and 100), ammonia_mg_l numeric(10,4) check(ammonia_mg_l>=0),
 nitrite_mg_l numeric(10,4) check(nitrite_mg_l>=0), nitrate_mg_l numeric(10,4) check(nitrate_mg_l>=0), conductivity_us_cm numeric(14,3) check(conductivity_us_cm>=0),
 salinity_ppt numeric(10,3) check(salinity_ppt>=0), turbidity_ntu numeric(10,3) check(turbidity_ntu>=0), water_level_cm numeric(10,3) check(water_level_cm>=0),
 observations text not null default '' check(char_length(observations)<=2000), created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 check(num_nonnulls(ph,temperature_c,dissolved_oxygen_mg_l,ammonia_mg_l,nitrite_mg_l,nitrate_mg_l,conductivity_us_cm,salinity_ppt,turbidity_ntu,water_level_cm)>0)
);
create table public.mortality_events (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 pond_id uuid not null references public.ponds(id) on delete restrict, species_id uuid not null references public.fish_species(id) on delete restrict,
 quantity integer not null check(quantity>0), occurred_at timestamptz not null, suspected_cause text not null default '' check(char_length(suspected_cause)<=500),
 observations text not null default '' check(char_length(observations)<=2000), created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table public.harvest_events (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 pond_id uuid not null references public.ponds(id) on delete restrict, species_id uuid not null references public.fish_species(id) on delete restrict,
 quantity integer not null check(quantity>0), harvested_at timestamptz not null, notes text not null default '', created_by uuid references auth.users(id) on delete set null, created_at timestamptz not null default now()
);
create table public.population_adjustments (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 pond_id uuid not null references public.ponds(id) on delete restrict, species_id uuid not null references public.fish_species(id) on delete restrict,
 quantity_delta integer not null check(quantity_delta<>0), reason text not null check(char_length(trim(reason)) between 3 and 500), created_by uuid references auth.users(id) on delete set null, created_at timestamptz not null default now()
);

create index fish_species_farm_active_idx on public.fish_species(farm_id,is_active,common_name);
create index feed_inventory_farm_idx on public.feed_inventory(farm_id,feed_type);
create index stocking_farm_pond_date_idx on public.stocking_events(farm_id,pond_id,stocked_at desc);
create index feeding_farm_pond_date_idx on public.feeding_events(farm_id,pond_id,fed_at desc);
create index water_readings_farm_pond_date_idx on public.water_quality_readings(farm_id,pond_id,measured_at desc);
create index mortality_farm_pond_date_idx on public.mortality_events(farm_id,pond_id,occurred_at desc);
create index population_farm_pond_species_idx on public.operational_population_movements(farm_id,pond_id,species_id,created_at);
create index harvest_farm_pond_date_idx on public.harvest_events(farm_id,pond_id,harvested_at desc);

create function private.touch_updated_at()
returns trigger language plpgsql set search_path='' as $$ begin new.updated_at:=now(); return new; end $$;
revoke all on function private.touch_updated_at() from public,anon,authenticated,service_role;
do $$ declare t text; begin
 foreach t in array array['fish_species','feed_inventory','stocking_events','feeding_events','water_quality_thresholds','water_quality_readings','mortality_events'] loop
  execute format('create trigger %I before update on public.%I for each row execute function private.touch_updated_at()',t||'_touch_updated_at',t);
 end loop;
end $$;

create function private.has_farm_permission(target_farm_id uuid, permission_key text)
returns boolean language sql stable security definer set search_path=''
as $$ select auth.uid() is not null and exists(
 select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.farm_id=target_farm_id and m.user_id=auth.uid() and m.is_active and f.status='ACTIVE'
 and (m.role='OWNER' or coalesce((m.permissions->>permission_key)::boolean,false)
   or (permission_key='operations.write' and (coalesce((m.permissions->>'species.write')::boolean,false) or coalesce((m.permissions->>'stocking.write')::boolean,false) or coalesce((m.permissions->>'feeding.write')::boolean,false) or coalesce((m.permissions->>'inventory.write')::boolean,false) or coalesce((m.permissions->>'mortality.write')::boolean,false) or coalesce((m.permissions->>'water_quality.write')::boolean,false) or coalesce((m.permissions->>'harvest.write')::boolean,false)))
   or (permission_key='operations.manage' and (coalesce((m.permissions->>'species.write')::boolean,false) or coalesce((m.permissions->>'inventory.write')::boolean,false) or coalesce((m.permissions->>'water_quality.manage')::boolean,false)))
   or (permission_key like '%.read' and coalesce((m.permissions->>'reports.read')::boolean,false))
)) $$;
revoke all on function private.has_farm_permission(uuid,text) from public,anon;
grant execute on function private.has_farm_permission(uuid,text) to authenticated;
create policy audit_logs_operations_read on public.audit_logs for select to authenticated
 using (private.has_farm_permission(farm_id,'reports.read'));

create function private.audit_farm_operation()
returns trigger language plpgsql security definer set search_path='' as $$
declare payload jsonb; farm uuid; entity text; actor uuid; action_name text;
begin
 payload:=to_jsonb(new); farm:=(payload->>'farm_id')::uuid; entity:=(payload->>'id');
 actor:=coalesce((payload->>'created_by')::uuid,(payload->>'updated_by')::uuid,auth.uid());
 action_name:=upper(tg_table_name)||case when tg_op='INSERT' then '_CREATED' else '_UPDATED' end;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(farm,actor,action_name,tg_table_name,entity,payload-'farm_id'-'created_by'-'updated_by');
 return new;
end $$;
revoke all on function private.audit_farm_operation() from public,anon,authenticated,service_role;
do $$ declare t text; begin
 foreach t in array array['fish_species','feed_inventory','stocking_events','feeding_events','water_quality_thresholds','water_quality_readings','mortality_events','harvest_events','population_adjustments'] loop
  execute format('create trigger %I after insert or update on public.%I for each row execute function private.audit_farm_operation()',t||'_audit',t);
 end loop;
end $$;

do $$ declare t text; read_permission text; begin
 foreach t in array array['fish_species','feed_inventory','operational_population_movements','stocking_events','feeding_events','water_quality_thresholds','water_quality_readings','mortality_events','harvest_events','population_adjustments'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all privileges on public.%I from anon,authenticated',t);
  read_permission:=case t when 'fish_species' then 'species.read' when 'feed_inventory' then 'feeding.read' when 'operational_population_movements' then 'population.read' when 'stocking_events' then 'stocking.read' when 'feeding_events' then 'feeding.read' when 'water_quality_thresholds' then 'water_quality.read' when 'water_quality_readings' then 'water_quality.read' when 'mortality_events' then 'mortality.read' when 'harvest_events' then 'harvest.read' else 'population.read' end;
  execute format('create policy %I on public.%I for select to authenticated using (private.has_farm_permission(farm_id,%L))',t||'_member_read',t,read_permission);
  if t in ('fish_species','water_quality_readings') then
   execute format('create policy %I on public.%I for insert to authenticated with check (private.has_farm_permission(farm_id,''operations.write''))',t||'_permitted_insert',t);
   execute format('grant select,insert on public.%I to authenticated',t);
  elsif t='water_quality_thresholds' then
   execute format('create policy %I on public.%I for insert to authenticated with check (private.has_farm_permission(farm_id,''operations.manage''))',t||'_permitted_insert',t);
   execute format('create policy %I on public.%I for update to authenticated using (private.has_farm_permission(farm_id,''operations.manage'')) with check (private.has_farm_permission(farm_id,''operations.manage''))',t||'_permitted_update',t);
   execute format('grant select,insert,update on public.%I to authenticated',t);
  else
   execute format('grant select on public.%I to authenticated',t);
  end if;
 end loop;
end $$;

-- All fish movement RPCs lock the pond row before calculating balance; this serializes concurrent changes.
create function public.record_stocking(p_pond_id uuid,p_species_id uuid,p_quantity integer,p_stocked_at timestamptz,p_weight numeric,p_supplier text,p_cost numeric)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'stocking.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
 if not exists(select 1 from public.fish_species where id=p_species_id and farm_id=fid and is_active) then raise exception 'Species not found' using errcode='P0002'; end if;
 if p_quantity<=0 or p_cost<0 or (p_weight is not null and p_weight<=0) then raise exception 'Invalid stocking values' using errcode='22023'; end if;
 insert into public.stocking_events(farm_id,pond_id,species_id,quantity,stocked_at,initial_average_weight_g,supplier,purchase_cost,created_by)
 values(fid,p_pond_id,p_species_id,p_quantity,p_stocked_at,p_weight,p_supplier,p_cost,auth.uid()) returning id into eid;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,actor_user_id) values(fid,p_pond_id,p_species_id,'STOCKING',p_quantity,eid,auth.uid());
 return eid;
end $$;
create function public.record_mortality(p_pond_id uuid,p_species_id uuid,p_quantity integer,p_occurred_at timestamptz,p_cause text,p_observations text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; balance bigint;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'mortality.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found or not exists(select 1 from public.fish_species where id=p_species_id and farm_id=fid) then raise exception 'Pond or species not found' using errcode='P0002'; end if;
 select coalesce(sum(quantity_delta),0) into balance from public.operational_population_movements where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id;
 if p_quantity<=0 or p_quantity>balance then raise exception 'Mortality exceeds available population' using errcode='23514'; end if;
 insert into public.mortality_events(farm_id,pond_id,species_id,quantity,occurred_at,suspected_cause,observations,created_by) values(fid,p_pond_id,p_species_id,p_quantity,p_occurred_at,p_cause,p_observations,auth.uid()) returning id into eid;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,actor_user_id) values(fid,p_pond_id,p_species_id,'MORTALITY',-p_quantity,eid,auth.uid());
 return eid;
end $$;
create function public.record_harvest(p_pond_id uuid,p_species_id uuid,p_quantity integer,p_harvested_at timestamptz,p_notes text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; balance bigint;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'harvest.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found or not exists(select 1 from public.fish_species where id=p_species_id and farm_id=fid) then raise exception 'Pond or species not found' using errcode='P0002'; end if;
 select coalesce(sum(quantity_delta),0) into balance from public.operational_population_movements where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id;
 if p_quantity<=0 or p_quantity>balance then raise exception 'Harvest exceeds available population' using errcode='23514'; end if;
 insert into public.harvest_events(farm_id,pond_id,species_id,quantity,harvested_at,notes,created_by) values(fid,p_pond_id,p_species_id,p_quantity,p_harvested_at,p_notes,auth.uid()) returning id into eid;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,actor_user_id) values(fid,p_pond_id,p_species_id,'HARVEST',-p_quantity,eid,auth.uid());
 return eid;
end $$;
create function public.record_feeding(p_pond_id uuid,p_feed_type text,p_quantity numeric,p_unit text,p_fed_at timestamptz,p_cost numeric,p_observations text,p_inventory_id uuid default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; inv public.feed_inventory%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'feeding.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_quantity<=0 or p_cost<0 then raise exception 'Invalid feeding values' using errcode='22023'; end if;
 if not exists(select 1 from public.ponds where id=p_pond_id and farm_id=fid) then raise exception 'Pond not found' using errcode='P0002'; end if;
 if p_inventory_id is not null then
  select * into inv from public.feed_inventory where id=p_inventory_id and farm_id=fid for update;
  if not found then raise exception 'Inventory item not found' using errcode='P0002'; end if;
  if inv.unit<>p_unit or inv.feed_type<>p_feed_type or inv.quantity<p_quantity then raise exception 'Insufficient inventory or unit mismatch' using errcode='23514'; end if;
  update public.feed_inventory set quantity=quantity-p_quantity,updated_at=now() where id=p_inventory_id;
 end if;
 insert into public.feeding_events(farm_id,pond_id,feed_type,quantity,unit,fed_at,cost,observations,inventory_id,created_by) values(fid,p_pond_id,p_feed_type,p_quantity,p_unit,p_fed_at,p_cost,p_observations,p_inventory_id,auth.uid()) returning id into eid;
 return eid;
end $$;
create function public.record_population_adjustment(p_pond_id uuid,p_species_id uuid,p_delta integer,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; aid uuid; balance bigint;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'population.manage') then raise exception 'Not authorized' using errcode='42501'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found or not exists(select 1 from public.fish_species where id=p_species_id and farm_id=fid) then raise exception 'Pond or species not found' using errcode='P0002'; end if;
 select coalesce(sum(quantity_delta),0) into balance from public.operational_population_movements where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id;
 if p_delta=0 or balance+p_delta<0 or char_length(trim(p_reason))<3 then raise exception 'Invalid population adjustment' using errcode='23514'; end if;
 insert into public.population_adjustments(farm_id,pond_id,species_id,quantity_delta,reason,created_by) values(fid,p_pond_id,p_species_id,p_delta,p_reason,auth.uid()) returning id into aid;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,note,actor_user_id) values(fid,p_pond_id,p_species_id,'ADJUSTMENT',p_delta,aid,p_reason,auth.uid());
 return aid;
end $$;
create function public.receive_feed_inventory(p_feed_type text,p_unit text,p_quantity numeric,p_unit_cost numeric)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; iid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'inventory.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_quantity<=0 or p_unit_cost<0 or p_unit not in ('kg','g','lb','bag','litre') then raise exception 'Invalid inventory receipt' using errcode='22023'; end if;
 insert into public.feed_inventory(farm_id,feed_type,unit,quantity,unit_cost) values(fid,trim(p_feed_type),p_unit,p_quantity,p_unit_cost)
 on conflict(farm_id,feed_type,unit) do update set quantity=public.feed_inventory.quantity+excluded.quantity,unit_cost=excluded.unit_cost,updated_at=now()
 returning id into iid;
 return iid;
end $$;
create function public.get_farm_population()
returns table(pond_id uuid,pond_name text,species_id uuid,species_name text,population bigint)
language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select fm.farm_id into fid from public.farm_memberships fm join public.farms f on f.id=fm.farm_id where fm.user_id=auth.uid() and fm.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'population.read') then raise exception 'Not authorized' using errcode='42501'; end if;
 return query select m.pond_id,p.name,m.species_id,s.common_name,sum(m.quantity_delta)::bigint
 from public.operational_population_movements m
 join public.ponds p on p.id=m.pond_id and p.farm_id=m.farm_id
 join public.fish_species s on s.id=m.species_id and s.farm_id=m.farm_id
 where m.farm_id=fid group by m.pond_id,p.name,m.species_id,s.common_name;
end;
$$;
revoke all on function public.record_stocking(uuid,uuid,integer,timestamptz,numeric,text,numeric) from public,anon;
revoke all on function public.record_mortality(uuid,uuid,integer,timestamptz,text,text) from public,anon;
revoke all on function public.record_harvest(uuid,uuid,integer,timestamptz,text) from public,anon;
revoke all on function public.record_feeding(uuid,text,numeric,text,timestamptz,numeric,text,uuid) from public,anon;
revoke all on function public.record_population_adjustment(uuid,uuid,integer,text) from public,anon;
revoke all on function public.receive_feed_inventory(text,text,numeric,numeric) from public,anon;
revoke all on function public.get_farm_population() from public,anon;
grant execute on function public.record_stocking(uuid,uuid,integer,timestamptz,numeric,text,numeric), public.record_mortality(uuid,uuid,integer,timestamptz,text,text), public.record_harvest(uuid,uuid,integer,timestamptz,text), public.record_feeding(uuid,text,numeric,text,timestamptz,numeric,text,uuid), public.record_population_adjustment(uuid,uuid,integer,text), public.receive_feed_inventory(text,text,numeric,numeric), public.get_farm_population() to authenticated;
commit;
