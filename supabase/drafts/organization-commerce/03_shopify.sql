begin;
set local statement_timeout='8s';
set local lock_timeout='2s';
-- The existing partner connection supplies its shop and mandate. The item and
-- location (not a product title, URL or SKU) identify one Shopify level.
create table commerce.shopify_links(
 inventory_id uuid primary key,
 organization_id uuid not null,
 connection_id uuid not null references public.concierge_partner_connections,
 inventory_item_id text not null check(inventory_item_id ~ '^[1-9][0-9]{0,18}$' and inventory_item_id::numeric<=9223372036854775807),
 location_id text not null check(location_id ~ '^[1-9][0-9]{0,18}$' and location_id::numeric<=9223372036854775807),
 variant_id text not null check(variant_id ~ '^[1-9][0-9]{0,18}$' and variant_id::numeric<=9223372036854775807),
 authority text not null check(authority in ('shopify','local')),
 created_by uuid not null default auth.uid(), created_at timestamptz not null default clock_timestamp(),
 foreign key(inventory_id,organization_id) references commerce.inventory(id,organization_id),
 unique(connection_id,inventory_item_id,location_id),unique(connection_id,variant_id,location_id)
);
create index shopify_links_org on commerce.shopify_links(organization_id);
alter table commerce.shopify_links enable row level security;
create policy read_links on commerce.shopify_links for select to authenticated using(
 commerce_private.allowed(organization_id,'link') and exists(select from commerce.inventory i where i.id=inventory_id));
create policy create_links on commerce.shopify_links for insert to authenticated with check(
 created_by=auth.uid() and commerce_private.allowed(organization_id,'link')
 and exists(select from commerce.inventory i where i.id=inventory_id and i.organization_id=shopify_links.organization_id));
grant select,insert(inventory_id,organization_id,connection_id,inventory_item_id,location_id,variant_id,authority)
 on commerce.shopify_links to authenticated;

create function commerce_private.connected(cid uuid,org uuid,send boolean) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select exists(select from public.concierge_partner_connections p
  where p.id=cid and p.org_id=org and p.status='connected' and p.channel='shopify'
   and p.consent @> '{"inventory_read":true}' and (not send or
    (p.mandate='sell' and p.consent @> '{"inventory_write":true}')))
$$;
-- A pending operation cannot outlive the exact product/variant association.
create function commerce_private.mapping_current(l commerce.shopify_links) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select exists(select from commerce.inventory i join public.concierge_products p on p.id=i.product_id
   where i.id=l.inventory_id and i.organization_id=l.organization_id and i.basis='shop_stock'
     and i.archived_at is null and i.quantity<=1000000000
     and p.org_id=i.organization_id and p.status='live' and p.is_superseded is false and p.kind='retail_item'
     and (p.provenance->>'stock_form' is null or p.provenance->>'stock_form'=i.form)
     and p.source='partner_feed' and p.trust='T1'
     and p.provenance->>'connection_id'=l.connection_id::text
     and p.provenance->>'shopify_variant_id'=l.variant_id
     and p.provenance->>'inventory_item_id'=l.inventory_item_id)
$$;
create function commerce_private.check_link() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
begin
 if not commerce_private.allowed(new.organization_id,'link') or
   not commerce_private.connected(new.connection_id,new.organization_id,new.authority='local') then
   raise insufficient_privilege using message='Manager and active shop mandate required';
 end if;
 -- Private stock grants authorize a count, never a commerce channel or sale.
 perform from commerce.inventory where id=new.inventory_id and organization_id=new.organization_id for update;
 if not found or not commerce_private.mapping_current(new) then
   raise sqlstate 'PT409' using message='Choose a matching partner variant for this shop';
 end if;
 return new;
end $$;
create trigger verify_mapping before insert on commerce.shopify_links for each row execute function commerce_private.check_link();

