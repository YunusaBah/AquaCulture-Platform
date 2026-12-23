create table public.user_notifications(
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 farm_id uuid references public.farms(id) on delete cascade,
 event_type text not null check(event_type in ('MARKETPLACE_ORDER','MARKETPLACE_ORDER_STATUS','FARM_APPLICATION')),
 entity_id uuid not null,
 dedupe_key text not null unique,
 title text not null check(char_length(title) between 1 and 160),
 body text not null check(char_length(body) between 1 and 500),
 created_at timestamptz not null default now(),
 read_at timestamptz
);
create index user_notifications_unread_idx on public.user_notifications(user_id,created_at desc) where read_at is null;
create index user_notifications_farm_idx on public.user_notifications(farm_id,user_id,created_at desc);
alter table public.user_notifications enable row level security;
create policy user_notifications_select_own on public.user_notifications for select to authenticated using(user_id=auth.uid());
create policy user_notifications_update_own on public.user_notifications for update to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
grant select on public.user_notifications to authenticated;
grant update(read_at) on public.user_notifications to authenticated;
grant all on public.user_notifications to service_role;

create function private.notify_marketplace_order() returns trigger language plpgsql security definer set search_path=''
as $$
begin
 insert into public.user_notifications(user_id,farm_id,event_type,entity_id,dedupe_key,title,body)
 select m.user_id,new.farm_id,'MARKETPLACE_ORDER',new.id,'order:'||new.id::text||':'||m.user_id::text,'New marketplace order', 'Order '||new.order_number||' has been submitted.'
 from public.farm_memberships m where m.farm_id=new.farm_id and m.is_active and (m.role='OWNER' or (m.role='MANAGER' and coalesce((m.permissions->>'marketplace.manage')::boolean,false)))
 on conflict(dedupe_key) do nothing;
 return new;
end $$;
create trigger marketplace_order_notification after insert on public.marketplace_orders for each row execute function private.notify_marketplace_order();

create function private.notify_marketplace_order_status() returns trigger language plpgsql security definer set search_path=''
as $$
declare customer_id uuid;
begin
 if new.status is not distinct from old.status then return new; end if;
 select c.customer_id into customer_id from public.marketplace_checkouts c where c.id=new.checkout_id;
 if customer_id is not null then
  insert into public.user_notifications(user_id,farm_id,event_type,entity_id,dedupe_key,title,body)
  values(customer_id,new.farm_id,'MARKETPLACE_ORDER_STATUS',new.id,'order-status:'||new.id::text||':'||new.status::text,'Marketplace order update','Order '||new.order_number||' is now '||replace(lower(new.status::text),'_',' ')||'.') on conflict(dedupe_key) do nothing;
 end if;
 insert into public.user_notifications(user_id,farm_id,event_type,entity_id,dedupe_key,title,body)
 select m.user_id,new.farm_id,'MARKETPLACE_ORDER_STATUS',new.id,'farm-order-status:'||new.id::text||':'||new.status::text||':'||m.user_id::text,'Marketplace order update','Order '||new.order_number||' is now '||replace(lower(new.status::text),'_',' ')||'.'
 from public.farm_memberships m where m.farm_id=new.farm_id and m.is_active and (m.role='OWNER' or (m.role='MANAGER' and coalesce((m.permissions->>'marketplace.manage')::boolean,false)))
 on conflict(dedupe_key) do nothing;
 return new;
end $$;
create trigger marketplace_order_status_notification after update of status on public.marketplace_orders for each row execute function private.notify_marketplace_order_status();

create function private.notify_farm_application() returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if tg_op='UPDATE' then
  if new.status is not distinct from old.status then return new; end if;
 end if;
 if tg_op='INSERT' or tg_op='UPDATE' then
  insert into public.user_notifications(user_id,event_type,entity_id,dedupe_key,title,body)
  select u.id,'FARM_APPLICATION',new.id,'application:'||new.id::text||':'||new.status::text||':'||u.id::text,'Farm application requires review',new.farm_name||' application is '||lower(new.status::text)||'.'
  from auth.users u where u.raw_app_meta_data->>'platform_role'='PLATFORM_ADMIN'
  on conflict(dedupe_key) do nothing;
 end if;
 return new;
end $$;
create trigger farm_application_notification after insert or update of status on public.farm_applications for each row execute function private.notify_farm_application();
