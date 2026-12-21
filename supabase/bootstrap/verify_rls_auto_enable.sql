-- Local-only smoke test. Run after rls_auto_enable.sql in a disposable database.
-- The probe table is created in a transaction and rolled back at the end.
BEGIN;

DO $verify$
DECLARE
  probe_name text := 'rls_trigger_probe_' || pg_backend_pid() || '_' || txid_current();
  trigger_row record;
  function_row record;
  rls_enabled boolean;
BEGIN
  SELECT e.evtenabled, e.evtevent, e.evttags, e.evtfoid
  INTO trigger_row
  FROM pg_catalog.pg_event_trigger AS e
  WHERE e.evtname = 'ensure_rls';

  IF NOT FOUND
     OR trigger_row.evtenabled <> 'O'
     OR trigger_row.evtevent <> 'ddl_command_end'
     OR cardinality(trigger_row.evttags) IS DISTINCT FROM 3
     OR NOT coalesce(
       trigger_row.evttags @> ARRAY['CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO']::text[]
       AND trigger_row.evttags <@ ARRAY['CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO']::text[],
       false
     )
     OR trigger_row.evtfoid <> 'public.rls_auto_enable()'::regprocedure THEN
    RAISE EXCEPTION 'ensure_rls event trigger is absent or differs from expected definition';
  END IF;

  SELECT p.prosecdef,
         p.proconfig,
         p.proowner::regrole::text AS owner_name,
         l.lanname AS language_name,
         p.prorettype::regtype::text AS return_type
  INTO function_row
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_language AS l ON l.oid = p.prolang
  WHERE p.oid = 'public.rls_auto_enable()'::regprocedure;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'public.rls_auto_enable() does not exist';
  END IF;

  IF NOT function_row.prosecdef
     OR function_row.proconfig IS DISTINCT FROM ARRAY['search_path=pg_catalog']::text[]
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname=function_row.owner_name AND rolsuper)
     OR function_row.language_name <> 'plpgsql'
     OR function_row.return_type <> 'event_trigger' THEN
    RAISE EXCEPTION 'rls_auto_enable security attributes differ from expected definition';
  END IF;

  EXECUTE format('CREATE TABLE public.%I (id integer)', probe_name);

  SELECT c.relrowsecurity
  INTO rls_enabled
  FROM pg_catalog.pg_class AS c
  JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = probe_name;

  IF rls_enabled IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'ensure_rls did not enable RLS on its public table probe';
  END IF;

  IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon')
     AND has_function_privilege('anon', 'public.rls_auto_enable()', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon unexpectedly has EXECUTE on rls_auto_enable';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
     AND has_function_privilege('authenticated', 'public.rls_auto_enable()', 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated unexpectedly has EXECUTE on rls_auto_enable';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role')
     AND NOT has_function_privilege('service_role', 'public.rls_auto_enable()', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role is missing the hosted EXECUTE grant';
  END IF;
END;
$verify$;

ROLLBACK;
