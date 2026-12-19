-- Read-only reconciliation views and bounded production-cost period reporting.
begin;

create index production_cost_ledger_farm_created_idx on public.production_cost_ledger(farm_id,created_at desc);
create index production_cost_ledger_farm_type_created_idx on public.production_cost_ledger(farm_id,entry_type,created_at desc);
alter table public.production_cost_ledger add column if not exists occurred_at timestamptz not null default now();
create index production_cost_ledger_farm_occurred_idx on public.production_cost_ledger(farm_id,occurred_at desc);

create function private.set_cost_ledger_transaction_time() returns trigger language plpgsql security definer set search_path='' as $$
begin
 new.occurred_at:=case new.source_type
  when 'stocking_events' then (select stocked_at from public.stocking_events where id=new.source_id and farm_id=new.farm_id)
  when 'feeding_events' then (select fed_at from public.feeding_events where id=new.source_id and farm_id=new.farm_id)
  when 'mortality_events' then (select occurred_at from public.mortality_events where id=new.source_id and farm_id=new.farm_id)
  when 'harvest_events' then (select harvested_at from public.harvest_events where id=new.source_id and farm_id=new.farm_id)
  when 'production_expenses' then (select occurred_at from public.production_expenses where id=new.source_id and farm_id=new.farm_id)
  when 'population_adjustments' then (select created_at from public.population_adjustments where id=new.source_id and farm_id=new.farm_id)
  else coalesce(new.occurred_at,now()) end;
 if new.occurred_at is null then raise exception 'Cost source transaction time is missing' using errcode='23514'; end if;
 return new;
end $$;
revoke all on function private.set_cost_ledger_transaction_time() from public,anon,authenticated,service_role;
create trigger production_cost_ledger_transaction_time before insert on public.production_cost_ledger for each row execute function private.set_cost_ledger_transaction_time();
update public.production_cost_ledger l set occurred_at=case l.source_type
 when 'stocking_events' then (select stocked_at from public.stocking_events where id=l.source_id and farm_id=l.farm_id)
 when 'feeding_events' then (select fed_at from public.feeding_events where id=l.source_id and farm_id=l.farm_id)
 when 'mortality_events' then (select occurred_at from public.mortality_events where id=l.source_id and farm_id=l.farm_id)
 when 'harvest_events' then (select harvested_at from public.harvest_events where id=l.source_id and farm_id=l.farm_id)
 when 'production_expenses' then (select occurred_at from public.production_expenses where id=l.source_id and farm_id=l.farm_id)
 else l.created_at end;

create view public.feed_lot_reconciliation with (security_invoker=true) as
select l.id lot_id,l.farm_id,l.feed_name,l.feed_type,l.formulation,l.pellet_size,l.normalized_unit,
 l.quantity_purchased,l.quantity_remaining,coalesce(sum(c.quantity),0) quantity_consumed,
 l.quantity_purchased-l.quantity_remaining-coalesce(sum(c.quantity),0) quantity_variance,
 l.total_amount,coalesce(sum(c.cost),0) consumption_cost,
 l.total_amount-coalesce(sum(c.cost),0) remaining_inventory_value,
 abs(l.quantity_purchased-l.quantity_remaining-coalesce(sum(c.quantity),0))>0.000001 quantity_discrepancy
from public.feed_purchase_lots l left join public.feed_consumption_lots c on c.lot_id=l.id
group by l.id;
grant select on public.feed_lot_reconciliation to authenticated;

create view public.production_batch_reconciliation with (security_invoker=true) as
select b.id batch_id,b.farm_id,b.pond_id,b.stocking_event_id,b.live_quantity,b.cost_complete,b.remaining_cost,
 coalesce(sum(l.amount) filter(where l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT')),0) cost_added,
 coalesce(sum(l.amount) filter(where l.entry_type='MORTALITY_LOSS'),0) mortality_loss,
 coalesce(sum(l.amount) filter(where l.entry_type='HARVEST_COST'),0) harvested_cost,
 coalesce(sum(l.amount) filter(where l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT')),0)
  -coalesce(sum(l.amount) filter(where l.entry_type in ('MORTALITY_LOSS','HARVEST_COST')),0) expected_remaining_cost,
 case when b.cost_complete then b.remaining_cost-(
  coalesce(sum(l.amount) filter(where l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT')),0)
  -coalesce(sum(l.amount) filter(where l.entry_type in ('MORTALITY_LOSS','HARVEST_COST')),0)) else null end cost_variance
from public.production_batches b left join public.production_cost_ledger l on l.batch_id=b.id group by b.id;
grant select on public.production_batch_reconciliation to authenticated;

create function public.get_production_cost_period(p_from timestamptz,p_to timestamptz,p_granularity text,p_pond_id uuid default null)
returns table(period_start timestamptz,entry_type text,amount numeric,entry_count bigint)
language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'reports.read') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_from is null or p_to is null or p_to<=p_from or p_to-p_from>interval '2 years' or p_granularity not in ('day','week','month') then raise exception 'Invalid report interval' using errcode='22023'; end if;
 if p_pond_id is not null and not exists(select 1 from public.ponds where id=p_pond_id and farm_id=fid) then raise exception 'Pond not found' using errcode='P0002'; end if;
 return query select date_trunc(p_granularity,l.occurred_at),l.entry_type,sum(l.amount),count(*)
 from public.production_cost_ledger l join public.production_batches b on b.id=l.batch_id and b.farm_id=l.farm_id
 where l.farm_id=fid and l.occurred_at>=p_from and l.occurred_at<p_to and (p_pond_id is null or b.pond_id=p_pond_id)
 group by date_trunc(p_granularity,l.occurred_at),l.entry_type order by 1,2;
end $$;
revoke all on function public.get_production_cost_period(timestamptz,timestamptz,text,uuid) from public,anon;
grant execute on function public.get_production_cost_period(timestamptz,timestamptz,text,uuid) to authenticated;

commit;
