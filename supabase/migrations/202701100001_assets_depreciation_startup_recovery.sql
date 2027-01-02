-- Fixed asset register, non-cash depreciation, and capped original startup
-- capital recovery. All writes are farm-scoped SECURITY DEFINER RPCs.
begin;

create or replace function private.valid_staff_permissions(p_permissions jsonb)
returns boolean language sql immutable set search_path=''
as $$ select coalesce(jsonb_typeof(p_permissions)='object' and not exists(
 select 1 from jsonb_each(p_permissions) e
 where e.key not in ('ponds.manage','species.read','species.write','stocking.read','stocking.write','feeding.read','feeding.write','inventory.write','water_quality.read','water_quality.write','water_quality.manage','mortality.read','mortality.write','harvest.read','harvest.write','population.read','population.manage','production_cost.write','reports.read','financial_reports.read','cash_transactions.read','cash_transactions.write','assets.read','assets.write','capital_recovery.manage')
  or jsonb_typeof(e.value)<>'boolean'),false); $$;
revoke all on function private.valid_staff_permissions(jsonb) from public,anon,authenticated;

alter table public.farm_cash_transactions drop constraint if exists farm_cash_transactions_linked_type_check;
alter table public.farm_cash_transactions add constraint farm_cash_transactions_linked_type_check
 check(linked_type is null or linked_type in ('FEED_PURCHASE','DIRECT_EXPENSE','HARVEST','MARKETPLACE_ORDER','ASSET_ACQUISITION'));

create table public.farm_fixed_assets (
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete restrict,
 asset_code text not null,registration_key uuid not null,asset_name text not null check(char_length(trim(asset_name)) between 1 and 160),
 category text not null check(category in ('Land','Buildings','Ponds & Infrastructure','Pumps & Machinery','Generators','Aerators','Vehicles','Tools & Equipment','Office Equipment','Other Fixed Assets')),
 original_cost numeric(16,2) not null check(original_cost>=0),acquisition_date date not null,
 depreciation_start_date date not null,useful_life_years numeric(5,2) not null check(useful_life_years>=0 and useful_life_years<=100),
 residual_value numeric(16,2) not null check(residual_value>=0 and residual_value<=original_cost),
 depreciation_method text not null check(depreciation_method in ('STRAIGHT_LINE','REDUCING_BALANCE','NONE')),
 reducing_balance_rate numeric(7,4),opening_accumulated_depreciation numeric(16,2) not null default 0 check(opening_accumulated_depreciation>=0),
 opening_book_value numeric(16,2) not null check(opening_book_value>=0),
 current_condition text not null check(current_condition in ('Excellent','Good','Fair','Needs Repair','Damaged')),
 status text not null default 'ACTIVE' check(status in ('ACTIVE','DAMAGED','DISPOSED','REPLACED')),
 production_asset boolean not null default false,description text not null default '' check(char_length(description)<=2000),
 replaces_asset_id uuid references public.farm_fixed_assets(id) on delete restrict,
 replaced_by_asset_id uuid references public.farm_fixed_assets(id) on delete restrict,
 registered_as_existing boolean not null default false,registered_at timestamptz not null default now(),
 disposed_at date,created_by uuid references auth.users(id) on delete set null,updated_at timestamptz not null default now(),
 unique(farm_id,asset_code),unique(farm_id,registration_key),check(opening_book_value=original_cost-opening_accumulated_depreciation),
 check(opening_accumulated_depreciation<=original_cost-residual_value),
 check((depreciation_method='NONE' and useful_life_years=0 and reducing_balance_rate is null) or
       (depreciation_method='STRAIGHT_LINE' and useful_life_years>0 and reducing_balance_rate is null) or
       (depreciation_method='REDUCING_BALANCE' and useful_life_years>0 and reducing_balance_rate>0 and reducing_balance_rate<=100)),
 check((category='Land')=(depreciation_method='NONE'))
);
create unique index farm_fixed_assets_variant_code_uidx on public.farm_fixed_assets(farm_id,lower(asset_code));
create index farm_fixed_assets_farm_status_idx on public.farm_fixed_assets(farm_id,status,category,asset_name);

create table public.farm_asset_depreciation (
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete restrict,
 asset_id uuid not null references public.farm_fixed_assets(id) on delete restrict,period_start date not null,
 method text not null check(method in ('STRAIGHT_LINE','REDUCING_BALANCE')),
 book_value_before numeric(16,2) not null check(book_value_before>=0),amount numeric(16,2) not null check(amount>0),
 accumulated_depreciation_after numeric(16,2) not null check(accumulated_depreciation_after>=0),
 book_value_after numeric(16,2) not null check(book_value_after>=0),production_status text not null default 'NOT_PRODUCTION' check(production_status in ('NOT_PRODUCTION','UNALLOCATED','ALLOCATED')),
 recognized_at timestamptz not null default now(),created_by uuid references auth.users(id) on delete set null,
 unique(asset_id,period_start),check(period_start=date_trunc('month',period_start)::date)
);
create index farm_asset_depreciation_farm_period_idx on public.farm_asset_depreciation(farm_id,period_start desc);

create table public.farm_asset_depreciation_allocations (
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete restrict,
 depreciation_id uuid not null references public.farm_asset_depreciation(id) on delete restrict,
 pond_id uuid not null references public.ponds(id) on delete restrict,batch_id uuid not null references public.production_batches(id) on delete restrict,
 amount numeric(16,2) not null check(amount>0),live_fish_at_allocation integer not null check(live_fish_at_allocation>0),created_at timestamptz not null default now(),
 unique(depreciation_id,batch_id)
);

create table public.farm_asset_setting_changes (
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete restrict,
 asset_id uuid not null references public.farm_fixed_assets(id) on delete restrict,before_state jsonb not null,after_state jsonb not null,
 reason text not null check(char_length(trim(reason)) between 3 and 500),actor_user_id uuid not null references auth.users(id) on delete restrict,created_at timestamptz not null default now()
);
create table public.farm_asset_maintenance (
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete restrict,
 asset_id uuid not null references public.farm_fixed_assets(id) on delete restrict,maintenance_date date not null,
 description text not null check(char_length(trim(description)) between 2 and 500),cost numeric(16,2) not null check(cost>=0),
 notes text not null default '' check(char_length(notes)<=2000),production_expense_id uuid references public.farm_production_expenses(id) on delete restrict,
 idempotency_key uuid not null,created_by uuid references auth.users(id) on delete set null,created_at timestamptz not null default now(),unique(farm_id,idempotency_key)
);
create index farm_asset_maintenance_asset_date_idx on public.farm_asset_maintenance(asset_id,maintenance_date desc);
create table public.farm_asset_disposals (
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete restrict,
 asset_id uuid not null references public.farm_fixed_assets(id) on delete restrict,disposal_date date not null,
 disposition text not null check(disposition in ('DAMAGED','DISPOSED','REPLACED')),
 proceeds numeric(16,2) not null default 0 check(proceeds>=0),reason text not null check(char_length(trim(reason)) between 3 and 500),
 replacement_asset_id uuid references public.farm_fixed_assets(id) on delete restrict,idempotency_key uuid not null,
 actor_user_id uuid not null references auth.users(id) on delete restrict,created_at timestamptz not null default now(),unique(farm_id,idempotency_key)
);

