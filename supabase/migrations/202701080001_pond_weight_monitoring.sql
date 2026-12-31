-- Stable pond/batch identifiers and traceable fish weight observations.
-- Additive only: existing ponds, stocking events, batches and farm records stay intact.
begin;

alter table public.ponds
  add column if not exists pond_code text,
  add column if not exists established_on date;
update public.ponds set established_on=created_at::date where established_on is null;
alter table public.ponds alter column established_on set default current_date;
alter table public.ponds alter column established_on set not null;
with numbered as (
  select id, farm_id, established_on,
    left(coalesce(nullif(regexp_replace(upper(name),'[^A-Z0-9]+','-','g'),''),'POND'),8) slug,
    row_number() over(partition by farm_id order by created_at,id) n
  from public.ponds where pond_code is null
)
update public.ponds p set pond_code='P-'||numbered.slug||'-'||to_char(numbered.established_on,'YYMMDD')||'-'||lpad(numbered.n::text,greatest(2,length(numbered.n::text)),'0')
from numbered where p.id=numbered.id;
alter table public.ponds alter column pond_code set not null;
alter table public.ponds add constraint ponds_code_shape check(pond_code ~ '^P-[A-Z0-9-]{1,8}-[0-9]{6}-[0-9]{2,8}$');
create unique index if not exists ponds_farm_code_uidx on public.ponds(farm_id,pond_code);

alter table public.production_batches
  add column if not exists batch_code text,
  add column if not exists initial_average_weight_g numeric(12,3) check(initial_average_weight_g is null or initial_average_weight_g>0),
  add column if not exists target_harvest_weight_g numeric(12,3) check(target_harvest_weight_g is null or target_harvest_weight_g>0);
update public.production_batches b
set initial_average_weight_g=s.initial_average_weight_g
from public.stocking_events s where s.id=b.stocking_event_id and b.initial_average_weight_g is null;
with numbered as (
  select id,row_number() over(partition by farm_id order by stocked_at,created_at,id) n
  from public.production_batches where batch_code is null
)
update public.production_batches b set batch_code='B'||lpad(numbered.n::text,7,'0')
from numbered where numbered.id=b.id;
alter table public.production_batches alter column batch_code set not null;
alter table public.production_batches add constraint production_batches_code_shape check(batch_code ~ '^B[0-9]{7}$');
create unique index if not exists production_batches_farm_code_uidx on public.production_batches(farm_id,batch_code);

create table public.batch_weight_observations (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references public.farms(id) on delete cascade,
  batch_id uuid not null references public.production_batches(id) on delete restrict,
  measured_at timestamptz not null,
  method text not null check(method in ('INITIAL','TOTAL_SAMPLE','INDIVIDUAL')),
  sample_count integer not null check(sample_count>0),
  combined_weight_g numeric(14,3) not null check(combined_weight_g>0),
  average_weight_g numeric(12,3) not null check(average_weight_g>0),
  observation text not null default 'NORMAL' check(observation in ('NORMAL','LOW','HIGH','STRESSED','OTHER')),
  notes text not null default '' check(char_length(notes)<=2000),
  recorded_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  unique(batch_id,measured_at,id)
);
create index batch_weight_observations_farm_date_idx on public.batch_weight_observations(farm_id,measured_at desc);
create index batch_weight_observations_batch_date_idx on public.batch_weight_observations(batch_id,measured_at,id);

create table public.batch_weight_samples (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references public.farms(id) on delete cascade,
  observation_id uuid not null references public.batch_weight_observations(id) on delete restrict,
  sample_number integer not null check(sample_number>0),
  weight_g numeric(12,3) not null check(weight_g>0),
  unique(observation_id,sample_number)
);
create index batch_weight_samples_observation_idx on public.batch_weight_samples(observation_id,sample_number);

-- Carry verified original stocking weights into the monitoring history without
-- replacing or changing their source stocking events.
insert into public.batch_weight_observations(farm_id,batch_id,measured_at,method,sample_count,combined_weight_g,average_weight_g,observation,notes)
select b.farm_id,b.id,b.stocked_at,'INITIAL',1,b.initial_average_weight_g,b.initial_average_weight_g,'NORMAL','Initial stocking weight'
from public.production_batches b where b.initial_average_weight_g is not null
 and not exists(select 1 from public.batch_weight_observations w where w.batch_id=b.id and w.method='INITIAL');

