-- Atomic application review/payment workflows, durable owner invitation claims,
-- active-farm invitation acceptance, and audited platform farm status changes.
-- Apply only after reviewing the local database audit and to the dedicated
-- AquaCulture project through the approved release process.
begin;

create table private.farm_application_approval_claims (
 application_id uuid primary key references public.farm_applications(id) on delete cascade,
 owner_email text not null,
 claim_token uuid not null default gen_random_uuid() unique,
 claimed_by uuid not null references auth.users(id) on delete restrict,
 invited_user_id uuid references auth.users(id) on delete restrict,
 farm_id uuid references public.farms(id) on delete restrict,
 state text not null check(state in ('CLAIMED','INVITED','COMPLETED')),
 claimed_at timestamptz not null default now(),
 invited_at timestamptz,
 completed_at timestamptz
);
create unique index farm_application_approval_owner_email_uidx
 on private.farm_application_approval_claims(lower(owner_email));
create index farm_application_approval_claims_claimed_by_idx on private.farm_application_approval_claims(claimed_by);
create index farm_application_approval_claims_invited_user_idx on private.farm_application_approval_claims(invited_user_id) where invited_user_id is not null;
create index farm_application_approval_claims_farm_idx on private.farm_application_approval_claims(farm_id) where farm_id is not null;
alter table private.farm_application_approval_claims enable row level security;
revoke all on private.farm_application_approval_claims from public,anon,authenticated,service_role;

create function public.submit_application_payment(
 target_application_id uuid,
 target_actor_user_id uuid,
 p_amount numeric,
 p_currency text,
 p_payment_method text,
 p_payment_reference text,
 p_evidence_url text default null
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare app_row public.farm_applications%rowtype; payment_row public.application_payments%rowtype;
begin
 select * into app_row from public.farm_applications where id=target_application_id for update;
 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 if app_row.status not in ('AWAITING_PAYMENT','PAYMENT_REVIEW') then
  raise exception 'Application is not accepting payment records' using errcode='23514';
 end if;
 if target_actor_user_id is null or p_amount is null or p_amount<=0
    or p_currency is null or p_currency !~ '^[A-Za-z]{3}$'
    or p_payment_method is null or char_length(btrim(p_payment_method)) not between 2 and 40
    or p_payment_reference is null or char_length(btrim(p_payment_reference)) not between 3 and 160 then
  raise exception 'Invalid payment record' using errcode='22023';
 end if;
 insert into public.application_payments(application_id,amount,currency,payment_method,payment_reference,evidence_url,status)
 values(target_application_id,p_amount,upper(p_currency),btrim(p_payment_method),btrim(p_payment_reference),p_evidence_url,'SUBMITTED')
 returning * into payment_row;
 update public.farm_applications set status='PAYMENT_REVIEW',reviewed_by=target_actor_user_id,reviewed_at=now()
 where id=target_application_id;
 insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata)
 values(target_actor_user_id,'APPLICATION_PAYMENT_SUBMITTED','farm_application',target_application_id::text,
  jsonb_build_object('payment_id',payment_row.id,'amount',payment_row.amount,'currency',payment_row.currency));
 return to_jsonb(payment_row);
end;
$$;

create function public.review_farm_application(
 target_application_id uuid,
 target_actor_user_id uuid,
 p_status public.farm_application_status,
 p_admin_notes text default null
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare app_row public.farm_applications%rowtype; old_status public.farm_application_status;
begin
 select * into app_row from public.farm_applications where id=target_application_id for update;
 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 old_status:=app_row.status;
 if target_actor_user_id is null or char_length(coalesce(p_admin_notes,''))>2000 then
  raise exception 'Invalid application review' using errcode='22023';
 end if;
 if p_status is null or not ((app_row.status='PENDING' and p_status in ('AWAITING_PAYMENT','REJECTED'))
      or (app_row.status='AWAITING_PAYMENT' and p_status in ('PAYMENT_REVIEW','REJECTED'))
      or (app_row.status='PAYMENT_REVIEW' and p_status='REJECTED')) then
  raise exception 'Application status transition is not allowed' using errcode='23514';
 end if;
 update public.farm_applications set status=p_status,admin_notes=p_admin_notes,reviewed_by=target_actor_user_id,reviewed_at=now()
 where id=target_application_id returning * into app_row;
 insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata)
 values(target_actor_user_id,'APPLICATION_STATUS_CHANGED','farm_application',target_application_id::text,
  jsonb_build_object('from',old_status,'to',p_status,'admin_notes',p_admin_notes));
 return to_jsonb(app_row);
