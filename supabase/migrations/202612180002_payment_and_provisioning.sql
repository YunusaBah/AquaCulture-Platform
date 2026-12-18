-- Payment review and atomic farm provisioning. Apply after 202612180001_platform_foundation.sql.
begin;

create type public.application_payment_status as enum ('SUBMITTED','VERIFIED','REJECTED');

create table public.application_payments (
 id uuid primary key default gen_random_uuid(),
 application_id uuid not null references public.farm_applications(id) on delete cascade,
 amount numeric(12,2) not null check(amount>0),
 currency char(3) not null default 'GMD',
 payment_method text not null check(char_length(trim(payment_method)) between 2 and 40),
 payment_reference text not null check(char_length(trim(payment_reference)) between 3 and 160),
 evidence_url text,
 status public.application_payment_status not null default 'SUBMITTED',
 admin_notes text,
 submitted_at timestamptz not null default now(),
 verified_by uuid references auth.users(id) on delete set null,
 verified_at timestamptz,
 created_at timestamptz not null default now(),
 unique(application_id,payment_reference)
);
create index application_payments_application_idx on public.application_payments(application_id,created_at desc);
alter table public.application_payments enable row level security;
revoke all on public.application_payments from anon,authenticated;
grant all on public.application_payments to service_role;

-- Only the server's service-role client can invoke this function. It atomically creates
-- the tenant and its sole owner membership, then marks the application approved.
create function private.provision_approved_farm(
 target_application_id uuid,
 target_owner_user_id uuid,
 target_slug text
) returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
 app_row public.farm_applications%rowtype;
 new_farm_id uuid;
begin
 select * into app_row
 from public.farm_applications
 where id=target_application_id
 for update;

 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 if app_row.status<>'PAYMENT_REVIEW' then
  raise exception 'Application must be in PAYMENT_REVIEW before provisioning' using errcode='23514';
 end if;
 if not exists(
  select 1 from public.application_payments p
  where p.application_id=target_application_id and p.status='VERIFIED'
 ) then
  raise exception 'A verified payment is required before provisioning' using errcode='23514';
 end if;
 if exists(select 1 from public.farm_memberships m where m.user_id=target_owner_user_id) then
  raise exception 'Owner account already belongs to a farm' using errcode='23505';
 end if;

 insert into public.farms(application_id,name,slug,location,contact_email,contact_phone,status)
 values(app_row.id,app_row.farm_name,lower(target_slug),app_row.location,app_row.email,app_row.phone,'ACTIVE')
 returning id into new_farm_id;

 insert into public.farm_memberships(farm_id,user_id,role,is_active,permissions)
 values(new_farm_id,target_owner_user_id,'OWNER',true,'{}'::jsonb);

 update public.farm_applications
 set status='APPROVED',reviewed_at=now()
 where id=target_application_id;

 return new_farm_id;
end;
$$;
revoke all on function private.provision_approved_farm(uuid,uuid,text) from public,anon,authenticated;
grant execute on function private.provision_approved_farm(uuid,uuid,text) to service_role;

commit;
