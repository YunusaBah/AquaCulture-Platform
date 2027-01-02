begin;

-- Mortality and water quality extend the existing pond, cohort, population,
-- and production-cost records. No parallel population or cost ledger is added.
alter table public.mortality_events
 add column if not exists cause_other text,
 add column if not exists observation text,
 add column if not exists observation_other text,
 add column if not exists notes text not null default '',
 add column if not exists idempotency_key uuid;
create unique index if not exists mortality_events_farm_idempotency_idx
 on public.mortality_events(farm_id,idempotency_key) where idempotency_key is not null;

create table public.mortality_event_audit (
 id bigint generated always as identity primary key,
 farm_id uuid not null references public.farms(id) on delete cascade,
 mortality_id uuid not null,
 action text not null check(action in ('CREATED','UPDATED','DELETED')),
 before_state jsonb,
 after_state jsonb,
 actor_user_id uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);
create index mortality_event_audit_farm_idx on public.mortality_event_audit(farm_id,mortality_id,created_at);
alter table public.mortality_event_audit enable row level security;
create policy mortality_event_audit_read on public.mortality_event_audit for select to authenticated
 using(private.has_farm_permission(farm_id,'mortality.read'));
revoke all on public.mortality_event_audit from anon,authenticated;
grant select on public.mortality_event_audit to authenticated;

create table public.water_quality_species_thresholds (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete cascade,
 species_id uuid not null references public.fish_species(id) on delete restrict,
 metric text not null check(metric in ('temperature_c','ph','dissolved_oxygen_mg_l','ammonia_mg_l','nitrite_mg_l','nitrate_mg_l')),
 minimum numeric(14,4), maximum numeric(14,4), version integer not null check(version>0),
 is_current boolean not null default true,
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(),
 check(minimum is not null or maximum is not null),
 check(minimum is null or maximum is null or minimum<=maximum),
 unique(farm_id,species_id,metric,version)
);
create unique index water_quality_thresholds_current_idx
 on public.water_quality_species_thresholds(farm_id,species_id,metric) where is_current;
create index water_quality_thresholds_species_idx
 on public.water_quality_species_thresholds(farm_id,species_id,metric) where is_current;
alter table public.water_quality_species_thresholds enable row level security;
create policy water_quality_species_thresholds_read on public.water_quality_species_thresholds for select to authenticated
 using(private.has_farm_permission(farm_id,'water_quality.read'));
revoke all on public.water_quality_species_thresholds from anon,authenticated;
grant select on public.water_quality_species_thresholds to authenticated;

alter table public.water_quality_readings
 add column if not exists batch_id uuid references public.production_batches(id) on delete restrict,
 add column if not exists species_id uuid references public.fish_species(id) on delete restrict,
 add column if not exists idempotency_key uuid,
 add column if not exists threshold_snapshot jsonb not null default '{}'::jsonb,
 add column if not exists evaluation jsonb not null default '{}'::jsonb;
create unique index if not exists water_quality_readings_farm_idempotency_idx on public.water_quality_readings(farm_id,idempotency_key) where idempotency_key is not null;
create policy water_quality_readings_update on public.water_quality_readings for update to authenticated
 using(private.has_farm_permission(farm_id,'water_quality.write'))
 with check(private.has_farm_permission(farm_id,'water_quality.write') and exists(select 1 from public.ponds p where p.id=water_quality_readings.pond_id and p.farm_id=water_quality_readings.farm_id));
create policy water_quality_readings_delete on public.water_quality_readings for delete to authenticated
 using(private.has_farm_permission(farm_id,'water_quality.write'));
grant update(pond_id,measured_at,temperature_c,ph,dissolved_oxygen_mg_l,ammonia_mg_l,nitrite_mg_l,nitrate_mg_l,observations) on public.water_quality_readings to authenticated;
grant delete on public.water_quality_readings to authenticated;

