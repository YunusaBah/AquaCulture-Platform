-- Farm staff lifecycle, pond water-change schedules and bounded dashboard data.
-- All writes are performed through caller-authorized functions; no cloud apply.
begin;

-- Finance visibility is deliberately not inherited from the general reports.read
-- capability. Owners retain access; staff need the explicit finance key.
create or replace function private.has_farm_permission(target_farm_id uuid, permission_key text)
returns boolean language sql stable security definer set search_path=''
as $$ select auth.uid() is not null and exists(
 select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.farm_id=target_farm_id and m.user_id=auth.uid() and m.is_active and f.status='ACTIVE'
 and (m.role='OWNER' or coalesce((m.permissions->>permission_key)::boolean,false)
   or (permission_key='operations.write' and (coalesce((m.permissions->>'species.write')::boolean,false) or coalesce((m.permissions->>'stocking.write')::boolean,false) or coalesce((m.permissions->>'feeding.write')::boolean,false) or coalesce((m.permissions->>'inventory.write')::boolean,false) or coalesce((m.permissions->>'mortality.write')::boolean,false) or coalesce((m.permissions->>'water_quality.write')::boolean,false) or coalesce((m.permissions->>'harvest.write')::boolean,false)))
   or (permission_key='operations.manage' and (coalesce((m.permissions->>'species.write')::boolean,false) or coalesce((m.permissions->>'inventory.write')::boolean,false) or coalesce((m.permissions->>'water_quality.manage')::boolean,false)))
   or (permission_key in ('stocking.read','feeding.read','mortality.read','harvest.read','population.read') and coalesce((m.permissions->>'financial_reports.read')::boolean,false))
   or (permission_key like '%.read' and permission_key not in ('financial_reports.read','staff.manage') and coalesce((m.permissions->>'reports.read')::boolean,false))
 )) $$;
revoke all on function private.has_farm_permission(uuid,text) from public,anon;
grant execute on function private.has_farm_permission(uuid,text) to authenticated;

alter table public.farm_memberships add column if not exists email text;
update public.farm_memberships m set email=lower(u.email) from auth.users u where u.id=m.user_id and m.email is distinct from lower(u.email);
drop policy if exists memberships_owner_manage on public.farm_memberships;
create policy memberships_owner_read on public.farm_memberships for select to authenticated
 using(private.is_active_farm_owner(farm_id));
revoke insert,update,delete on public.farm_memberships from authenticated;
drop policy if exists ponds_owner_write on public.ponds;
create policy ponds_permission_write on public.ponds for all to authenticated
 using(private.has_farm_permission(farm_id,'ponds.manage')) with check(private.has_farm_permission(farm_id,'ponds.manage'));

-- Cost-bearing tables are private financial data. General report access must
-- never reveal prices or remaining production costs.
drop policy if exists production_batches_read on public.production_batches;
create policy production_batches_financial_read on public.production_batches for select to authenticated using(private.has_farm_permission(farm_id,'financial_reports.read'));
drop policy if exists feed_purchase_lots_read on public.feed_purchase_lots;
create policy feed_purchase_lots_financial_read on public.feed_purchase_lots for select to authenticated using(private.has_farm_permission(farm_id,'financial_reports.read'));
drop policy if exists production_cost_ledger_read on public.production_cost_ledger;
create policy production_cost_ledger_financial_read on public.production_cost_ledger for select to authenticated using(private.has_farm_permission(farm_id,'financial_reports.read'));
drop policy if exists feed_consumption_lots_read on public.feed_consumption_lots;
create policy feed_consumption_lots_financial_read on public.feed_consumption_lots for select to authenticated using(exists(select 1 from public.feeding_events e where e.id=feeding_event_id and private.has_farm_permission(e.farm_id,'financial_reports.read')));
drop policy if exists feed_cost_allocations_read on public.feed_cost_allocations;
create policy feed_cost_allocations_financial_read on public.feed_cost_allocations for select to authenticated using(exists(select 1 from public.production_batches b where b.id=batch_id and private.has_farm_permission(b.farm_id,'financial_reports.read')));
drop policy if exists production_expenses_read on public.production_expenses;
create policy production_expenses_financial_read on public.production_expenses for select to authenticated using(private.has_farm_permission(farm_id,'financial_reports.read'));
drop policy if exists production_event_allocations_read on public.production_event_allocations;
create policy production_event_allocations_financial_read on public.production_event_allocations for select to authenticated using(private.has_farm_permission(farm_id,'financial_reports.read'));

