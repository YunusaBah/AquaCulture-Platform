-- Verify the reported legacy RPC before replay. Migration 001 uses
-- CREATE OR REPLACE with the same input and return types; migration 004 later
-- replaces the transitional three-argument overload with the five-argument
-- claim-bound RPC in one transaction. This guard changes no objects or rows.
begin;

do $$
declare legacy_oid oid;
begin
 legacy_oid:=to_regprocedure('public.provision_approved_farm(uuid,uuid,text)');
 if legacy_oid is null then
  raise exception 'Expected legacy public.provision_approved_farm(uuid,uuid,text) before atomic replacement';
 end if;
 if pg_get_function_result(legacy_oid)<>'uuid' then
  raise exception 'Legacy provision_approved_farm return type differs from the migration 001 replacement';
 end if;
 if pg_get_function_arguments(legacy_oid)<>'target_application_id uuid, target_owner_user_id uuid, target_slug text' then
  raise exception 'Legacy provision_approved_farm argument names differ from the API migration contract';
 end if;
end;
$$;

commit;
