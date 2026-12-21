-- Supabase project event trigger: preserve the postgres-owned event trigger,
-- but prevent calling its SECURITY DEFINER function through the public Data API.
begin;
-- Hosted projects provision this event-trigger helper outside this migration
-- chain. A fresh isolated Supabase database may not have it yet; in that case
-- there is no Data API function privilege to revoke. Keep the production ACL
-- lockdown unchanged whenever the helper exists.
do $$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    execute 'revoke execute on function public.rls_auto_enable() from public, anon, authenticated';
  end if;
end $$;
commit;