-- Delivery identifiers are scoped to a verified connection. Retain stale or
-- exceptional observations without letting them replace a current count.
create table commerce_private.deliveries(
 connection_id uuid not null, delivery_id uuid not null,
 inventory_id uuid not null references commerce.shopify_links,
 snapshot_started_at timestamptz,
 available int not null, observed_at timestamptz not null, received_at timestamptz not null default clock_timestamp(),
 result text not null check(result in ('applied','unchanged','matched','baseline','disputed','superseded','oversold','ambiguous','invalid_unit')),
 stock_revision bigint not null,
 primary key(connection_id,delivery_id),
 foreign key(inventory_id,stock_revision) references commerce.inventory_events(inventory_id,revision)
);
create index delivery_order on commerce_private.deliveries(inventory_id,observed_at desc,received_at desc);
alter table commerce_private.deliveries enable row level security;

-- A local count on a local-authority link produces a durable intent in the
-- same transaction. The new count is not evidence that Shopify accepted it.
create table commerce.shopify_operations(
 id uuid primary key default gen_random_uuid(),
 inventory_id uuid not null references commerce.shopify_links,
 organization_id uuid not null, revision bigint not null,
 expected_quantity int not null, quantity int not null,
 created_at timestamptz not null default clock_timestamp(),
 state text not null default 'pending' check(state in ('pending','sending','applied','stale','rejected','ambiguous','cancelled')),
 lease_until timestamptz, attempt int not null default 0,
 acknowledged_at timestamptz,finished_at timestamptz,
 unique(inventory_id,revision),
 foreign key(inventory_id,organization_id) references commerce.inventory(id,organization_id),
 foreign key(inventory_id,revision) references commerce.inventory_events(inventory_id,revision)
);
create index operations_pending on commerce.shopify_operations(created_at) where state in ('pending','sending');
create index operations_org on commerce.shopify_operations(organization_id,created_at desc);
alter table commerce.shopify_operations enable row level security;
create policy read_operations on commerce.shopify_operations for select to authenticated using(
 commerce_private.allowed(organization_id,'stock') and exists(select from commerce.inventory i where i.id=inventory_id));
grant select on commerce.shopify_operations to authenticated;

-- A manager may adopt one *specific* observed level. Preserve the actual
-- worker result separately, even if a later observation agrees with the count.
create table commerce_private.reconciliations(
 inventory_id uuid not null references commerce.shopify_links,revision bigint not null,
 connection_id uuid not null,delivery_id uuid not null,actor_id uuid not null,
 operation_id uuid unique references commerce.shopify_operations,
 reconciled_at timestamptz not null default clock_timestamp(),
 primary key(inventory_id,revision),unique(connection_id,delivery_id),
 foreign key(connection_id,delivery_id) references commerce_private.deliveries,
 foreign key(inventory_id,revision) references commerce.inventory_events(inventory_id,revision)
   deferrable initially deferred
);
alter table commerce_private.reconciliations enable row level security;

create function commerce_private.latest_level(pos uuid) returns commerce_private.deliveries
language sql stable security definer set search_path=pg_catalog as $$
 select d.* from commerce_private.deliveries d where d.inventory_id=pos and d.result<>'superseded'
  order by d.observed_at desc,d.received_at desc limit 1
$$;
create function commerce_private.agreed(d commerce_private.deliveries,rev bigint,qty int) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select coalesce(d.available=qty and ((d.result='matched' and d.stock_revision=rev)
    or exists(select from commerce_private.reconciliations r where r.inventory_id=d.inventory_id
       and r.revision=rev and r.delivery_id=d.delivery_id)),false)
$$;

