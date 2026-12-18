-- AquaCulture Platform foundation. Apply only to the dedicated AquaCulture Supabase project.
begin;
create extension if not exists pgcrypto;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated;

create type public.farm_application_status as enum ('PENDING','AWAITING_PAYMENT','PAYMENT_REVIEW','APPROVED','REJECTED','SUSPENDED');
create type public.farm_member_role as enum ('OWNER','MANAGER','WORKER');
create type public.farm_status as enum ('ACTIVE','SUSPENDED','CLOSED');

create table public.farm_applications (
 id uuid primary key default gen_random_uuid(),
 farm_name text not null check(char_length(trim(farm_name)) between 2 and 120),
 applicant_name text not null check(char_length(trim(applicant_name)) between 2 and 120),
 email text not null check(char_length(email)<=254),
 phone text not null check(char_length(phone) between 6 and 30),
 location text not null check(char_length(location) between 2 and 160),
 farm_description text not null default '' check(char_length(farm_description)<=2000),
 status public.farm_application_status not null default 'PENDING',
 admin_notes text,
 reviewed_by uuid references auth.users(id) on delete set null,
 reviewed_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);

create table public.farms (
 id uuid primary key default gen_random_uuid(),
 application_id uuid unique references public.farm_applications(id) on delete set null,
 name text not null check(char_length(trim(name)) between 2 and 120),
 slug text not null unique check(slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'),
 location text not null,
 contact_email text,
 contact_phone text,
 logo_path text,
 status public.farm_status not null default 'ACTIVE',
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);

create table public.farm_memberships (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete cascade,
 user_id uuid not null unique references auth.users(id) on delete cascade,
 role public.farm_member_role not null,
 is_active boolean not null default true,
 permissions jsonb not null default '{}'::jsonb,
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
-- A user belongs to one farm; the deferred trigger below enforces exactly one owner per farm.
create unique index farm_memberships_one_owner_per_farm on public.farm_memberships(farm_id) where role='OWNER';

create table public.ponds (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete cascade,
 name text not null check(char_length(trim(name)) between 1 and 100),
 pond_type text,
 area_m2 numeric(12,2) check(area_m2 is null or area_m2>0),
 capacity numeric(14,2) check(capacity is null or capacity>0),
 water_source text,
 status text not null default 'ACTIVE' check(status in ('ACTIVE','INACTIVE','MAINTENANCE')),
 notes text,
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(farm_id,name)
);

create table public.audit_logs (
 id bigint generated always as identity primary key,
 farm_id uuid references public.farms(id) on delete set null,
 actor_user_id uuid references auth.users(id) on delete set null,
 action text not null,
 entity_type text not null,
 entity_id text,
 metadata jsonb not null default '{}'::jsonb,
 created_at timestamptz not null default now()
);

create index farm_applications_status_created_idx on public.farm_applications(status,created_at desc);
create index farms_status_idx on public.farms(status);
create index memberships_farm_role_idx on public.farm_memberships(farm_id,role) where is_active;
create index ponds_farm_idx on public.ponds(farm_id);
create index audit_logs_farm_created_idx on public.audit_logs(farm_id,created_at desc);

create function private.is_platform_admin()
returns boolean language sql stable security invoker set search_path=''
as $$ select coalesce((auth.jwt()->'app_metadata'->>'platform_role')='PLATFORM_ADMIN',false); $$;

-- Private SECURITY DEFINER lookups avoid recursive RLS on membership policies.
-- Fixed empty search_path and fully-qualified objects prevent search_path attacks.
create function private.is_active_farm_member(target_farm_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select auth.uid() is not null and exists(
  select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.farm_id=target_farm_id and m.user_id=auth.uid() and m.is_active and f.status='ACTIVE'
 );
$$;
create function private.is_active_farm_owner(target_farm_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select auth.uid() is not null and exists(
  select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.farm_id=target_farm_id and m.user_id=auth.uid() and m.role='OWNER' and m.is_active and f.status='ACTIVE'
 );
$$;
revoke all on function private.is_active_farm_member(uuid) from public,anon;
revoke all on function private.is_active_farm_owner(uuid) from public,anon;
grant execute on function private.is_active_farm_member(uuid) to authenticated;
grant execute on function private.is_active_farm_owner(uuid) to authenticated;

-- Deferred invariant: a farm and its owner membership must be created in one transaction.
create function private.enforce_exactly_one_farm_owner()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare
 affected_farm_id uuid;
 affected_ids uuid[] := array[]::uuid[];
begin
 if tg_table_name='farms' then
  if tg_op<>'DELETE' then affected_ids:=array_append(affected_ids,new.id); end if;
  if tg_op<>'INSERT' then affected_ids:=array_append(affected_ids,old.id); end if;
 else
  if tg_op<>'DELETE' then affected_ids:=array_append(affected_ids,new.farm_id); end if;
  if tg_op<>'INSERT' then affected_ids:=array_append(affected_ids,old.farm_id); end if;
 end if;
 foreach affected_farm_id in array affected_ids loop
  if exists(select 1 from public.farms f where f.id=affected_farm_id)
     and (select count(*) from public.farm_memberships m where m.farm_id=affected_farm_id and m.role='OWNER')<>1 then
   raise exception 'Farm % must have exactly one owner membership',affected_farm_id
    using errcode='23514';
  end if;
 end loop;
 return null;
end;
$$;
revoke all on function private.enforce_exactly_one_farm_owner() from public,anon,authenticated,service_role;
create constraint trigger farms_require_one_owner
after insert or update or delete on public.farms
deferrable initially deferred for each row
execute function private.enforce_exactly_one_farm_owner();
create constraint trigger memberships_require_one_owner
after insert or update or delete on public.farm_memberships
deferrable initially deferred for each row
execute function private.enforce_exactly_one_farm_owner();

create function public.set_updated_at()
returns trigger language plpgsql security invoker set search_path=''
as $$ begin new.updated_at=now(); return new; end; $$;
create trigger farm_applications_updated before update on public.farm_applications for each row execute function public.set_updated_at();
create trigger farms_updated before update on public.farms for each row execute function public.set_updated_at();
create trigger memberships_updated before update on public.farm_memberships for each row execute function public.set_updated_at();
create trigger ponds_updated before update on public.ponds for each row execute function public.set_updated_at();

alter table public.farm_applications enable row level security;
alter table public.farms enable row level security;
alter table public.farm_memberships enable row level security;
alter table public.ponds enable row level security;
alter table public.audit_logs enable row level security;

-- Public applications go through a rate-limited Express route using a server-only key.
revoke all on public.farm_applications from anon,authenticated;
grant all on public.farm_applications to service_role;

create policy farms_admin_all on public.farms for all to authenticated
using(private.is_platform_admin()) with check(private.is_platform_admin());
create policy farms_member_read on public.farms for select to authenticated
using(private.is_active_farm_member(id));
create policy farms_owner_update on public.farms for update to authenticated
using(private.is_active_farm_owner(id)) with check(private.is_active_farm_owner(id));

create policy memberships_admin_all on public.farm_memberships for all to authenticated
using(private.is_platform_admin()) with check(private.is_platform_admin());
create policy memberships_self_read on public.farm_memberships for select to authenticated
using(user_id=(select auth.uid()));
create policy memberships_owner_manage on public.farm_memberships for all to authenticated
using(private.is_active_farm_owner(farm_id))
with check(private.is_active_farm_owner(farm_id) and role<>'OWNER');

create policy ponds_member_read on public.ponds for select to authenticated
using(private.is_active_farm_member(farm_id));
-- Manager write permissions are deliberately not granted until delegated action checks exist.
create policy ponds_owner_write on public.ponds for all to authenticated
using(private.is_active_farm_owner(farm_id))
with check(private.is_active_farm_owner(farm_id));

create policy audit_logs_admin_read on public.audit_logs for select to authenticated
using(private.is_platform_admin());
create policy audit_logs_owner_read on public.audit_logs for select to authenticated
using(farm_id is not null and private.is_active_farm_owner(farm_id));

grant select on public.farms,public.farm_memberships,public.ponds,public.audit_logs to authenticated;
grant update on public.farms to authenticated;
grant insert,update,delete on public.ponds,public.farm_memberships to authenticated;
grant all on public.farms,public.farm_memberships,public.ponds,public.audit_logs to service_role;
commit;
