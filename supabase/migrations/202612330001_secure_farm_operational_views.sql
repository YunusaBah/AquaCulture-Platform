-- Replace SECURITY DEFINER views with SECURITY INVOKER views over narrowly
-- scoped private-schema RPC helpers. The helpers enforce the same farm-level
-- permission checks while returning only the columns intended by each view.
begin;

create or replace function private.farm_feed_inventory_operational_rows()
returns table (
  id uuid, farm_id uuid, feed_type text, unit text,
  quantity numeric(14,3), created_at timestamptz, updated_at timestamptz
)
language sql stable security definer
set search_path = ''
as $$
  select i.id, i.farm_id, i.feed_type, i.unit, i.quantity, i.created_at, i.updated_at
  from public.feed_inventory i
  where auth.uid() is not null
    and private.has_farm_permission(i.farm_id, 'feeding.read')
$$;

create or replace function private.farm_feeding_events_financial_rows()
returns table (
  id uuid, farm_id uuid, pond_id uuid, feed_type text, quantity numeric(14,3),
  unit text, fed_at timestamptz, cost numeric(14,2), observations text,
  inventory_id uuid, created_by uuid, created_at timestamptz, updated_at timestamptz,
  cost_status text, allocation_method text, batch_id uuid, feed_formulation text,
  pellet_size text, live_population_at_fed integer, cost_per_live_fish numeric(18,6)
)
language sql stable security definer
set search_path = ''
as $$
  select e.id, e.farm_id, e.pond_id, e.feed_type, e.quantity, e.unit, e.fed_at,
         e.cost, e.observations, e.inventory_id, e.created_by, e.created_at,
         e.updated_at, e.cost_status, e.allocation_method, e.batch_id,
         e.feed_formulation, e.pellet_size, e.live_population_at_fed, e.cost_per_live_fish
  from public.feeding_events e
  where auth.uid() is not null
    and private.has_farm_permission(e.farm_id, 'financial_reports.read')
$$;

create or replace function private.farm_feeding_events_operational_rows()
returns table (
  id uuid, farm_id uuid, pond_id uuid, feed_type text, quantity numeric(14,3),
  unit text, fed_at timestamptz, observations text, inventory_id uuid,
  created_by uuid, created_at timestamptz, updated_at timestamptz,
  cost_status text, allocation_method text, batch_id uuid, feed_formulation text,
  pellet_size text, live_population_at_fed integer
)
language sql stable security definer
set search_path = ''
as $$
  select e.id, e.farm_id, e.pond_id, e.feed_type, e.quantity, e.unit, e.fed_at,
         e.observations, e.inventory_id, e.created_by, e.created_at, e.updated_at,
         e.cost_status, e.allocation_method, e.batch_id, e.feed_formulation,
         e.pellet_size, e.live_population_at_fed
  from public.feeding_events e
  where auth.uid() is not null
    and private.has_farm_permission(e.farm_id, 'feeding.read')
$$;

create or replace function private.farm_harvest_events_financial_rows()
returns table (
  id uuid, farm_id uuid, pond_id uuid, species_id uuid, quantity integer,
  harvested_at timestamptz, notes text, created_by uuid, created_at timestamptz,
  batch_id uuid, average_fish_weight_g numeric(12,3), total_weight_kg numeric(14,3),
  selling_price_per_kg numeric(14,2), production_cost numeric(14,2),
  costing_complete boolean, production_cost_per_kg numeric(18,6)
)
language sql stable security definer
set search_path = ''
as $$
  select h.id, h.farm_id, h.pond_id, h.species_id, h.quantity, h.harvested_at,
         h.notes, h.created_by, h.created_at, h.batch_id, h.average_fish_weight_g,
         h.total_weight_kg, h.selling_price_per_kg, h.production_cost,
         h.costing_complete, h.production_cost_per_kg
  from public.harvest_events h
  where auth.uid() is not null
    and private.has_farm_permission(h.farm_id, 'financial_reports.read')
$$;

create or replace function private.farm_harvest_events_operational_rows()
returns table (
  id uuid, farm_id uuid, pond_id uuid, species_id uuid, quantity integer,
  harvested_at timestamptz, notes text, created_by uuid, created_at timestamptz,
  batch_id uuid, average_fish_weight_g numeric(12,3), total_weight_kg numeric(14,3)
)
language sql stable security definer
set search_path = ''
as $$
  select h.id, h.farm_id, h.pond_id, h.species_id, h.quantity, h.harvested_at,
         h.notes, h.created_by, h.created_at, h.batch_id, h.average_fish_weight_g,
         h.total_weight_kg
  from public.harvest_events h
  where auth.uid() is not null
    and private.has_farm_permission(h.farm_id, 'harvest.read')