create table public.startup_recovery_policies (
 id uuid primary key default gen_random_uuid(),farm_id uuid not null unique references public.farms(id) on delete restrict,
 original_target numeric(16,2) not null check(original_target>0),recovery_method text not null check(recovery_method in ('PER_KG','PERCENTAGE_OF_SALES','PER_FISH')),
 recovery_rate numeric(16,6) not null check(recovery_rate>0),effective_date date not null,description text not null default '' check(char_length(description)<=2000),
 is_active boolean not null default true,updated_by uuid not null references auth.users(id) on delete restrict,created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 check(recovery_method<>'PERCENTAGE_OF_SALES' or recovery_rate<=100)
);
create table public.startup_recovery_policy_revisions (
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete restrict,
 policy_id uuid not null references public.startup_recovery_policies(id) on delete restrict,before_state jsonb,after_state jsonb not null,
 actor_user_id uuid not null references auth.users(id) on delete restrict,created_at timestamptz not null default now()
);
create table public.startup_recovery_transactions (
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete restrict,
 transaction_type text not null check(transaction_type in ('CONTRIBUTION','REVERSAL')),
 policy_id uuid not null references public.startup_recovery_policies(id) on delete restrict,
 sale_cash_transaction_id uuid not null references public.farm_cash_transactions(id) on delete restrict,
 harvest_id uuid not null references public.harvest_events(id) on delete restrict,
 amount numeric(16,2) not null check(amount>0),reversal_of uuid references public.startup_recovery_transactions(id) on delete restrict,
 created_at timestamptz not null default now(),created_by uuid references auth.users(id) on delete set null,
 check((transaction_type='REVERSAL')=(reversal_of is not null))
);
create unique index startup_recovery_contribution_sale_uidx on public.startup_recovery_transactions(sale_cash_transaction_id) where transaction_type='CONTRIBUTION';
create unique index startup_recovery_reversal_uidx on public.startup_recovery_transactions(reversal_of) where reversal_of is not null;

create or replace function private.assign_farm_asset_code()
returns trigger language plpgsql security definer set search_path='' as $$
declare next_number bigint;
begin
 if new.asset_code is not null then raise exception 'Asset ID is generated by the database' using errcode='23514';end if;
 perform 1 from public.farms where id=new.farm_id for update;
 select coalesce(max(substring(asset_code from 5)::bigint),0)+1 into next_number from public.farm_fixed_assets where farm_id=new.farm_id;
 if next_number>9999999 then raise exception 'Asset ID sequence is full' using errcode='22023';end if;
 new.asset_code:='AST-'||lpad(next_number::text,7,'0');return new;
end $$;
revoke all on function private.assign_farm_asset_code() from public,anon,authenticated,service_role;
create trigger farm_fixed_assets_assign_code before insert on public.farm_fixed_assets for each row execute function private.assign_farm_asset_code();
create or replace function private.prevent_farm_asset_code_change() returns trigger language plpgsql set search_path='' as $$
begin if new.asset_code is distinct from old.asset_code then raise exception 'Asset ID cannot be changed' using errcode='23514';end if;return new;end $$;
revoke all on function private.prevent_farm_asset_code_change() from public,anon,authenticated,service_role;
create trigger farm_fixed_assets_immutable_code before update of asset_code on public.farm_fixed_assets for each row execute function private.prevent_farm_asset_code_change();

alter table public.farm_fixed_assets enable row level security;
alter table public.farm_asset_depreciation enable row level security;
alter table public.farm_asset_depreciation_allocations enable row level security;
alter table public.farm_asset_setting_changes enable row level security;
alter table public.farm_asset_maintenance enable row level security;
alter table public.farm_asset_disposals enable row level security;
alter table public.startup_recovery_policies enable row level security;
alter table public.startup_recovery_policy_revisions enable row level security;
alter table public.startup_recovery_transactions enable row level security;
create policy farm_fixed_assets_read on public.farm_fixed_assets for select to authenticated using(private.has_farm_permission(farm_id,'assets.read') or private.has_farm_permission(farm_id,'assets.write') or private.has_farm_permission(farm_id,'financial_reports.read'));
create policy farm_asset_depreciation_read on public.farm_asset_depreciation for select to authenticated using(private.has_farm_permission(farm_id,'assets.read') or private.has_farm_permission(farm_id,'assets.write') or private.has_farm_permission(farm_id,'financial_reports.read'));
create policy farm_asset_allocations_read on public.farm_asset_depreciation_allocations for select to authenticated using(private.has_farm_permission(farm_id,'assets.read') or private.has_farm_permission(farm_id,'assets.write') or private.has_farm_permission(farm_id,'financial_reports.read'));
create policy farm_asset_settings_read on public.farm_asset_setting_changes for select to authenticated using(private.has_farm_permission(farm_id,'assets.write'));
create policy farm_asset_maintenance_read on public.farm_asset_maintenance for select to authenticated using(private.has_farm_permission(farm_id,'assets.read') or private.has_farm_permission(farm_id,'assets.write'));
create policy farm_asset_disposals_read on public.farm_asset_disposals for select to authenticated using(private.has_farm_permission(farm_id,'assets.read') or private.has_farm_permission(farm_id,'assets.write'));
create policy startup_recovery_read on public.startup_recovery_policies for select to authenticated using(private.has_farm_permission(farm_id,'assets.read') or private.has_farm_permission(farm_id,'capital_recovery.manage') or private.has_farm_permission(farm_id,'financial_reports.read'));
create policy startup_recovery_revisions_read on public.startup_recovery_policy_revisions for select to authenticated using(private.has_farm_permission(farm_id,'capital_recovery.manage'));
create policy startup_recovery_transactions_read on public.startup_recovery_transactions for select to authenticated using(private.has_farm_permission(farm_id,'assets.read') or private.has_farm_permission(farm_id,'capital_recovery.manage') or private.has_farm_permission(farm_id,'financial_reports.read'));
revoke all on public.farm_fixed_assets,public.farm_asset_depreciation,public.farm_asset_depreciation_allocations,public.farm_asset_setting_changes,public.farm_asset_maintenance,public.farm_asset_disposals,public.startup_recovery_policies,public.startup_recovery_policy_revisions,public.startup_recovery_transactions from anon,authenticated;
grant select on public.farm_fixed_assets,public.farm_asset_depreciation,public.farm_asset_depreciation_allocations,public.farm_asset_setting_changes,public.farm_asset_maintenance,public.farm_asset_disposals,public.startup_recovery_policies,public.startup_recovery_policy_revisions,public.startup_recovery_transactions to authenticated;