alter table public.batch_weight_observations enable row level security;
alter table public.batch_weight_samples enable row level security;
create policy batch_weight_observations_read on public.batch_weight_observations for select to authenticated
  using(private.has_farm_permission(farm_id,'reports.read'));
create policy batch_weight_samples_read on public.batch_weight_samples for select to authenticated
  using(private.has_farm_permission(farm_id,'reports.read'));
create policy ponds_manager_write on public.ponds for all to authenticated
  using(private.has_farm_permission(farm_id,'ponds.manage'))
  with check(private.has_farm_permission(farm_id,'ponds.manage'));
revoke all on public.batch_weight_observations,public.batch_weight_samples from anon,authenticated;
grant select on public.batch_weight_observations,public.batch_weight_samples to authenticated;
grant all on public.batch_weight_observations,public.batch_weight_samples to service_role;

create or replace function private.assign_pond_code()
returns trigger language plpgsql security definer set search_path='' as $$
declare slug text; base_code text; suffix integer:=1;
begin
  if tg_op='UPDATE' then
    if new.pond_code is distinct from old.pond_code then raise exception 'Pond ID cannot be changed' using errcode='23514'; end if;
    return new;
  end if;
  if new.established_on is null then new.established_on:=current_date; end if;
  slug:=left(coalesce(nullif(regexp_replace(upper(new.name),'[^A-Z0-9]+','-','g'),''),'POND'),8);
  base_code:='P-'||slug||'-'||to_char(new.established_on,'YYMMDD');
  loop
    if suffix>99999999 then raise exception 'Pond ID sequence is full for this name and date' using errcode='22023'; end if;
    new.pond_code:=base_code||'-'||lpad(suffix::text,greatest(2,length(suffix::text)),'0');
    exit when not exists(select 1 from public.ponds p where p.farm_id=new.farm_id and p.pond_code=new.pond_code);
    suffix:=suffix+1;
  end loop;
  return new;
end $$;
revoke all on function private.assign_pond_code() from public,anon,authenticated,service_role;
create trigger ponds_assign_code before insert or update of pond_code on public.ponds
  for each row execute function private.assign_pond_code();

create or replace function private.assign_batch_code()
returns trigger language plpgsql security definer set search_path='' as $$
declare next_number bigint;
begin
  if new.batch_code is not null then raise exception 'Batch ID is generated by the database' using errcode='23514'; end if;
  perform 1 from public.farms where id=new.farm_id for update;
  select coalesce(max(substring(batch_code from 2)::bigint),0)+1 into next_number
    from public.production_batches where farm_id=new.farm_id;
  if next_number>9999999 then raise exception 'Farm batch ID sequence is full' using errcode='22023'; end if;
  new.batch_code:='B'||lpad(next_number::text,7,'0');
  return new;
end $$;
revoke all on function private.assign_batch_code() from public,anon,authenticated,service_role;
create trigger production_batches_assign_code before insert on public.production_batches
  for each row execute function private.assign_batch_code();

create function private.guard_production_batch_pond()
returns trigger language plpgsql security definer set search_path='' as $$
declare pond_capacity numeric; current_population bigint;
begin
  select capacity into pond_capacity from public.ponds where id=new.pond_id and farm_id=new.farm_id for update;
  if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
  if new.stocking_event_id is not null and exists(select 1 from public.production_batches b where b.farm_id=new.farm_id and b.pond_id=new.pond_id and not b.is_closed) then
    raise exception 'Complete and close the current batch before stocking this pond again' using errcode='23514';
  end if;
  select coalesce(sum(b.live_quantity),0) into current_population from public.production_batches b
    where b.farm_id=new.farm_id and b.pond_id=new.pond_id and not b.is_closed;
  if pond_capacity is not null and current_population+new.live_quantity>pond_capacity then
    raise exception 'Production batch would exceed pond capacity' using errcode='23514';
  end if;
  return new;
