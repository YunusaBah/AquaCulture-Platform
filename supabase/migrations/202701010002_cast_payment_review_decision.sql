-- Correct payment decision enum assignment and enforce the API's exact-cent
-- amount boundary in the database. Keep the existing RPC identities and
-- service-role-only execution contracts.
begin;

create or replace function public.submit_application_payment(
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
 if target_actor_user_id is null or p_amount is null or p_amount<=0 or p_amount>100000000 or p_amount<>round(p_amount,2)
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

create or replace function public.review_application_payment(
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
 update public.application_payments set status=p_decision::public.application_payment_status,admin_notes=p_admin_notes,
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

revoke all on function public.submit_application_payment(uuid,uuid,numeric,text,text,text,text) from public,anon,authenticated;
revoke all on function public.review_application_payment(uuid,uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.submit_application_payment(uuid,uuid,numeric,text,text,text,text) to service_role;
grant execute on function public.review_application_payment(uuid,uuid,uuid,text,text) to service_role;

-- Reload the API schema cache after this transaction commits.
notify pgrst, 'reload schema';
commit;