create table public.water_change_records (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete cascade,
 pond_id uuid not null references public.ponds(id) on delete restrict,
 changed_at timestamptz not null,
 idempotency_key uuid,
 quantity_litres numeric(14,2) not null check(quantity_litres>0),
 percentage_changed numeric(6,2) check(percentage_changed is null or percentage_changed between 0 and 100),
 reason text not null check(reason in ('Poor Water Quality','High Ammonia','Low Dissolved Oxygen','Excessive Waste','Routine Water Change','Other')),
 reason_other text,
 water_source text not null check(water_source in ('Borehole','Tap Water','River/Surface Water','Well','Other')),
 water_source_other text,
 notes text not null default '' check(char_length(notes)<=2000),
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(reason<>'Other' or nullif(trim(reason_other),'') is not null),
 check(water_source<>'Other' or nullif(trim(water_source_other),'') is not null)
);
create unique index water_change_records_farm_idempotency_idx on public.water_change_records(farm_id,idempotency_key) where idempotency_key is not null;
create index water_change_records_farm_pond_date_idx on public.water_change_records(farm_id,pond_id,changed_at desc);
alter table public.water_change_records enable row level security;
create policy water_change_records_read on public.water_change_records for select to authenticated
 using(private.has_farm_permission(farm_id,'water_quality.read'));
create policy water_change_records_insert on public.water_change_records for insert to authenticated
 with check(private.has_farm_permission(farm_id,'water_quality.write') and exists(select 1 from public.ponds p where p.id=water_change_records.pond_id and p.farm_id=water_change_records.farm_id));
create policy water_change_records_update on public.water_change_records for update to authenticated
 using(private.has_farm_permission(farm_id,'water_quality.write'))
 with check(private.has_farm_permission(farm_id,'water_quality.write') and exists(select 1 from public.ponds p where p.id=water_change_records.pond_id and p.farm_id=water_change_records.farm_id));
create policy water_change_records_delete on public.water_change_records for delete to authenticated
 using(private.has_farm_permission(farm_id,'water_quality.write'));
grant select,insert,update,delete on public.water_change_records to authenticated;

create table public.water_quality_audit (
 id bigint generated always as identity primary key,
 farm_id uuid not null references public.farms(id) on delete cascade,
 record_type text not null check(record_type in ('MEASUREMENT','WATER_CHANGE','THRESHOLD')),
 record_id uuid not null, action text not null check(action in ('INSERT','UPDATE','DELETE')),
 before_state jsonb, after_state jsonb,
 actor_user_id uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);
create index water_quality_audit_farm_idx on public.water_quality_audit(farm_id,record_type,record_id,created_at);
alter table public.water_quality_audit enable row level security;
create policy water_quality_audit_read on public.water_quality_audit for select to authenticated
 using(private.has_farm_permission(farm_id,'water_quality.read'));
revoke all on public.water_quality_audit from anon,authenticated;
grant select on public.water_quality_audit to authenticated;

create function private.audit_water_quality_change() returns trigger
language plpgsql security definer set search_path='' as $$
declare farm uuid; record_key uuid; before_row jsonb; after_row jsonb; action_name text; kind text;
begin
 if tg_table_name='water_quality_readings' then kind:='MEASUREMENT';
 elsif tg_table_name='water_change_records' then kind:='WATER_CHANGE';
 else kind:='THRESHOLD'; end if;
 if tg_op='INSERT' then after_row:=to_jsonb(new);farm:=new.farm_id;record_key:=new.id;action_name:='INSERT';
 elsif tg_op='UPDATE' then before_row:=to_jsonb(old);after_row:=to_jsonb(new);farm:=new.farm_id;record_key:=new.id;action_name:='UPDATE';
 else before_row:=to_jsonb(old);farm:=old.farm_id;record_key:=old.id;action_name:='DELETE'; end if;
 insert into public.water_quality_audit(farm_id,record_type,record_id,action,before_state,after_state,actor_user_id)
 values(farm,kind,record_key,action_name,before_row,after_row,auth.uid());
 if tg_op='DELETE' then return old;else return new;end if;