create or replace function public.post_farm_asset_depreciation(p_through_date date default current_date)
returns integer language plpgsql security definer set search_path='' as $$
declare fid uuid; asset_row public.farm_fixed_assets%rowtype; period date; period_end date; applicable_start date; days_in_period numeric; fraction numeric; book_before numeric; accumulated numeric; monthly_amount numeric; amount numeric; created_count integer:=0; dep_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'assets.write') then raise exception 'Asset write permission required' using errcode='42501';end if;
 if p_through_date is null or p_through_date>current_date then raise exception 'Depreciation date cannot be in the future' using errcode='22023';end if;
 for asset_row in select * from public.farm_fixed_assets where farm_id=fid and depreciation_method<>'NONE' and original_cost>residual_value and useful_life_years>0 and depreciation_start_date<=p_through_date and (disposed_at is null or disposed_at>=depreciation_start_date) order by id for update loop
  period:=date_trunc('month',asset_row.depreciation_start_date)::date;
  while period<=date_trunc('month',p_through_date)::date loop
   period_end:=(period+interval '1 month - 1 day')::date;
   applicable_start:=greatest(period,asset_row.depreciation_start_date);
   period_end:=least(period_end,p_through_date,coalesce(asset_row.disposed_at,period_end));
   if period_end>=applicable_start then
    select id into dep_id from public.farm_asset_depreciation where asset_id=asset_row.id and period_start=period;
    if not found then
     select asset_row.original_cost-asset_row.opening_accumulated_depreciation-coalesce(sum(d.amount),0),asset_row.opening_accumulated_depreciation+coalesce(sum(d.amount),0)
      into book_before,accumulated from public.farm_asset_depreciation d where d.asset_id=asset_row.id and d.period_start<period;
     if book_before>asset_row.residual_value then
      days_in_period:=extract(day from (period+interval '1 month - 1 day'));
      fraction:=(period_end-applicable_start+1)/days_in_period;
      if asset_row.depreciation_method='STRAIGHT_LINE' then monthly_amount:=(asset_row.original_cost-asset_row.residual_value)/(asset_row.useful_life_years*12);
      else monthly_amount:=book_before*asset_row.reducing_balance_rate/1200;end if;
      amount:=least(book_before-asset_row.residual_value,round(monthly_amount*fraction,2));
      if amount>0 then
       insert into public.farm_asset_depreciation(farm_id,asset_id,period_start,method,book_value_before,amount,accumulated_depreciation_after,book_value_after,production_status,created_by)
       values(fid,asset_row.id,period,asset_row.depreciation_method,book_before,amount,accumulated+amount,book_before-amount,case when asset_row.production_asset then 'UNALLOCATED' else 'NOT_PRODUCTION' end,auth.uid()) returning id into dep_id;
       created_count:=created_count+1;
       if asset_row.production_asset and period>=date_trunc('month',current_date)::date then perform public.allocate_farm_asset_depreciation(dep_id);end if;
      end if;
     end if;
    end if;
   end if;
   period:=(period+interval '1 month')::date;
  end loop;
 end loop;
 return created_count;
end $$;
revoke all on function public.post_farm_asset_depreciation(date) from public,anon;
grant execute on function public.post_farm_asset_depreciation(date) to authenticated;

