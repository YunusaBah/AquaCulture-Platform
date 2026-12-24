-- Run with `supabase test db` against an isolated local database after migrations.
begin;
select plan(10);

select ok((select relrowsecurity from pg_class where oid='public.farm_cash_transactions'::regclass),'cash transaction ledger has RLS');
select is((select count(*)::integer from pg_policies where schemaname='public' and tablename='farm_cash_transactions' and policyname in ('farm_cash_transactions_read','farm_cash_transactions_insert')),2,'cash rows have scoped read/write policies');
select ok((select indexdef like '%farm_id%transaction_date%' from pg_indexes where schemaname='public' and indexname='farm_cash_transactions_farm_date_idx'),'cash history has a farm and date index');
select ok(exists(select 1 from pg_index i join pg_class c on c.oid=i.indexrelid where c.relname='farm_cash_transactions_link_unique_idx' and i.indisunique and i.indpred is not null),'linked payments cannot be recorded twice');
select ok(exists(select 1 from pg_index i join pg_class c on c.oid=i.indexrelid where c.relname='farm_cash_transactions_reversal_unique_idx' and i.indisunique and i.indpred is not null),'a cash transaction can be reversed once');
select ok((select prosecdef from pg_proc where oid='public.record_farm_cash_transaction(text,date,numeric,text,text,text,text,uuid)'::regprocedure),'record RPC is security definer');
select ok((select prosecdef from pg_proc where oid='public.reverse_farm_cash_transaction(uuid,text,date)'::regprocedure),'reversal RPC is security definer');
select ok(position('private.has_farm_cash_permission' in pg_get_functiondef('public.record_farm_cash_transaction(text,date,numeric,text,text,text,text,uuid)'::regprocedure))>0,'record RPC derives farm from active authorized membership');
select ok(position('private.has_farm_cash_permission' in pg_get_functiondef('public.get_farm_cash_summary(date,date)'::regprocedure))>0 and position('reversal' in lower(pg_get_functiondef('public.get_farm_cash_summary(date,date)'::regprocedure)))>0,'date totals are farm scoped and account for reversals');
select ok(not has_table_privilege('authenticated','public.farm_cash_transactions','UPDATE') and not has_table_privilege('authenticated','public.farm_cash_transactions','DELETE'),'cash history cannot be silently updated or deleted');

select * from finish();
rollback;
