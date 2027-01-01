begin;

-- Restore the single-farm initializer on projects that are missing the RPC.
-- The administrator identity check is tied to the configured platform admin
-- by private.is_platform_admin(); no Auth user is created or modified here.
create or replace function public.admin_initialize_aqua_gambia_farm()
returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
 farm_id uuid;
 farm_count integer;
begin
 if auth.uid() is null or not private.is_platform_admin() then
  raise exception 'Platform administrator required' using errcode='42501';
 end if;

 -- Serialize retries and concurrent requests before checking the singleton.
 perform pg_advisory_xact_lock(740202701070001::bigint);
 select count(*) into farm_count from public.farms;
 if farm_count=1 then
  select id into farm_id from public.farms limit 1;
  return farm_id;
 elsif farm_count>1 then
  raise exception 'Multiple farm records require manual reconciliation' using errcode='23514';
 end if;

 -- Only the required name is initialized. Location and contact details remain
 -- available for later completion in farm settings.
 insert into public.farms(name,slug,location,status)
 values('Aqua Gambia','aqua-gambia','', 'ACTIVE')
 returning id into farm_id;
 insert into public.farm_memberships(farm_id,user_id,role,is_active,permissions,created_by)
 values(farm_id,auth.uid(),'OWNER',true,'{}'::jsonb,auth.uid());
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(farm_id,auth.uid(),'AQUA_GAMBIA_WORKSPACE_INITIALIZED','farm',farm_id::text,'{}'::jsonb);
 return farm_id;
end
$$;

revoke all on function public.admin_initialize_aqua_gambia_farm() from public,anon;
grant execute on function public.admin_initialize_aqua_gambia_farm() to authenticated;
notify pgrst, 'reload schema';

commit;