-- Expense corrections are append-only signed ledger adjustments. An expense
-- cannot be corrected after its batch has moved cost into harvest or mortality.
alter table public.production_cost_ledger drop constraint if exists production_cost_ledger_amount_check;
alter table public.production_cost_ledger add constraint production_cost_ledger_amount_sign_check check(entry_type='ADJUSTMENT' or amount>=0);
create table public.production_expense_corrections(
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete cascade,
 expense_id uuid not null references public.production_expenses(id) on delete restrict,
 batch_id uuid not null references public.production_batches(id) on delete restrict,
 amount numeric(14,2) not null check(amount>0),reason text not null check(char_length(trim(reason)) between 3 and 500),
 idempotency_key uuid not null,created_by uuid not null references auth.users(id) on delete restrict,created_at timestamptz not null default now(),
 unique(farm_id,idempotency_key)
);
create index production_expense_corrections_expense_idx on public.production_expense_corrections(farm_id,expense_id,created_at);
alter table public.production_expense_corrections enable row level security;
create policy production_expense_corrections_financial_read on public.production_expense_corrections for select to authenticated using(private.has_farm_permission(farm_id,'financial_reports.read'));
revoke all on public.production_expense_corrections from anon,authenticated;
grant select on public.production_expense_corrections to authenticated;

create function public.reverse_production_expense(p_expense_id uuid,p_amount numeric,p_reason text,p_idempotency_key uuid)
returns uuid language plpgsql security definer set search_path=''
as $$ declare fid uuid; expense_row public.production_expenses%rowtype; batch_row public.production_batches%rowtype; corrected numeric(14,2); remainder numeric(14,2); correction_id uuid; previous public.production_expense_corrections%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'production_cost.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_idempotency_key is null or p_reason is null or char_length(trim(p_reason)) not between 3 and 500 or (p_amount is not null and p_amount<=0) then raise exception 'Invalid expense correction' using errcode='22023'; end if;
 select * into previous from public.production_expense_corrections where farm_id=fid and idempotency_key=p_idempotency_key;
 if found then
  if previous.expense_id<>p_expense_id or previous.reason<>trim(p_reason) or (p_amount is not null and previous.amount<>p_amount) then raise exception 'Correction key was already used for another request' using errcode='23505'; end if;
  return previous.id;
 end if;
 select * into expense_row from public.production_expenses where id=p_expense_id and farm_id=fid for update;
 if not found then raise exception 'Expense not found' using errcode='P0002'; end if;
 select * into batch_row from public.production_batches where id=expense_row.batch_id and farm_id=fid for update;
 if not found or batch_row.is_closed or not batch_row.cost_complete or batch_row.harvested_quantity>0 or batch_row.mortality_quantity>0 then raise exception 'Expense can only be reversed while batch cost remains complete and untransferred' using errcode='23514'; end if;
 select coalesce(sum(c.amount),0) into corrected from public.production_expense_corrections c where c.farm_id=fid and c.expense_id=p_expense_id;
 remainder:=expense_row.amount-corrected;
 if remainder<=0 then raise exception 'Expense is already fully reversed' using errcode='23514'; end if;
 corrected:=coalesce(p_amount,remainder);
 if corrected>remainder or corrected>batch_row.remaining_cost then raise exception 'Correction exceeds reversible remaining cost' using errcode='23514'; end if;
 insert into public.production_expense_corrections(farm_id,expense_id,batch_id,amount,reason,idempotency_key,created_by)
 values(fid,p_expense_id,expense_row.batch_id,corrected,trim(p_reason),p_idempotency_key,auth.uid()) returning id into correction_id;
 insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,source_type,source_id,description,actor_user_id)
 values(fid,expense_row.batch_id,'ADJUSTMENT',-corrected,'production_expense_corrections',correction_id,'Expense reversal: '||trim(p_reason),auth.uid());
 update public.production_batches set remaining_cost=remaining_cost-corrected where id=expense_row.batch_id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(fid,auth.uid(),'PRODUCTION_EXPENSE_REVERSED','production_expense',p_expense_id::text,jsonb_build_object('correction_id',correction_id,'amount',corrected,'reason',trim(p_reason)));
 return correction_id;
end $$;

-- Operational APIs need feeding and harvest counts, but those source tables
-- also carry cost/selling-price columns. Expose safe projections by capability.
create view public.farm_feeding_events_operational with (security_barrier=true) as
 select id,farm_id,pond_id,feed_type,quantity,unit,fed_at,observations,inventory_id,created_by,created_at,updated_at,
  cost_status,allocation_method,batch_id,feed_formulation,pellet_size,live_population_at_fed
 from public.feeding_events where private.has_farm_permission(farm_id,'feeding.read');
create view public.farm_feeding_events_financial with (security_barrier=true) as
 select * from public.feeding_events where private.has_farm_permission(farm_id,'financial_reports.read');
create view public.farm_feed_inventory_operational with (security_barrier=true) as
 select id,farm_id,feed_type,unit,quantity,created_at,updated_at from public.feed_inventory
 where private.has_farm_permission(farm_id,'feeding.read');
create view public.farm_stocking_events_operational with (security_barrier=true) as
 select id,farm_id,pond_id,species_id,quantity,stocked_at,initial_average_weight_g,supplier,created_by,created_at,updated_at
 from public.stocking_events where private.has_farm_permission(farm_id,'stocking.read');
