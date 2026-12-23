begin;
set local statement_timeout='8s';
set local lock_timeout='2s';
-- Quantity is a current projection. One row per stock position, not per
-- catalog listing, sale, or holder. Every change has an immutable before/after.
create table commerce.inventory(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations,
 product_id uuid references public.concierge_products,
 product_name text not null check(length(btrim(product_name)) between 1 and 350),
 stock_key text not null check(length(btrim(stock_key)) between 1 and 120 and stock_key=btrim(stock_key)),
 location text not null check(length(btrim(location)) between 1 and 120),
 form text not null check(form in ('sealed_pack','sealed_box','slab','item')),
 asset_id uuid references public.assets,
 basis text not null check(basis in ('shop_stock','personal','consignment')),
 permission_id uuid,
 quantity integer not null check(quantity>=0),
 revision bigint not null default 1 check(revision>=1),
 reason text not null check(length(btrim(reason)) between 1 and 140),
 changed_at timestamptz not null default clock_timestamp(),
 archived_at timestamptz,
 unique(id,organization_id),
 foreign key(permission_id,organization_id) references commerce.permissions(id,organization_id),
 check((basis='shop_stock')=(permission_id is null)),
 check((basis='shop_stock' and form<>'slab') or asset_id is not null),
 check(asset_id is null or quantity<=1)
);
create unique index inventory_single_unit on commerce.inventory(asset_id)
 where asset_id is not null and quantity>0 and archived_at is null;
create unique index inventory_open_key on commerce.inventory(organization_id,stock_key) where archived_at is null;
create index inventory_by_product on commerce.inventory(organization_id,product_id,location);
create index inventory_grant on commerce.inventory(permission_id) where permission_id is not null;
create table commerce.inventory_events(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null, inventory_id uuid not null,
 product_id uuid references public.concierge_products, product_name text not null,
 revision bigint not null, before_quantity int, quantity int not null,
 reason text not null, source text not null check(source in ('staff','shopify')),
 actor_id uuid, observed_at timestamptz not null, recorded_at timestamptz not null default clock_timestamp(),
 unique(inventory_id,revision),foreign key(inventory_id,organization_id) references commerce.inventory(id,organization_id),
 check((source='staff')=(actor_id is not null))
);
create index inventory_history on commerce.inventory_events(organization_id,recorded_at desc);
alter table commerce.inventory enable row level security;
alter table commerce.inventory_events enable row level security;

create function commerce_private.stock_visible(org uuid,permission uuid) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select commerce_private.allowed(org,'stock') and
  (permission is null or commerce_private.valid_permission(permission,org,'inventory'))
$$;
create policy read_stock on commerce.inventory for select to authenticated
 using(archived_at is null and commerce_private.stock_visible(organization_id,permission_id));
create policy create_stock on commerce.inventory for insert to authenticated
 with check(archived_at is null and commerce_private.stock_visible(organization_id,permission_id));
create policy recount_stock on commerce.inventory for update to authenticated
 using(archived_at is null and commerce_private.stock_visible(organization_id,permission_id))
 with check(archived_at is null and commerce_private.stock_visible(organization_id,permission_id));
create policy read_stock_events on commerce.inventory_events for select to authenticated
 using(exists(select from commerce.inventory i where i.id=inventory_id));

-- Identity fields are insert-only. Every PATCH must provide next_revision.
-- A stale PATCH has no effect, even when two transactions race the last unit.
grant select on commerce.inventory,commerce.inventory_events to authenticated;
grant insert(organization_id,product_id,product_name,stock_key,location,form,asset_id,basis,permission_id,quantity,reason)
 on commerce.inventory to authenticated;
grant update(quantity,revision,reason,product_id) on commerce.inventory to authenticated;