create function commerce_private.level_after_change() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare link commerce.shopify_links%rowtype; last_seen commerce_private.deliveries%rowtype;
begin
 select * into link from commerce.shopify_links where inventory_id=new.id;
 if not found then return new; end if;
 if auth.role()='service_role' then
   if link.authority<>'shopify' then raise insufficient_privilege; end if;
   return new;
 end if;
 if link.authority<>'local' then
   raise sqlstate 'PT409' using message='Shopify is authoritative for this location';
 end if;
 if not commerce_private.connected(link.connection_id,new.organization_id,true) then
   raise insufficient_privilege using message='Shopify write mandate is inactive';
 end if;
 if new.quantity>1000000000 or not commerce_private.mapping_current(link) then
   raise sqlstate 'PT409' using message='Refresh the partner mapping or correct the quantity';
 end if;
 if exists(select from commerce_private.reconciliations r where r.inventory_id=new.id and r.revision=new.revision)
    then return new; end if;
 if new.quantity=old.quantity then raise sqlstate 'PT409' using message='Count unchanged'; end if;
 last_seen:=commerce_private.latest_level(new.id);
 if not commerce_private.agreed(last_seen,old.revision,old.quantity)
    or exists(select from commerce.shopify_operations op where op.inventory_id=new.id and op.revision=old.revision
      and op.state in ('pending','sending','ambiguous','stale','rejected')) then
    raise sqlstate 'PT409' using message='Await a matching provider count before sending another change';
 end if;
 insert into commerce.shopify_operations(inventory_id,organization_id,revision,expected_quantity,quantity)
 values(new.id,new.organization_id,new.revision,old.quantity,new.quantity);
 return new;
end $$;
-- Runs after the inventory_history trigger. Both the event and the operation
-- roll back if a mandate/quantity check fails.
create trigger queue_level after update on commerce.inventory
 for each row when (new.archived_at is null) execute function commerce_private.level_after_change();

