-- Trigger functions are invoked by their owning triggers; API roles do not
-- need direct EXECUTE privileges on this internal trigger implementation.
begin;
revoke all on function private.seed_production_batch() from public, anon, authenticated, service_role;
commit;
