-- Supabase project event trigger: preserve the postgres-owned event trigger,
-- but prevent calling its SECURITY DEFINER function through the public Data API.
begin;
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
commit;
