-- Ensure authenticated clients cannot bypass cohort costing through the
-- pre-costing population RPCs. The Express API now calls the cost-aware RPCs.
begin;

revoke execute on function public.record_mortality(uuid,uuid,integer,timestamptz,text,text) from public,anon,authenticated;
revoke execute on function public.record_harvest(uuid,uuid,integer,timestamptz,text) from public,anon,authenticated;
revoke execute on function public.record_feeding(uuid,text,numeric,text,timestamptz,numeric,text,uuid) from public,anon,authenticated;
revoke execute on function public.receive_feed_inventory(text,text,numeric,numeric) from public,anon,authenticated;

comment on function public.record_mortality(uuid,uuid,integer,timestamptz,text,text)
 is 'Legacy population RPC disabled for authenticated clients; use record_costed_mortality.';
comment on function public.record_harvest(uuid,uuid,integer,timestamptz,text)
 is 'Legacy population RPC disabled for authenticated clients; use record_costed_harvest.';
comment on function public.record_feeding(uuid,text,numeric,text,timestamptz,numeric,text,uuid)
 is 'Legacy pooled inventory feeding RPC disabled for authenticated clients; use record_costed_feeding or record_manual_feeding.';
comment on function public.receive_feed_inventory(text,text,numeric,numeric)
 is 'Legacy pooled inventory receipt RPC disabled for authenticated clients; receive feed through receive_feed_lot.';

create function public.record_manual_feeding(p_pond_id uuid,p_feed_name text,p_feed_type text,p_quantity numeric,p_unit text,p_fed_at timestamptz,p_observations text,p_batch_id uuid default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; live_count integer;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'feeding.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_quantity is null or p_quantity<=0 or p_quantity>100000000 or p_unit not in ('kg','g','lb','litre') or nullif(trim(p_feed_name),'') is null or nullif(trim(p_feed_type),'') is null or p_fed_at is null then raise exception 'Invalid manual feeding details' using errcode='22023'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
 if p_batch_id is not null and not exists(select 1 from public.production_batches where id=p_batch_id and farm_id=fid and pond_id=p_pond_id and live_quantity>0 and not is_closed) then raise exception 'Production batch not found or closed' using errcode='P0002'; end if;
 select coalesce(sum(live_quantity),0)::integer into live_count from public.production_batches where farm_id=fid and pond_id=p_pond_id and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id);
 if live_count=0 then raise exception 'No active production batch in pond' using errcode='23514'; end if;
 -- Feed was recorded without a reliable inventory price. Mark every cohort
 -- that could have received this feed incomplete instead of implying a full
 -- production cost. The pond row lock serializes this with costing RPCs.
 update public.production_batches set cost_complete=false
 where farm_id=fid and pond_id=p_pond_id and live_quantity>0 and not is_closed
  and (p_batch_id is null or id=p_batch_id);
 insert into public.feeding_events(farm_id,pond_id,feed_type,quantity,unit,fed_at,cost,observations,cost_status,allocation_method,batch_id,feed_formulation,pellet_size,live_population_at_fed,created_by)
 values(fid,p_pond_id,trim(p_feed_type),p_quantity,p_unit,p_fed_at,0,coalesce(p_observations,''),'MANUAL_UNCOSTED',case when p_batch_id is null then 'UNALLOCATED' else 'EXPLICIT_BATCH' end,p_batch_id,null,null,live_count,auth.uid()) returning id into eid;
 return eid;
end $$;
revoke all on function public.record_manual_feeding(uuid,text,text,numeric,text,timestamptz,text,uuid) from public,anon;
grant execute on function public.record_manual_feeding(uuid,text,text,numeric,text,timestamptz,text,uuid) to authenticated;

commit;
