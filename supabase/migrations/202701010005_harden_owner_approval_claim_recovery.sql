-- Prevent reopening any approval generation that has already recorded an Auth
-- user, and revalidate application/payment eligibility at invitation dispatch.
-- Historical migrations remain unchanged; no application, payment, or Auth row
-- is deleted or rewritten by this migration.
begin;

create or replace function public.claim_application_approval(
 target_application_id uuid,
 target_actor_user_id uuid,
 p_owner_email text
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare
 app_row public.farm_applications%rowtype;
 claim_row private.farm_application_approval_claims%rowtype;
 normalized_email text;
 previous_state text;
 event_name text;
begin
 select * into app_row from public.farm_applications where id=target_application_id for update;
 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 normalized_email:=lower(btrim(p_owner_email));
 if target_actor_user_id is null or not exists(select 1 from auth.users where id=target_actor_user_id)
    or normalized_email is null or normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
    or char_length(normalized_email)>254 then
  raise exception 'A valid owner email and administrator are required' using errcode='22023';
 end if;

 select * into claim_row from private.farm_application_approval_claims
  where application_id=target_application_id for update;

 if claim_row.application_id is not null and (
    claim_row.state='RELEASED' and claim_row.invited_user_id is not null
    or exists(select 1 from private.farm_application_approval_claim_events e
      where e.application_id=target_application_id
        and e.event_type='OWNER_APPROVAL_CLAIM_RELEASED'
        and e.invited_user_id is not null)
 ) then
  raise exception 'A released claim has an existing Auth user; automatic claim reopening is blocked' using errcode='23514';
 end if;

 if claim_row.application_id is not null and claim_row.state<>'RELEASED' then
  if claim_row.owner_email<>normalized_email then
   raise exception 'An approval claim already exists for a different owner email' using errcode='23505';
  end if;
  if claim_row.state='COMPLETED' then
   if claim_row.farm_id is null or not exists(
    select 1 from public.farms f join public.farm_memberships m on m.farm_id=f.id
    where f.id=claim_row.farm_id and f.application_id=target_application_id
      and m.user_id=claim_row.invited_user_id and m.role='OWNER' and m.is_active
   ) then raise exception 'Completed approval is missing its farm or owner membership' using errcode='23514'; end if;
   insert into private.farm_application_approval_claim_events
    (application_id,claim_token,claim_generation,owner_email,from_state,to_state,event_type,actor_user_id,invited_user_id,farm_id)
   values(target_application_id,claim_row.claim_token,claim_row.claim_generation,claim_row.owner_email,
    claim_row.state,claim_row.state,'APPROVAL_REPLAYED',target_actor_user_id,claim_row.invited_user_id,claim_row.farm_id);
   insert into public.audit_logs(actor_user_id,farm_id,action,entity_type,entity_id,metadata)
   values(target_actor_user_id,claim_row.farm_id,'FARM_APPROVAL_REPLAYED','farm_application',target_application_id::text,
    jsonb_build_object('claim_generation',claim_row.claim_generation,'farm_id',claim_row.farm_id));
   return jsonb_build_object('claim_token',claim_row.claim_token,'claim_generation',claim_row.claim_generation,
    'owner_email',claim_row.owner_email,'farm_name',app_row.farm_name,'state',claim_row.state,
    'invited_user_id',claim_row.invited_user_id,'farm_id',claim_row.farm_id);
  end if;
  if app_row.status<>'PAYMENT_REVIEW' or not exists(
   select 1 from public.application_payments p where p.application_id=target_application_id and p.status='VERIFIED'
  ) then raise exception 'Application must remain in payment review with a verified payment' using errcode='23514'; end if;
  if exists(select 1 from auth.users u join public.farm_memberships m on m.user_id=u.id where lower(u.email)=normalized_email) then
   raise exception 'Owner account already belongs to a farm' using errcode='23505';
  end if;
  insert into private.farm_application_approval_claim_events
   (application_id,claim_token,claim_generation,owner_email,from_state,to_state,event_type,actor_user_id,invited_user_id,farm_id)
  values(target_application_id,claim_row.claim_token,claim_row.claim_generation,claim_row.owner_email,
   claim_row.state,claim_row.state,'APPROVAL_CLAIM_RESUMED',target_actor_user_id,claim_row.invited_user_id,claim_row.farm_id);
  return jsonb_build_object('claim_token',claim_row.claim_token,'claim_generation',claim_row.claim_generation,
   'owner_email',claim_row.owner_email,'farm_name',app_row.farm_name,'state',claim_row.state,
   'invited_user_id',claim_row.invited_user_id,'farm_id',claim_row.farm_id);
 end if;

 if app_row.status<>'PAYMENT_REVIEW' then raise exception 'Application must be under payment review' using errcode='23514'; end if;
 if not exists(select 1 from public.application_payments p where p.application_id=target_application_id and p.status='VERIFIED') then
  raise exception 'A verified payment is required before owner invitation' using errcode='23514';
 end if;
 if exists(select 1 from auth.users u join public.farm_memberships m on m.user_id=u.id where lower(u.email)=normalized_email) then
  raise exception 'Owner account already belongs to a farm' using errcode='23505';
 end if;

 if claim_row.application_id is null then
  insert into private.farm_application_approval_claims(application_id,owner_email,claimed_by,state)
  values(target_application_id,normalized_email,target_actor_user_id,'CLAIMED') returning * into claim_row;
  event_name:='OWNER_APPROVAL_CLAIMED';
  previous_state:=null;
 else
  previous_state:=claim_row.state;
  update private.farm_application_approval_claims set
   owner_email=normalized_email,claim_token=gen_random_uuid(),claimed_by=target_actor_user_id,
   invited_user_id=null,farm_id=null,state='CLAIMED',claim_generation=claim_generation+1,
   claimed_at=now(),invited_at=null,completed_at=null,invitation_started_at=null,
   released_at=null,released_by=null,release_reason=null,invitation_outcome_confirmed=false
  where application_id=target_application_id returning * into claim_row;
  event_name:='OWNER_APPROVAL_CLAIM_REOPENED';
 end if;
 insert into private.farm_application_approval_claim_events
  (application_id,claim_token,claim_generation,owner_email,from_state,to_state,event_type,actor_user_id)
 values(target_application_id,claim_row.claim_token,claim_row.claim_generation,claim_row.owner_email,
  previous_state,'CLAIMED',event_name,target_actor_user_id);
 insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata)
 values(target_actor_user_id,event_name,'farm_application',target_application_id::text,
  jsonb_build_object('owner_email',normalized_email,'claim_generation',claim_row.claim_generation));
 return jsonb_build_object('claim_token',claim_row.claim_token,'claim_generation',claim_row.claim_generation,
  'owner_email',claim_row.owner_email,'farm_name',app_row.farm_name,'state',claim_row.state,
  'invited_user_id',claim_row.invited_user_id,'farm_id',claim_row.farm_id);