create view public.farm_stocking_events_financial with (security_barrier=true) as
 select * from public.stocking_events where private.has_farm_permission(farm_id,'financial_reports.read');
create view public.farm_harvest_events_operational with (security_barrier=true) as
 select id,farm_id,pond_id,species_id,quantity,harvested_at,notes,created_by,created_at,batch_id,average_fish_weight_g,total_weight_kg
 from public.harvest_events where private.has_farm_permission(farm_id,'harvest.read');
create view public.farm_harvest_events_financial with (security_barrier=true) as
 select * from public.harvest_events where private.has_farm_permission(farm_id,'financial_reports.read');
revoke select on public.feeding_events,public.feed_inventory,public.harvest_events,public.stocking_events from authenticated;
grant select on public.farm_feeding_events_operational,public.farm_feeding_events_financial,public.farm_feed_inventory_operational,public.farm_stocking_events_operational,public.farm_stocking_events_financial,public.farm_harvest_events_operational,public.farm_harvest_events_financial to authenticated;

create or replace function public.get_production_cost_period(p_from timestamptz,p_to timestamptz,p_granularity text,p_pond_id uuid default null)
returns table(period_start timestamptz,entry_type text,amount numeric,entry_count bigint)
language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'financial_reports.read') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_from is null or p_to is null or p_to<=p_from or p_to-p_from>interval '2 years' or p_granularity not in ('day','week','month') then raise exception 'Invalid report interval' using errcode='22023'; end if;
 if p_pond_id is not null and not exists(select 1 from public.ponds where id=p_pond_id and farm_id=fid) then raise exception 'Pond not found' using errcode='P0002'; end if;
 return query select date_trunc(p_granularity,l.occurred_at),l.entry_type,sum(l.amount),count(*)
 from public.production_cost_ledger l join public.production_batches b on b.id=l.batch_id and b.farm_id=l.farm_id
 where l.farm_id=fid and l.occurred_at>=p_from and l.occurred_at<p_to and (p_pond_id is null or b.pond_id=p_pond_id)
 group by date_trunc(p_granularity,l.occurred_at),l.entry_type order by 1,2;
end $$;