$$;

create or replace function private.farm_stocking_events_financial_rows()
returns table (
  id uuid, farm_id uuid, pond_id uuid, species_id uuid, quantity integer,
  stocked_at timestamptz, initial_average_weight_g numeric(12,3), supplier text,
  purchase_cost numeric(14,2), created_by uuid, created_at timestamptz, updated_at timestamptz
)
language sql stable security definer
set search_path = ''
as $$
  select s.id, s.farm_id, s.pond_id, s.species_id, s.quantity, s.stocked_at,
         s.initial_average_weight_g, s.supplier, s.purchase_cost, s.created_by,
         s.created_at, s.updated_at
  from public.stocking_events s
  where auth.uid() is not null
    and private.has_farm_permission(s.farm_id, 'financial_reports.read')
$$;

create or replace function private.farm_stocking_events_operational_rows()
returns table (
  id uuid, farm_id uuid, pond_id uuid, species_id uuid, quantity integer,
  stocked_at timestamptz, initial_average_weight_g numeric(12,3), supplier text,
  created_by uuid, created_at timestamptz, updated_at timestamptz
)
language sql stable security definer
set search_path = ''
as $$
  select s.id, s.farm_id, s.pond_id, s.species_id, s.quantity, s.stocked_at,
         s.initial_average_weight_g, s.supplier, s.created_by, s.created_at, s.updated_at
  from public.stocking_events s
  where auth.uid() is not null
    and private.has_farm_permission(s.farm_id, 'stocking.read')
$$;

revoke all on function private.farm_feed_inventory_operational_rows() from public, anon;
revoke all on function private.farm_feeding_events_financial_rows() from public, anon;
revoke all on function private.farm_feeding_events_operational_rows() from public, anon;
revoke all on function private.farm_harvest_events_financial_rows() from public, anon;
revoke all on function private.farm_harvest_events_operational_rows() from public, anon;
revoke all on function private.farm_stocking_events_financial_rows() from public, anon;
revoke all on function private.farm_stocking_events_operational_rows() from public, anon;

grant usage on schema private to authenticated;
grant execute on function private.farm_feed_inventory_operational_rows() to authenticated;
grant execute on function private.farm_feeding_events_financial_rows() to authenticated;
grant execute on function private.farm_feeding_events_operational_rows() to authenticated;
grant execute on function private.farm_harvest_events_financial_rows() to authenticated;
grant execute on function private.farm_harvest_events_operational_rows() to authenticated;
grant execute on function private.farm_stocking_events_financial_rows() to authenticated;
grant execute on function private.farm_stocking_events_operational_rows() to authenticated;

drop view public.farm_feed_inventory_operational;

create view public.farm_feed_inventory_operational
with (security_invoker = true, security_barrier = true)
as select * from private.farm_feed_inventory_operational_rows();

drop view public.farm_feeding_events_financial;

create view public.farm_feeding_events_financial
with (security_invoker = true, security_barrier = true)
as select * from private.farm_feeding_events_financial_rows();

drop view public.farm_feeding_events_operational;

create view public.farm_feeding_events_operational
with (security_invoker = true, security_barrier = true)
as select * from private.farm_feeding_events_operational_rows();

drop view public.farm_harvest_events_financial;

create view public.farm_harvest_events_financial
with (security_invoker = true, security_barrier = true)
as select * from private.farm_harvest_events_financial_rows();

drop view public.farm_harvest_events_operational;

create view public.farm_harvest_events_operational
with (security_invoker = true, security_barrier = true)
as select * from private.farm_harvest_events_operational_rows();

drop view public.farm_stocking_events_financial;

create view public.farm_stocking_events_financial
with (security_invoker = true, security_barrier = true)
as select * from private.farm_stocking_events_financial_rows();

drop view public.farm_stocking_events_operational;

create view public.farm_stocking_events_operational
with (security_invoker = true, security_barrier = true)
as select * from private.farm_stocking_events_operational_rows();

revoke all on public.farm_feed_inventory_operational,
  public.farm_feeding_events_financial, public.farm_feeding_events_operational,
  public.farm_harvest_events_financial, public.farm_harvest_events_operational,
  public.farm_stocking_events_financial, public.farm_stocking_events_operational
from public, anon;

grant select on public.farm_feed_inventory_operational,
  public.farm_feeding_events_financial, public.farm_feeding_events_operational,
  public.farm_harvest_events_financial, public.farm_harvest_events_operational,
  public.farm_stocking_events_financial, public.farm_stocking_events_operational
to authenticated;

commit;