end $$;
revoke all on function private.audit_water_quality_change() from public,anon,authenticated,service_role;
create trigger water_quality_readings_audit_v2 after insert or update or delete on public.water_quality_readings
 for each row execute function private.audit_water_quality_change();
create trigger water_change_records_audit after insert or update or delete on public.water_change_records
 for each row execute function private.audit_water_quality_change();
create trigger water_quality_species_thresholds_audit after insert or update or delete on public.water_quality_species_thresholds
 for each row execute function private.audit_water_quality_change();

create or replace function public.record_aqua_mortality(
 p_pond_id uuid,p_batch_id uuid,p_quantity integer,p_occurred_at timestamptz,
 p_cause text,p_cause_other text,p_observation text,p_observation_other text,p_notes text,p_key uuid
) returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; event_id uuid; batch public.production_batches%rowtype; existing public.mortality_events%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'mortality.write') then raise exception 'Mortality write permission required' using errcode='42501';end if;
 if p_key is null or p_quantity is null or p_quantity<=0 or p_occurred_at is null or p_cause is null or p_observation is null
  or p_cause not in ('Poor Water Quality','Disease','Oxygen Deficiency','Temperature Stress','Handling Stress','Predation','Unknown','Other')
  or (p_cause='Other' and nullif(trim(coalesce(p_cause_other,'')),'') is null)
  or p_observation not in ('Normal','Weak','Abnormal Behaviour','Visible Symptoms','Other')
  or (p_observation='Other' and nullif(trim(coalesce(p_observation_other,'')),'') is null)
  or char_length(coalesce(p_notes,''))>2000 then raise exception 'Invalid mortality details' using errcode='22023';end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found then raise exception 'Pond not found' using errcode='P0002';end if;
 select * into existing from public.mortality_events where farm_id=fid and idempotency_key=p_key;
 if found then return existing.id;end if;
 select * into batch from public.production_batches where id=p_batch_id and farm_id=fid and pond_id=p_pond_id for update;
 if not found or batch.is_closed or batch.live_quantity<=0 then raise exception 'The selected batch is completed or has no live fish' using errcode='23514';end if;
 if p_quantity>batch.live_quantity then raise exception 'Mortality exceeds the selected batch live population' using errcode='23514';end if;
 insert into public.mortality_events(farm_id,pond_id,species_id,batch_id,quantity,occurred_at,suspected_cause,cause_other,observation,observation_other,observations,notes,created_by,idempotency_key)
 values(fid,p_pond_id,batch.species_id,p_batch_id,p_quantity,p_occurred_at,p_cause,nullif(trim(p_cause_other),''),p_observation,nullif(trim(p_observation_other),''),trim(concat_ws(' ',nullif(trim(p_observation),''),nullif(trim(p_observation_other),''))),coalesce(p_notes,''),auth.uid(),p_key) returning id into event_id;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,actor_user_id)
 values(fid,p_pond_id,batch.species_id,'MORTALITY',-p_quantity,event_id,auth.uid());
 insert into public.production_event_allocations(farm_id,event_type,event_id,batch_id,quantity,production_cost,allocation_method)
 values(fid,'MORTALITY',event_id,batch.id,p_quantity,null,'EXPLICIT_BATCH');
 -- Keep the accumulated batch cost intact; the remaining cost is spread over
 -- fewer live fish by the existing production-cost summary calculation.
 update public.production_batches set live_quantity=live_quantity-p_quantity,
  mortality_quantity=mortality_quantity+p_quantity,is_closed=(live_quantity-p_quantity=0) where id=batch.id;
 insert into public.mortality_event_audit(farm_id,mortality_id,action,after_state,actor_user_id)
 values(fid,event_id,'CREATED',to_jsonb((select e from public.mortality_events e where e.id=event_id)),auth.uid());
 return event_id;
