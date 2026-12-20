-- Make owner approval claims resumable and explicitly recoverable across the
-- PostgreSQL / Supabase Auth transaction boundary. Preserve prior attempts.
begin;

alter table private.farm_application_approval_claims
 add column if not exists claim_generation integer not null default 1 check (claim_generation > 0),
 add column if not exists invitation_started_at timestamptz,
 add column if not exists released_at timestamptz,
 add column if not exists released_by uuid references auth.users(id) on delete set null,
 add column if not exists release_reason text;

alter table private.farm_application_approval_claims
 drop constraint farm_application_approval_claims_state_check;
alter table private.farm_application_approval_claims
 add constraint farm_application_approval_claims_state_check
 check (state in ('CLAIMED','INVITING','INVITED','COMPLETED','RELEASED'));

drop index if exists private.farm_application_approval_owner_email_uidx;
create unique index farm_application_approval_owner_email_uidx
 on private.farm_application_approval_claims(lower(owner_email))
 where state in ('CLAIMED','INVITING','INVITED','COMPLETED');

create table if not exists private.farm_application_approval_claim_events (
 id bigint generated always as identity primary key,
 application_id uuid not null references public.farm_applications(id) on delete restrict,
 claim_token uuid not null,
 claim_generation integer not null check (claim_generation > 0),
 owner_email text not null,
 from_state text,
 to_state text not null,
 event_type text not null,
 actor_user_id uuid references auth.users(id) on delete set null,
 invited_user_id uuid references auth.users(id) on delete set null,
 farm_id uuid references public.farms(id) on delete set null,
 reason text,
 created_at timestamptz not null default now()
);
create index if not exists farm_application_approval_claim_events_app_idx
 on private.farm_application_approval_claim_events(application_id,created_at desc);
alter table private.farm_application_approval_claim_events enable row level security;
revoke all on private.farm_application_approval_claim_events from public,anon,authenticated,service_role;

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

 if found and claim_row.state<>'RELEASED' then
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
   released_at=null,released_by=null,release_reason=null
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
 if claim_row.state='CLAIMED' then
  update private.farm_application_approval_claims set state='INVITING',invitation_started_at=now()
   where application_id=target_application_id returning * into claim_row;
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

drop function if exists public.record_application_owner_invitation(uuid,uuid,uuid);
create or replace function public.record_application_owner_invitation(
 target_application_id uuid,
 target_claim_token uuid,
 target_owner_user_id uuid,
 target_actor_user_id uuid
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare claim_row private.farm_application_approval_claims%rowtype; owner_email text;
begin
 perform 1 from public.farm_applications where id=target_application_id for update;
 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 select * into claim_row from private.farm_application_approval_claims
  where application_id=target_application_id and claim_token=target_claim_token for update;
 if not found then raise exception 'Current owner approval claim not found' using errcode='P0002'; end if;
 if target_actor_user_id is null or not exists(select 1 from auth.users where id=target_actor_user_id) then
  raise exception 'A valid administrator is required' using errcode='22023';
 end if;
 select lower(email) into owner_email from auth.users where id=target_owner_user_id;
 if owner_email is null or owner_email<>claim_row.owner_email then
  raise exception 'Invited Auth user email does not match the claimed owner email' using errcode='23514';
 end if;
 if claim_row.state in ('INVITED','COMPLETED') then
  if claim_row.invited_user_id<>target_owner_user_id then raise exception 'Claim is bound to another invited user' using errcode='23505'; end if;
  return jsonb_build_object('state',claim_row.state,'invited_user_id',claim_row.invited_user_id,'farm_id',claim_row.farm_id);
 end if;
 if claim_row.state<>'INVITING' then raise exception 'Owner invitation claim is not awaiting an Auth user' using errcode='23514'; end if;
 if exists(select 1 from public.farm_memberships where user_id=target_owner_user_id) then
  raise exception 'Invited account already belongs to a farm' using errcode='23505';
 end if;
 update private.farm_application_approval_claims set invited_user_id=target_owner_user_id,state='INVITED',invited_at=now()
  where application_id=target_application_id returning * into claim_row;
 insert into private.farm_application_approval_claim_events
  (application_id,claim_token,claim_generation,owner_email,from_state,to_state,event_type,actor_user_id,invited_user_id)
 values(target_application_id,claim_row.claim_token,claim_row.claim_generation,claim_row.owner_email,
  'INVITING','INVITED','OWNER_INVITATION_RECORDED',target_actor_user_id,target_owner_user_id);
 insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata)
 values(target_actor_user_id,'FARM_OWNER_INVITED','farm_application',target_application_id::text,
  jsonb_build_object('claim_generation',claim_row.claim_generation,'owner_email',claim_row.owner_email));
 return jsonb_build_object('state',claim_row.state,'invited_user_id',claim_row.invited_user_id,'farm_id',claim_row.farm_id);
end;
$$;