create table public.farm_staff_invitations(
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete cascade,
 email text not null check(char_length(email) between 3 and 254 and email=lower(email)),
 role public.farm_member_role not null check(role in ('MANAGER','WORKER')),
 permissions jsonb not null default '{}'::jsonb check(jsonb_typeof(permissions)='object'),
 status text not null default 'PENDING' check(status in ('PENDING','SENT','ACCEPTED','REVOKED','CANCELLED','EXPIRED')),
 auth_user_id uuid references auth.users(id) on delete set null,
 invited_by uuid not null references auth.users(id) on delete restrict,
 expires_at timestamptz not null default now()+interval '7 days',
 accepted_at timestamptz,revoked_at timestamptz,created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create unique index farm_staff_invitations_pending_email_idx on public.farm_staff_invitations(email) where status in ('PENDING','SENT');
create index farm_staff_invitations_farm_created_idx on public.farm_staff_invitations(farm_id,created_at desc);
create trigger farm_staff_invitations_updated before update on public.farm_staff_invitations for each row execute function public.set_updated_at();
alter table public.farm_staff_invitations enable row level security;
create policy farm_staff_invitations_owner_read on public.farm_staff_invitations for select to authenticated using(private.is_active_farm_owner(farm_id));
revoke all on public.farm_staff_invitations from anon,authenticated;
grant select on public.farm_staff_invitations to authenticated;

create function private.require_active_farm_owner() returns uuid
language plpgsql stable security definer set search_path=''
as $$ declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.role='OWNER' and m.is_active and f.status='ACTIVE';
 if fid is null then raise exception 'Active farm owner required' using errcode='42501'; end if;
 return fid;
end $$;
revoke all on function private.require_active_farm_owner() from public,anon;
grant execute on function private.require_active_farm_owner() to authenticated;

create function private.valid_staff_permissions(p_permissions jsonb) returns boolean
language sql immutable set search_path=''
as $$ select coalesce(jsonb_typeof(p_permissions)='object'
 and not exists(select 1 from jsonb_each(p_permissions) e
  where e.key not in ('ponds.manage','species.read','species.write','stocking.read','stocking.write','feeding.read','feeding.write','inventory.write','water_quality.read','water_quality.write','water_quality.manage','mortality.read','mortality.write','harvest.read','harvest.write','population.read','population.manage','production_cost.write','reports.read','financial_reports.read')
   or jsonb_typeof(e.value)<>'boolean'),false) $$;
revoke all on function private.valid_staff_permissions(jsonb) from public,anon,authenticated;

create function public.create_farm_staff_invitation(p_email text,p_role public.farm_member_role,p_permissions jsonb default '{}'::jsonb)
returns uuid language plpgsql security definer set search_path=''
as $$ declare fid uuid; invitation_id uuid; normalized_email text;
begin
 fid:=private.require_active_farm_owner(); normalized_email:=lower(btrim(p_email));
 if normalized_email is null or char_length(normalized_email)>254 or normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
  or p_role is null or p_role not in ('MANAGER','WORKER') or not private.valid_staff_permissions(coalesce(p_permissions,'{}'::jsonb)) then
  raise exception 'Invalid staff invitation' using errcode='22023';
 end if;
 update public.farm_staff_invitations set status='EXPIRED' where email=normalized_email and status in ('PENDING','SENT') and expires_at<=now();
 if exists(select 1 from auth.users u join public.farm_memberships m on m.user_id=u.id where lower(u.email)=normalized_email) then
  raise exception 'This email already has farm access' using errcode='23505';
 end if;
 insert into public.farm_staff_invitations(farm_id,email,role,permissions,invited_by)
 values(fid,normalized_email,p_role,coalesce(p_permissions,'{}'::jsonb),auth.uid()) returning id into invitation_id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(fid,auth.uid(),'STAFF_INVITATION_CREATED','farm_staff_invitation',invitation_id::text,jsonb_build_object('email',normalized_email,'role',p_role));
 return invitation_id;
end $$;

create function public.attach_farm_invitation_user(p_invitation_id uuid,p_user_id uuid)
returns void language plpgsql security definer set search_path=''
as $$ declare fid uuid; invitation_email text; user_email text;
begin
 fid:=private.require_active_farm_owner();
 select email into invitation_email from public.farm_staff_invitations where id=p_invitation_id and farm_id=fid and status='PENDING' and expires_at>now() for update;
 select lower(email) into user_email from auth.users where id=p_user_id;
 if invitation_email is null or user_email is null or invitation_email<>user_email
  or exists(select 1 from public.farm_memberships where user_id=p_user_id) then
  raise exception 'Invitation cannot be linked to this account' using errcode='23514';
 end if;
 update public.farm_staff_invitations set auth_user_id=p_user_id,status='SENT' where id=p_invitation_id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(fid,auth.uid(),'STAFF_INVITATION_SENT','farm_staff_invitation',p_invitation_id::text,jsonb_build_object('email',invitation_email));
end $$;

create function public.cancel_farm_staff_invitation(p_invitation_id uuid,p_reason text default 'INVITE_FAILED')
returns void language plpgsql security definer set search_path=''
as $$ declare fid uuid; inv public.farm_staff_invitations%rowtype;
begin
 fid:=private.require_active_farm_owner();
 update public.farm_staff_invitations set status=case when p_reason='REVOKED' then 'REVOKED' else 'CANCELLED' end,
  revoked_at=case when p_reason='REVOKED' then now() else revoked_at end
 where id=p_invitation_id and farm_id=fid and status in ('PENDING','SENT') returning * into inv;
 if not found then raise exception 'Pending invitation not found' using errcode='P0002'; end if;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(fid,auth.uid(),case when p_reason='REVOKED' then 'STAFF_INVITATION_REVOKED' else 'STAFF_INVITATION_CANCELLED' end,'farm_staff_invitation',inv.id::text,jsonb_build_object('email',inv.email));
end $$;

create function public.accept_farm_staff_invitation()
returns uuid language plpgsql security definer set search_path=''
as $$ declare inv public.farm_staff_invitations%rowtype; membership_id uuid; user_email text;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select lower(email) into user_email from auth.users where id=auth.uid();
 select * into inv from public.farm_staff_invitations where auth_user_id=auth.uid() and status='SENT' and expires_at>now() and email=user_email for update;
 if not found then raise exception 'No valid staff invitation found' using errcode='P0002'; end if;
 insert into public.farm_memberships(farm_id,user_id,email,role,is_active,permissions,created_by)
 values(inv.farm_id,auth.uid(),user_email,inv.role,true,inv.permissions,inv.invited_by) returning id into membership_id;
 update public.farm_staff_invitations set status='ACCEPTED',accepted_at=now() where id=inv.id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(inv.farm_id,auth.uid(),'STAFF_INVITATION_ACCEPTED','farm_membership',membership_id::text,jsonb_build_object('email',user_email,'role',inv.role));
 return inv.farm_id;
end $$;

create function public.set_farm_staff_permissions(p_user_id uuid,p_permissions jsonb)
returns void language plpgsql security definer set search_path=''
as $$ declare fid uuid; old_permissions jsonb;
begin
 fid:=private.require_active_farm_owner();
 if not private.valid_staff_permissions(p_permissions) then raise exception 'Invalid permission set' using errcode='22023'; end if;
 update public.farm_memberships set permissions=p_permissions where farm_id=fid and user_id=p_user_id and role in ('MANAGER','WORKER') returning permissions into old_permissions;
 if not found then raise exception 'Staff member not found' using errcode='P0002'; end if;
 -- The membership audit trigger records the before/after permission sets.
end $$;

create function public.set_farm_staff_status(p_user_id uuid,p_is_active boolean)
returns void language plpgsql security definer set search_path=''
as $$ declare fid uuid;
begin
 fid:=private.require_active_farm_owner();
 if p_is_active is null then raise exception 'Invalid staff status' using errcode='22023'; end if;
 update public.farm_memberships set is_active=p_is_active where farm_id=fid and user_id=p_user_id and role in ('MANAGER','WORKER');
 if not found then raise exception 'Staff member not found' using errcode='P0002'; end if;
end $$;

create function private.audit_farm_staff_membership() returns trigger
language plpgsql security definer set search_path=''
as $$ begin
 if tg_op='UPDATE' then
  if old.permissions is distinct from new.permissions then
   insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
   values(new.farm_id,auth.uid(),'STAFF_PERMISSIONS_CHANGED','farm_membership',new.id::text,jsonb_build_object('user_id',new.user_id,'old_permissions',old.permissions,'new_permissions',new.permissions));
  end if;
  if old.is_active is distinct from new.is_active then
   insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
   values(new.farm_id,auth.uid(),case when new.is_active then 'STAFF_REACTIVATED' else 'STAFF_DEACTIVATED' end,'farm_membership',new.id::text,jsonb_build_object('user_id',new.user_id));
  end if;
 elsif tg_op='INSERT' and new.role<>'OWNER' then
  insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
  values(new.farm_id,auth.uid(),'STAFF_MEMBERSHIP_CREATED','farm_membership',new.id::text,jsonb_build_object('user_id',new.user_id,'role',new.role));
 end if;
 return new;
end $$;
revoke all on function private.audit_farm_staff_membership() from public,anon,authenticated,service_role;
create trigger farm_membership_staff_audit after insert or update on public.farm_memberships for each row execute function private.audit_farm_staff_membership();

revoke all on function public.create_farm_staff_invitation(text,public.farm_member_role,jsonb) from public,anon;
revoke all on function public.attach_farm_invitation_user(uuid,uuid) from public,anon;
revoke all on function public.cancel_farm_staff_invitation(uuid,text) from public,anon;
revoke all on function public.accept_farm_staff_invitation() from public,anon;
revoke all on function public.set_farm_staff_permissions(uuid,jsonb) from public,anon;
revoke all on function public.set_farm_staff_status(uuid,boolean) from public,anon;
grant execute on function public.create_farm_staff_invitation(text,public.farm_member_role,jsonb),public.attach_farm_invitation_user(uuid,uuid),public.cancel_farm_staff_invitation(uuid,text),public.set_farm_staff_permissions(uuid,jsonb),public.set_farm_staff_status(uuid,boolean) to authenticated;
grant execute on function public.accept_farm_staff_invitation() to authenticated;

-- Pond schedules are independent, configurable intervals. Events are immutable.
create table public.water_change_schedules(
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete cascade,
 pond_id uuid not null references public.ponds(id) on delete cascade,
 interval_days integer not null check(interval_days between 1 and 365),
 starts_at timestamptz not null default now(),last_change_at timestamptz,
 next_due_at timestamptz not null,created_by uuid not null references auth.users(id) on delete restrict,
 updated_by uuid not null references auth.users(id) on delete restrict,created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 unique(farm_id,pond_id)
);
create index water_change_schedules_due_idx on public.water_change_schedules(farm_id,next_due_at);
create table public.water_change_events(
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete cascade,
 pond_id uuid not null references public.ponds(id) on delete restrict,schedule_id uuid references public.water_change_schedules(id) on delete set null,
 changed_at timestamptz not null,volume_l numeric(14,2) check(volume_l is null or volume_l>0),
 percent_changed numeric(5,2) check(percent_changed is null or percent_changed between 0 and 100),
 observations text not null default '' check(char_length(observations)<=2000),recorded_by uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),check(volume_l is not null or percent_changed is not null)
);
create index water_change_events_farm_pond_date_idx on public.water_change_events(farm_id,pond_id,changed_at desc);
alter table public.water_change_schedules enable row level security;
alter table public.water_change_events enable row level security;
create policy water_change_schedules_read on public.water_change_schedules for select to authenticated using(private.has_farm_permission(farm_id,'water_quality.read'));
create policy water_change_events_read on public.water_change_events for select to authenticated using(private.has_farm_permission(farm_id,'water_quality.read'));
revoke all on public.water_change_schedules,public.water_change_events from anon,authenticated;
grant select on public.water_change_schedules,public.water_change_events to authenticated;

