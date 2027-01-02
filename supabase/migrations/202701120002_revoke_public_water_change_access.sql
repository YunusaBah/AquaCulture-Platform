begin;
revoke all on table public.water_change_records from public, anon;
grant select, insert, update, delete on table public.water_change_records to authenticated;
commit;
