-- Run with `supabase test db` against a disposable local database after migrations.
begin;
select plan(17);

select ok((select relrowsecurity from pg_class where oid='public.user_notifications'::regclass),'notifications have RLS');
select is((select count(*)::integer from pg_policies where schemaname='public' and tablename='user_notifications' and policyname in ('user_notifications_select_own','user_notifications_update_own')),2,'notifications have read and update policies');
select ok((select qual like '%auth.uid()%' from pg_policies where schemaname='public' and tablename='user_notifications' and policyname='user_notifications_select_own'),'notification read policy is scoped to auth.uid');
select ok((select indexdef like '%WHERE (read_at IS NULL)%' from pg_indexes where schemaname='public' and indexname='user_notifications_unread_idx'),'unread notifications have a partial index');
select ok(exists(select 1 from pg_trigger where tgrelid='public.marketplace_orders'::regclass and tgname='marketplace_order_notification' and not tgisinternal),'order submissions create notifications');
select ok(exists(select 1 from pg_trigger where tgrelid='public.marketplace_orders'::regclass and tgname='marketplace_order_status_notification' and not tgisinternal),'order status changes create notifications');
select ok(exists(select 1 from pg_trigger where tgrelid='public.farm_applications'::regclass and tgname='farm_application_notification' and not tgisinternal),'application changes notify platform admins');
select ok((select prosecdef from pg_proc where oid='public.marketplace_submit_checkout(uuid,text,text,jsonb)'::regprocedure),'checkout remains a security definer function');
select ok(exists(select 1 from information_schema.columns where table_schema='public' and table_name='marketplace_listings' and column_name='delivery_fee_gmd' and is_nullable='NO'),'listing delivery fee is required and defaults to zero');
select ok(exists(select 1 from information_schema.columns where table_schema='public' and table_name='marketplace_orders' and column_name='delivery_fee_gmd'),'farm order stores delivery fee snapshot');
select ok(exists(select 1 from information_schema.columns where table_schema='public' and table_name='marketplace_order_items' and column_name='delivery_fee_gmd'),'order item stores delivery fee snapshot');
select ok(exists(select 1 from pg_constraint where conrelid='public.marketplace_listings'::regclass and contype='c' and pg_get_constraintdef(oid) like '%delivery_available%delivery_fee_gmd%'),'unavailable delivery cannot retain a nonzero listing fee');
select ok(position('line_fee:=case when p_fulfilment=''DELIVERY'' then listing.delivery_fee_gmd else 0 end' in pg_get_functiondef('public.marketplace_submit_checkout(uuid,text,text,jsonb)'::regprocedure))>0,'checkout calculates server-side delivery fee and waives collection');
select ok(position('for update' in lower(pg_get_functiondef('public.marketplace_submit_checkout(uuid,text,text,jsonb)'::regprocedure)))>0,'checkout retains listing row locks for stock reservation');

select ok((select relrowsecurity from pg_class where oid='public.customer_profiles'::regclass),'customer profiles have RLS');
select is((select count(*)::integer from pg_policies where schemaname='public' and tablename='customer_profiles' and policyname in ('customer_profiles_self_read','customer_profiles_self_insert','customer_profiles_self_update')),3,'customer profiles have owner-scoped policies');
select ok(position('email_confirmed_at' in pg_get_functiondef('public.marketplace_submit_checkout(uuid,text,text,jsonb)'::regprocedure))=0 and position('delivery_address' in pg_get_functiondef('public.marketplace_submit_checkout(uuid,text,text,jsonb)'::regprocedure))>0 and position('^\\+220[0-9]{9}

select * from finish();
rollback;
select ok(position('email_confirmed_at' in pg_get_functiondef('public.marketplace_submit_checkout(uuid,text,text,jsonb)'::regprocedure))=0 and position('delivery_address' in pg_get_functiondef('public.marketplace_submit_checkout(uuid,text,text,jsonb)'::regprocedure))>0 and position('^\+220[0-9]{9}$' in pg_get_functiondef('public.marketplace_submit_checkout(uuid,text,text,jsonb)'::regprocedure))>0,'checkout does not require email verification, validates Gambian phone and snapshots customer delivery contact');

select * from finish();
rollback;