end $$;

create function public.update_aqua_mortality(
 p_id uuid,p_quantity integer,p_occurred_at timestamptz,p_cause text,p_cause_other text,
 p_observation text,p_observation_other text,p_notes text
) returns void language plpgsql security definer set search_path='' as $$
declare fid uuid; old_row public.mortality_events%rowtype; batch public.production_batches%rowtype; before_json jsonb; delta integer;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'mortality.write') then raise exception 'Mortality write permission required' using errcode='42501';end if;
 if p_quantity<=0 or p_occurred_at is null or p_cause is null or p_observation is null or p_cause not in ('Poor Water Quality','Disease','Oxygen Deficiency','Temperature Stress','Handling Stress','Predation','Unknown','Other') or (p_cause='Other' and nullif(trim(coalesce(p_cause_other,'')),'') is null) or p_observation not in ('Normal','Weak','Abnormal Behaviour','Visible Symptoms','Other') or (p_observation='Other' and nullif(trim(coalesce(p_observation_other,'')),'') is null) or char_length(coalesce(p_notes,''))>2000 then raise exception 'Invalid mortality details' using errcode='22023';end if;
 select * into old_row from public.mortality_events where id=p_id and farm_id=fid for update;
 if not found or old_row.batch_id is null then raise exception 'Editable mortality record not found' using errcode='P0002';end if;
 perform 1 from public.ponds where id=old_row.pond_id and farm_id=fid for update;
 select * into batch from public.production_batches where id=old_row.batch_id and farm_id=fid for update;
 if not found or batch.is_closed then raise exception 'Completed batch mortality history is read-only' using errcode='23514';end if;
 if exists(select 1 from public.production_event_allocations where farm_id=fid and event_type='MORTALITY' and event_id=p_id and batch_id<>batch.id) then raise exception 'Multi-batch mortality history is read-only' using errcode='23514';end if;
 if batch.live_quantity+old_row.quantity<p_quantity then raise exception 'Mortality exceeds the selected batch live population' using errcode='23514';end if;
 before_json:=to_jsonb(old_row);delta:=old_row.quantity-p_quantity;
 update public.production_batches set live_quantity=live_quantity+delta,mortality_quantity=mortality_quantity-delta,is_closed=(live_quantity+delta=0) where id=batch.id;
 update public.operational_population_movements set quantity_delta=-p_quantity where movement_type='MORTALITY' and source_id=p_id and farm_id=fid;
 delete from public.production_cost_ledger where farm_id=fid and batch_id=batch.id and entry_type='MORTALITY_LOSS' and source_type='mortality_events' and source_id=p_id;
 update public.production_batches set remaining_cost=remaining_cost+coalesce((select sum(production_cost) from public.production_event_allocations where farm_id=fid and event_type='MORTALITY' and event_id=p_id),0) where id=batch.id;
 update public.production_event_allocations set quantity=p_quantity,production_cost=null where farm_id=fid and event_type='MORTALITY' and event_id=p_id and batch_id=batch.id;
 update public.mortality_events set quantity=p_quantity,occurred_at=p_occurred_at,suspected_cause=p_cause,cause_other=nullif(trim(p_cause_other),''),observation=p_observation,observation_other=nullif(trim(p_observation_other),''),observations=trim(concat_ws(' ',nullif(trim(p_observation),''),nullif(trim(p_observation_other),''))),notes=coalesce(p_notes,''),updated_at=now() where id=p_id;
 insert into public.mortality_event_audit(farm_id,mortality_id,action,before_state,after_state,actor_user_id) values(fid,p_id,'UPDATED',before_json,to_jsonb((select e from public.mortality_events e where e.id=p_id)),auth.uid());
end $$;

