-- Read-only assertions for the existing AquaCulture hosted database.
-- Safe to run against the shared project: this file performs catalog reads only.
-- Execute with: psql "$AQUACULTURE_SUPABASE_DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/cloud_foundation_smoke.sql

begin;

do $$
declare
  missing_tables text[];
  unsecured_tables text[];
  missing_policies text[];
  migration_count integer;
begin
  select array_agg(required.table_name order by required.table_name)
    into missing_tables
  from (values
    ('application_payments'),
    ('audit_logs'),
    ('farm_applications'),
    ('farm_memberships'),
    ('farms'),
    ('ponds')
  ) as required(table_name)
  where not exists (
    select 1 from information_schema.tables t
    where t.table_schema = 'public'
      and t.table_name = required.table_name
      and t.table_type = 'BASE TABLE'
  );

  if missing_tables is not null then
    raise exception 'Missing required foundation tables: %', array_to_string(missing_tables, ', ');
  end if;

  select array_agg(required.table_name order by required.table_name)
    into unsecured_tables
  from (values
    ('application_payments'),
    ('audit_logs'),
    ('farm_applications'),
    ('farm_memberships'),
    ('farms'),
    ('ponds')
  ) as required(table_name)
  join pg_namespace n on n.nspname = 'public'
  join pg_class c on c.relnamespace = n.oid and c.relname = required.table_name
  where not c.relrowsecurity;

  if unsecured_tables is not null then
    raise exception 'RLS is not enabled on: %', array_to_string(unsecured_tables, ', ');
  end if;

  select count(*) into migration_count
  from supabase_migrations.schema_migrations
  where name in (
    'platform_foundation_202612180001',
    'payment_and_provisioning_202612180002',
    'restrict_farm_owner_updates_202612180003',
    'add_foreign_key_indexes_202612180004',
    'lock_down_rls_auto_enable_rpc_202612180005'
  );

  if migration_count <> 5 then
    raise exception 'Expected 5 reviewed foundation migrations; found %', migration_count;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.farm_memberships'::regclass
      and contype = 'u'
      and pg_get_constraintdef(oid) ilike '%(user_id)%'
  ) then
    raise exception 'Farm membership uniqueness constraint is missing';
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.farms'::regclass
      and contype = 'u'
      and pg_get_constraintdef(oid) ilike '%(application_id)%'
  ) then
    raise exception 'Farm application uniqueness constraint is missing';
  end if;

  if has_function_privilege('anon', 'public.rls_auto_enable()', 'execute')
     or has_function_privilege('authenticated', 'public.rls_auto_enable()', 'execute') then
    raise exception 'rls_auto_enable must not be executable by anon or authenticated';
  end if;
end
$$;

rollback;
