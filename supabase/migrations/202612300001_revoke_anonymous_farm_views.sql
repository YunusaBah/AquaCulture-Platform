-- Security hardening: farm views are private to authenticated farm users.
-- The views retain their existing tenant/permission predicates. Anonymous
-- access is unnecessary and must not inherit view-owner privileges.
begin;

revoke all on public.farm_feed_inventory_operational,
  public.farm_feeding_events_financial,
  public.farm_feeding_events_operational,
  public.farm_harvest_events_financial,
  public.farm_harvest_events_operational,
  public.farm_stocking_events_financial,
  public.farm_stocking_events_operational
from public, anon;

grant select on public.farm_feed_inventory_operational,
  public.farm_feeding_events_financial,
  public.farm_feeding_events_operational,
  public.farm_harvest_events_financial,
  public.farm_harvest_events_operational,
  public.farm_stocking_events_financial,
  public.farm_stocking_events_operational
to authenticated;

commit;