create function public.register_farm_asset(p_is_existing boolean,p_name text,p_category text,p_cost numeric,p_acquisition_date date,
 p_useful_life numeric,p_residual numeric,p_method text,p_rate numeric,p_condition text,p_production boolean,p_description text,
 p_opening_book_value numeric,p_cash_paid numeric,p_replaces_asset_id uuid,p_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;asset_id uuid;asset_code text;opening_acc numeric;start_date date;old_asset public.farm_fixed_assets%rowtype;disposal_id uuid;cash_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'assets.write') then raise exception 'Asset write permission required' using errcode='42501';end if;
 if p_key is null or p_is_existing is null or nullif(trim(coalesce(p_name,'')),'') is null or char_length(trim(p_name))>160 or p_category is null or p_category not in ('Land','Buildings','Ponds & Infrastructure','Pumps & Machinery','Generators','Aerators','Vehicles','Tools & Equipment','Office Equipment','Other Fixed Assets') or p_cost is null or p_cost<0 or p_cost>999999999999.99 or p_acquisition_date is null or p_acquisition_date>current_date or p_method is null or p_residual is null or p_residual<0 or p_residual>p_cost or p_condition is null or p_condition not in ('Excellent','Good','Fair','Needs Repair','Damaged') or p_production is null or char_length(coalesce(p_description,''))>2000 or p_cash_paid is null or p_cash_paid<0 or p_cash_paid>p_cost or p_is_existing and p_cash_paid>0 then raise exception 'Invalid asset details' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_key::text,0));select id into asset_id from public.farm_fixed_assets where farm_id=fid and registration_key=p_key;if found then return asset_id;end if;
 if p_category='Land' then p_method:='NONE';p_useful_life:=0;p_rate:=null;p_residual:=p_cost;end if;
 if p_method not in ('STRAIGHT_LINE','REDUCING_BALANCE','NONE') or p_method='STRAIGHT_LINE' and (p_useful_life is null or p_useful_life<=0 or p_useful_life>100 or p_rate is not null) or p_method='REDUCING_BALANCE' and (p_useful_life is null or p_useful_life<=0 or p_useful_life>100 or p_rate is null or p_rate<=0 or p_rate>100) or p_method='NONE' and p_category<>'Land' then raise exception 'Invalid depreciation configuration' using errcode='22023';end if;
 if not p_is_existing and p_opening_book_value is not null and p_opening_book_value<>p_cost then raise exception 'New assets begin at original cost; opening depreciation is for existing assets only' using errcode='22023';end if;
 if p_is_existing then
  if p_opening_book_value is null or p_opening_book_value<0 or p_opening_book_value>p_cost then raise exception 'Enter a valid opening book value for an existing asset' using errcode='22023';end if;
  opening_acc:=p_cost-p_opening_book_value;start_date:=current_date;
 else opening_acc:=0;start_date:=p_acquisition_date;end if;
 if opening_acc>p_cost-p_residual then raise exception 'Accumulated depreciation cannot exceed depreciable cost' using errcode='22023';end if;
 if p_replaces_asset_id is not null then
  select * into old_asset from public.farm_fixed_assets where id=p_replaces_asset_id and farm_id=fid for update;
  if not found or old_asset.status in ('DISPOSED','REPLACED') then raise exception 'Replacement asset is unavailable' using errcode='P0002';end if;
 end if;
 insert into public.farm_fixed_assets(farm_id,asset_code,registration_key,asset_name,category,original_cost,acquisition_date,depreciation_start_date,useful_life_years,residual_value,depreciation_method,reducing_balance_rate,opening_accumulated_depreciation,opening_book_value,current_condition,production_asset,description,replaces_asset_id,registered_as_existing,created_by)
 values(fid,null,p_key,trim(p_name),p_category,p_cost,p_acquisition_date,start_date,p_useful_life,p_residual,p_method,p_rate,opening_acc,p_cost-opening_acc,p_condition,p_production,coalesce(trim(p_description),''),p_replaces_asset_id,p_is_existing,auth.uid()) returning id,asset_code into asset_id,asset_code;
 if p_replaces_asset_id is not null then
  update public.farm_fixed_assets set status='REPLACED',disposed_at=p_acquisition_date,replaced_by_asset_id=asset_id,updated_at=now() where id=old_asset.id;
  insert into public.farm_asset_disposals(farm_id,asset_id,disposal_date,disposition,proceeds,reason,replacement_asset_id,idempotency_key,actor_user_id)
  values(fid,old_asset.id,p_acquisition_date,'REPLACED',0,'Replaced by asset '||asset_code,asset_id,gen_random_uuid(),auth.uid()) returning id into disposal_id;
 end if;
 if p_cash_paid>0 then
  if not private.has_farm_permission(fid,'cash_transactions.write') then raise exception 'Cash write permission is required to record an asset payment' using errcode='42501';end if;
  insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,linked_type,linked_id,created_by)
  values(fid,'EXPENSE',p_acquisition_date,p_cash_paid,'Asset acquisition','Cash paid for asset '||asset_code,asset_code,'ASSET_ACQUISITION',asset_id,auth.uid()) returning id into cash_id;
 end if;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata) values(fid,auth.uid(),'FARM_ASSET_REGISTERED','farm_fixed_asset',asset_id,jsonb_build_object('asset_code',asset_code,'registered_as_existing',p_is_existing,'opening_book_value',p_cost-opening_acc,'cash_paid',p_cash_paid));
 return asset_id;
end $$;
revoke all on function public.register_farm_asset(boolean,text,text,numeric,date,numeric,numeric,text,numeric,text,boolean,text,numeric,numeric,uuid,uuid) from public,anon;
grant execute on function public.register_farm_asset(boolean,text,text,numeric,date,numeric,numeric,text,numeric,text,boolean,text,numeric,numeric,uuid,uuid) to authenticated;

create function public.update_farm_asset(p_asset_id uuid,p_name text,p_condition text,p_production boolean,p_description text,
 p_useful_life numeric,p_residual numeric,p_method text,p_rate numeric,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;asset_row public.farm_fixed_assets%rowtype;before_value jsonb;after_value jsonb;settings_changed boolean;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'assets.write') then raise exception 'Asset write permission required' using errcode='42501';end if;
 select * into asset_row from public.farm_fixed_assets where id=p_asset_id and farm_id=fid and status in ('ACTIVE','DAMAGED') for update;
 if not found then raise exception 'Active asset not found' using errcode='P0002';end if;
 if nullif(trim(coalesce(p_name,'')),'') is null or char_length(trim(p_name))>160 or p_condition is null or p_condition not in ('Excellent','Good','Fair','Needs Repair','Damaged') or p_production is null or p_method is null or char_length(coalesce(p_description,''))>2000 or char_length(trim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'Invalid asset update or audit reason' using errcode='22023';end if;
 if asset_row.category='Land' then p_method:='NONE';p_useful_life:=0;p_residual:=asset_row.original_cost;p_rate:=null;end if;
 if p_residual is null or p_residual<0 or p_residual>asset_row.original_cost or p_residual>greatest(asset_row.residual_value,asset_row.original_cost-asset_row.opening_accumulated_depreciation-coalesce((select sum(d.amount) from public.farm_asset_depreciation d where d.asset_id=asset_row.id),0)) or p_method is null or p_method not in ('STRAIGHT_LINE','REDUCING_BALANCE','NONE') or p_method='NONE' and asset_row.category<>'Land' or p_useful_life>100 or p_method='STRAIGHT_LINE' and (p_useful_life is null or p_useful_life<=0 or p_rate is not null) or p_method='REDUCING_BALANCE' and (p_useful_life is null or p_useful_life<=0 or p_rate is null or p_rate<=0 or p_rate>100) then raise exception 'Invalid future depreciation settings' using errcode='22023';end if;
 before_value:=to_jsonb(asset_row);
 settings_changed:=asset_row.useful_life_years is distinct from p_useful_life or asset_row.residual_value is distinct from p_residual or asset_row.depreciation_method is distinct from p_method or asset_row.reducing_balance_rate is distinct from p_rate;
 update public.farm_fixed_assets set asset_name=trim(p_name),current_condition=p_condition,production_asset=p_production,description=coalesce(trim(p_description),''),useful_life_years=p_useful_life,residual_value=p_residual,depreciation_method=p_method,reducing_balance_rate=p_rate,depreciation_start_date=case when settings_changed then (date_trunc('month',current_date)+interval '1 month')::date else depreciation_start_date end,updated_at=now() where id=p_asset_id;
 select to_jsonb(a) into after_value from public.farm_fixed_assets a where a.id=p_asset_id;
 insert into public.farm_asset_setting_changes(farm_id,asset_id,before_state,after_state,reason,actor_user_id) values(fid,p_asset_id,before_value,after_value,trim(p_reason),auth.uid());
 return p_asset_id;
end $$;
revoke all on function public.update_farm_asset(uuid,text,text,boolean,text,numeric,numeric,text,numeric,text) from public,anon;
grant execute on function public.update_farm_asset(uuid,text,text,boolean,text,numeric,numeric,text,numeric,text) to authenticated;

create function public.allocate_farm_asset_depreciation(p_depreciation_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;dep public.farm_asset_depreciation%rowtype;batch record;batch_count integer;idx integer:=0;total_live bigint;remaining numeric;share numeric;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'assets.write') then raise exception 'Asset write permission required' using errcode='42501';end if;
 select * into dep from public.farm_asset_depreciation where id=p_depreciation_id and farm_id=fid for update;
 if not found then raise exception 'Depreciation record not found' using errcode='P0002';end if;
 if not exists(select 1 from public.farm_fixed_assets where id=dep.asset_id and farm_id=fid and production_asset) then raise exception 'This asset is not a production asset' using errcode='23514';end if;
 if dep.production_status='ALLOCATED' then return dep.id;end if;
 select count(*),coalesce(sum(b.live_quantity),0) into batch_count,total_live from public.production_batches b join public.ponds p on p.id=b.pond_id and p.farm_id=b.farm_id where b.farm_id=fid and b.live_quantity>0 and not b.is_closed and p.status='ACTIVE';
 if batch_count=0 then update public.farm_asset_depreciation set production_status='UNALLOCATED' where id=dep.id;return dep.id;end if;
 remaining:=dep.amount;
 for batch in select b.id,b.pond_id,b.live_quantity from public.production_batches b join public.ponds p on p.id=b.pond_id and p.farm_id=b.farm_id where b.farm_id=fid and b.live_quantity>0 and not b.is_closed and p.status='ACTIVE' order by b.pond_id,b.id for update of b loop
  idx:=idx+1;share:=case when idx=batch_count then remaining else round(dep.amount*batch.live_quantity/total_live,2) end;remaining:=remaining-share;
  if share<=0 then continue;end if;
  insert into public.farm_asset_depreciation_allocations(farm_id,depreciation_id,pond_id,batch_id,amount,live_fish_at_allocation) values(fid,dep.id,batch.pond_id,batch.id,share,batch.live_quantity);
  insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,source_type,source_id,description,actor_user_id)
  values(fid,batch.id,'DIRECT_EXPENSE',share,'farm_asset_depreciation',dep.id,'Asset depreciation: '||dep.period_start,auth.uid());
  update public.production_batches set remaining_cost=remaining_cost+share where id=batch.id;
 end loop;
 update public.farm_asset_depreciation set production_status='ALLOCATED' where id=dep.id;return dep.id;
