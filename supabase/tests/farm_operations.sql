-- Run with `supabase test db` against a disposable local database after migrations.
begin;
select plan(24);

select ok((select relrowsecurity from pg_class where oid='public.fish_species'::regclass),'fish species has RLS');
select ok((select relrowsecurity from pg_class where oid='public.feed_inventory'::regclass),'feed inventory has RLS');
select ok((select relrowsecurity from pg_class where oid='public.operational_population_movements'::regclass),'population ledger has RLS');
select ok((select relrowsecurity from pg_class where oid='public.stocking_events'::regclass),'stocking has RLS');
select ok((select relrowsecurity from pg_class where oid='public.feeding_events'::regclass),'feeding has RLS');
select ok((select relrowsecurity from pg_class where oid='public.water_quality_thresholds'::regclass),'thresholds have RLS');
select ok((select relrowsecurity from pg_class where oid='public.water_quality_readings'::regclass),'water readings have RLS');
select ok((select relrowsecurity from pg_class where oid='public.mortality_events'::regclass),'mortality has RLS');
select ok((select relrowsecurity from pg_class where oid='public.harvest_events'::regclass),'harvest has RLS');
select ok((select relrowsecurity from pg_class where oid='public.population_adjustments'::regclass),'population adjustments have RLS');
select is((select count(*)::integer from pg_policies where schemaname='public' and tablename in ('fish_species','feed_inventory','operational_population_movements','stocking_events','feeding_events','water_quality_thresholds','water_quality_readings','mortality_events','harvest_events','population_adjustments') and policyname like '%_member_read'),10,'every operations table has farm member read policy');
select ok((select not prosecdef from pg_proc where oid='public.record_stocking(uuid,uuid,integer,timestamp with time zone,numeric,text,numeric)'::regprocedure) and (select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='private.record_stocking(uuid,uuid,integer,timestamp with time zone,numeric,text,numeric)'::regprocedure),'stocking RPC public wrapper is invoker and private implementation is definer');
select ok((select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='public.record_mortality(uuid,uuid,integer,timestamp with time zone,text,text)'::regprocedure),'mortality RPC is security definer with fixed search path');
select ok((select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='public.record_harvest(uuid,uuid,integer,timestamp with time zone,text)'::regprocedure),'harvest RPC is security definer with fixed search path');
select ok((select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='public.record_feeding(uuid,text,numeric,text,timestamp with time zone,numeric,text,uuid)'::regprocedure),'feeding RPC is security definer with fixed search path');
select ok((select not prosecdef from pg_proc where oid='public.record_population_adjustment(uuid,uuid,integer,text)'::regprocedure) and (select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='private.record_population_adjustment(uuid,uuid,integer,text)'::regprocedure),'adjustment RPC public wrapper is invoker and private implementation is definer');
select ok((select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='public.receive_feed_inventory(text,text,numeric,numeric)'::regprocedure),'inventory receipt RPC is security definer with fixed search path');
select ok(has_function_privilege('authenticated','public.record_stocking(uuid,uuid,integer,timestamp with time zone,numeric,text,numeric)','execute'),'authenticated can call stocking RPC');
select ok(not has_function_privilege('anon','public.record_stocking(uuid,uuid,integer,timestamp with time zone,numeric,text,numeric)','execute'),'anonymous cannot call stocking RPC');
select ok(not has_table_privilege('authenticated','public.operational_population_movements','UPDATE') and not has_table_privilege('authenticated','public.operational_population_movements','DELETE'),'population ledger cannot be edited directly');
select ok(not has_table_privilege('authenticated','public.stocking_events','UPDATE') and not has_table_privilege('authenticated','public.stocking_events','DELETE'),'stocking source history cannot be edited directly');
select ok(exists(select 1 from pg_constraint where conrelid='public.mortality_events'::regclass and contype='c' and pg_get_constraintdef(oid) like '%quantity > 0%'),'mortality quantity has positive constraint');
select ok(exists(select 1 from pg_trigger where tgrelid='public.feeding_events'::regclass and not tgisinternal and tgname='feeding_events_audit'),'feeding changes have audit trigger');

select ok(not has_function_privilege('anon','private.seed_production_batch()','execute') and not has_function_privilege('authenticated','private.seed_production_batch()','execute'),'internal batch trigger cannot be invoked directly by API roles');

select * from finish();
rollback;