-- The worker supplies either a verified webhook or a separate Admin read.
create function commerce.apply_shopify_level(p_connection_id uuid,p_delivery_id text,p_inventory_item_id bigint,
 p_location_id bigint,p_available integer,p_observed_at timestamptz,
 p_snapshot_started_at timestamptz default null,p_variant_id text default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare l commerce.shopify_links%rowtype; i commerce.inventory%rowtype;
 prior commerce_private.deliveries%rowtype; seen commerce_private.deliveries%rowtype;
 result_code text; delivery uuid:=p_delivery_id::uuid;
begin
 if p_available is null or p_available not between -1000000000 and 1000000000 or p_observed_at is null or not isfinite(p_observed_at) or p_observed_at>clock_timestamp()
    or (p_snapshot_started_at is null)<>(p_variant_id is null)
    or (p_snapshot_started_at is not null and (not isfinite(p_snapshot_started_at) or p_snapshot_started_at>clock_timestamp()))
    or delivery is null then raise sqlstate 'PT400' using message='Expected a tracked level and observation time'; end if;
 select * into l from commerce.shopify_links where connection_id=p_connection_id
   and inventory_item_id=p_inventory_item_id::text and location_id=p_location_id::text;
 if not found or not commerce_private.connected(p_connection_id,l.organization_id,false) then
   raise insufficient_privilege using message='No active shop binding';
 end if;
 select * into strict i from commerce.inventory where id=l.inventory_id for update;
 if (p_variant_id is not null and l.variant_id<>p_variant_id) or not commerce_private.mapping_current(l) then
   raise sqlstate 'PT409' using message='Partner mapping is no longer current';
 end if;
 select * into prior from commerce_private.deliveries where connection_id=p_connection_id and delivery_id=delivery;
 if found then
   if (prior.inventory_id,prior.available,prior.observed_at,prior.snapshot_started_at)
      is distinct from (i.id,p_available,p_observed_at,p_snapshot_started_at)
     then raise sqlstate 'PT409' using message='Delivery was already recorded with different data'; end if;
   return jsonb_build_object('result',prior.result,'revision',prior.stock_revision,'replayed',true);
 end if;
 seen:=commerce_private.latest_level(i.id);
 if p_observed_at<seen.observed_at then result_code:='superseded';
 -- A webhook cannot order two different values from the same clock tick.
 -- Only a new Admin read that began after the conflict can settle that tick.
 elsif p_observed_at=seen.observed_at and p_snapshot_started_at<=seen.received_at then result_code:='superseded';
 elsif p_observed_at=seen.observed_at and p_snapshot_started_at is null then
   result_code:=case when p_available<>seen.available or seen.result='ambiguous' then 'ambiguous' else 'superseded' end;
 elsif p_available<0 then result_code:='oversold';
 elsif i.asset_id is not null and p_available>1 then result_code:='invalid_unit';
 elsif l.authority='local' then
   -- The provider can still confirm the expected quantity while a new
   -- count is queued. It has not confirmed the requested quantity yet.
   result_code:=case
     when i.quantity=p_available then 'matched'
     when exists(select from commerce.shopify_operations op where op.inventory_id=i.id
          and op.revision=i.revision and op.state in ('pending','sending')
          and op.expected_quantity=p_available) then 'baseline'
     else 'disputed' end;
 elsif i.quantity=p_available then result_code:='unchanged';
 else
   perform set_config('commerce.observed_at',p_observed_at::text,true);
   update commerce.inventory set quantity=p_available,revision=revision+1,reason='Shopify inventory level'
     where id=i.id returning * into i;
   result_code:='applied';
 end if;
 insert into commerce_private.deliveries(connection_id,delivery_id,inventory_id,available,observed_at,result,stock_revision,snapshot_started_at)
   values(p_connection_id,delivery,i.id,p_available,p_observed_at,result_code,i.revision,p_snapshot_started_at);
 return jsonb_build_object('result',result_code,'revision',i.revision,'replayed',false);
end $$;

-- The edge worker takes a short lease and reuses the same idempotency key
-- after a crash. No credentials or endpoint secrets appear in these results.
create function commerce.claim_shopify_operation(p_connection_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare op commerce.shopify_operations%rowtype; link commerce.shopify_links%rowtype;
begin
 select o.* into op from commerce.shopify_operations o join commerce.shopify_links l on l.inventory_id=o.inventory_id
 cross join lateral commerce_private.latest_level(o.inventory_id) d
 where l.connection_id=p_connection_id and l.authority='local'
  and (o.state='pending' or (o.state='sending' and o.lease_until<clock_timestamp()))
  and commerce_private.connected(l.connection_id,o.organization_id,true)
  and commerce_private.mapping_current(l)
  and (commerce_private.agreed(d,o.revision-1,o.expected_quantity)
       or (d.result='baseline' and d.stock_revision=o.revision and d.available=o.expected_quantity))
 order by o.created_at,o.id limit 1 for update of o skip locked;
 if not found then return null; end if;
 select * into strict link from commerce.shopify_links where inventory_id=op.inventory_id;
 update commerce.shopify_operations set state='sending',lease_until=clock_timestamp()+interval '60 seconds',
  attempt=attempt+1 where id=op.id returning * into op;
 return jsonb_build_object('operationId',op.id,'attempt',op.attempt,'inventoryItemId',link.inventory_item_id::text,
    'locationId',link.location_id::text,'expected',op.expected_quantity,'quantity',op.quantity);
end $$;

create function commerce.finish_shopify_operation(p_operation_id uuid,p_attempt int,p_result text) returns void
language plpgsql security definer set search_path=pg_catalog as $$
declare op commerce.shopify_operations%rowtype;
begin
 if p_result is null or p_result not in ('applied','stale','rejected','ambiguous') then
    raise sqlstate 'PT400' using message='Unknown Shopify result'; end if;
 select * into strict op from commerce.shopify_operations where id=p_operation_id for update;
 if op.attempt=p_attempt and op.state=p_result then return; end if;
 if op.attempt is distinct from p_attempt or op.state<>'sending' then
   raise sqlstate 'PT409' using message='Operation lease was superseded';
 end if;
 update commerce.shopify_operations set state=p_result,lease_until=null,finished_at=clock_timestamp(),
  acknowledged_at=case when p_result='applied' then clock_timestamp() end where id=op.id;
end $$;

-- Bind a recount to the exact latest observation and local revision the
-- manager reviewed. This is a local adjustment. Never fan it back to Shopify.
create function commerce.reconcile_shopify_level(p_inventory_id uuid,p_revision bigint,p_delivery_id uuid)
returns bigint language plpgsql security definer set search_path=pg_catalog as $$
declare i commerce.inventory%rowtype; l commerce.shopify_links%rowtype;
 d commerce_private.deliveries%rowtype; op commerce.shopify_operations%rowtype;
begin
 select * into i from commerce.inventory where id=p_inventory_id and commerce_private.allowed(organization_id,'link') for update;
 if not found then raise insufficient_privilege; end if;
 select * into l from commerce.shopify_links where inventory_id=i.id;
 if not found or l.authority<>'local' or not commerce_private.connected(l.connection_id,l.organization_id,true)
   or not commerce_private.mapping_current(l) then raise insufficient_privilege; end if;
 d:=commerce_private.latest_level(i.id);
 select * into op from commerce.shopify_operations where inventory_id=i.id and revision=i.revision for update;
 if i.revision is distinct from p_revision or d.delivery_id is null or d.delivery_id is distinct from p_delivery_id
    or d.stock_revision<>i.revision or d.result not in ('disputed','matched')
    or coalesce(d.snapshot_started_at,d.received_at) < coalesce(op.finished_at,op.lease_until,op.created_at,'-infinity'::timestamptz)
    or (d.result='matched' and (op.id is null or op.state='applied')) then
    raise sqlstate 'PT409' using message='Review a fresh observation after the current attempt';
 end if;
 if op.state in ('pending','sending') then
    update commerce.shopify_operations set state=case state when 'sending' then 'ambiguous' else 'cancelled' end,
      lease_until=null,finished_at=clock_timestamp() where id=op.id;
 end if;
 insert into commerce_private.reconciliations(inventory_id,revision,connection_id,delivery_id,actor_id,operation_id)
    values(i.id,i.revision+1,l.connection_id,d.delivery_id,auth.uid(),op.id);
 update commerce.inventory set quantity=d.available,revision=i.revision+1,reason='Manager accepted observed Shopify level'
    where id=i.id;
 return i.revision+1;
end $$;

create function commerce.shopify_state(p_inventory_id uuid)
returns table(observed_at timestamptz,available integer,outcome text,revision bigint,delivery_id uuid,snapshot_started_at timestamptz)
language sql stable security definer set search_path=pg_catalog as $$
 select d.observed_at,d.available,
   case when not commerce_private.connected(l.connection_id,i.organization_id,l.authority='local')
          or not commerce_private.mapping_current(l) then 'blocked'
        when d.delivery_id is null then 'awaiting_observation'
        when l.authority='shopify' then d.result
        when op.state in ('ambiguous','rejected','stale') then 'review'
        when commerce_private.agreed(d,i.revision,i.quantity) then
          case when op.state in ('pending','sending') then 'review' else 'matched' end
        when d.result='baseline' or d.stock_revision<i.revision then 'awaiting_confirmation'
        else d.result end,i.revision,d.delivery_id,d.snapshot_started_at
 from commerce.inventory i join commerce.shopify_links l on i.id=l.inventory_id
 left join commerce.shopify_operations op on op.inventory_id=i.id and op.revision=i.revision
 cross join lateral commerce_private.latest_level(i.id) d
 where i.id=p_inventory_id and commerce_private.stock_visible(i.organization_id,i.permission_id)
$$;
revoke all on function commerce_private.mapping_current(commerce.shopify_links),
 commerce_private.latest_level(uuid),commerce_private.agreed(commerce_private.deliveries,bigint,int),
 commerce.reconcile_shopify_level(uuid,bigint,uuid),
 commerce_private.connected(uuid,uuid,boolean),commerce_private.check_link(),
 commerce_private.level_after_change(),commerce.apply_shopify_level(uuid,text,bigint,bigint,integer,timestamptz,timestamptz,text),
 commerce.claim_shopify_operation(uuid),commerce.finish_shopify_operation(uuid,integer,text),
 commerce.shopify_state(uuid) from public,anon,authenticated,service_role;
grant execute on function commerce.apply_shopify_level(uuid,text,bigint,bigint,integer,timestamptz,timestamptz,text),
 commerce.claim_shopify_operation(uuid),commerce.finish_shopify_operation(uuid,integer,text) to service_role;
grant execute on function commerce.shopify_state(uuid),commerce.reconcile_shopify_level(uuid,bigint,uuid) to authenticated;
commit;