end $$;
revoke all on function public.allocate_farm_asset_depreciation(uuid) from public,anon;
grant execute on function public.allocate_farm_asset_depreciation(uuid) to authenticated;

create function public.record_farm_asset_maintenance(p_asset_id uuid,p_date date,p_description text,p_cost numeric,p_notes text,p_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;asset_row public.farm_fixed_assets%rowtype;maintenance_id uuid;expense_id uuid;batch record;batch_count integer;idx integer:=0;total_live bigint;remaining numeric;share numeric;existing public.farm_asset_maintenance%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'assets.write') then raise exception 'Asset write permission required' using errcode='42501';end if;
 if p_key is null or p_date is null or p_date>current_date or nullif(trim(coalesce(p_description,'')),'') is null or char_length(p_description)>500 or p_cost is null or p_cost<0 or p_cost>999999999999.99 or char_length(coalesce(p_notes,''))>2000 then raise exception 'Invalid maintenance record' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_key::text,0));select * into existing from public.farm_asset_maintenance where farm_id=fid and idempotency_key=p_key;if found then return existing.id;end if;
 select * into asset_row from public.farm_fixed_assets where id=p_asset_id and farm_id=fid and status in ('ACTIVE','DAMAGED') for update;if not found then raise exception 'Asset not found' using errcode='P0002';end if;
 insert into public.farm_asset_maintenance(farm_id,asset_id,maintenance_date,description,cost,notes,idempotency_key,created_by) values(fid,asset_row.id,p_date,trim(p_description),p_cost,coalesce(trim(p_notes),''),p_key,auth.uid()) returning id into maintenance_id;
 if asset_row.production_asset and p_cost>0 then
  insert into public.farm_production_expenses(farm_id,occurred_at,category,description,amount,pond_id,notes,idempotency_key,created_by)
  values(fid,p_date::timestamptz,'Maintenance','Asset maintenance: '||trim(p_description),p_cost,null,coalesce(trim(p_notes),''),p_key,auth.uid()) returning id into expense_id;
  select count(*),coalesce(sum(b.live_quantity),0) into batch_count,total_live from public.production_batches b join public.ponds p on p.id=b.pond_id and p.farm_id=b.farm_id where b.farm_id=fid and b.live_quantity>0 and not b.is_closed and p.status='ACTIVE';
  if batch_count>0 then remaining:=p_cost;for batch in select b.id,b.pond_id,b.live_quantity from public.production_batches b join public.ponds p on p.id=b.pond_id and p.farm_id=b.farm_id where b.farm_id=fid and b.live_quantity>0 and not b.is_closed and p.status='ACTIVE' order by b.pond_id,b.id for update of b loop
   idx:=idx+1;share:=case when idx=batch_count then remaining else round(p_cost*batch.live_quantity/total_live,2) end;remaining:=remaining-share;if share<=0 then continue;end if;
   insert into public.farm_production_expense_allocations(farm_id,expense_id,pond_id,batch_id,amount,live_fish_at_allocation) values(fid,expense_id,batch.pond_id,batch.id,share,batch.live_quantity);
   insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,source_type,source_id,description,actor_user_id,occurred_at) values(fid,batch.id,'DIRECT_EXPENSE',share,'farm_production_expenses',expense_id,'Asset maintenance: '||trim(p_description),auth.uid(),p_date::timestamptz);
   update public.production_batches set remaining_cost=remaining_cost+share where id=batch.id;
  end loop;update public.farm_production_expenses set allocated_amount=case when idx>0 then p_cost-remaining else 0 end,allocation_status=case when idx=0 then 'UNALLOCATED' when remaining=0 then 'ALLOCATED' else 'PARTIAL' end where id=expense_id;end if;
  update public.farm_asset_maintenance set production_expense_id=expense_id where id=maintenance_id;
 end if;return maintenance_id;
