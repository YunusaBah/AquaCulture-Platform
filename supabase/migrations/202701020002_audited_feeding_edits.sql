-- Costed feeding corrections preserve the original lots and cohort allocations
-- in an immutable audit row and reconcile balances atomically.
begin;

create table public.feeding_event_edits (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references public.farms(id) on delete cascade,
  feeding_event_id uuid not null references public.feeding_events(id) on delete restrict,
  revision integer not null check (revision > 0),
  edited_by uuid not null references auth.users(id) on delete restrict,
  edited_at timestamptz not null default now(),
  before_event jsonb not null,
  after_event jsonb not null,
  before_inventory jsonb not null,
  after_inventory jsonb not null,
  before_batch_costs jsonb not null,
  after_batch_costs jsonb not null,
  unique (feeding_event_id, revision)
);
create index feeding_event_edits_farm_event_idx on public.feeding_event_edits(farm_id,feeding_event_id,revision);
alter table public.feeding_event_edits enable row level security;
create policy feeding_event_edits_read on public.feeding_event_edits for select to authenticated
  using (private.has_farm_permission(farm_id,'financial_reports.read'));
revoke all on public.feeding_event_edits from public,anon,authenticated;
grant select on public.feeding_event_edits to authenticated;

create function public.edit_daily_feeding(
  p_event_id uuid,p_feed_lot_id uuid,p_quantity_grams numeric,p_fed_at timestamptz,p_observation text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  fid uuid; event_row public.feeding_events%rowtype; product public.feed_purchase_lots%rowtype;
  batch_ids uuid[]; batch_row record; lot_row record; event_revision integer;
  before_inventory jsonb; after_inventory jsonb; before_costs jsonb; after_costs jsonb;
  before_event jsonb; after_event jsonb;
  need_kg numeric; remaining_kg numeric; take_kg numeric; prior_kg numeric; lot_cost numeric;
  total_cost numeric:=0; allocated numeric:=0; total_live bigint; batch_count bigint;
  batch_index integer:=0; qty_allocated numeric:=0; qty_share numeric; cost_share numeric;
  changed_rows integer;
begin
  select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
  if fid is null or not private.has_farm_permission(fid,'feeding.write') then
    raise exception 'Not authorized' using errcode='42501';
  end if;
  if p_quantity_grams is null or p_quantity_grams<=0 or p_fed_at is null
    or p_observation not in ('Normal','Low','High') then
    raise exception 'Enter a positive feed amount and valid feeding details' using errcode='22023';
  end if;
  select * into event_row from public.feeding_events
  where id=p_event_id and farm_id=fid for update;
  if not found then raise exception 'Feeding event not found' using errcode='P0002'; end if;
  if event_row.unit<>'g' or event_row.cost_status<>'FIFO_COSTED' then
    raise exception 'Only FIFO daily feeding events can be edited' using errcode='23514';
  end if;
  perform 1 from public.ponds where id=event_row.pond_id and farm_id=fid for update;
  select * into product from public.feed_purchase_lots
  where id=p_feed_lot_id and farm_id=fid and normalized_unit='kg' for share;
  if not found then raise exception 'Feed product is unavailable' using errcode='P0002'; end if;
  if product.purchased_at>p_fed_at then raise exception 'Selected feed lot was purchased after the feeding date' using errcode='23514'; end if;

  select coalesce(array_agg(batch_id order by batch_id),'{}'::uuid[]) into batch_ids
  from public.feed_cost_allocations where feeding_event_id=p_event_id;
  if cardinality(batch_ids)=0 then raise exception 'Feeding has no preserved production batch allocations' using errcode='23514'; end if;
  -- Rewriting an old cost after later production events would require replaying
  -- harvest, mortality and transfer costing. Reject those edits explicitly.
  if exists(select 1 from public.production_cost_ledger l
    where l.batch_id=any(batch_ids) and l.source_id<>p_event_id and l.created_at>event_row.created_at)
    or exists(select 1 from public.production_population_allocations a
      join public.operational_population_movements m on m.id=a.movement_id
      where a.batch_id=any(batch_ids) and m.created_at>event_row.created_at)
    or exists(select 1 from public.feed_consumption_lots old_use
      join public.feed_consumption_lots later_use on later_use.lot_id=old_use.lot_id
      join public.feeding_events later_event on later_event.id=later_use.feeding_event_id
      where old_use.feeding_event_id=p_event_id and later_use.feeding_event_id<>p_event_id
        and later_event.created_at>event_row.created_at) then
    raise exception 'This feeding has later cohort activity; a historical cost replay is required before editing' using errcode='23514';
  end if;
  if exists(select 1 from public.production_batches b
    where b.id=any(batch_ids) and (b.farm_id<>fid or b.pond_id<>event_row.pond_id or b.is_closed or b.live_quantity<=0)) then
    raise exception 'An allocated production batch is no longer open for a safe feeding correction' using errcode='23514';
  end if;
  if not exists(select 1 from public.production_batches b where b.id=any(batch_ids) and b.stocked_at<=p_fed_at) then
    raise exception 'No original production batch was eligible on the corrected feeding date' using errcode='23514';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('lot_id',c.lot_id,'quantity',c.quantity,'cost',c.cost)
    order by l.purchased_at,l.id),'[]'::jsonb) into before_inventory
  from public.feed_consumption_lots c join public.feed_purchase_lots l on l.id=c.lot_id where c.feeding_event_id=p_event_id;
  select coalesce(jsonb_agg(jsonb_build_object('batch_id',a.batch_id,'amount',a.amount,'quantity',l.quantity)
    order by a.batch_id),'[]'::jsonb) into before_costs
  from public.feed_cost_allocations a left join public.production_cost_ledger l
    on l.batch_id=a.batch_id and l.entry_type='FEED' and l.source_type='feeding_events' and l.source_id=p_event_id
  where a.feeding_event_id=p_event_id;
  before_event:=jsonb_build_object('feed_type',event_row.feed_type,'feed_formulation',event_row.feed_formulation,
    'pellet_size',event_row.pellet_size,'quantity',event_row.quantity,'unit',event_row.unit,
    'fed_at',event_row.fed_at,'observations',event_row.observations,'cost',event_row.cost);
  select count(*) into event_revision from public.feeding_event_edits where feeding_event_id=p_event_id;

  update public.feed_purchase_lots l set quantity_remaining=l.quantity_remaining+c.quantity
  from (select lot_id,sum(quantity) quantity from public.feed_consumption_lots where feeding_event_id=p_event_id group by lot_id) c
  where l.id=c.lot_id and l.farm_id=fid and l.quantity_remaining+c.quantity<=l.quantity_purchased;
  get diagnostics changed_rows=row_count;
  if changed_rows<>jsonb_array_length(before_inventory) then raise exception 'Previous inventory allocation could not be restored' using errcode='23514'; end if;
  update public.production_batches b set remaining_cost=b.remaining_cost-l.amount,
    feed_quantity_kg=b.feed_quantity_kg-l.quantity
  from public.production_cost_ledger l where l.batch_id=b.id and l.source_type='feeding_events'
    and l.source_id=p_event_id and l.entry_type='FEED' and b.remaining_cost>=l.amount and b.feed_quantity_kg>=l.quantity;
  get diagnostics changed_rows=row_count;
  if changed_rows<>cardinality(batch_ids) then raise exception 'Previous batch cost allocation could not be reversed exactly' using errcode='23514'; end if;
  delete from public.production_cost_ledger where source_type='feeding_events' and source_id=p_event_id and entry_type='FEED';
  delete from public.feed_cost_allocations where feeding_event_id=p_event_id;
  delete from public.feed_consumption_lots where feeding_event_id=p_event_id;

  update public.feeding_events set feed_type=product.feed_type,feed_formulation=product.formulation,
    pellet_size=product.pellet_size,quantity=p_quantity_grams,fed_at=p_fed_at,observations=p_observation,cost=0
  where id=p_event_id and farm_id=fid;
  need_kg:=p_quantity_grams/1000; remaining_kg:=need_kg;
  if need_kg<>round(need_kg,6) then raise exception 'Feed quantity exceeds inventory precision' using errcode='22023'; end if;
  for lot_row in select * from public.feed_purchase_lots where farm_id=fid
    and feed_name=product.feed_name and feed_type=product.feed_type
    and brand is not distinct from product.brand and formulation is not distinct from product.formulation
    and pellet_size is not distinct from product.pellet_size and normalized_unit='kg'
    and purchased_at<=p_fed_at and quantity_remaining>0 order by purchased_at,id for update
  loop
    exit when remaining_kg<=0;
    take_kg:=least(remaining_kg,lot_row.quantity_remaining);
    prior_kg:=lot_row.quantity_purchased-lot_row.quantity_remaining;
    lot_cost:=case when take_kg=lot_row.quantity_remaining then round(lot_row.total_amount,2)-round(prior_kg*lot_row.unit_cost,2)
      else round((prior_kg+take_kg)*lot_row.unit_cost,2)-round(prior_kg*lot_row.unit_cost,2) end;
    update public.feed_purchase_lots set quantity_remaining=quantity_remaining-take_kg where id=lot_row.id;
    insert into public.feed_consumption_lots(feeding_event_id,lot_id,quantity,cost) values(p_event_id,lot_row.id,take_kg,lot_cost);
    total_cost:=total_cost+lot_cost; remaining_kg:=remaining_kg-take_kg;
  end loop;
  if remaining_kg>0 then raise exception 'Insufficient compatible feed inventory' using errcode='23514'; end if;
  select count(*),coalesce(sum(b.live_quantity),0) into batch_count,total_live
  from public.production_batches b where b.id=any(batch_ids) and b.stocked_at<=p_fed_at;
  if batch_count<>cardinality(batch_ids) or total_live<=0 then raise exception 'Original batch allocation is no longer eligible' using errcode='23514'; end if;
  for batch_row in select b.id,b.live_quantity from public.production_batches b
    where b.id=any(batch_ids) and b.stocked_at<=p_fed_at order by b.id for update
  loop
    batch_index:=batch_index+1;
    qty_share:=case when batch_index=batch_count then need_kg-qty_allocated else round(need_kg*batch_row.live_quantity/total_live,6) end;
    qty_allocated:=qty_allocated+qty_share;
    cost_share:=case when batch_index=batch_count then total_cost-allocated else round(total_cost*batch_row.live_quantity/total_live,2) end;
    allocated:=allocated+cost_share;
    insert into public.feed_cost_allocations(feeding_event_id,batch_id,amount) values(p_event_id,batch_row.id,cost_share);
    insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id)
    values(fid,batch_row.id,'FEED',cost_share,qty_share,'feeding_events',p_event_id,'FIFO daily feed correction',auth.uid());
    update public.production_batches set remaining_cost=remaining_cost+cost_share,feed_quantity_kg=feed_quantity_kg+qty_share where id=batch_row.id;
  end loop;
  update public.feeding_events set cost=total_cost,live_population_at_fed=total_live::integer,
    cost_per_live_fish=total_cost/nullif(total_live,0) where id=p_event_id;
  select coalesce(jsonb_agg(jsonb_build_object('lot_id',c.lot_id,'quantity',c.quantity,'cost',c.cost)
    order by l.purchased_at,l.id),'[]'::jsonb) into after_inventory
  from public.feed_consumption_lots c join public.feed_purchase_lots l on l.id=c.lot_id where c.feeding_event_id=p_event_id;
  select coalesce(jsonb_agg(jsonb_build_object('batch_id',a.batch_id,'amount',a.amount,'quantity',l.quantity)
    order by a.batch_id),'[]'::jsonb) into after_costs
  from public.feed_cost_allocations a left join public.production_cost_ledger l
    on l.batch_id=a.batch_id and l.entry_type='FEED' and l.source_type='feeding_events' and l.source_id=p_event_id
  where a.feeding_event_id=p_event_id;
  after_event:=jsonb_build_object('feed_type',product.feed_type,'feed_formulation',product.formulation,
    'pellet_size',product.pellet_size,'quantity',p_quantity_grams,'unit','g','fed_at',p_fed_at,
    'observations',p_observation,'cost',total_cost);
  insert into public.feeding_event_edits(farm_id,feeding_event_id,revision,edited_by,before_event,after_event,
    before_inventory,after_inventory,before_batch_costs,after_batch_costs)
  values(fid,p_event_id,event_revision+1,auth.uid(),before_event,after_event,before_inventory,after_inventory,before_costs,after_costs);
  return p_event_id;
end $$;
revoke all on function public.edit_daily_feeding(uuid,uuid,numeric,timestamptz,text) from public,anon;
grant execute on function public.edit_daily_feeding(uuid,uuid,numeric,timestamptz,text) to authenticated;

commit;
