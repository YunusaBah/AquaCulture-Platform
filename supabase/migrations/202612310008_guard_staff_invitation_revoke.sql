-- Do not revoke a PENDING staff invitation while the external Auth call may
-- still be in flight. A SENT row has a recorded Auth user and can be revoked
-- explicitly; no Auth user or membership is deleted by this function.
begin;

create or replace function public.cancel_farm_staff_invitation(
 p_invitation_id uuid,
 p_reason text default 'REVOKED'
) returns void
language plpgsql security definer set search_path=''
as $$
declare fid uuid; invitation_row public.farm_staff_invitations%rowtype;
begin
 fid:=private.require_active_farm_owner();
 if p_reason is distinct from 'REVOKED' then
  raise exception 'Only explicit revocation of a recorded invitation is supported' using errcode='22023';
 end if;
 update public.farm_staff_invitations
  set status='REVOKED',revoked_at=now()
  where id=p_invitation_id and farm_id=fid and status='SENT'
  returning * into invitation_row;
 if not found then
  raise exception 'Only a recorded SENT staff invitation can be revoked' using errcode='23514';
 end if;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(fid,auth.uid(),'STAFF_INVITATION_REVOKED','farm_staff_invitation',invitation_row.id::text,
  jsonb_build_object('email',invitation_row.email));
end;
$$;

revoke all on function public.cancel_farm_staff_invitation(uuid,text) from public,anon;
grant execute on function public.cancel_farm_staff_invitation(uuid,text) to authenticated;

notify pgrst, 'reload schema';
commit;