end $$;
revoke all on function public.record_farm_asset_maintenance(uuid,date,text,numeric,text,uuid) from public,anon;
grant execute on function public.record_farm_asset_maintenance(uuid,date,text,numeric,text,uuid) to authenticated;

create function public.dispose_farm_asset(p_asset_id uuid,p_date date,p_disposition text,p_proceeds numeric,p_reason text,p_replacement_id uuid,p_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;asset_row public.farm_fixed_assets%rowtype;disposal_id uuid;existing public.farm_asset_disposals%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'assets.write') then raise exception 'Asset write permission required' using errcode='42501';end if;
 if p_key is null or p_date is null or p_date>current_date or p_disposition is null or p_disposition not in ('DAMAGED','DISPOSED','REPLACED') or p_proceeds is null or p_proceeds<0 or char_length(trim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'Invalid asset disposal' using errcode='22023';end if;
 select * into existing from public.farm_asset_disposals where farm_id=fid and idempotency_key=p_key;if found then return existing.id;end if;
 select * into asset_row from public.farm_fixed_assets where id=p_asset_id and farm_id=fid and status in ('ACTIVE','DAMAGED') for update;if not found then raise exception 'Asset not found' using errcode='P0002';end if;
 if p_disposition='REPLACED' and (p_replacement_id is null or not exists(select 1 from public.farm_fixed_assets where id=p_replacement_id and farm_id=fid and replaces_asset_id=asset_row.id)) then raise exception 'Register a linked replacement asset first' using errcode='22023';end if;
 perform public.post_farm_asset_depreciation(p_date);
 insert into public.farm_asset_disposals(farm_id,asset_id,disposal_date,disposition,proceeds,reason,replacement_asset_id,idempotency_key,actor_user_id) values(fid,asset_row.id,p_date,p_disposition,p_proceeds,trim(p_reason),p_replacement_id,p_key,auth.uid()) returning id into disposal_id;
 update public.farm_fixed_assets set status=p_disposition,disposed_at=case when p_disposition='DAMAGED' then null else p_date end,current_condition=case when p_disposition='DAMAGED' then 'Damaged' else current_condition end,updated_at=now() where id=asset_row.id;
 return disposal_id;
end $$;
revoke all on function public.dispose_farm_asset(uuid,date,text,numeric,text,uuid,uuid) from public,anon;
grant execute on function public.dispose_farm_asset(uuid,date,text,numeric,text,uuid,uuid) to authenticated;

create function public.configure_startup_recovery(p_target numeric,p_method text,p_rate numeric,p_effective date,p_description text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;policy_id uuid;before_state jsonb;after_state jsonb;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_permission(fid,'capital_recovery.manage') or private.has_farm_permission(fid,'assets.write')) then raise exception 'Startup recovery management permission required' using errcode='42501';end if;
 if p_target is null or p_target<=0 or p_target>999999999999.99 or p_method is null or p_method not in ('PER_KG','PERCENTAGE_OF_SALES','PER_FISH') or p_rate is null or p_rate<=0 or p_method='PERCENTAGE_OF_SALES' and p_rate>100 or p_effective is null or p_effective>current_date or char_length(coalesce(p_description,''))>2000 then raise exception 'Invalid startup recovery settings' using errcode='22023';end if;
 select id into policy_id from public.startup_recovery_policies where farm_id=fid for update;
 if found then select to_jsonb(p) into before_state from public.startup_recovery_policies p where p.farm_id=fid;update public.startup_recovery_policies set original_target=p_target,recovery_method=p_method,recovery_rate=p_rate,effective_date=p_effective,description=coalesce(trim(p_description),''),is_active=true,updated_by=auth.uid(),updated_at=now() where farm_id=fid returning id into policy_id;
 else insert into public.startup_recovery_policies(farm_id,original_target,recovery_method,recovery_rate,effective_date,description,updated_by) values(fid,p_target,p_method,p_rate,p_effective,coalesce(trim(p_description),''),auth.uid()) returning id into policy_id;end if;
 select to_jsonb(p) into after_state from public.startup_recovery_policies p where p.id=policy_id;
 insert into public.startup_recovery_policy_revisions(farm_id,policy_id,before_state,after_state,actor_user_id) values(fid,policy_id,before_state,after_state,auth.uid());return policy_id;
end $$;
revoke all on function public.configure_startup_recovery(numeric,text,numeric,date,text) from public,anon;
grant execute on function public.configure_startup_recovery(numeric,text,numeric,date,text) to authenticated;

create function public.record_startup_recovery_for_sale()
returns trigger language plpgsql security definer set search_path='' as $$
declare sale public.farm_cash_transactions%rowtype;policy public.startup_recovery_policies%rowtype;harvest public.harvest_events%rowtype;original public.startup_recovery_transactions%rowtype;recovered numeric;calculated numeric;cap numeric;transaction_id uuid;
begin
 if new.transaction_type='REVERSAL' and new.reversal_of is not null then
  select * into sale from public.farm_cash_transactions where id=new.reversal_of and farm_id=new.farm_id;
  if sale.transaction_type='RECEIPT' and sale.linked_type='HARVEST' then
   select * into original from public.startup_recovery_transactions where sale_cash_transaction_id=sale.id and transaction_type='CONTRIBUTION';
   if found and not exists(select 1 from public.startup_recovery_transactions where reversal_of=original.id) then
    insert into public.startup_recovery_transactions(farm_id,transaction_type,policy_id,sale_cash_transaction_id,harvest_id,amount,reversal_of,created_by)
    values(new.farm_id,'REVERSAL',original.policy_id,sale.id,original.harvest_id,original.amount,original.id,new.created_by);
   end if;
  end if;return new;
 end if;
 if new.transaction_type<>'RECEIPT' or new.linked_type<>'HARVEST' or new.linked_id is null then return new;end if;
 select * into policy from public.startup_recovery_policies where farm_id=new.farm_id and is_active for update;if not found or new.transaction_date<policy.effective_date then return new;end if;
 select * into harvest from public.harvest_events where id=new.linked_id and farm_id=new.farm_id;if not found then return new;end if;
 calculated:=case policy.recovery_method when 'PER_KG' then coalesce(harvest.total_weight_kg,0)*policy.recovery_rate when 'PERCENTAGE_OF_SALES' then new.amount*policy.recovery_rate/100 when 'PER_FISH' then harvest.quantity*policy.recovery_rate else 0 end;
 select coalesce(sum(case when transaction_type='CONTRIBUTION' then amount else -amount end),0) into recovered from public.startup_recovery_transactions where farm_id=new.farm_id and policy_id=policy.id;
 cap:=greatest(0,policy.original_target-recovered);calculated:=least(round(calculated,2),cap);
 if calculated>0 then insert into public.startup_recovery_transactions(farm_id,transaction_type,policy_id,sale_cash_transaction_id,harvest_id,amount,created_by) values(new.farm_id,'CONTRIBUTION',policy.id,new.id,harvest.id,calculated,new.created_by);end if;
 return new;
end $$;
revoke all on function public.record_startup_recovery_for_sale() from public,anon,authenticated,service_role;
create trigger farm_cash_startup_recovery after insert on public.farm_cash_transactions for each row execute function public.record_startup_recovery_for_sale();

create or replace function public.record_farm_cash_transaction(
 p_type text,p_date date,p_amount numeric,p_category text,p_description text,p_reference text default null,p_linked_type text default null,p_linked_id uuid default null
) returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid;transaction_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE' and private.has_farm_cash_permission(m.farm_id,'cash_transactions.write');
 if fid is null then raise exception 'Cash transaction write permission required' using errcode='42501';end if;
 if p_type is null or p_type not in ('EXPENSE','RECEIPT') or p_date is null or p_amount is null or p_amount<=0 or char_length(btrim(coalesce(p_category,''))) not between 2 and 80 or char_length(btrim(coalesce(p_description,''))) not between 2 and 500 or p_reference is not null and char_length(p_reference)>160 or (p_linked_type is null)<>(p_linked_id is null) then raise exception 'Invalid cash transaction' using errcode='22023';end if;
 if p_linked_type is not null then
  if p_type='EXPENSE' and p_linked_type='FEED_PURCHASE' and exists(select 1 from public.feed_purchase_lots where id=p_linked_id and farm_id=fid) then null;
  elsif p_type='EXPENSE' and p_linked_type='DIRECT_EXPENSE' and exists(select 1 from public.production_cost_ledger where id=p_linked_id and farm_id=fid and entry_type='DIRECT_EXPENSE') then null;
  elsif p_type='EXPENSE' and p_linked_type='ASSET_ACQUISITION' and exists(select 1 from public.farm_fixed_assets where id=p_linked_id and farm_id=fid) then null;
  elsif p_type='RECEIPT' and p_linked_type='HARVEST' and exists(select 1 from public.harvest_events where id=p_linked_id and farm_id=fid) then null;
  else raise exception 'Linked farm record not found or not valid for this cash transaction' using errcode='P0002';end if;
 end if;
 insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,linked_type,linked_id,created_by) values(fid,p_type,p_date,p_amount,btrim(p_category),btrim(p_description),nullif(btrim(p_reference),''),p_linked_type,p_linked_id,auth.uid()) returning id into transaction_id;return transaction_id;