end;
$$;

create or replace function public.begin_application_owner_invitation(
 target_application_id uuid,
 target_claim_token uuid,
 target_actor_user_id uuid
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare app_row public.farm_applications%rowtype; claim_row private.farm_application_approval_claims%rowtype; dispatch boolean:=false;
begin
 select * into app_row from public.farm_applications where id=target_application_id for update;
 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 select * into claim_row from private.farm_application_approval_claims
  where application_id=target_application_id and claim_token=target_claim_token for update;
 if not found then raise exception 'Current owner approval claim not found' using errcode='P0002'; end if;
 if target_actor_user_id is null or not exists(select 1 from auth.users where id=target_actor_user_id) then
  raise exception 'A valid administrator is required' using errcode='22023';
 end if;
 if exists(select 1 from private.farm_application_approval_claim_events e
    where e.application_id=target_application_id
      and e.event_type='OWNER_APPROVAL_CLAIM_RELEASED'
      and e.invited_user_id is not null) then
  raise exception 'A released claim has a previously invited Auth user; dispatch is blocked for manual reconciliation' using errcode='23514';
 end if;
 if claim_row.state='CLAIMED' then
  if app_row.status<>'PAYMENT_REVIEW' then
   raise exception 'Application must remain in payment review before invitation dispatch' using errcode='23514';
  end if;
  if not exists(select 1 from public.application_payments p
      where p.application_id=target_application_id and p.status='VERIFIED') then
   raise exception 'A verified payment is required before invitation dispatch' using errcode='23514';
  end if;
  update private.farm_application_approval_claims
   set state='INVITING',invitation_started_at=now(),invitation_outcome_confirmed=false
   where application_id=target_application_id and claim_token=target_claim_token returning * into claim_row;
  if not found then raise exception 'Current owner approval claim not found' using errcode='P0002'; end if;
  dispatch:=true;
  insert into private.farm_application_approval_claim_events
   (application_id,claim_token,claim_generation,owner_email,from_state,to_state,event_type,actor_user_id)
  values(target_application_id,claim_row.claim_token,claim_row.claim_generation,claim_row.owner_email,
   'CLAIMED','INVITING','OWNER_INVITATION_DISPATCH_STARTED',target_actor_user_id);
  insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata)
  values(target_actor_user_id,'OWNER_INVITATION_DISPATCH_STARTED','farm_application',target_application_id::text,
   jsonb_build_object('claim_generation',claim_row.claim_generation));
 elsif claim_row.state not in ('INVITING','INVITED','COMPLETED') then
  raise exception 'Owner approval claim cannot send an invitation in its current state' using errcode='23514';
 end if;
 return jsonb_build_object('state',claim_row.state,'dispatch_allowed',dispatch,
  'owner_email',claim_row.owner_email,'claim_token',claim_row.claim_token,
  'invited_user_id',claim_row.invited_user_id,'farm_id',claim_row.farm_id,
  'invitation_started_at',claim_row.invitation_started_at);
