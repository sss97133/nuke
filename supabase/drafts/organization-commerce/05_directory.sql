-- Entry points for a client with only its signed-in user. Project the minimum
-- fields from the existing private directory instead of opening base tables.
begin;
set local statement_timeout='8s';
set local lock_timeout='2s';
create function commerce.my_organizations()
returns table(organization_id uuid,name text,can_count boolean,can_connect boolean,can_edit_content boolean)
language sql stable security definer set search_path=pg_catalog as $$
 with mine as (
   select organization_id id from public.organization_contributors where user_id=auth.uid()
   union select business_id from public.business_ownership where owner_id=auth.uid()
 ), allowed as materialized (
   select o.id,o.business_name,commerce_private.allowed(o.id,'stock') stock,
    commerce_private.allowed(o.id,'link') manage,commerce_private.allowed(o.id,'editor') editor
   from mine m join public.organizations o on o.id=m.id
 )
 select * from allowed where stock or manage or editor order by business_name,id
$$;
create function commerce.stock_catalog(p_organization_id uuid)
returns table(product_id uuid,name text,source text,form text,observed_at timestamptz)
language sql stable security definer set search_path=pg_catalog as $$
 select p.id,p.name,p.source,p.provenance->>'stock_form',p.observed_at from public.concierge_products p
 where commerce_private.allowed(p_organization_id,'stock') and p.org_id=p_organization_id
   and p.kind='retail_item' and p.status='live' and p.is_superseded is false
 order by p.name,p.id
$$;
create function commerce.shopify_variants(p_organization_id uuid)
returns table(connection_id uuid,product_id uuid,variant_id text,inventory_item_id text,can_send boolean)
language sql stable security definer set search_path=pg_catalog as $$
 select c.id,p.id,p.provenance->>'shopify_variant_id',p.provenance->>'inventory_item_id',
   commerce_private.connected(c.id,c.org_id,true)
 from public.concierge_partner_connections c join public.concierge_products p on p.org_id=c.org_id
    and p.provenance->>'connection_id'=c.id::text
 where c.org_id=p_organization_id and commerce_private.allowed(p_organization_id,'link')
   and commerce_private.connected(c.id,c.org_id,false)
   and p.kind='retail_item' and p.status='live' and p.is_superseded is false
   and p.source='partner_feed' and p.trust='T1'
   and p.provenance->>'inventory_item_id' ~ '^[1-9][0-9]{0,18}$'
   and p.provenance->>'shopify_variant_id' ~ '^[1-9][0-9]{0,18}$'
$$;
-- A holder can identify which asset an outbound permission is for. Staff may
-- resolve a stock unit only for an inventory release, never for a caption.
create function commerce.inventory_permissions(p_organization_id uuid)
returns table(permission_id uuid,asset_id uuid,basis text,terms text,expires_at timestamptz)
language sql stable security definer set search_path=pg_catalog as $$
 select r.id,g.asset_id,r.basis,r.terms,r.expires_at from commerce.permissions r
 join public.asset_grants g on g.id=r.id
 where r.organization_id=p_organization_id and r.purpose='inventory'
   and commerce_private.stock_visible(r.organization_id,r.id)
$$;
create function commerce.my_releases()
returns table(permission_id uuid,asset_id uuid,organization_id uuid,purpose text,basis text,status text,expires_at timestamptz)
language sql stable security definer set search_path=pg_catalog as $$
 select x.id,g.asset_id,x.organization_id,x.purpose,x.basis,
   case when g.status='active' and not commerce_private.valid_permission(g.id,x.organization_id,x.purpose)
     then 'inactive' else g.status end,x.expires_at
 from commerce.permissions x join public.asset_grants g on g.id=x.id
 where commerce_private.is_signer(g.id)
$$;
revoke all on function commerce.my_organizations(),commerce.stock_catalog(uuid),commerce.shopify_variants(uuid),
 commerce.inventory_permissions(uuid),commerce.my_releases() from public,anon,authenticated,service_role;
grant execute on function commerce.my_organizations(),commerce.stock_catalog(uuid),commerce.shopify_variants(uuid),
 commerce.inventory_permissions(uuid),commerce.my_releases() to authenticated;
commit;

-- Join the canonical outbound release log and per-unit count history. A
-- collector never needs the internal staff/customer records to follow an asset.
begin;
set local statement_timeout='8s';
set local lock_timeout='2s';
create function commerce.my_asset_events(p_asset_id uuid)
returns table(occurred_at timestamptz,permission_id uuid,organization_id uuid,
              event text,reference_id uuid,revision bigint,quantity int)
language sql stable security definer set search_path=pg_catalog as $$
  with mine as materialized (
    select g.id,x.organization_id,g.events from public.asset_grants g
    join commerce.permissions x on x.id=g.id
    where g.asset_id=p_asset_id and commerce_private.is_signer(g.id)
  )
  select (e->>'at')::timestamptz,m.id,m.organization_id,e->>'event',
    coalesce((e->>'post_id')::uuid,(e->>'version_id')::uuid,m.id),
    (e->>'revision')::bigint,null::int
  from mine m cross join lateral jsonb_array_elements(m.events) e
  where e->>'event' in ('granted','caption_submitted','caption_approved','published','revoked')
  union all
  select h.recorded_at,m.id,m.organization_id,'stock_observed',h.id,h.revision,h.quantity
  from mine m join commerce.inventory i on i.permission_id=m.id
    join commerce.inventory_events h on h.inventory_id=i.id
  where i.asset_id=p_asset_id
  union all
  select i.archived_at,m.id,m.organization_id,'position_archived',i.id,i.revision,null::int
  from mine m join commerce.inventory i on i.permission_id=m.id
  where i.asset_id=p_asset_id and i.archived_at is not null
  order by 1,5
$$;
revoke all on function commerce.my_asset_events(uuid) from public,anon,authenticated,service_role;
grant execute on function commerce.my_asset_events(uuid) to authenticated;
commit;