end $$;
revoke all on function public.record_farm_cash_transaction(text,date,numeric,text,text,text,text,uuid) from public,anon;
grant execute on function public.record_farm_cash_transaction(text,date,numeric,text,text,text,text,uuid) to authenticated;

create function public.get_farm_assets(p_search text default '',p_category text default null,p_status text default null,p_limit integer default 10,p_offset integer default 0)
returns jsonb language plpgsql security definer set search_path='' as $$
declare fid uuid;result jsonb;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_permission(fid,'assets.read') or private.has_farm_permission(fid,'assets.write') or private.has_farm_permission(fid,'financial_reports.read')) then raise exception 'Asset read permission required' using errcode='42501';end if;
 if p_limit not between 1 and 10 or p_offset<0 or char_length(coalesce(p_search,''))>100 or p_category is not null and p_category not in ('Land','Buildings','Ponds & Infrastructure','Pumps & Machinery','Generators','Aerators','Vehicles','Tools & Equipment','Office Equipment','Other Fixed Assets') or p_status is not null and p_status not in ('ACTIVE','DAMAGED','DISPOSED','REPLACED') then raise exception 'Invalid asset filters' using errcode='22023';end if;
 select jsonb_build_object(
  'assets',coalesce((select jsonb_agg(to_jsonb(x) order by x.asset_name,x.asset_code) from (select a.id,a.asset_code,a.asset_name,a.category,a.original_cost,a.acquisition_date,a.useful_life_years,a.residual_value,a.depreciation_method,a.reducing_balance_rate,a.opening_accumulated_depreciation,a.opening_book_value,a.current_condition,a.status,a.production_asset,a.description,a.registered_as_existing,a.disposed_at,a.replaces_asset_id,a.replaced_by_asset_id,
   a.opening_accumulated_depreciation+coalesce((select sum(d.amount) from public.farm_asset_depreciation d where d.asset_id=a.id),0) accumulated_depreciation,
   greatest(a.residual_value,a.original_cost-a.opening_accumulated_depreciation-coalesce((select sum(d.amount) from public.farm_asset_depreciation d where d.asset_id=a.id),0)) current_book_value,
   case when a.depreciation_method='STRAIGHT_LINE' then round((a.original_cost-a.residual_value)/(a.useful_life_years*12),2) when a.depreciation_method='REDUCING_BALANCE' then round(greatest(a.residual_value,a.original_cost-a.opening_accumulated_depreciation-coalesce((select sum(d.amount) from public.farm_asset_depreciation d where d.asset_id=a.id),0))*a.reducing_balance_rate/1200,2) else 0 end monthly_depreciation
   from public.farm_fixed_assets a where a.farm_id=fid and (p_search='' or a.asset_name ilike '%'||p_search||'%' or a.asset_code ilike '%'||p_search||'%') and (p_category is null or a.category=p_category) and (p_status is null or a.status=p_status) order by a.asset_name,a.asset_code limit p_limit offset p_offset) x),'[]'::jsonb),
  'total',(select count(*) from public.farm_fixed_assets a where a.farm_id=fid and (p_search='' or a.asset_name ilike '%'||p_search||'%' or a.asset_code ilike '%'||p_search||'%') and (p_category is null or a.category=p_category) and (p_status is null or a.status=p_status)),
  'summary',(select jsonb_build_object('totalAssets',(select count(*) from public.farm_fixed_assets where farm_id=fid),'originalAssetValue',coalesce(sum(original_cost),0),'accumulatedDepreciation',coalesce(sum(opening_accumulated_depreciation+(select coalesce(sum(d.amount),0) from public.farm_asset_depreciation d where d.asset_id=a.id)),0),'currentBookValue',coalesce(sum(greatest(residual_value,original_cost-opening_accumulated_depreciation-(select coalesce(sum(d.amount),0) from public.farm_asset_depreciation d where d.asset_id=a.id))),0),'monthlyDepreciation',coalesce((select sum(amount) from public.farm_asset_depreciation where farm_id=fid and period_start=date_trunc('month',current_date)::date),0)) from public.farm_fixed_assets a where a.farm_id=fid and status in ('ACTIVE','DAMAGED')),
  'recovery',(select jsonb_build_object('configured',true,'target',p.original_target,'recovered',greatest(0,coalesce((select sum(case when t.transaction_type='CONTRIBUTION' then t.amount else -t.amount end) from public.startup_recovery_transactions t where t.policy_id=p.id),0)),'method',p.recovery_method,'rate',p.recovery_rate,'effectiveDate',p.effective_date,'status',case when coalesce((select sum(case when t.transaction_type='CONTRIBUTION' then t.amount else -t.amount end) from public.startup_recovery_transactions t where t.policy_id=p.id),0)>=p.original_target then 'FULLY_RECOVERED' else 'IN_PROGRESS' end) from public.startup_recovery_policies p where p.farm_id=fid and p.is_active)
 ) into result;return result;