end;
$$;

create function public.review_application_payment(
 target_application_id uuid,
 target_payment_id uuid,
 target_actor_user_id uuid,
 p_decision text,
 p_admin_notes text default null
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare app_row public.farm_applications%rowtype; payment_row public.application_payments%rowtype;
begin
 select * into app_row from public.farm_applications where id=target_application_id for update;
 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 if app_row.status<>'PAYMENT_REVIEW' then raise exception 'Application is not accepting payment review' using errcode='23514'; end if;
 if p_decision is null or p_decision not in ('VERIFIED','REJECTED') or target_actor_user_id is null or char_length(coalesce(p_admin_notes,''))>2000 then
  raise exception 'Invalid payment review' using errcode='22023';
 end if;
 update public.application_payments set status=p_decision,admin_notes=p_admin_notes,
  verified_by=target_actor_user_id,verified_at=now()
 where id=target_payment_id and application_id=target_application_id and status='SUBMITTED'
 returning * into payment_row;
 if not found then raise exception 'Payment not found or already reviewed' using errcode='P0002'; end if;
 insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata)
 values(target_actor_user_id,'APPLICATION_PAYMENT_REVIEWED','farm_application',target_application_id::text,
  jsonb_build_object('payment_id',payment_row.id,'decision',p_decision));
 return to_jsonb(payment_row);
end;
$$;

create function public.claim_application_approval(
 target_application_id uuid,
 target_actor_user_id uuid,
 p_owner_email text
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare app_row public.farm_applications%rowtype; normalized_email text; claim_row private.farm_application_approval_claims%rowtype;
begin
 select * into app_row from public.farm_applications where id=target_application_id for update;
 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 normalized_email:=lower(btrim(p_owner_email));
 if app_row.status<>'PAYMENT_REVIEW' then raise exception 'Application must be under payment review' using errcode='23514'; end if;
 if target_actor_user_id is null or normalized_email is null or normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or char_length(normalized_email)>254 then
  raise exception 'A valid owner email is required' using errcode='22023';
 end if;
 if not exists(select 1 from public.application_payments p where p.application_id=target_application_id and p.status='VERIFIED') then
  raise exception 'A verified payment is required before owner invitation' using errcode='23514';
 end if;
 if exists(select 1 from auth.users u join public.farm_memberships m on m.user_id=u.id where lower(u.email)=normalized_email) then
  raise exception 'Owner account already belongs to a farm' using errcode='23505';
 end if;
 insert into private.farm_application_approval_claims(application_id,owner_email,claimed_by,state)
 values(target_application_id,normalized_email,target_actor_user_id,'CLAIMED') returning * into claim_row;
 insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata)
 values(target_actor_user_id,'FARM_OWNER_INVITATION_CLAIMED','farm_application',target_application_id::text,
  jsonb_build_object('owner_email',normalized_email));
 return jsonb_build_object('claim_token',claim_row.claim_token,'farm_name',app_row.farm_name);
end;
$$;

create function public.record_application_owner_invitation(
 target_application_id uuid,
 target_claim_token uuid,
 target_owner_user_id uuid
) returns void
language plpgsql security definer set search_path=''
as $$
declare claim_row private.farm_application_approval_claims%rowtype; owner_email text;
begin
 perform 1 from public.farm_applications where id=target_application_id for update;
 if not found then raise exception 'Application not found' using errcode='P0002'; end if;
 select * into claim_row from private.farm_application_approval_claims
  where application_id=target_application_id and claim_token=target_claim_token for update;
 if not found then raise exception 'Owner invitation claim not found' using errcode='P0002'; end if;
 select lower(email) into owner_email from auth.users where id=target_owner_user_id;
 if claim_row.state<>'CLAIMED' or owner_email is null or owner_email<>claim_row.owner_email
    or exists(select 1 from public.farm_memberships where user_id=target_owner_user_id) then
  raise exception 'Owner invitation cannot be attached to this approval' using errcode='23514';
 end if;
 update private.farm_application_approval_claims set invited_user_id=target_owner_user_id,state='INVITED',invited_at=now()
 where application_id=target_application_id;
 insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,metadata)
 values(claim_row.claimed_by,'FARM_OWNER_INVITED','farm_application',target_application_id::text,
  jsonb_build_object('owner_email',claim_row.owner_email));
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
  where application_id=target_application_id and invited_user_id=target_owner_user_id and state='INVITED' for update;
 if not found then raise exception 'A recorded owner invitation claim is required' using errcode='23514'; end if;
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
 insert into public.audit_logs(actor_user_id,farm_id,action,entity_type,entity_id,metadata)
 values(claim_row.claimed_by,new_farm_id,'FARM_PROVISIONED','farm_application',target_application_id::text,
  jsonb_build_object('owner_email',claim_row.owner_email));
 return new_farm_id;
