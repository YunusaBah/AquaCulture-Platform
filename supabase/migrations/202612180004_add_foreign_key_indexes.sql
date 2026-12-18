-- Supporting indexes for foreign-key lookups and delete/update checks.
-- The parent tables are small initially, but these indexes avoid table scans as the
-- platform grows and records are reviewed or removed.
begin;

create index if not exists farm_applications_reviewed_by_idx
  on public.farm_applications(reviewed_by)
  where reviewed_by is not null;

create index if not exists application_payments_verified_by_idx
  on public.application_payments(verified_by)
  where verified_by is not null;

create index if not exists audit_logs_actor_user_idx
  on public.audit_logs(actor_user_id)
  where actor_user_id is not null;

create index if not exists farm_memberships_created_by_idx
  on public.farm_memberships(created_by)
  where created_by is not null;

create index if not exists ponds_created_by_idx
  on public.ponds(created_by)
  where created_by is not null;

commit;