create function public.delete_aqua_mortality(p_id uuid) returns void language plpgsql security definer set search_path='' as $$
declare fid uuid; old_row public.mortality_events%rowtype; batch public.production_batches%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'mortality.write') then raise exception 'Mortality write permission required' using errcode='42501';end if;
 select * into old_row from public.mortality_events where id=p_id and farm_id=fid for update;
 if not found or old_row.batch_id is null then raise exception 'Editable mortality record not found' using errcode='P0002';end if;
 perform 1 from public.ponds where id=old_row.pond_id and farm_id=fid for update;
 select * into batch from public.production_batches where id=old_row.batch_id and farm_id=fid for update;
 if not found or batch.is_closed then raise exception 'Completed batch mortality history is read-only' using errcode='23514';end if;
 if exists(select 1 from public.production_event_allocations where farm_id=fid and event_type='MORTALITY' and event_id=p_id and batch_id<>batch.id) then raise exception 'Multi-batch mortality history is read-only' using errcode='23514';end if;
 update public.production_batches set live_quantity=live_quantity+old_row.quantity,mortality_quantity=mortality_quantity-old_row.quantity,is_closed=false,
  remaining_cost=remaining_cost+coalesce((select sum(production_cost) from public.production_event_allocations where farm_id=fid and event_type='MORTALITY' and event_id=p_id),0) where id=batch.id;
 insert into public.mortality_event_audit(farm_id,mortality_id,action,before_state,actor_user_id) values(fid,p_id,'DELETED',to_jsonb(old_row),auth.uid());
 delete from public.production_cost_ledger where farm_id=fid and batch_id=batch.id and entry_type='MORTALITY_LOSS' and source_type='mortality_events' and source_id=p_id;
 delete from public.production_event_allocations where farm_id=fid and event_type='MORTALITY' and event_id=p_id;
 delete from public.operational_population_movements where farm_id=fid and movement_type='MORTALITY' and source_id=p_id;
 delete from public.mortality_events where id=p_id and farm_id=fid;
end $$;

create function public.set_water_quality_species_threshold(p_species_id uuid,p_metric text,p_minimum numeric,p_maximum numeric)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; new_id uuid; next_version integer;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'water_quality.manage') then raise exception 'Water-quality management permission required' using errcode='42501';end if;
 if not exists(select 1 from public.fish_species where id=p_species_id and farm_id=fid) or p_metric not in ('temperature_c','ph','dissolved_oxygen_mg_l','ammonia_mg_l','nitrite_mg_l','nitrate_mg_l') or (p_minimum is null and p_maximum is null) or (p_minimum is not null and p_maximum is not null and p_minimum>p_maximum) then raise exception 'Invalid species threshold' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_species_id::text||p_metric,0));
 select coalesce(max(version),0)+1 into next_version from public.water_quality_species_thresholds where farm_id=fid and species_id=p_species_id and metric=p_metric;
 update public.water_quality_species_thresholds set is_current=false where farm_id=fid and species_id=p_species_id and metric=p_metric and is_current;
 insert into public.water_quality_species_thresholds(farm_id,species_id,metric,minimum,maximum,version,created_by)
 values(fid,p_species_id,p_metric,p_minimum,p_maximum,next_version,auth.uid()) returning id into new_id;
 return new_id;
end $$;

create function public.remove_water_quality_species_threshold(p_species_id uuid,p_metric text) returns void language plpgsql security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'water_quality.manage') then raise exception 'Water-quality management permission required' using errcode='42501';end if;
 update public.water_quality_species_thresholds set is_current=false where farm_id=fid and species_id=p_species_id and metric=p_metric and is_current;
end $$;

