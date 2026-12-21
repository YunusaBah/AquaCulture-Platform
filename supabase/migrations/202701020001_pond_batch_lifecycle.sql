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
    coalesce(sum(b.initial_quantity),0)::bigint,
    coalesce(sum(b.live_quantity),0)::bigint,
    coalesce(sum(b.harvested_quantity),0)::bigint,
    coalesce(sum(b.mortality_quantity),0)::bigint,
    case when coalesce(sum(b.live_quantity),0)=0 then 'EMPTY' else 'ACTIVE' end,
    max(b.batch_number) filter(where b.live_quantity>0 and not b.is_closed),
    case when coalesce(sum(b.live_quantity),0)=0 then 'No active batch' else 'Active' end
  from public.ponds p left join public.production_batches b on b.pond_id=p.id and b.farm_id=fid
  where p.farm_id=fid group by p.id,p.name order by p.name;
end $$;
revoke all on function public.get_farm_pond_lifecycle() from public,anon;
grant execute on function public.get_farm_pond_lifecycle() to authenticated;

create function public.record_daily_feeding(p_pond_id uuid,p_feed_lot_id uuid,p_quantity_grams numeric,p_fed_at timestamptz,p_observation text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare fid uuid; lot public.feed_purchase_lots%rowtype; event_id uuid;
begin
  select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
  if fid is null or not private.has_farm_permission(fid,'feeding.write') then raise exception 'Not authorized' using errcode='42501'; end if;
  if p_quantity_grams is null or p_quantity_grams<=0 or p_quantity_grams>100000000000 or p_fed_at is null or p_observation not in ('Normal','Low','High') then
    raise exception 'Enter a positive feed amount and valid observation' using errcode='22023';
  end if;
  perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
  if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
  select * into lot from public.feed_purchase_lots where id=p_feed_lot_id and farm_id=fid and normalized_unit='kg' for share;
  if not found then raise exception 'Feed product is unavailable' using errcode='P0002'; end if;
  if not exists(select 1 from public.production_batches b where b.farm_id=fid and b.pond_id=p_pond_id and b.live_quantity>0 and not b.is_closed and b.stocked_at<=p_fed_at) then
    raise exception 'This pond has no eligible active production batch' using errcode='23514';
  end if;
  event_id:=public.record_costed_feeding(p_pond_id,lot.feed_name,lot.feed_type,p_quantity_grams,'g',p_fed_at,coalesce(p_observation,''),null,lot.formulation,lot.pellet_size);
  update public.feeding_events set feed_type=lot.feed_type,feed_formulation=lot.formulation,pellet_size=lot.pellet_size
    where id=event_id and farm_id=fid;
  return event_id;
end $$;
revoke all on function public.record_daily_feeding(uuid,uuid,numeric,timestamptz,text) from public,anon;
grant execute on function public.record_daily_feeding(uuid,uuid,numeric,timestamptz,text) to authenticated;

commit;
