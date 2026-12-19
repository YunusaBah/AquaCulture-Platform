-- Consolidate overlapping permissive policies while preserving access.
begin;

drop policy if exists memberships_admin_all on public.farm_memberships;
drop policy if exists memberships_select_access on public.farm_memberships;
create policy memberships_select_access on public.farm_memberships
for select to authenticated
using (
  private.is_platform_admin()
  or user_id = (select auth.uid())
  or private.is_active_farm_owner(farm_id)
);
create policy memberships_admin_insert on public.farm_memberships
for insert to authenticated with check (private.is_platform_admin());
create policy memberships_admin_update on public.farm_memberships
for update to authenticated
using (private.is_platform_admin())
with check (private.is_platform_admin());
create policy memberships_admin_delete on public.farm_memberships
for delete to authenticated using (private.is_platform_admin());

drop policy if exists farms_admin_all on public.farms;
drop policy if exists farms_member_read on public.farms;
drop policy if exists farms_owner_update on public.farms;
create policy farms_select_access on public.farms
for select to authenticated
using (private.is_platform_admin() or private.is_active_farm_member(id));
create policy farms_insert_admin on public.farms
for insert to authenticated with check (private.is_platform_admin());
create policy farms_update_access on public.farms
for update to authenticated
using (private.is_platform_admin() or private.is_active_farm_owner(id))
with check (private.is_platform_admin() or private.is_active_farm_owner(id));
create policy farms_delete_admin on public.farms
for delete to authenticated using (private.is_platform_admin());

drop policy if exists ponds_permission_write on public.ponds;
drop policy if exists ponds_member_read on public.ponds;
create policy ponds_select_access on public.ponds
for select to authenticated
using (
  private.is_active_farm_member(farm_id)
  or private.has_farm_permission(farm_id, 'ponds.manage')
);
create policy ponds_insert_manage on public.ponds
for insert to authenticated
with check (private.has_farm_permission(farm_id, 'ponds.manage'));
create policy ponds_update_manage on public.ponds
for update to authenticated
using (private.has_farm_permission(farm_id, 'ponds.manage'))
with check (private.has_farm_permission(farm_id, 'ponds.manage'));
create policy ponds_delete_manage on public.ponds
for delete to authenticated
using (private.has_farm_permission(farm_id, 'ponds.manage'));

commit;