end $$;
revoke all on function private.guard_production_batch_pond() from public,anon,authenticated,service_role;
create trigger production_batches_pond_capacity_guard before insert on public.production_batches
  for each row execute function private.guard_production_batch_pond();

create or replace function private.enforce_pond_capacity()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.capacity is not null and exists(
    select 1 from public.production_batches b
    where b.farm_id=new.farm_id and b.pond_id=new.id and not b.is_closed
    group by b.pond_id having coalesce(sum(b.live_quantity),0)>new.capacity
  ) then raise exception 'Pond capacity cannot be below its current fish population' using errcode='23514'; end if;
  return new;
end $$;
revoke all on function private.enforce_pond_capacity() from public,anon,authenticated,service_role;
create trigger ponds_capacity_guard before update of capacity on public.ponds
  for each row execute function private.enforce_pond_capacity();

create function public.record_pond_stocking(
  p_pond_id uuid,p_fish_name text,p_quantity integer,p_stocked_at timestamptz,
  p_cost_per_fish numeric,p_initial_weight_g numeric,p_target_weight_g numeric
) returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; sid uuid; existing_active boolean; event_id uuid; bid uuid; p public.ponds%rowtype; current_count bigint;
begin
  select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
   where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
  if fid is null or not private.has_farm_permission(fid,'stocking.write') then raise exception 'Not authorized' using errcode='42501'; end if;
  if p_fish_name is null or char_length(trim(p_fish_name)) not between 1 and 100
    or p_quantity is null or p_quantity<=0 or p_quantity>100000000 or p_stocked_at is null or p_stocked_at>now()
    or p_cost_per_fish is null or p_cost_per_fish<0 or p_cost_per_fish>1000000000 or p_quantity*p_cost_per_fish>999999999999.99
    or p_initial_weight_g is null or p_initial_weight_g<=0 or p_initial_weight_g>10000000
    or p_target_weight_g is null or p_target_weight_g<=p_initial_weight_g or p_target_weight_g>10000000 then
    raise exception 'Invalid pond stocking details' using errcode='22023';
  end if;
  select * into p from public.ponds where id=p_pond_id and farm_id=fid for update;
  if not found or p.status<>'ACTIVE' then raise exception 'Pond is not available for stocking' using errcode='P0002'; end if;
  if exists(select 1 from public.production_batches b where b.farm_id=fid and b.pond_id=p_pond_id and not b.is_closed) then
    raise exception 'Complete and close the current batch before stocking this pond again' using errcode='23514';
  end if;
  select coalesce(sum(b.live_quantity),0) into current_count from public.production_batches b
    where b.farm_id=fid and b.pond_id=p_pond_id and not b.is_closed;
  if p.capacity is not null and current_count+p_quantity>p.capacity then raise exception 'Stocking would exceed pond capacity' using errcode='23514'; end if;
  -- Serialize fish-name creation inside this single farm to respect its existing unique constraint.
  perform 1 from public.farms where id=fid for update;
  select id,is_active into sid,existing_active from public.fish_species where farm_id=fid and lower(common_name)=lower(trim(p_fish_name));
  if sid is null then
    insert into public.fish_species(farm_id,common_name,created_by) values(fid,trim(p_fish_name),auth.uid()) returning id into sid;
  elsif not existing_active then
    raise exception 'The selected fish name is inactive' using errcode='23514';
  end if;
  event_id:=public.record_stocking(p_pond_id,sid,p_quantity,p_stocked_at,p_initial_weight_g,null,p_quantity*p_cost_per_fish);
  select id into bid from public.production_batches where stocking_event_id=event_id and farm_id=fid;
  if bid is null then raise exception 'The production batch could not be created' using errcode='23514'; end if;
  update public.production_batches set initial_average_weight_g=p_initial_weight_g,target_harvest_weight_g=p_target_weight_g where id=bid;
  insert into public.batch_weight_observations(farm_id,batch_id,measured_at,method,sample_count,combined_weight_g,average_weight_g,observation,notes,recorded_by)
    values(fid,bid,p_stocked_at,'INITIAL',1,p_initial_weight_g,p_initial_weight_g,'NORMAL','Initial stocking weight',auth.uid());
  insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
    values(fid,auth.uid(),'POND_BATCH_STOCKED','production_batch',bid,jsonb_build_object('pond_id',p_pond_id,'quantity',p_quantity,'fish_name',trim(p_fish_name)));
  return bid;