end;
$$;

create function public.admin_set_farm_status(
 target_farm_id uuid,
 target_actor_user_id uuid,
 p_status public.farm_status,
 p_reason text
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare farm_row public.farms%rowtype; old_status public.farm_status;
begin
 if p_status is null or p_status not in ('ACTIVE','SUSPENDED') or target_actor_user_id is null or char_length(btrim(coalesce(p_reason,'')))<3 or char_length(p_reason)>500 then
  raise exception 'A valid farm status and administrative reason are required' using errcode='22023';
 end if;
 select * into farm_row from public.farms where id=target_farm_id for update;
 if not found then raise exception 'Farm not found' using errcode='P0002'; end if;
 old_status:=farm_row.status;
 if old_status=p_status then raise exception 'Farm already has this status' using errcode='23514'; end if;
 if old_status='CLOSED' or not (old_status='ACTIVE' and p_status='SUSPENDED' or old_status='SUSPENDED' and p_status='ACTIVE') then
  raise exception 'Farm status transition is not allowed' using errcode='23514';
 end if;
 update public.farms set status=p_status where id=target_farm_id returning * into farm_row;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(target_farm_id,target_actor_user_id,case when p_status='SUSPENDED' then 'FARM_SUSPENDED' else 'FARM_REACTIVATED' end,
  'farm',target_farm_id::text,jsonb_build_object('from',old_status,'to',p_status,'reason',btrim(p_reason)));
 return to_jsonb(farm_row);
end;
$$;

create or replace function public.accept_farm_staff_invitation()
returns uuid language plpgsql security definer set search_path=''
as $$ declare inv public.farm_staff_invitations%rowtype; membership_id uuid; user_email text;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select lower(email) into user_email from auth.users where id=auth.uid();
 select i.* into inv from public.farm_staff_invitations i
  join public.farms f on f.id=i.farm_id and f.status='ACTIVE'
  where i.auth_user_id=auth.uid() and i.status='SENT' and i.expires_at>now() and i.email=user_email for update of i;
 if not found then raise exception 'No valid staff invitation for an active farm found' using errcode='P0002'; end if;
 if exists(select 1 from public.farm_memberships where user_id=auth.uid()) then raise exception 'Account already belongs to a farm' using errcode='23505'; end if;
 insert into public.farm_memberships(farm_id,user_id,email,role,is_active,permissions,created_by)
 values(inv.farm_id,auth.uid(),user_email,inv.role,true,inv.permissions,inv.invited_by) returning id into membership_id;
 update public.farm_staff_invitations set status='ACCEPTED',accepted_at=now() where id=inv.id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(inv.farm_id,auth.uid(),'STAFF_INVITATION_ACCEPTED','farm_membership',membership_id::text,jsonb_build_object('email',user_email,'role',inv.role));
 return inv.farm_id;
end $$;

revoke all on function public.submit_application_payment(uuid,uuid,numeric,text,text,text,text) from public,anon,authenticated;
revoke all on function public.review_farm_application(uuid,uuid,public.farm_application_status,text) from public,anon,authenticated;
revoke all on function public.review_application_payment(uuid,uuid,uuid,text,text) from public,anon,authenticated;
revoke all on function public.claim_application_approval(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.record_application_owner_invitation(uuid,uuid,uuid) from public,anon,authenticated;
revoke all on function public.provision_approved_farm(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.admin_set_farm_status(uuid,uuid,public.farm_status,text) from public,anon,authenticated;
revoke all on function public.accept_farm_staff_invitation() from public,anon;
grant execute on function public.submit_application_payment(uuid,uuid,numeric,text,text,text,text) to service_role;
grant execute on function public.review_farm_application(uuid,uuid,public.farm_application_status,text) to service_role;
grant execute on function public.review_application_payment(uuid,uuid,uuid,text,text) to service_role;
grant execute on function public.claim_application_approval(uuid,uuid,text) to service_role;
grant execute on function public.record_application_owner_invitation(uuid,uuid,uuid) to service_role;
grant execute on function public.provision_approved_farm(uuid,uuid,text) to service_role;
grant execute on function public.admin_set_farm_status(uuid,uuid,public.farm_status,text) to service_role;
grant execute on function public.accept_farm_staff_invitation() to authenticated;

commit;