create function public.save_water_change_schedule(p_pond_id uuid,p_interval_days integer,p_last_change_at timestamptz default null)
returns uuid language plpgsql security definer set search_path=''
as $$ declare fid uuid; schedule_id uuid; last_at timestamptz;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'water_quality.manage') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_interval_days is null or p_interval_days not between 1 and 365 then raise exception 'Invalid water schedule' using errcode='22023'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
 insert into public.water_change_schedules(farm_id,pond_id,interval_days,starts_at,last_change_at,next_due_at,created_by,updated_by)
 values(fid,p_pond_id,p_interval_days,coalesce(p_last_change_at,now()),p_last_change_at,coalesce(p_last_change_at,now())+(p_interval_days*interval '1 day'),auth.uid(),auth.uid())
 on conflict(farm_id,pond_id) do update set interval_days=excluded.interval_days,
 starts_at=coalesce(p_last_change_at,public.water_change_schedules.starts_at),
 last_change_at=coalesce(p_last_change_at,public.water_change_schedules.last_change_at),
 next_due_at=coalesce(public.water_change_schedules.last_change_at,p_last_change_at,public.water_change_schedules.starts_at)+(p_interval_days*interval '1 day'),updated_by=auth.uid()
 returning id into schedule_id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(fid,auth.uid(),'WATER_CHANGE_SCHEDULE_SAVED','water_change_schedule',schedule_id::text,jsonb_build_object('pond_id',p_pond_id,'interval_days',p_interval_days));
 return schedule_id;