create function public.record_aqua_water_quality(p_pond_id uuid,p_measured_at timestamptz,p_values jsonb,p_notes text,p_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;rid uuid;active_batch public.production_batches%rowtype;existing public.water_quality_readings%rowtype;metric text;value_num numeric;limits record;snapshot jsonb:='{}'::jsonb;evaluations jsonb:='{}'::jsonb;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'water_quality.write') then raise exception 'Water-quality write permission required' using errcode='42501';end if;
 if p_values is null or jsonb_typeof(p_values)<>'object' or p_values='{}'::jsonb or p_measured_at is null or p_key is null or char_length(coalesce(p_notes,''))>2000 then raise exception 'Enter one or more water measurements' using errcode='22023';end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;if not found then raise exception 'Pond not found' using errcode='P0002';end if;
 select * into existing from public.water_quality_readings where farm_id=fid and idempotency_key=p_key;if found then return existing.id;end if;
 select * into active_batch from public.production_batches where farm_id=fid and pond_id=p_pond_id and live_quantity>0 and not is_closed order by stocked_at desc,batch_number desc limit 1;
 foreach metric in array array['temperature_c','ph','dissolved_oxygen_mg_l','ammonia_mg_l','nitrite_mg_l','nitrate_mg_l'] loop
  if p_values ? metric then
   if jsonb_typeof(p_values->metric)<>'number' then raise exception 'Measurement values must be numeric' using errcode='22023';end if;
   value_num:=(p_values->>metric)::numeric;
   if value_num<0 or (metric='ph' and value_num>14) or (metric='temperature_c' and value_num>60) then raise exception 'Water measurement is outside valid input bounds' using errcode='22023';end if;
   if active_batch.id is null then snapshot:=snapshot||jsonb_build_object(metric,jsonb_build_object('status','Threshold Not Configured'));evaluations:=evaluations||jsonb_build_object(metric,jsonb_build_object('status','Threshold Not Configured'));continue;end if;
   select minimum,maximum,version into limits from public.water_quality_species_thresholds where farm_id=fid and species_id=active_batch.species_id and water_quality_species_thresholds.metric=record_aqua_water_quality.metric and is_current;
   if not found then snapshot:=snapshot||jsonb_build_object(metric,jsonb_build_object('status','Threshold Not Configured'));evaluations:=evaluations||jsonb_build_object(metric,jsonb_build_object('status','Threshold Not Configured'));
   else
    snapshot:=snapshot||jsonb_build_object(metric,jsonb_build_object('minimum',limits.minimum,'maximum',limits.maximum,'version',limits.version));
    evaluations:=evaluations||jsonb_build_object(metric,jsonb_build_object('status',case when limits.minimum is not null and value_num<limits.minimum or limits.maximum is not null and value_num>limits.maximum then 'Attention' else 'Normal' end,'version',limits.version));
   end if;
  end if;
 end loop;
 if (select count(*) from jsonb_object_keys(p_values))<>(select count(*) from jsonb_object_keys(p_values) as keys(parameter) where parameter in ('temperature_c','ph','dissolved_oxygen_mg_l','ammonia_mg_l','nitrite_mg_l','nitrate_mg_l')) then raise exception 'Unsupported water-quality parameter' using errcode='22023';end if;
 insert into public.water_quality_readings(farm_id,pond_id,batch_id,species_id,measured_at,temperature_c,ph,dissolved_oxygen_mg_l,ammonia_mg_l,nitrite_mg_l,nitrate_mg_l,observations,threshold_snapshot,evaluation,idempotency_key,created_by)
 values(fid,p_pond_id,active_batch.id,active_batch.species_id,p_measured_at,nullif(p_values->>'temperature_c','')::numeric,nullif(p_values->>'ph','')::numeric,nullif(p_values->>'dissolved_oxygen_mg_l','')::numeric,nullif(p_values->>'ammonia_mg_l','')::numeric,nullif(p_values->>'nitrite_mg_l','')::numeric,nullif(p_values->>'nitrate_mg_l','')::numeric,coalesce(p_notes,''),snapshot,evaluations,p_key,auth.uid()) returning id into rid;
 return rid;
end $$;

