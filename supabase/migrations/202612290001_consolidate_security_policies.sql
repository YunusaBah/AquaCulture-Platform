-- Security advisor remediation: consolidate overlapping SELECT policies without changing access.
begin;

drop policy if exists audit_logs_admin_read on public.audit_logs;
drop policy if exists audit_logs_operations_read on public.audit_logs;
drop policy if exists audit_logs_owner_read on public.audit_logs;

create policy audit_logs_select_access
on public.audit_logs
for select
to authenticated
using (
  private.is_platform_admin()
  or private.has_farm_permission(farm_id, 'reports.read')
  or (farm_id is not null and private.is_active_farm_owner(farm_id))
);

drop policy if exists memberships_self_read on public.farm_memberships;
drop policy if exists memberships_owner_read on public.farm_memberships;

create policy memberships_select_access
on public.farm_memberships
for select
to authenticated
using (
  user_id = (select auth.uid())
  or private.is_active_farm_owner(farm_id)
);

commit;