end $$;
revoke all on function public.record_pond_stocking(uuid,text,integer,timestamptz,numeric,numeric,numeric) from public,anon;
grant execute on function public.record_pond_stocking(uuid,text,integer,timestamptz,numeric,numeric,numeric) to authenticated;

create function public.record_batch_weight_observation(
 p_batch_id uuid,p_measured_at timestamptz,p_method text,p_sample_count integer,
 p_combined_weight_g numeric,p_individual_weights jsonb,p_observation text,p_notes text
) returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; batch public.production_batches%rowtype; obs_id uuid; avg_weight numeric(12,3); sample_count integer; item jsonb; idx integer:=0;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'stocking.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 select * into batch from public.production_batches where id=p_batch_id and farm_id=fid for update;
 if not found or batch.is_closed or batch.live_quantity<=0 then raise exception 'Active batch not found' using errcode='P0002'; end if;
 if p_measured_at is null or p_measured_at<batch.stocked_at or p_measured_at>now()
   or p_observation not in ('NORMAL','LOW','HIGH','STRESSED','OTHER') or char_length(coalesce(p_notes,''))>2000 then
   raise exception 'Invalid weight observation details' using errcode='22023';
 end if;
 if p_method='TOTAL_SAMPLE' then
   if p_sample_count is null or p_sample_count<=0 or p_sample_count>10000 or p_sample_count>batch.live_quantity or p_combined_weight_g is null or p_combined_weight_g<=0 or p_combined_weight_g>1000000000
      or coalesce(jsonb_array_length(p_individual_weights),0)<>0 then raise exception 'Invalid total sample weight' using errcode='22023'; end if;
   sample_count:=p_sample_count; avg_weight:=round(p_combined_weight_g/sample_count,3);
 elsif p_method='INDIVIDUAL' then
   if p_individual_weights is null or jsonb_typeof(p_individual_weights)<>'array' or jsonb_array_length(p_individual_weights)=0
      or jsonb_array_length(p_individual_weights)>10000
      or jsonb_array_length(p_individual_weights)>batch.live_quantity then raise exception 'Enter valid individual fish weights' using errcode='22023'; end if;
   sample_count:=jsonb_array_length(p_individual_weights);
   if p_sample_count is null or p_sample_count<>sample_count then raise exception 'Sample count must match individual weight entries' using errcode='22023'; end if;
   if exists(select 1 from jsonb_array_elements_text(p_individual_weights) as x(value) where x.value::numeric<=0 or x.value::numeric>10000000) then raise exception 'Fish weights must be between zero and 10,000,000 grams' using errcode='22023'; end if;
   select round(avg(x.value::numeric),3),sum(x.value::numeric) into avg_weight,p_combined_weight_g from jsonb_array_elements_text(p_individual_weights) as x(value);
 else raise exception 'Invalid weighing method' using errcode='22023';
 end if;
 insert into public.batch_weight_observations(farm_id,batch_id,measured_at,method,sample_count,combined_weight_g,average_weight_g,observation,notes,recorded_by)
   values(fid,batch.id,p_measured_at,p_method,sample_count,p_combined_weight_g,avg_weight,p_observation,coalesce(p_notes,''),auth.uid()) returning id into obs_id;
 if p_method='INDIVIDUAL' then
   for item in select value from jsonb_array_elements(p_individual_weights) loop
     idx:=idx+1; insert into public.batch_weight_samples(farm_id,observation_id,sample_number,weight_g)
      values(fid,obs_id,idx,(item#>>'{}')::numeric);
   end loop;
 end if;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
   values(fid,auth.uid(),'BATCH_WEIGHT_RECORDED','batch_weight_observation',obs_id,jsonb_build_object('batch_id',batch.id,'sample_count',sample_count,'average_weight_g',avg_weight));
 return obs_id;
end $$;
revoke all on function public.record_batch_weight_observation(uuid,timestamptz,text,integer,numeric,jsonb,text,text) from public,anon;
grant execute on function public.record_batch_weight_observation(uuid,timestamptz,text,integer,numeric,jsonb,text,text) to authenticated;

create function public.get_pond_management_overview()
returns table(pond_id uuid,pond_code text,pond_name text,pond_type text,area_m2 numeric,water_source text,notes text,capacity numeric,current_fish bigint,available_capacity numeric,active_batches bigint,status text,established_on date,created_at timestamptz,fish_names jsonb)
language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_permission(fid,'reports.read') or private.has_farm_permission(fid,'ponds.manage')) then raise exception 'Not authorized' using errcode='42501'; end if;
 return query select p.id,p.pond_code,p.name,p.pond_type,p.area_m2,p.water_source,p.notes,p.capacity,coalesce(sum(b.live_quantity) filter(where not b.is_closed),0)::bigint,
   case when p.capacity is null then null else p.capacity-coalesce(sum(b.live_quantity) filter(where not b.is_closed),0) end,
   count(b.id) filter(where not b.is_closed)::bigint,
   case when coalesce(sum(b.live_quantity) filter(where not b.is_closed),0)>0 then 'ACTIVE' else 'EMPTY' end,
   p.established_on,p.created_at,
   (select coalesce(jsonb_agg(distinct s.common_name),'[]'::jsonb) from public.production_batches pb join public.fish_species s on s.id=pb.species_id and s.farm_id=pb.farm_id where pb.farm_id=p.farm_id and pb.pond_id=p.id)
  from public.ponds p left join public.production_batches b on b.farm_id=p.farm_id and b.pond_id=p.id
  where p.farm_id=fid group by p.id order by p.created_at desc;
end $$;
revoke all on function public.get_pond_management_overview() from public,anon;
grant execute on function public.get_pond_management_overview() to authenticated;

create function public.get_pond_batch_details(p_pond_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid; result jsonb;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_permission(fid,'reports.read') or private.has_farm_permission(fid,'ponds.manage')) then raise exception 'Not authorized' using errcode='42501'; end if;
 if not exists(select 1 from public.ponds where id=p_pond_id and farm_id=fid) then raise exception 'Pond not found' using errcode='P0002'; end if;
 select jsonb_build_object(
  'pond',jsonb_build_object('id',p.id,'pond_code',p.pond_code,'name',p.name,'capacity',p.capacity,'established_on',p.established_on,'current_fish',coalesce(sum(b.live_quantity) filter(where not b.is_closed),0),'available_capacity',case when p.capacity is null then null else p.capacity-coalesce(sum(b.live_quantity) filter(where not b.is_closed),0) end,'status',case when coalesce(sum(b.live_quantity) filter(where not b.is_closed),0)>0 then 'ACTIVE' else 'EMPTY' end),
  'batches',coalesce(jsonb_agg(jsonb_build_object('id',b.id,'batch_code',b.batch_code,'batch_number',b.batch_number,'fish_name',s.common_name,'pond_id',b.pond_id,'stocked_at',b.stocked_at,'closed_at',b.closed_at,'initial_quantity',b.initial_quantity,'live_quantity',b.live_quantity,'harvested_quantity',b.harvested_quantity,'mortality_quantity',b.mortality_quantity,'initial_average_weight_g',b.initial_average_weight_g,'target_harvest_weight_g',b.target_harvest_weight_g,'initial_fingerling_cost',b.initial_fingerling_cost,'cost_per_fish',case when b.initial_quantity>0 then b.initial_fingerling_cost/b.initial_quantity end,'is_closed',b.is_closed,'latest_weight',(select jsonb_build_object('measured_at',w.measured_at,'average_weight_g',w.average_weight_g) from public.batch_weight_observations w where w.batch_id=b.id order by w.measured_at desc,w.created_at desc limit 1)) order by b.stocked_at desc) filter(where b.id is not null),'[]'::jsonb)
 ) into result from public.ponds p left join public.production_batches b on b.pond_id=p.id and b.farm_id=fid left join public.fish_species s on s.id=b.species_id and s.farm_id=fid where p.id=p_pond_id and p.farm_id=fid group by p.id;
 return result;
end $$;
revoke all on function public.get_pond_batch_details(uuid) from public,anon;
grant execute on function public.get_pond_batch_details(uuid) to authenticated;

create function public.get_farm_weight_records(p_pond_id uuid default null,p_batch_id uuid default null,p_from timestamptz default null,p_to timestamptz default null,p_limit integer default 500,p_offset integer default 0)
returns table(observation_id uuid,pond_id uuid,pond_name text,batch_id uuid,batch_code text,batch_number bigint,fish_name text,stocked_at timestamptz,initial_weight_g numeric,target_weight_g numeric,batch_live_quantity integer,batch_is_closed boolean,measured_at timestamptz,method text,sample_count integer,combined_weight_g numeric,average_weight_g numeric,observation text,notes text,individual_weights jsonb)
language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'reports.read') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_pond_id is not null and not exists(select 1 from public.ponds where id=p_pond_id and farm_id=fid) then raise exception 'Pond not found' using errcode='P0002'; end if;
 if p_batch_id is not null and not exists(select 1 from public.production_batches where id=p_batch_id and farm_id=fid) then raise exception 'Batch not found' using errcode='P0002'; end if;
 if p_limit is null or p_limit<1 or p_limit>500 or p_offset is null or p_offset<0 or p_offset>10000 then raise exception 'Invalid weight record page' using errcode='22023'; end if;
 return query select w.id,b.pond_id,p.name,b.id,b.batch_code,b.batch_number,s.common_name,b.stocked_at,b.initial_average_weight_g,b.target_harvest_weight_g,b.live_quantity,b.is_closed,
   w.measured_at,w.method,w.sample_count,w.combined_weight_g,w.average_weight_g,w.observation,w.notes,
   coalesce((select jsonb_agg(x.weight_g order by x.sample_number) from public.batch_weight_samples x where x.observation_id=w.id),'[]'::jsonb)
  from public.batch_weight_observations w join public.production_batches b on b.id=w.batch_id and b.farm_id=w.farm_id
  join public.ponds p on p.id=b.pond_id and p.farm_id=b.farm_id join public.fish_species s on s.id=b.species_id and s.farm_id=b.farm_id
  where w.farm_id=fid and (p_pond_id is null or b.pond_id=p_pond_id) and (p_batch_id is null or b.id=p_batch_id)
   and (p_from is null or w.measured_at>=p_from) and (p_to is null or w.measured_at<=p_to)
  order by w.measured_at desc,w.created_at desc,w.id desc limit p_limit offset p_offset;