create function public.update_aqua_water_quality(p_id uuid,p_measured_at timestamptz,p_values jsonb,p_notes text)
returns void language plpgsql security definer set search_path='' as $$
declare fid uuid; old_row public.water_quality_readings%rowtype; metric text; value_num numeric; saved jsonb; ranges jsonb; evaluations jsonb:='{}'::jsonb;minimum_value numeric;maximum_value numeric;threshold_version integer;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'water_quality.write') then raise exception 'Water-quality write permission required' using errcode='42501';end if;
 if p_values is null or jsonb_typeof(p_values)<>'object' or p_values='{}'::jsonb or p_measured_at is null or char_length(coalesce(p_notes,''))>2000 or (select count(*) from jsonb_object_keys(p_values))>6 or exists(select 1 from jsonb_object_keys(p_values) as keys(parameter) where parameter not in ('temperature_c','ph','dissolved_oxygen_mg_l','ammonia_mg_l','nitrite_mg_l','nitrate_mg_l')) then raise exception 'Invalid water-quality measurements' using errcode='22023';end if;
 select * into old_row from public.water_quality_readings where id=p_id and farm_id=fid for update;
 if not found then raise exception 'Measurement not found' using errcode='P0002';end if;
 perform 1 from public.ponds where id=old_row.pond_id and farm_id=fid for update;
 foreach metric in array array['temperature_c','ph','dissolved_oxygen_mg_l','ammonia_mg_l','nitrite_mg_l','nitrate_mg_l'] loop
  if p_values ? metric then
   if jsonb_typeof(p_values->metric)<>'number' then raise exception 'Measurement values must be numeric' using errcode='22023';end if;
   value_num:=(p_values->>metric)::numeric;
   if value_num<0 or (metric='ph' and value_num>14) or (metric='temperature_c' and value_num>60) then raise exception 'Water measurement is outside valid input bounds' using errcode='22023';end if;
   ranges:=old_row.threshold_snapshot->metric;minimum_value:=nullif(ranges->>'minimum','')::numeric;maximum_value:=nullif(ranges->>'maximum','')::numeric;threshold_version:=nullif(ranges->>'version','')::integer;
   if coalesce(ranges->>'status','')='Threshold Not Configured' or ranges is null then evaluations:=evaluations||jsonb_build_object(metric,jsonb_build_object('status','Threshold Not Configured'));
   else evaluations:=evaluations||jsonb_build_object(metric,jsonb_build_object('status',case when minimum_value is not null and value_num<minimum_value or maximum_value is not null and value_num>maximum_value then 'Attention' else 'Normal' end,'version',threshold_version));end if;
  end if;
 end loop;
 update public.water_quality_readings set measured_at=p_measured_at,temperature_c=nullif(p_values->>'temperature_c','')::numeric,ph=nullif(p_values->>'ph','')::numeric,dissolved_oxygen_mg_l=nullif(p_values->>'dissolved_oxygen_mg_l','')::numeric,ammonia_mg_l=nullif(p_values->>'ammonia_mg_l','')::numeric,nitrite_mg_l=nullif(p_values->>'nitrite_mg_l','')::numeric,nitrate_mg_l=nullif(p_values->>'nitrate_mg_l','')::numeric,observations=coalesce(p_notes,''),evaluation=evaluations,updated_at=now() where id=p_id and farm_id=fid;
end $$;