end;
$$;

create or replace function public.release_application_approval_claim(
 target_application_id uuid,
 target_actor_user_id uuid,
 p_reason text
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare claim_row private.farm_application_approval_claims%rowtype;
begin
 perform 1 from public.farm_applications where id=target_application_id for update;
 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 select * into claim_row from private.farm_application_approval_claims
  where application_id=target_application_id for update;
 if not found then raise exception 'Owner approval claim not found' using errcode='P0002'; end if;
 if target_actor_user_id is null or not exists(select 1 from auth.users where id=target_actor_user_id)
    or char_length(btrim(coalesce(p_reason,'')))<10 or char_length(p_reason)>500 then
  raise exception 'A valid administrator and recovery reason of at least 10 characters are required' using errcode='22023';
 end if;
 if claim_row.state<>'CLAIMED' or claim_row.invited_user_id is not null then
  raise exception 'Only an undispatched CLAIMED owner approval can be released; preserve invited Auth associations' using errcode='23514';
 end if;
 if exists(select 1 from private.farm_application_approval_claim_events e
    where e.application_id=target_application_id
      and e.event_type='OWNER_APPROVAL_CLAIM_RELEASED'
      and e.invited_user_id is not null) then
  raise exception 'Claim history contains an invited Auth user; release is blocked for manual reconciliation' using errcode='23514';
 end if;
 update private.farm_application_approval_claims
  set state='RELEASED',released_at=now(),released_by=target_actor_user_id,release_reason=btrim(p_reason)
  where application_id=target_application_id returning * into claim_row;
 insert into private.farm_application_approval_claim_events
  (application_id,claim_token,claim_generation,owner_email,from_state,to_state,event_type,actor_user_id,reason)
 values(target_application_id,claim_row.claim_token,claim_row.claim_generation,claim_row.owner_email,
  'CLAIMED','RELEASED','OWNER_APPROVAL_CLAIM_RELEASED',target_actor_user_id,btrim(p_reason));
 insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata)
 values(target_actor_user_id,'OWNER_APPROVAL_CLAIM_RELEASED','farm_application',target_application_id::text,
  jsonb_build_object('claim_generation',claim_row.claim_generation,'from','CLAIMED','reason',btrim(p_reason)));
 return jsonb_build_object('state',claim_row.state,'claim_generation',claim_row.claim_generation);
end;
$$;

revoke all on function public.claim_application_approval(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.begin_application_owner_invitation(uuid,uuid,uuid) from public,anon,authenticated;
revoke all on function public.release_application_approval_claim(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.claim_application_approval(uuid,uuid,text) to service_role;
grant execute on function public.begin_application_owner_invitation(uuid,uuid,uuid) to service_role;
grant execute on function public.release_application_approval_claim(uuid,uuid,text) to service_role;

notify pgrst, 'reload schema';
commit;
