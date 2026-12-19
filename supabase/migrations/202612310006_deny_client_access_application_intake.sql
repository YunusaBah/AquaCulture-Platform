-- These application intake and payment-verification tables are accessed only
-- by trusted backend/service-role workflows. Explicitly deny API client roles.
begin;

drop policy if exists farm_applications_client_deny on public.farm_applications;
create policy farm_applications_client_deny
on public.farm_applications
for all
to anon, authenticated
using (false)
with check (false);

drop policy if exists application_payments_client_deny on public.application_payments;
create policy application_payments_client_deny
on public.application_payments
for all
to anon, authenticated
using (false)
with check (false);

commit;
