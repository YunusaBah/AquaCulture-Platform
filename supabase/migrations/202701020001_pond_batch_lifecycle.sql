-- Pond lifecycle controls and a stable pond-scoped batch sequence.
begin;

alter table public.production_batches
  add column if not exists batch_number bigint,
  add column if not exists closed_at timestamptz,
  add column if not exists closed_by uuid references auth.users(id) on delete set null;

with numbered as (
  select id, row_number() over (partition by pond_id order by stocked_at, created_at, id) as n
  from public.production_batches
)
update public.production_batches b set batch_number = numbered.n
from numbered where numbered.id = b.id and b.batch_number is null;

create unique index if not exists production_batches_pond_number_uidx
  on public.production_batches(pond_id, batch_number);

create or replace view public.production_batch_cost_summary with (security_invoker=true) as
 select b.id batch_id,b.farm_id,b.pond_id,b.species_id,b.stocking_event_id,b.initial_quantity,b.live_quantity,
 coalesce(sum(l.amount) filter(where l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT','TRANSFER_IN')),0) total_cost_added,
 coalesce(sum(l.amount) filter(where l.entry_type='MORTALITY_LOSS'),0) mortality_loss,
 coalesce(sum(l.amount) filter(where l.entry_type='HARVEST_COST'),0) harvested_cost,
 b.remaining_cost,case when b.cost_complete and b.live_quantity>0 then b.remaining_cost/b.live_quantity end average_cost_per_live_fish,b.is_closed,
 b.cost_complete,b.feed_quantity_kg,b.feed_quantity_litre,b.mortality_quantity,b.harvested_quantity,
 coalesce(sum(l.amount) filter(where l.entry_type='FEED'),0) feed_cost,
 coalesce(sum(l.amount) filter(where l.entry_type='DIRECT_EXPENSE'),0) direct_expenses,
 coalesce(sum(l.amount) filter(where l.entry_type='TRANSFER_OUT'),0) transfer_out_cost,
 b.batch_number,b.closed_at
 from public.production_batches b left join public.production_cost_ledger l on l.batch_id=b.id group by b.id;
grant select on public.production_batch_cost_summary to authenticated;

create or replace function private.assign_pond_batch_number()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from public.ponds where id = new.pond_id and farm_id = new.farm_id for update;
  if not found then raise exception 'Pond not found' using errcode = 'P0002'; end if;
  if new.batch_number is null then
    select coalesce(max(batch_number), 0) + 1 into new.batch_number
    from public.production_batches where pond_id = new.pond_id;
  end if;
  return new;
end $$;
revoke all on function private.assign_pond_batch_number() from public, anon, authenticated, service_role;
create trigger production_batches_number_before_insert
  before insert on public.production_batches for each row execute function private.assign_pond_batch_number();

-- Existing harvest, mortality and transfer RPCs may set is_closed when the
-- live count reaches zero. Only the explicit close RPC may persist that state.
create or replace function private.require_explicit_batch_close()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.live_quantity > 0 then
    new.is_closed := false;
    new.closed_at := null;
    new.closed_by := null;
  elsif new.is_closed and current_setting('app.explicit_batch_close', true) is distinct from 'on' then
    new.is_closed := false;
    new.closed_at := null;
    new.closed_by := null;
  end if;
  return new;
end $$;
revoke all on function private.require_explicit_batch_close() from public, anon, authenticated, service_role;
create trigger production_batches_explicit_close_guard
  before update of live_quantity, is_closed on public.production_batches
  for each row execute function private.require_explicit_batch_close();

create function public.close_production_batch(p_batch_id uuid, p_confirm boolean)
returns uuid language plpgsql security definer set search_path = '' as $$
declare fid uuid; batch public.production_batches%rowtype;
begin
  select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
  if fid is null or not private.has_farm_permission(fid,'stocking.write') then
    raise exception 'Not authorized' using errcode='42501';
  end if;
  if p_confirm is distinct from true then raise exception 'Explicit close confirmation is required' using errcode='22023'; end if;
  select * into batch from public.production_batches where id=p_batch_id and farm_id=fid for update;
  if not found then raise exception 'Production batch not found' using errcode='P0002'; end if;
  if batch.live_quantity <> 0 then raise exception 'A batch can close only when remaining fish is zero' using errcode='23514'; end if;
  if batch.is_closed then raise exception 'Production batch is already closed' using errcode='23505'; end if;
  perform set_config('app.explicit_batch_close','on',true);
  update public.production_batches set is_closed=true,closed_at=now(),closed_by=auth.uid() where id=p_batch_id;
  insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
  values(fid,auth.uid(),'PRODUCTION_BATCH_CLOSED','production_batches',p_batch_id,
    jsonb_build_object('batch_number',batch.batch_number,'pond_id',batch.pond_id,'remaining_fish',batch.live_quantity));
  return p_batch_id;
end $$;
revoke all on function public.close_production_batch(uuid,boolean) from public,anon;
grant execute on function public.close_production_batch(uuid,boolean) to authenticated;

create or replace function public.get_farm_pond_lifecycle()
returns table(pond_id uuid,pond_name text,total_stock bigint,remaining_fish bigint,harvested bigint,mortalities bigint,status text,active_batch_number bigint,feeding text)
language plpgsql stable security definer set search_path = '' as $$
declare fid uuid;
begin
  select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
  if fid is null or not (private.has_farm_permission(fid,'population.read') or private.has_farm_permission(fid,'stocking.read')) then
    raise exception 'Not authorized' using errcode='42501';
  end if;
  return query
  select p.id,p.name,
    coalesce(m.total_stock,0)::bigint,
    coalesce(sum(b.live_quantity),0)::bigint,
    coalesce(sum(b.harvested_quantity),0)::bigint,
    coalesce(sum(b.mortality_quantity),0)::bigint,
    case when coalesce(sum(b.live_quantity),0)=0 then 'EMPTY' else 'ACTIVE' end,
    max(b.batch_number) filter(where b.live_quantity>0 and not b.is_closed),
    case when coalesce(sum(b.live_quantity),0)=0 then 'No active batch' else 'Active' end
  from public.ponds p left join public.production_batches b on b.pond_id=p.id and b.farm_id=fid
  left join lateral (
    select coalesce(sum(m.quantity_delta) filter(where m.quantity_delta>0),0) total_stock
    from public.operational_population_movements m where m.farm_id=fid and m.pond_id=p.id
  ) m on true
  where p.farm_id=fid group by p.id,p.name,m.total_stock order by p.name;
end $$;
revoke all on function public.get_farm_pond_lifecycle() from public,anon;
grant execute on function public.get_farm_pond_lifecycle() to authenticated;

create function public.record_daily_feeding(p_pond_id uuid,p_feed_lot_id uuid,p_quantity_grams numeric,p_fed_at timestamptz,p_observation text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  fid uuid; lot public.feed_purchase_lots%rowtype; event_id uuid;
  need_kg numeric; remaining_kg numeric; take_kg numeric; prior_kg numeric;
  lot_cost numeric; total_cost numeric:=0; total_live bigint; batch_count bigint;
  allocated numeric:=0; share numeric; batch_index integer:=0; last_batch uuid;
  qty_share numeric; qty_allocated numeric:=0;
  product_name text; product_type text; product_brand text; product_formulation text; product_pellet text;
  batch_row record;
begin
  select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
  if fid is null or not private.has_farm_permission(fid,'feeding.write') then raise exception 'Not authorized' using errcode='42501'; end if;
  if p_quantity_grams is null or p_quantity_grams<=0 or p_quantity_grams>100000000000 or p_fed_at is null or p_observation not in ('Normal','Low','High') then
    raise exception 'Enter a positive feed amount and valid observation' using errcode='22023';
  end if;
  perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
  if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
  select * into lot from public.feed_purchase_lots
    where id=p_feed_lot_id and farm_id=fid and normalized_unit='kg' for share;
  if not found then raise exception 'Feed product is unavailable' using errcode='P0002'; end if;
  if lot.purchased_at>p_fed_at then raise exception 'Selected feed lot was purchased after the feeding date' using errcode='23514'; end if;
  product_name:=lot.feed_name; product_type:=lot.feed_type; product_brand:=lot.brand;
  product_formulation:=lot.formulation; product_pellet:=lot.pellet_size;
  if not exists(select 1 from public.production_batches b where b.farm_id=fid and b.pond_id=p_pond_id and b.live_quantity>0 and not b.is_closed and b.stocked_at<=p_fed_at) then
    raise exception 'This pond has no eligible active production batch' using errcode='23514';
  end if;
  need_kg:=p_quantity_grams/1000;
  if need_kg<>round(need_kg,6) then raise exception 'Feed quantity exceeds inventory precision' using errcode='22023'; end if;
  remaining_kg:=need_kg;
  insert into public.feeding_events(farm_id,pond_id,feed_type,quantity,unit,fed_at,cost,observations,
    cost_status,allocation_method,batch_id,feed_formulation,pellet_size,created_by)
  values(fid,p_pond_id,lot.feed_type,p_quantity_grams,'g',p_fed_at,0,p_observation,
    'FIFO_COSTED','PROPORTIONAL_LIVE_POPULATION',null,lot.formulation,lot.pellet_size,auth.uid())
  returning id into event_id;
  -- The selected lot defines the exact product, including brand. Consume
  -- compatible lots FIFO; do not mix visually similar products from another brand.
  for lot in select * from public.feed_purchase_lots
    where farm_id=fid and feed_name=product_name and feed_type=product_type
      and brand is not distinct from product_brand
      and formulation is not distinct from product_formulation
      and pellet_size is not distinct from product_pellet
      and normalized_unit='kg' and purchased_at<=p_fed_at and quantity_remaining>0
    order by purchased_at,id for update
  loop
    exit when remaining_kg<=0;
    take_kg:=least(remaining_kg,lot.quantity_remaining);
    prior_kg:=lot.quantity_purchased-lot.quantity_remaining;
    lot_cost:=case when take_kg=lot.quantity_remaining
      then round(lot.total_amount,2)-round(prior_kg*lot.unit_cost,2)
      else round((prior_kg+take_kg)*lot.unit_cost,2)-round(prior_kg*lot.unit_cost,2) end;
    update public.feed_purchase_lots set quantity_remaining=quantity_remaining-take_kg where id=lot.id;
    insert into public.feed_consumption_lots(feeding_event_id,lot_id,quantity,cost)
      values(event_id,lot.id,take_kg,lot_cost);
    total_cost:=total_cost+lot_cost;
    remaining_kg:=remaining_kg-take_kg;
  end loop;
  if remaining_kg>0 then raise exception 'Insufficient compatible feed inventory' using errcode='23514'; end if;
  update public.feeding_events set cost=total_cost where id=event_id;
  select count(*),coalesce(sum(live_quantity),0) into batch_count,total_live
  from public.production_batches where farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at
    and live_quantity>0 and not is_closed;
  if batch_count=0 then raise exception 'No eligible live production batch can receive this feeding' using errcode='23514'; end if;
  for batch_row in select id,live_quantity from public.production_batches
    where farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at and live_quantity>0 and not is_closed
    order by stocked_at,id for update
  loop
    batch_index:=batch_index+1; last_batch:=batch_row.id;
    qty_share:=case when batch_index=batch_count then need_kg-qty_allocated
      else round(need_kg*batch_row.live_quantity/total_live,6) end;
    qty_allocated:=qty_allocated+qty_share;
    share:=case when batch_index=batch_count then total_cost-allocated
      else round(total_cost*batch_row.live_quantity/total_live,2) end;
    allocated:=allocated+share;
    insert into public.feed_cost_allocations(feeding_event_id,batch_id,amount) values(event_id,batch_row.id,share);
    insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id)
      values(fid,batch_row.id,'FEED',share,qty_share,
        'feeding_events',event_id,'FIFO daily feed allocated by event-time eligible live population',auth.uid());
    update public.production_batches set remaining_cost=remaining_cost+share,
      feed_quantity_kg=feed_quantity_kg+qty_share
      where id=batch_row.id;
  end loop;
  update public.feeding_events set live_population_at_fed=total_live::integer,
    cost_per_live_fish=case when total_live>0 then total_cost/total_live end where id=event_id;
  return event_id;
end $$;
revoke all on function public.record_daily_feeding(uuid,uuid,numeric,timestamptz,text) from public,anon;
grant execute on function public.record_daily_feeding(uuid,uuid,numeric,timestamptz,text) to authenticated;

commit;
