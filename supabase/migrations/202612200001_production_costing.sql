-- Batch-level aquaculture production costing with FIFO feed lots.
begin;

create table public.production_batches (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 stocking_event_id uuid not null unique references public.stocking_events(id) on delete restrict,
 pond_id uuid not null references public.ponds(id) on delete restrict, species_id uuid not null references public.fish_species(id) on delete restrict,
 initial_quantity integer not null check(initial_quantity>0), initial_fingerling_cost numeric(14,2) not null check(initial_fingerling_cost>=0),
 stocked_at timestamptz not null, live_quantity integer not null check(live_quantity>=0), remaining_cost numeric(14,2) not null check(remaining_cost>=0),
 is_closed boolean not null default false, created_at timestamptz not null default now()
);
create index production_batches_farm_pond_idx on public.production_batches(farm_id,pond_id,stocked_at);

create table public.feed_purchase_lots (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 feed_name text not null check(char_length(trim(feed_name)) between 1 and 120), feed_type text not null,
 brand text, formulation text, package_size numeric(14,3) not null check(package_size>0), package_unit text not null check(package_unit in ('kg','g','lb','litre')),
 package_count numeric(14,3) not null check(package_count>0), quantity_purchased numeric(14,3) not null check(quantity_purchased>0),
 quantity_remaining numeric(14,3) not null check(quantity_remaining>=0 and quantity_remaining<=quantity_purchased),
 normalized_unit text not null check(normalized_unit in ('kg','g','lb','litre')),
 package_price numeric(14,2) not null check(package_price>=0), total_amount numeric(14,2) not null check(total_amount>=0),
 unit_cost numeric(18,6) not null check(unit_cost>=0), purchased_at timestamptz not null, supplier text, lot_number text,
 created_by uuid references auth.users(id) on delete set null, created_at timestamptz not null default now()
);
create index feed_purchase_lots_fifo_idx on public.feed_purchase_lots(farm_id,feed_name,purchased_at,id) where quantity_remaining>0;

create table public.production_cost_ledger (
 id uuid primary key default gen_random_uuid(), farm_id uuid not null references public.farms(id) on delete cascade,
 batch_id uuid not null references public.production_batches(id) on delete restrict,
 entry_type text not null check(entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','MORTALITY_LOSS','HARVEST_COST','ADJUSTMENT')),
 amount numeric(14,2) not null check(amount>=0), quantity numeric(14,3), source_type text not null, source_id uuid not null,
 description text not null default '', actor_user_id uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), unique(batch_id,entry_type,source_type,source_id)
);
create index production_cost_ledger_batch_idx on public.production_cost_ledger(batch_id,created_at);

create table public.feed_consumption_lots (
 feeding_event_id uuid not null references public.feeding_events(id) on delete restrict,
 lot_id uuid not null references public.feed_purchase_lots(id) on delete restrict,
 quantity numeric(14,3) not null check(quantity>0), cost numeric(14,2) not null check(cost>=0),
 primary key(feeding_event_id,lot_id)
);
create table public.feed_cost_allocations (
 id uuid primary key default gen_random_uuid(), feeding_event_id uuid not null references public.feeding_events(id) on delete restrict,
 batch_id uuid not null references public.production_batches(id) on delete restrict,
 amount numeric(14,2) not null check(amount>=0), unique(feeding_event_id,batch_id)
);

-- Existing stocking records become auditable production batches, including historical records.
create function private.seed_production_batch() returns trigger language plpgsql security definer set search_path='' as $$
declare bid uuid; begin
 insert into public.production_batches(farm_id,stocking_event_id,pond_id,species_id,initial_quantity,initial_fingerling_cost,stocked_at,live_quantity,remaining_cost)
 values(new.farm_id,new.id,new.pond_id,new.species_id,new.quantity,new.purchase_cost,new.stocked_at,new.quantity,new.purchase_cost) returning id into bid;
 insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description)
 values(new.farm_id,bid,'FINGERLING',new.purchase_cost,new.quantity,'stocking_events',new.id,'Initial stocking purchase cost');
 return new;
end $$;
create trigger stocking_create_production_batch after insert on public.stocking_events for each row execute function private.seed_production_batch();
insert into public.production_batches(farm_id,stocking_event_id,pond_id,species_id,initial_quantity,initial_fingerling_cost,stocked_at,live_quantity,remaining_cost)
 select s.farm_id,s.id,s.pond_id,s.species_id,s.quantity,s.purchase_cost,s.stocked_at,
 greatest(0,s.quantity+coalesce(m.delta,0)),s.purchase_cost
 from public.stocking_events s left join lateral (select sum(quantity_delta) delta from public.operational_population_movements where source_id=s.id) m on true
 on conflict(stocking_event_id) do nothing;
insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description)
 select b.farm_id,b.id,'FINGERLING',b.initial_fingerling_cost,b.initial_quantity,'stocking_events',b.stocking_event_id,'Initial stocking purchase cost'
 from public.production_batches b on conflict do nothing;

create function public.receive_feed_lot(p_feed_name text,p_feed_type text,p_brand text,p_formulation text,p_package_size numeric,p_package_unit text,p_package_count numeric,p_package_price numeric,p_purchased_at timestamptz,p_supplier text,p_lot_number text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; lid uuid; norm text; qty numeric; factor numeric;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'inventory.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_package_unit not in ('kg','g','lb','litre') or p_package_size<=0 or p_package_count<=0 or p_package_price<0 then raise exception 'Invalid package details' using errcode='22023'; end if;
 norm:=case when p_package_unit in ('kg','g','lb') then 'kg' else 'litre' end;
 factor:=case p_package_unit when 'g' then 0.001 when 'lb' then 0.45359237 else 1 end;
 qty:=p_package_size*p_package_count*factor;
 insert into public.feed_purchase_lots(farm_id,feed_name,feed_type,brand,formulation,package_size,package_unit,package_count,quantity_purchased,quantity_remaining,normalized_unit,package_price,total_amount,unit_cost,purchased_at,supplier,lot_number,created_by)
 values(fid,trim(p_feed_name),p_feed_type,p_brand,p_formulation,p_package_size,p_package_unit,p_package_count,qty,qty,norm,p_package_price,p_package_price*p_package_count,(p_package_price/p_package_size)/factor,p_purchased_at,p_supplier,p_lot_number,auth.uid()) returning id into lid;
 return lid;
end $$;

alter table public.production_batches enable row level security;
alter table public.feed_purchase_lots enable row level security;
alter table public.production_cost_ledger enable row level security;
alter table public.feed_consumption_lots enable row level security;
alter table public.feed_cost_allocations enable row level security;
create policy production_batches_read on public.production_batches for select to authenticated using(private.has_farm_permission(farm_id,'reports.read'));
create policy feed_purchase_lots_read on public.feed_purchase_lots for select to authenticated using(private.has_farm_permission(farm_id,'feeding.read'));
create policy production_cost_ledger_read on public.production_cost_ledger for select to authenticated using(private.has_farm_permission(farm_id,'reports.read'));
create policy feed_consumption_lots_read on public.feed_consumption_lots for select to authenticated using(exists(select 1 from public.feeding_events e where e.id=feeding_event_id and private.has_farm_permission(e.farm_id,'feeding.read')));
create policy feed_cost_allocations_read on public.feed_cost_allocations for select to authenticated using(exists(select 1 from public.production_batches b where b.id=batch_id and private.has_farm_permission(b.farm_id,'reports.read')));
revoke all on public.production_batches,public.feed_purchase_lots,public.production_cost_ledger,public.feed_consumption_lots,public.feed_cost_allocations from anon,authenticated;
grant select on public.production_batches,public.feed_purchase_lots,public.production_cost_ledger,public.feed_consumption_lots,public.feed_cost_allocations to authenticated;
grant execute on function public.receive_feed_lot(text,text,text,text,numeric,text,numeric,numeric,timestamptz,text,text) to authenticated;

create view public.production_batch_cost_summary with (security_invoker=true) as
 select b.id batch_id,b.farm_id,b.pond_id,b.species_id,b.stocking_event_id,b.initial_quantity,b.live_quantity,
 coalesce(sum(l.amount) filter(where l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT')),0) total_cost_added,
 coalesce(sum(l.amount) filter(where l.entry_type='MORTALITY_LOSS'),0) mortality_loss,
 coalesce(sum(l.amount) filter(where l.entry_type='HARVEST_COST'),0) harvested_cost,
 b.remaining_cost,case when b.live_quantity>0 then b.remaining_cost/b.live_quantity end average_cost_per_live_fish,b.is_closed
 from public.production_batches b left join public.production_cost_ledger l on l.batch_id=b.id group by b.id;
grant select on public.production_batch_cost_summary to authenticated;
commit;