end $$;

create function public.record_water_change(p_pond_id uuid,p_changed_at timestamptz,p_volume_l numeric,p_percent_changed numeric,p_observations text)
returns uuid language plpgsql security definer set search_path=''
as $$ declare fid uuid; eid uuid; sid uuid; interval_count integer;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'water_quality.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_changed_at is null or (p_volume_l is null and p_percent_changed is null) or p_volume_l<=0 or p_percent_changed<=0 or p_percent_changed>100 or char_length(coalesce(p_observations,''))>2000 then raise exception 'Invalid water change details' using errcode='22023'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
 select id,interval_days into sid,interval_count from public.water_change_schedules where farm_id=fid and pond_id=p_pond_id for update;
 insert into public.water_change_events(farm_id,pond_id,schedule_id,changed_at,volume_l,percent_changed,observations,recorded_by)
 values(fid,p_pond_id,sid,p_changed_at,p_volume_l,p_percent_changed,coalesce(p_observations,''),auth.uid()) returning id into eid;
 if sid is not null then update public.water_change_schedules set last_change_at=p_changed_at,next_due_at=p_changed_at+(interval_count*interval '1 day'),updated_by=auth.uid() where id=sid; end if;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(fid,auth.uid(),'WATER_CHANGE_RECORDED','water_change_event',eid::text,jsonb_build_object('pond_id',p_pond_id,'schedule_id',sid));
 return eid;
end $$;

create function public.get_water_management_summary()
returns jsonb language plpgsql stable security definer set search_path=''
as $$ declare fid uuid; result jsonb;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'water_quality.read') then raise exception 'Not authorized' using errcode='42501'; end if;
 select jsonb_build_object(
  'schedules',coalesce((select jsonb_agg(jsonb_build_object('schedule_id',s.id,'pond_id',s.pond_id,'pond_name',p.name,'interval_days',s.interval_days,'starts_at',s.starts_at,'last_change_at',s.last_change_at,'next_due_at',s.next_due_at,'days_remaining',ceil(extract(epoch from (s.next_due_at-now()))/86400.0)::integer,'status',case when s.next_due_at::date<current_date then 'OVERDUE' when s.next_due_at::date=current_date then 'DUE_TODAY' when s.next_due_at<=now()+interval '3 days' then 'DUE_SOON' else 'SCHEDULED' end) order by s.next_due_at)
   from public.water_change_schedules s join public.ponds p on p.id=s.pond_id where s.farm_id=fid), '[]'::jsonb),
  'critical_readings',coalesce((with latest as (
    select distinct on(r.pond_id,v.metric) r.pond_id,p.name pond_name,v.metric,v.value,r.measured_at
    from public.water_quality_readings r join public.ponds p on p.id=r.pond_id
    cross join lateral (values ('ph',r.ph),('temperature_c',r.temperature_c),('dissolved_oxygen_mg_l',r.dissolved_oxygen_mg_l),('ammonia_mg_l',r.ammonia_mg_l),('nitrite_mg_l',r.nitrite_mg_l),('nitrate_mg_l',r.nitrate_mg_l),('conductivity_us_cm',r.conductivity_us_cm),('salinity_ppt',r.salinity_ppt),('turbidity_ntu',r.turbidity_ntu),('water_level_cm',r.water_level_cm)) v(metric,value)
    where r.farm_id=fid and v.value is not null order by r.pond_id,v.metric,r.measured_at desc
   ) select jsonb_agg(jsonb_build_object('pond_id',l.pond_id,'pond_name',l.pond_name,'metric',l.metric,'value',l.value,'measured_at',l.measured_at,'severity','CRITICAL') order by l.measured_at desc)
    from latest l join public.water_quality_thresholds t on t.farm_id=fid and t.metric=l.metric
    where (t.min_value is not null and l.value<t.min_value) or (t.max_value is not null and l.value>t.max_value)), '[]'::jsonb)
 ) into result;
 return result;
end $$;

