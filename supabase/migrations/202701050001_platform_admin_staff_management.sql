begin;

-- Do not let this migration's administrator checks rely on role metadata
-- alone. Keep the email check aligned with the configured initial admin.
create or replace function private.is_platform_admin()
returns boolean language sql stable security invoker set search_path=''
as $$
 select coalesce(
  auth.jwt()->'app_metadata'->>'platform_role'='PLATFORM_ADMIN'
  and lower(auth.jwt()->>'email')='aquagambia761@gmail.com',false
 );
$$;

-- Platform administrators inherit operational read/write authorization for
-- active farms. Membership rows and farm ownership remain unchanged.
create or replace function private.has_farm_permission(target_farm_id uuid, permission_key text)
returns boolean language sql stable security definer set search_path=''
as $$
 select (private.is_platform_admin() and exists(
   select 1 from public.farms f where f.id=target_farm_id and f.status='ACTIVE'
 )) or (auth.uid() is not null and exists(
  select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.farm_id=target_farm_id and m.user_id=auth.uid() and m.is_active and f.status='ACTIVE'
  and (m.role='OWNER' or coalesce((m.permissions->>permission_key)::boolean,false)
   or (permission_key='operations.write' and (coalesce((m.permissions->>'species.write')::boolean,false) or coalesce((m.permissions->>'stocking.write')::boolean,false) or coalesce((m.permissions->>'feeding.write')::boolean,false) or coalesce((m.permissions->>'inventory.write')::boolean,false) or coalesce((m.permissions->>'mortality.write')::boolean,false) or coalesce((m.permissions->>'water_quality.write')::boolean,false) or coalesce((m.permissions->>'harvest.write')::boolean,false)))
   or (permission_key='operations.manage' and (coalesce((m.permissions->>'species.write')::boolean,false) or coalesce((m.permissions->>'inventory.write')::boolean,false) or coalesce((m.permissions->>'water_quality.manage')::boolean,false)))
   or (permission_key in ('stocking.read','feeding.read','mortality.read','harvest.read','population.read') and coalesce((m.permissions->>'financial_reports.read')::boolean,false))
   or (permission_key like '%.read' and permission_key not in ('financial_reports.read','staff.manage') and coalesce((m.permissions->>'reports.read')::boolean,false))
  )
 ))
$$;
revoke all on function private.has_farm_permission(uuid,text) from public,anon;
grant execute on function private.has_farm_permission(uuid,text) to authenticated;

-- Keep member writes behind the existing administrator-only RLS policies.
grant update on public.farm_memberships to authenticated;

drop policy if exists farm_staff_invitations_admin_read on public.farm_staff_invitations;
create policy farm_staff_invitations_admin_read on public.farm_staff_invitations
 for select to authenticated using(private.is_platform_admin());

create or replace function public.admin_create_farm_staff_invitation(
 p_farm_id uuid,p_email text,p_role public.farm_member_role,p_permissions jsonb default '{}'::jsonb
) returns uuid language plpgsql security definer set search_path=''
as $$
declare invitation_id uuid; normalized_email text;
begin
 if not private.is_platform_admin() then raise exception 'Platform administrator required' using errcode='42501'; end if;
 normalized_email:=lower(btrim(p_email));
 if not exists(select 1 from public.farms where id=p_farm_id and status='ACTIVE')
  or normalized_email is null or char_length(normalized_email)>254
  or normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
  or p_role is null or p_role not in ('MANAGER','WORKER')
  or not private.valid_staff_permissions(coalesce(p_permissions,'{}'::jsonb)) then
  raise exception 'Invalid staff invitation' using errcode='22023';
 end if;
 if exists(select 1 from public.farm_memberships where user_id in (select id from auth.users where lower(email)=normalized_email)) then
  raise exception 'This email already has farm access' using errcode='23505';
 end if;
 insert into public.farm_staff_invitations(farm_id,email,role,permissions,invited_by)
 values(p_farm_id,normalized_email,p_role,coalesce(p_permissions,'{}'::jsonb),auth.uid()) returning id into invitation_id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(p_farm_id,auth.uid(),'STAFF_INVITATION_CREATED','farm_staff_invitation',invitation_id::text,
  jsonb_build_object('email',normalized_email,'role',p_role,'source','platform_admin'));
 return invitation_id;
end $$;
revoke all on function public.admin_create_farm_staff_invitation(uuid,text,public.farm_member_role,jsonb) from public,anon;
grant execute on function public.admin_create_farm_staff_invitation(uuid,text,public.farm_member_role,jsonb) to authenticated;

commit;