create function commerce_private.validate_position() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare item text;
begin
 -- This column has no client write grant. Only the internal re-listing step
 -- below archives an inaccessible position. Its last physical count stays intact.
 if tg_op='UPDATE' and old.archived_at is null and new.archived_at is not null then return new; end if;
 if auth.role() is distinct from 'service_role'
   and commerce_private.stock_visible(new.organization_id,new.permission_id) is not true then
   raise insufficient_privilege using message='Stock permission required';
 end if;
 if tg_op='UPDATE' and new.revision is distinct from old.revision+1 then
   raise sqlstate 'PT409' using message='Read the current stock revision and retry';
 end if;
 if tg_op='INSERT' and new.revision<>1 then raise sqlstate 'PT409' using message='Invalid initial revision'; end if;
 -- A shop can count unlisted goods before a partner feed exists. A
 -- manager may later bind that position to a canonical product exactly once.
 if tg_op='UPDATE' and old.product_id is distinct from new.product_id then
   if old.product_id is not null or not commerce_private.allowed(new.organization_id,'link') then
     raise insufficient_privilege using message='Only a manager may bind an unlisted position';
   end if;
   if new.quantity is distinct from old.quantity then
     raise sqlstate 'PT409' using message='Keep catalog binding separate from a recount';
   end if;
 end if;
 if new.product_id is not null then
 select p.name into item from public.concierge_products p
   where p.id=new.product_id and p.org_id=new.organization_id and p.kind='retail_item'
     and p.status='live' and p.is_superseded is false
     and (p.provenance->>'stock_form' is null or p.provenance->>'stock_form'=new.form) for share;
 -- A previously bound position can be closed after retirement.
 if item is null and not (tg_op='UPDATE' and old.product_id is not distinct from new.product_id and new.quantity=0) then
   raise sqlstate 'PT409' using message='A current retail product for this shop is required';
 end if;
 end if;
 if new.asset_id is not null then
   perform from public.assets where id=new.asset_id for update;
   if new.basis='shop_stock' then
     if not exists(select from public.assets a where a.id=new.asset_id and a.organization_id=new.organization_id
       and a.owner_id is null and a.status='active'
       and not (coalesce(a.attributes,'{}'::jsonb) ? 'holding_projection')
       and not public.asset_is_legacy_compound(coalesce(a.attributes,'{}'::jsonb))) then
       raise insufficient_privilege using message='Organization asset or holder permission required';
     end if;
   else
     if commerce_private.valid_permission(new.permission_id,new.organization_id,'inventory') is not true
        or not exists(select from public.asset_grants g where g.id=new.permission_id and g.asset_id=new.asset_id
          and g.scope->>'basis'=new.basis) then
       raise insufficient_privilege using message='Specific holder release required';
     end if;
   end if;
   -- A new, independently authorized position can supersede an inaccessible
   -- consignment. Never retire someone else's still-valid allocation.
   if new.quantity>0 and (tg_op='INSERT' or old.quantity=0) then
     update commerce.inventory prior set archived_at=clock_timestamp()
      where prior.asset_id=new.asset_id and prior.id<>new.id
        and prior.archived_at is null and prior.permission_id is not null
        and not commerce_private.valid_permission(prior.permission_id,prior.organization_id,'inventory');
   end if;
 end if;
 new.product_name:=coalesce(item,new.product_name);
 new.changed_at:=clock_timestamp();
 return new;
end $$;

create function commerce_private.log_position() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare remote boolean:=auth.role() is not distinct from 'service_role';
begin
 insert into commerce.inventory_events(organization_id,inventory_id,product_id,product_name,revision,before_quantity,quantity,
     reason,source,actor_id,observed_at)
 values(new.organization_id,new.id,new.product_id,new.product_name,new.revision,old.quantity,new.quantity,new.reason,
     case when remote then 'shopify' else 'staff' end,case when not remote then auth.uid() end,
     case when remote then current_setting('commerce.observed_at')::timestamptz else new.changed_at end);
 return new;
end $$;
create trigger check_position before insert or update on commerce.inventory
 for each row execute function commerce_private.validate_position();
create trigger inventory_history after insert or update on commerce.inventory
 for each row when (new.archived_at is null) execute function commerce_private.log_position();
revoke all on function commerce_private.validate_position(),commerce_private.log_position(),
 commerce_private.stock_visible(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function commerce_private.stock_visible(uuid,uuid) to authenticated;
commit;