end $$;
revoke all on function public.get_farm_assets(text,text,text,integer,integer) from public,anon;
grant execute on function public.get_farm_assets(text,text,text,integer,integer) to authenticated;

create function public.get_farm_asset_detail(p_asset_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare fid uuid;result jsonb;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_permission(fid,'assets.read') or private.has_farm_permission(fid,'assets.write') or private.has_farm_permission(fid,'financial_reports.read')) then raise exception 'Asset read permission required' using errcode='42501';end if;
 select jsonb_build_object('asset',to_jsonb(a)||jsonb_build_object('accumulated_depreciation',a.opening_accumulated_depreciation+coalesce((select sum(d.amount) from public.farm_asset_depreciation d where d.asset_id=a.id),0),'current_book_value',greatest(a.residual_value,a.original_cost-a.opening_accumulated_depreciation-coalesce((select sum(d.amount) from public.farm_asset_depreciation d where d.asset_id=a.id),0)),'annual_depreciation',case when a.depreciation_method='STRAIGHT_LINE' then round((a.original_cost-a.residual_value)/a.useful_life_years,2) when a.depreciation_method='REDUCING_BALANCE' then round(greatest(a.residual_value,a.original_cost-a.opening_accumulated_depreciation-coalesce((select sum(d.amount) from public.farm_asset_depreciation d where d.asset_id=a.id),0))*a.reducing_balance_rate/100,2) else 0 end,'monthly_depreciation',case when a.depreciation_method='STRAIGHT_LINE' then round((a.original_cost-a.residual_value)/(a.useful_life_years*12),2) when a.depreciation_method='REDUCING_BALANCE' then round(greatest(a.residual_value,a.original_cost-a.opening_accumulated_depreciation-coalesce((select sum(d.amount) from public.farm_asset_depreciation d where d.asset_id=a.id),0))*a.reducing_balance_rate/1200,2) else 0 end),
  'depreciation',coalesce((select jsonb_agg(to_jsonb(d) order by d.period_start desc) from public.farm_asset_depreciation d where d.asset_id=a.id),'[]'::jsonb),
  'maintenance',coalesce((select jsonb_agg(to_jsonb(m) order by m.maintenance_date desc) from public.farm_asset_maintenance m where m.asset_id=a.id),'[]'::jsonb),
  'disposals',coalesce((select jsonb_agg(to_jsonb(x) order by x.disposal_date desc) from public.farm_asset_disposals x where x.asset_id=a.id),'[]'::jsonb),
  'allocations',coalesce((select jsonb_agg(jsonb_build_object('period_start',d.period_start,'amount',al.amount,'pond_id',al.pond_id,'batch_id',al.batch_id,'live_fish',al.live_fish_at_allocation) order by d.period_start desc) from public.farm_asset_depreciation d join public.farm_asset_depreciation_allocations al on al.depreciation_id=d.id where d.asset_id=a.id),'[]'::jsonb),
  'changes',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from public.farm_asset_setting_changes c where c.asset_id=a.id),'[]'::jsonb)) into result from public.farm_fixed_assets a where a.id=p_asset_id and a.farm_id=fid;
 if result is null then raise exception 'Asset not found' using errcode='P0002';end if;return result;
end $$;
revoke all on function public.get_farm_asset_detail(uuid) from public,anon;
grant execute on function public.get_farm_asset_detail(uuid) to authenticated;

create function public.get_startup_recovery_summary()
returns jsonb language plpgsql security definer set search_path='' as $$
declare fid uuid;result jsonb;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_permission(fid,'assets.read') or private.has_farm_permission(fid,'capital_recovery.manage') or private.has_farm_permission(fid,'financial_reports.read')) then raise exception 'Recovery read permission required' using errcode='42501';end if;
 select case when p.id is null then jsonb_build_object('configured',false) else jsonb_build_object('configured',true,'id',p.id,'target',p.original_target,'recovered',greatest(0,coalesce(sum(case when t.transaction_type='CONTRIBUTION' then t.amount else -t.amount end),0)),'remaining',greatest(0,p.original_target-coalesce(sum(case when t.transaction_type='CONTRIBUTION' then t.amount else -t.amount end),0)),'percentage',least(100,round(100*coalesce(sum(case when t.transaction_type='CONTRIBUTION' then t.amount else -t.amount end),0)/p.original_target,2)),'method',p.recovery_method,'rate',p.recovery_rate,'effectiveDate',p.effective_date,'description',p.description,'status',case when coalesce(sum(case when t.transaction_type='CONTRIBUTION' then t.amount else -t.amount end),0)>=p.original_target then 'FULLY_RECOVERED' else 'IN_PROGRESS' end,'transactions',coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc) filter(where t.id is not null),'[]'::jsonb)) end into result from public.startup_recovery_policies p left join public.startup_recovery_transactions t on t.policy_id=p.id where p.farm_id=fid and p.is_active group by p.id;
 if result is null then result:=jsonb_build_object('configured',false);end if;return result;
end $$;
revoke all on function public.get_startup_recovery_summary() from public,anon;
grant execute on function public.get_startup_recovery_summary() to authenticated;

notify pgrst,'reload schema';
commit;