-- Dashboard queries are bounded to one year and aggregate in PostgreSQL.
create function public.get_farm_dashboard(p_from timestamptz,p_to timestamptz,p_pond_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $$ declare fid uuid; can_finance boolean; result jsonb;
begin
 select m.farm_id,(m.role='OWNER' or coalesce((m.permissions->>'financial_reports.read')::boolean,false))
 into fid,can_finance from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'reports.read') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_from is null or p_to is null or p_to<=p_from or p_to-p_from>interval '366 days' then raise exception 'Invalid dashboard range' using errcode='22023'; end if;
 if p_pond_id is not null and not exists(select 1 from public.ponds where id=p_pond_id and farm_id=fid) then raise exception 'Pond not found' using errcode='P0002'; end if;
 select jsonb_build_object(
  'metrics',jsonb_build_object(
   'ponds',(select count(*) from public.ponds p where p.farm_id=fid and p.status='ACTIVE' and (p_pond_id is null or p.id=p_pond_id)),
   'active_batches',(select count(*) from public.production_batches b where b.farm_id=fid and b.live_quantity>0 and not b.is_closed and (p_pond_id is null or b.pond_id=p_pond_id)),
   'live_fish',(select coalesce(sum(b.live_quantity),0) from public.production_batches b where b.farm_id=fid and not b.is_closed and (p_pond_id is null or b.pond_id=p_pond_id)),
   'fish_stocked',(select coalesce(sum(s.quantity),0) from public.stocking_events s where s.farm_id=fid and s.stocked_at>=p_from and s.stocked_at<p_to and (p_pond_id is null or s.pond_id=p_pond_id)),
   'mortality',(select coalesce(sum(m.quantity),0) from public.mortality_events m where m.farm_id=fid and m.occurred_at>=p_from and m.occurred_at<p_to and (p_pond_id is null or m.pond_id=p_pond_id)),
   'harvest',(select coalesce(sum(h.quantity),0) from public.harvest_events h where h.farm_id=fid and h.harvested_at>=p_from and h.harvested_at<p_to and (p_pond_id is null or h.pond_id=p_pond_id)),
   'feed_consumed_kg',(select coalesce(sum(case f.unit when 'kg' then f.quantity when 'g' then f.quantity/1000 when 'lb' then f.quantity*0.45359237 else 0 end),0) from public.feeding_events f where f.farm_id=fid and f.fed_at>=p_from and f.fed_at<p_to and (p_pond_id is null or f.pond_id=p_pond_id)),
   'feed_consumed_litre',(select coalesce(sum(f.quantity),0) from public.feeding_events f where f.farm_id=fid and f.unit='litre' and f.fed_at>=p_from and f.fed_at<p_to and (p_pond_id is null or f.pond_id=p_pond_id)),
   'feed_inventory_kg',(select coalesce(sum(l.quantity_remaining),0) from public.feed_purchase_lots l where l.farm_id=fid and l.normalized_unit='kg'),
   'feed_inventory_litre',(select coalesce(sum(l.quantity_remaining),0) from public.feed_purchase_lots l where l.farm_id=fid and l.normalized_unit='litre'),
   'uncosted_batches',(select count(*) from public.production_batches b where b.farm_id=fid and not b.cost_complete and (p_pond_id is null or b.pond_id=p_pond_id)),
   'uncosted_feed_events',(select count(*) from public.feeding_events f where f.farm_id=fid and f.cost_status in ('MANUAL_UNCOSTED','ALLOCATION_INCOMPLETE') and f.fed_at>=p_from and f.fed_at<p_to and (p_pond_id is null or f.pond_id=p_pond_id))
  ),
  'financial',case when can_finance then jsonb_build_object(
   'feed_purchases_gmd',case when p_pond_id is null then (select coalesce(sum(l.total_amount),0) from public.feed_purchase_lots l where l.farm_id=fid and l.purchased_at>=p_from and l.purchased_at<p_to) else null end,
   'feed_consumption_cost_gmd',(select coalesce(sum(f.cost),0) from public.feeding_events f where f.farm_id=fid and f.cost_status='FIFO_COSTED' and f.fed_at>=p_from and f.fed_at<p_to and (p_pond_id is null or f.pond_id=p_pond_id)),
   'production_cost_gmd',(select coalesce(sum(l.amount),0) from public.production_cost_ledger l join public.production_batches b on b.id=l.batch_id where l.farm_id=fid and l.occurred_at>=p_from and l.occurred_at<p_to and l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT') and (p_pond_id is null or b.pond_id=p_pond_id)),
   'feed_inventory_value_gmd',case when p_pond_id is null then (select coalesce(sum(case when l.quantity_purchased>0 then l.total_amount*l.quantity_remaining/l.quantity_purchased else 0 end),0) from public.feed_purchase_lots l where l.farm_id=fid and l.normalized_unit in ('kg','litre')) else null end,
   'remaining_batch_cost_gmd',(select coalesce(sum(b.remaining_cost),0) from public.production_batches b where b.farm_id=fid and b.cost_complete and (p_pond_id is null or b.pond_id=p_pond_id)),
   'uncosted_batch_count',(select count(*) from public.production_batches b where b.farm_id=fid and not b.cost_complete and (p_pond_id is null or b.pond_id=p_pond_id))
  ) else null end,
  'charts',jsonb_build_object(
   'daily_feed',(select coalesce(jsonb_agg(jsonb_build_object('date',d.event_date,'kg',d.kg,'litre',d.litre) order by d.event_date),'[]'::jsonb) from (select f.fed_at::date as event_date,sum(case f.unit when 'kg' then f.quantity when 'g' then f.quantity/1000 when 'lb' then f.quantity*0.45359237 else 0 end) kg,sum(case when f.unit='litre' then f.quantity else 0 end) litre from public.feeding_events f where f.farm_id=fid and f.fed_at>=p_from and f.fed_at<p_to and (p_pond_id is null or f.pond_id=p_pond_id) group by f.fed_at::date) d),
   'daily_costs',case when can_finance then (select coalesce(jsonb_agg(jsonb_build_object('date',d.event_date,'gmd',d.gmd) order by d.event_date),'[]'::jsonb) from (select l.occurred_at::date as event_date,sum(l.amount) gmd from public.production_cost_ledger l join public.production_batches b on b.id=l.batch_id where l.farm_id=fid and l.occurred_at>=p_from and l.occurred_at<p_to and l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT') and (p_pond_id is null or b.pond_id=p_pond_id) group by l.occurred_at::date) d) else null end,
   'monthly_costs',case when can_finance then (select coalesce(jsonb_agg(jsonb_build_object('month',d.event_month,'gmd',d.gmd) order by d.event_month),'[]'::jsonb) from (select date_trunc('month',l.occurred_at)::date as event_month,sum(l.amount) gmd from public.production_cost_ledger l join public.production_batches b on b.id=l.batch_id where l.farm_id=fid and l.occurred_at>=p_from and l.occurred_at<p_to and l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT') and (p_pond_id is null or b.pond_id=p_pond_id) group by date_trunc('month',l.occurred_at)) d) else null end,
   'mortality',(select coalesce(jsonb_agg(jsonb_build_object('date',d.event_date,'fish',d.fish) order by d.event_date),'[]'::jsonb) from (select m.occurred_at::date as event_date,sum(m.quantity) fish from public.mortality_events m where m.farm_id=fid and m.occurred_at>=p_from and m.occurred_at<p_to and (p_pond_id is null or m.pond_id=p_pond_id) group by m.occurred_at::date) d),
   'harvest',(select coalesce(jsonb_agg(jsonb_build_object('date',d.event_date,'fish',d.fish) order by d.event_date),'[]'::jsonb) from (select h.harvested_at::date as event_date,sum(h.quantity) fish from public.harvest_events h where h.farm_id=fid and h.harvested_at>=p_from and h.harvested_at<p_to and (p_pond_id is null or h.pond_id=p_pond_id) group by h.harvested_at::date) d),
   'pond_population',(select coalesce(jsonb_agg(jsonb_build_object('pond_id',p.id,'pond_name',p.name,'fish',coalesce(x.fish,0)) order by p.name),'[]'::jsonb) from public.ponds p left join (select b.pond_id,sum(b.live_quantity) fish from public.production_batches b where b.farm_id=fid and not b.is_closed group by b.pond_id) x on x.pond_id=p.id where p.farm_id=fid and p.status='ACTIVE' and (p_pond_id is null or p.id=p_pond_id)),
   'batch_cost',(select coalesce(jsonb_agg(jsonb_build_object('batch_id',q.batch_id,'pond_id',q.pond_id,'fish',q.live_quantity,'gmd',case when can_finance and q.cost_complete then q.remaining_cost else null end,'cost_complete',q.cost_complete) order by q.stocked_at desc),'[]'::jsonb) from (select b.id batch_id,b.pond_id,b.live_quantity,b.remaining_cost,b.cost_complete,b.stocked_at from public.production_batches b where b.farm_id=fid and (p_pond_id is null or b.pond_id=p_pond_id) order by b.stocked_at desc limit 30) q)
  )
 ) into result;
 return result;
end $$;

revoke all on function public.save_water_change_schedule(uuid,integer,timestamptz) from public,anon;
revoke all on function public.record_water_change(uuid,timestamptz,numeric,numeric,text) from public,anon;
revoke all on function public.get_water_management_summary() from public,anon;
revoke all on function public.get_farm_dashboard(timestamptz,timestamptz,uuid) from public,anon;
revoke all on function public.reverse_production_expense(uuid,numeric,text,uuid) from public,anon;
grant execute on function public.save_water_change_schedule(uuid,integer,timestamptz),public.record_water_change(uuid,timestamptz,numeric,numeric,text),public.get_water_management_summary(),public.get_farm_dashboard(timestamptz,timestamptz,uuid),public.reverse_production_expense(uuid,numeric,text,uuid) to authenticated;
commit;