create function public.get_aqua_mortality_summary()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid; total_dead bigint; today_dead bigint; month_dead bigint; total_stocked bigint;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'mortality.read') then raise exception 'Mortality read permission required' using errcode='42501';end if;
 select coalesce(sum(quantity),0) into total_dead from public.mortality_events where farm_id=fid;
 select coalesce(sum(quantity),0) into today_dead from public.mortality_events where farm_id=fid and occurred_at::date=current_date;
 select coalesce(sum(quantity),0) into month_dead from public.mortality_events where farm_id=fid and date_trunc('month',occurred_at)=date_trunc('month',current_date);
 select coalesce(sum(initial_quantity),0) into total_stocked from public.production_batches where farm_id=fid;
 return jsonb_build_object('totalMortalities',total_dead,'today',today_dead,'thisMonth',month_dead,'rate',case when total_stocked>0 then round(100::numeric*total_dead/total_stocked,2) else null end,'totalStocked',total_stocked,
  'byDay',(select coalesce(jsonb_agg(jsonb_build_object('date',mortality_day,'quantity',quantity) order by mortality_day),'[]'::jsonb) from (select occurred_at::date mortality_day,sum(quantity) quantity from public.mortality_events where farm_id=fid group by occurred_at::date) daily),
  'byCause',(select coalesce(jsonb_agg(jsonb_build_object('cause',cause,'quantity',quantity) order by quantity desc),'[]'::jsonb) from (select coalesce(nullif(suspected_cause,''),'Unknown') cause,sum(quantity) quantity from public.mortality_events where farm_id=fid group by 1) causes),
  'byPond',(select coalesce(jsonb_agg(jsonb_build_object('pondId',pond_id,'pond',pond_name,'quantity',quantity) order by quantity desc),'[]'::jsonb) from (select e.pond_id,p.name pond_name,sum(e.quantity) quantity from public.mortality_events e join public.ponds p on p.id=e.pond_id where e.farm_id=fid group by e.pond_id,p.name) ponds),
  'byBatch',(select coalesce(jsonb_agg(jsonb_build_object('batchId',batch_id,'batch',batch_number,'quantity',quantity,'initialQuantity',initial_quantity,'percentage',round(100::numeric*quantity/nullif(initial_quantity,0),2)) order by batch_number),'[]'::jsonb) from (select b.id batch_id,b.batch_number,b.initial_quantity,coalesce(sum(e.quantity),0) quantity from public.production_batches b left join public.mortality_events e on e.batch_id=b.id and e.farm_id=fid where b.farm_id=fid group by b.id,b.batch_number,b.initial_quantity) batches));
end $$;

create function public.get_aqua_water_quality_summary()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'water_quality.read') then raise exception 'Water-quality read permission required' using errcode='42501';end if;
 return jsonb_build_object('totalRecords',(select count(*) from public.water_quality_readings where farm_id=fid),'pondsMonitored',(select count(distinct pond_id) from public.water_quality_readings where farm_id=fid),'latestPh',(select ph from public.water_quality_readings where farm_id=fid and ph is not null order by measured_at desc limit 1),'waterChanges',(select count(*) from public.water_change_records where farm_id=fid),'attentionRequired',(select count(*) from public.water_quality_readings where farm_id=fid and evaluation::text like '%"Attention"%'));
end $$;

revoke all on function public.record_aqua_mortality(uuid,uuid,integer,timestamptz,text,text,text,text,text,uuid),public.update_aqua_mortality(uuid,integer,timestamptz,text,text,text,text,text),public.delete_aqua_mortality(uuid),public.set_water_quality_species_threshold(uuid,text,numeric,numeric),public.remove_water_quality_species_threshold(uuid,text),public.record_aqua_water_quality(uuid,timestamptz,jsonb,text,uuid),public.update_aqua_water_quality(uuid,timestamptz,jsonb,text),public.get_aqua_mortality_summary(),public.get_aqua_water_quality_summary() from public,anon;
grant execute on function public.record_aqua_mortality(uuid,uuid,integer,timestamptz,text,text,text,text,text,uuid),public.update_aqua_mortality(uuid,integer,timestamptz,text,text,text,text,text),public.delete_aqua_mortality(uuid),public.set_water_quality_species_threshold(uuid,text,numeric,numeric),public.remove_water_quality_species_threshold(uuid,text),public.record_aqua_water_quality(uuid,timestamptz,jsonb,text,uuid),public.update_aqua_water_quality(uuid,timestamptz,jsonb,text),public.get_aqua_mortality_summary(),public.get_aqua_water_quality_summary() to authenticated;
commit;
