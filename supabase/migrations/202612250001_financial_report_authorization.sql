-- Financial production cost reports require the explicit finance capability.
-- Corrects 202612230001 without changing the already reviewed migration.
begin;

create or replace function public.get_production_cost_period(
 p_from timestamptz,
 p_to timestamptz,
 p_granularity text,
 p_pond_id uuid default null
)
returns table(period_start timestamptz,entry_type text,amount numeric,entry_count bigint)
language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid
 from public.farm_memberships m
 join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';

 if fid is null or not private.has_farm_permission(fid,'financial_reports.read') then
  raise exception 'Not authorized' using errcode='42501';
 end if;
 if p_from is null or p_to is null or p_to<=p_from or p_to-p_from>interval '2 years'
    or p_granularity not in ('day','week','month') then
  raise exception 'Invalid report interval' using errcode='22023';
 end if;
 if p_pond_id is not null and not exists(
  select 1 from public.ponds where id=p_pond_id and farm_id=fid
 ) then
  raise exception 'Pond not found' using errcode='P0002';
 end if;

 return query
 select date_trunc(p_granularity,l.occurred_at),l.entry_type,sum(l.amount),count(*)
 from public.production_cost_ledger l
 join public.production_batches b on b.id=l.batch_id and b.farm_id=l.farm_id
 where l.farm_id=fid and l.occurred_at>=p_from and l.occurred_at<p_to
   and (p_pond_id is null or b.pond_id=p_pond_id)
 group by date_trunc(p_granularity,l.occurred_at),l.entry_type
 order by 1,2;
end $$;

revoke all on function public.get_production_cost_period(timestamptz,timestamptz,text,uuid)
 from public,anon;
grant execute on function public.get_production_cost_period(timestamptz,timestamptz,text,uuid)
 to authenticated;

commit;