end $$;
revoke all on function public.get_farm_weight_records(uuid,uuid,timestamptz,timestamptz,integer,integer) from public,anon;
grant execute on function public.get_farm_weight_records(uuid,uuid,timestamptz,timestamptz,integer,integer) to authenticated;

create function public.get_farm_active_weight_batches(p_pond_id uuid default null,p_batch_id uuid default null)
returns table(batch_id uuid,pond_id uuid,pond_name text,batch_code text,batch_number bigint,fish_name text,stocked_at timestamptz,initial_weight_g numeric,target_weight_g numeric,live_quantity integer,is_closed boolean)
language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'reports.read') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_pond_id is not null and not exists(select 1 from public.ponds where id=p_pond_id and farm_id=fid) then raise exception 'Pond not found' using errcode='P0002'; end if;
 if p_batch_id is not null and not exists(select 1 from public.production_batches where id=p_batch_id and farm_id=fid) then raise exception 'Batch not found' using errcode='P0002'; end if;
 return query select b.id,b.pond_id,p.name,b.batch_code,b.batch_number,s.common_name,b.stocked_at,b.initial_average_weight_g,b.target_harvest_weight_g,b.live_quantity,b.is_closed
  from public.production_batches b join public.ponds p on p.id=b.pond_id and p.farm_id=b.farm_id join public.fish_species s on s.id=b.species_id and s.farm_id=b.farm_id
  where b.farm_id=fid and not b.is_closed and b.live_quantity>0 and (p_pond_id is null or b.pond_id=p_pond_id) and (p_batch_id is null or b.id=p_batch_id)
  order by b.stocked_at desc;
end $$;
revoke all on function public.get_farm_active_weight_batches(uuid,uuid) from public,anon;
grant execute on function public.get_farm_active_weight_batches(uuid,uuid) to authenticated;

commit;
