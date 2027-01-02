begin;

create or replace function public.create_aqua_finance_payable(
 p_type text,p_payee text,p_description text,p_amount numeric,p_due_date date,p_notes text,p_idempotency_key uuid
) returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; payable_id uuid; existing public.farm_finance_payables%rowtype; normalized_notes text;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_cash_permission(fid,'cash_transactions.write') then raise exception 'Finance write permission required' using errcode='42501';end if;
 normalized_notes:=coalesce(trim(p_notes),'');
 if p_type is null or p_type not in ('SUPPLIER','PAYROLL','OTHER')
  or char_length(trim(coalesce(p_payee,''))) not between 1 and 160
  or char_length(trim(coalesce(p_description,''))) not between 2 and 500
  or p_amount is null or p_amount<=0 or p_amount>999999999999.99
  or p_due_date>current_date+interval '20 years'
  or char_length(coalesce(p_notes,''))>2000 or p_idempotency_key is null then
  raise exception 'Invalid payable details' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_idempotency_key::text,0));
 select * into existing from public.farm_finance_payables where farm_id=fid and idempotency_key=p_idempotency_key;
 if found then
  if existing.payable_type is distinct from p_type or existing.payee is distinct from trim(p_payee)
   or existing.description is distinct from trim(p_description) or existing.total_amount is distinct from p_amount
   or existing.due_date is distinct from p_due_date or existing.notes is distinct from normalized_notes
   or existing.source_type<>'MANUAL' then
   raise exception 'Payable idempotency key was used for a different request' using errcode='23505';
  end if;
  return existing.id;
 end if;
 insert into public.farm_finance_payables(farm_id,payable_type,payee,description,total_amount,due_date,notes,idempotency_key,created_by)
 values(fid,p_type,trim(p_payee),trim(p_description),p_amount,p_due_date,nullif(normalized_notes,''),p_idempotency_key,auth.uid()) returning id into payable_id;
 return payable_id;
end $$;
revoke all on function public.create_aqua_finance_payable(text,text,text,numeric,date,text,uuid) from public,anon;
grant execute on function public.create_aqua_finance_payable(text,text,text,numeric,date,text,uuid) to authenticated;

create or replace function public.record_aqua_finance_payable_payment(
 p_payable_id uuid,p_amount numeric,p_paid_at date,p_method text,p_reference text,p_notes text,p_idempotency_key uuid
) returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; payable public.farm_finance_payables%rowtype; payment_id uuid; cash_id uuid; paid numeric;
 existing public.farm_finance_payable_payments%rowtype; normalized_reference text; normalized_notes text;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_cash_permission(fid,'cash_transactions.write') then raise exception 'Finance write permission required' using errcode='42501';end if;
 normalized_reference:=nullif(trim(p_reference),'');normalized_notes:=coalesce(trim(p_notes),'');
 if p_amount is null or p_amount<=0 or p_paid_at is null or p_paid_at>current_date
  or p_method is null or p_method not in ('Cash','Bank Transfer','Mobile Money','Other')
  or char_length(coalesce(p_reference,''))>160 or char_length(coalesce(p_notes,''))>2000 or p_idempotency_key is null then
  raise exception 'Invalid payable payment details' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_idempotency_key::text,0));
 select * into existing from public.farm_finance_payable_payments where farm_id=fid and idempotency_key=p_idempotency_key;
 if found then
  if existing.payable_id is distinct from p_payable_id or existing.amount is distinct from p_amount
   or existing.paid_at is distinct from p_paid_at or existing.payment_method is distinct from p_method
   or existing.reference is distinct from normalized_reference or existing.notes is distinct from normalized_notes then
   raise exception 'Payment idempotency key was used for a different request' using errcode='23505';
  end if;
  return existing.cash_transaction_id;
 end if;
 select * into payable from public.farm_finance_payables where id=p_payable_id and farm_id=fid for update;
 if not found then raise exception 'Payable not found' using errcode='P0002';end if;
 select coalesce(sum(amount),0) into paid from public.farm_finance_payable_payments
 where payable_id=payable.id and farm_id=fid and reversed_at is null;
 if p_amount>payable.total_amount-paid then raise exception 'Payment exceeds the outstanding payable balance' using errcode='23514';end if;
 insert into public.farm_finance_payable_payments(farm_id,payable_id,amount,paid_at,payment_method,reference,notes,idempotency_key,created_by)
 values(fid,payable.id,p_amount,p_paid_at,p_method,normalized_reference,normalized_notes,p_idempotency_key,auth.uid()) returning id into payment_id;
 insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,linked_type,linked_id,created_by)
 values(fid,'EXPENSE',p_paid_at,p_amount,
  case payable.payable_type when 'PAYROLL' then 'Payroll' when 'SUPPLIER' then 'Supplier payment' else 'Other payable' end,
  'Payment to '||payable.payee||': '||payable.description,normalized_reference,'FINANCE_PAYABLE_PAYMENT',payment_id,auth.uid())
 returning id into cash_id;
 update public.farm_finance_payable_payments set cash_transaction_id=cash_id where id=payment_id;
 return cash_id;
end $$;
revoke all on function public.record_aqua_finance_payable_payment(uuid,numeric,date,text,text,text,uuid) from public,anon;
grant execute on function public.record_aqua_finance_payable_payment(uuid,numeric,date,text,text,text,uuid) to authenticated;

notify pgrst,'reload schema';
commit;