create or replace function public.release_application_approval_claim(
 target_application_id uuid,
 target_actor_user_id uuid,
 p_reason text
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare claim_row private.farm_application_approval_claims%rowtype; old_state text;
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
 if claim_row.state='COMPLETED' then raise exception 'A completed approval claim cannot be released' using errcode='23514'; end if;
 if claim_row.state='RELEASED' then raise exception 'Approval claim is already released' using errcode='23514'; end if;
 if claim_row.invited_user_id is not null and exists(select 1 from public.farm_memberships where user_id=claim_row.invited_user_id) then
  raise exception 'Claimed Auth user already has farm membership and cannot be released' using errcode='23505';
 end if;
 old_state:=claim_row.state;
 update private.farm_application_approval_claims set state='RELEASED',released_at=now(),released_by=target_actor_user_id,release_reason=btrim(p_reason)
  where application_id=target_application_id returning * into claim_row;
 insert into private.farm_application_approval_claim_events
  (application_id,claim_token,claim_generation,owner_email,from_state,to_state,event_type,actor_user_id,invited_user_id,reason)
 values(target_application_id,claim_row.claim_token,claim_row.claim_generation,claim_row.owner_email,
  old_state,'RELEASED','OWNER_APPROVAL_CLAIM_RELEASED',target_actor_user_id,claim_row.invited_user_id,btrim(p_reason));
 insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata)
 values(target_actor_user_id,'OWNER_APPROVAL_CLAIM_RELEASED','farm_application',target_application_id::text,
  jsonb_build_object('claim_generation',claim_row.claim_generation,'owner_email',claim_row.owner_email,'from',old_state,'reason',btrim(p_reason)));
 return jsonb_build_object('state',claim_row.state,'claim_generation',claim_row.claim_generation,'owner_email',claim_row.owner_email);
end;
$$;

create or replace function public.provision_approved_farm(
 target_application_id uuid,
 target_owner_user_id uuid,
 target_slug text
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare app_row public.farm_applications%rowtype; claim_row private.farm_application_approval_claims%rowtype; new_farm_id uuid;
begin
 select * into app_row from public.farm_applications where id=target_application_id for update;
 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 select * into claim_row from private.farm_application_approval_claims
  where application_id=target_application_id for update;
 if not found then raise exception 'Owner approval claim not found' using errcode='23514'; end if;
 if claim_row.state='COMPLETED' then
  if claim_row.invited_user_id<>target_owner_user_id or claim_row.farm_id is null
     or not exists(select 1 from public.farms f join public.farm_memberships m on m.farm_id=f.id
       where f.id=claim_row.farm_id and f.application_id=target_application_id and m.user_id=target_owner_user_id and m.role='OWNER' and m.is_active) then
   raise exception 'Completed approval is inconsistent with farm ownership' using errcode='23514';
  end if;
  return claim_row.farm_id;
 end if;
 if claim_row.state<>'INVITED' or claim_row.invited_user_id is distinct from target_owner_user_id then
  raise exception 'A matching recorded owner invitation is required' using errcode='23514';
 end if;
 if app_row.status<>'PAYMENT_REVIEW' then raise exception 'Application must be in PAYMENT_REVIEW before provisioning' using errcode='23514'; end if;
 if not exists(select 1 from public.application_payments p where p.application_id=target_application_id and p.status='VERIFIED') then
  raise exception 'A verified payment is required before provisioning' using errcode='23514';
 end if;
 if exists(select 1 from public.farm_memberships m where m.user_id=target_owner_user_id) then
  raise exception 'Owner account already belongs to a farm' using errcode='23505';
 end if;
 if target_slug is null or target_slug !~ '^[a-z0-9]+(?:-[a-z0-9]+)*$' then raise exception 'Invalid farm slug' using errcode='22023'; end if;
 insert into public.farms(application_id,name,slug,location,contact_email,contact_phone,status)
 values(app_row.id,app_row.farm_name,lower(target_slug),app_row.location,app_row.email,app_row.phone,'ACTIVE')
 returning id into new_farm_id;
 insert into public.farm_memberships(farm_id,user_id,role,is_active,permissions)
 values(new_farm_id,target_owner_user_id,'OWNER',true,'{}'::jsonb);
 update public.farm_applications set status='APPROVED',reviewed_by=claim_row.claimed_by,reviewed_at=now() where id=target_application_id;
 update private.farm_application_approval_claims set state='COMPLETED',farm_id=new_farm_id,completed_at=now()
  where application_id=target_application_id;
 insert into private.farm_application_approval_claim_events
  (application_id,claim_token,claim_generation,owner_email,from_state,to_state,event_type,actor_user_id,invited_user_id,farm_id)
 values(target_application_id,claim_row.claim_token,claim_row.claim_generation,claim_row.owner_email,
  'INVITED','COMPLETED','FARM_PROVISIONED',claim_row.claimed_by,target_owner_user_id,new_farm_id);
 insert into public.audit_logs(actor_user_id,farm_id,action,entity_type,entity_id,metadata)
 values(claim_row.claimed_by,new_farm_id,'FARM_PROVISIONED','farm_application',target_application_id::text,
  jsonb_build_object('owner_email',claim_row.owner_email,'claim_generation',claim_row.claim_generation));
 return new_farm_id;
end;
$$;

revoke all on function public.claim_application_approval(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.begin_application_owner_invitation(uuid,uuid,uuid) from public,anon,authenticated;
revoke all on function public.record_application_owner_invitation(uuid,uuid,uuid,uuid) from public,anon,authenticated;
revoke all on function public.release_application_approval_claim(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.provision_approved_farm(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.claim_application_approval(uuid,uuid,text) to service_role;
grant execute on function public.begin_application_owner_invitation(uuid,uuid,uuid) to service_role;
grant execute on function public.record_application_owner_invitation(uuid,uuid,uuid,uuid) to service_role;
grant execute on function public.release_application_approval_claim(uuid,uuid,text) to service_role;
grant execute on function public.provision_approved_farm(uuid,uuid,text) to service_role;

notify pgrst, 'reload schema';
commit;
