-- Run with `supabase test db` against an isolated local database after migrations.
begin;
select plan(30);

select ok((select relrowsecurity from pg_class where oid='public.production_batches'::regclass),'batches have RLS');
select ok((select relrowsecurity from pg_class where oid='public.feed_purchase_lots'::regclass),'feed lots have RLS');
select ok((select relrowsecurity from pg_class where oid='public.production_cost_ledger'::regclass),'cost ledger has RLS');
select ok((select relrowsecurity from pg_class where oid='public.feed_consumption_lots'::regclass),'lot consumption has RLS');
select ok((select relrowsecurity from pg_class where oid='public.feed_cost_allocations'::regclass),'feed cost allocations have RLS');
select ok((select relrowsecurity from pg_class where oid='public.production_expenses'::regclass),'production expenses have RLS');
select ok((select relrowsecurity from pg_class where oid='public.production_population_allocations'::regclass),'population allocations have RLS');
select ok((select relrowsecurity from pg_class where oid='public.production_event_allocations'::regclass),'mortality and harvest allocations have RLS');
select ok(exists(select 1 from pg_constraint where conrelid='public.production_batches'::regclass and contype='u' and pg_get_constraintdef(oid) like '%stocking_event_id%'),'one batch per stocking event');
select ok(exists(select 1 from pg_constraint where conrelid='public.production_cost_ledger'::regclass and contype='u'),'ledger source entries are idempotent per batch/type/source');
select ok(exists(select 1 from pg_constraint where conrelid='public.feed_purchase_lots'::regclass and contype='c' and pg_get_constraintdef(oid) like '%quantity_remaining%'),'remaining lot quantity is constrained');
select ok(exists(select 1 from pg_constraint where conrelid='public.production_batches'::regclass and contype='c' and pg_get_constraintdef(oid) like '%live_quantity%'),'batch live count is nonnegative');
select ok((select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='public.receive_feed_lot(text,text,text,text,numeric,text,numeric,numeric,timestamp with time zone,text,text,text)'::regprocedure),'feed receipt RPC has fixed search path');
select ok((select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='public.record_costed_feeding(uuid,text,text,numeric,text,timestamp with time zone,text,uuid,text,text)'::regprocedure),'FIFO feeding RPC has fixed search path');
select ok((select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='public.record_costed_mortality(uuid,uuid,integer,timestamp with time zone,text,text,uuid)'::regprocedure),'mortality costing RPC has fixed search path');
select ok((select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='public.record_costed_harvest(uuid,uuid,integer,timestamp with time zone,text,uuid,numeric,numeric,numeric)'::regprocedure),'harvest costing RPC has fixed search path');
select ok((select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='public.record_production_expense(uuid,text,numeric,timestamp with time zone,text)'::regprocedure),'expense RPC has fixed search path');
select ok(has_function_privilege('authenticated','public.record_costed_feeding(uuid,text,text,numeric,text,timestamp with time zone,text,uuid,text,text)','execute'),'authenticated may record FIFO feed use');
select ok(not has_function_privilege('anon','public.record_costed_feeding(uuid,text,text,numeric,text,timestamp with time zone,text,uuid,text,text)','execute'),'anonymous users cannot record feed use');
select ok(not has_table_privilege('authenticated','public.production_cost_ledger','INSERT') and not has_table_privilege('authenticated','public.production_cost_ledger','UPDATE'),'cost ledger cannot be edited directly');
select ok(not has_function_privilege('authenticated','public.record_mortality(uuid,uuid,integer,timestamp with time zone,text,text)','execute'),'legacy mortality RPC cannot bypass batch costing');
select ok(not has_function_privilege('authenticated','public.record_harvest(uuid,uuid,integer,timestamp with time zone,text)','execute'),'legacy harvest RPC cannot bypass batch costing');
select ok(not has_function_privilege('authenticated','public.record_feeding(uuid,text,numeric,text,timestamp with time zone,numeric,text,uuid)','execute'),'legacy feeding RPC cannot bypass FIFO lot consumption');
select ok(not has_function_privilege('authenticated','public.receive_feed_inventory(text,text,numeric,numeric)','execute'),'legacy pooled inventory receipt is disabled');
select ok(has_function_privilege('authenticated','public.record_manual_feeding(uuid,text,text,numeric,text,timestamp with time zone,text,uuid)','execute'),'manual feeding RPC remains available and explicitly uncosted');
select ok((select reloptions @> array['security_invoker=true'] from pg_class where oid='public.feed_lot_reconciliation'::regclass),'feed reconciliation view runs as caller');
select ok((select reloptions @> array['security_invoker=true'] from pg_class where oid='public.production_batch_reconciliation'::regclass),'batch reconciliation view runs as caller');
select ok((select prosecdef and coalesce(array_to_string(proconfig,','),'') like '%search_path=%' from pg_proc where oid='public.get_production_cost_period(timestamp with time zone,timestamp with time zone,text,uuid)'::regprocedure),'period report RPC has fixed search path');
select ok(has_function_privilege('authenticated','public.get_production_cost_period(timestamp with time zone,timestamp with time zone,text,uuid)','execute'),'authenticated can read bounded production cost periods');
select ok(not has_function_privilege('anon','public.get_production_cost_period(timestamp with time zone,timestamp with time zone,text,uuid)','execute'),'anonymous users cannot read production cost periods');

select * from finish();
rollback;
