-- A disposable PG17 fixture only. No roles or organizations on a hosted project.
\set ON_ERROR_STOP on
\ir ../../sql/asset_role_claims_fixture.sql
\ir ../../migrations/20261113200000_asset_role_claims_split.sql
create role authenticator login noinherit;
grant anon, authenticated, service_role to authenticator;
create table public.organizations(id uuid primary key,business_name text not null);
create table public.business_ownership(id uuid primary key default gen_random_uuid(),
 business_id uuid references public.organizations,owner_id uuid,status text,acquisition_date date);
create table public.organization_contributors(
 id uuid primary key default gen_random_uuid(), organization_id uuid references public.organizations,
 user_id uuid, actor_type text, role text,status text,start_date date,end_date date,verification_method text,
 verified_at timestamptz, verified_by uuid, unique(organization_id,user_id));
create table public.concierge_products(
 id uuid primary key, org_id uuid references public.organizations,name text,kind text,source text,
 status text,is_superseded boolean default false,access_tier text,trust text,
 observed_at timestamptz default now(),provenance jsonb default '{}');
create table public.concierge_partner_connections(
 id uuid primary key, org_id uuid references public.organizations, channel text, endpoint text,
 credential_secret_id uuid, mandate text,consent jsonb,status text, unique(org_id,channel));
-- Shape of the existing outbound-release record. Contact and delivery fields are never exposed.
create table public.asset_grants(
 id uuid primary key default gen_random_uuid(),asset_id uuid not null references public.assets,
 grantee_name text not null,grantee_contact text,scope jsonb not null default '{}',terms text,delivery_url text,
 expires_at timestamptz,granted_at timestamptz,status text not null default 'draft',
 events jsonb not null default '[]',created_at timestamptz not null default now(),updated_at timestamptz not null default now());
-- No global grants on the fixture source tables. Caller privileges come from the API schema.
create schema fixture;
create function fixture.id(prefix int,n int) returns uuid language sql immutable as $$
 select (prefix::text||'0000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;
insert into public.organizations values
 (fixture.id(2,1),'Shop A'),(fixture.id(2,2),'Shop B'),(fixture.id(2,3),'Publisher');
insert into public.business_ownership(business_id,owner_id,status,acquisition_date)
 values(fixture.id(2,1),fixture.id(1,1),'active',current_date-2);
insert into public.organization_contributors
 (organization_id,user_id,role,actor_type,status,verification_method,verified_at,verified_by,start_date,end_date)
select fixture.id(2,org),fixture.id(1,person),job,kind,state,method,now()-interval '1 day',fixture.id(1,90),begins,ends
from (values
 (1,2,'employee','user','active','owner_approval',current_date-2,null::date),
 (2,3,'manager','user','active','document',current_date-2,null),
 (3,4,'photographer','user','active','owner_approval',current_date-2,null),
 (1,6,'manager','user','pending','document',current_date-2,null),
 (1,7,'employee','user','active','self_claimed',current_date-2,null),
 (1,8,'manager','user','active','owner_approval',current_date-2,current_date-1),
 (1,9,'manager','user','active','owner_approval',current_date+1,null),
 (1,10,'employee','agent','active','document',current_date-2,null),
 (1,11,'photographer','user','active','owner_approval',current_date-2,null),
 (3,12,'employee','user','active','document',current_date-2,null),
 (1,13,'manager','user','active','document',current_date-2,null)
) t(org,person,job,kind,state,method,begins,ends);
insert into public.concierge_products(id,org_id,name,kind,source,status,access_tier,trust)
select fixture.id(3,n),fixture.id(2,org),title,kind,source,status,'public','T1'
from (values
 (1,1,'Sealed pack','retail_item','partner_feed','live'),(2,2,'Other shop pack','retail_item','partner_feed','live'),
 (3,1,'Single graded card','retail_item','partner_feed','live'),(4,1,'Sealed box','retail_item','partner_feed','live'),
 (5,1,'Retired item','retail_item','partner_feed','retired'),(6,1,'Hosted experience','experience','partner_feed','live'),
 (7,1,'Catalog item','retail_item','public_catalog','live')) t(n,org,title,kind,source,status);
insert into public.assets(id,asset_type,title,creator_id,owner_id,organization_id)
 values(fixture.id(4,1),'memorabilia','Private asset',fixture.id(1,11),fixture.id(1,5),null),
 (fixture.id(4,2),'memorabilia','Organization asset',fixture.id(1,2),null,fixture.id(2,1)),
 (fixture.id(4,3),'memorabilia','Different asset',fixture.id(1,1),fixture.id(1,14),null);
insert into public.concierge_partner_connections(id,org_id,channel,endpoint,mandate,status,consent)
 values(fixture.id(5,1),fixture.id(2,1),'shopify','fixture.myshopify.com','sell','connected','{"inventory_read":true,"inventory_write":true}'),
 (fixture.id(5,2),fixture.id(2,2),'shopify','other.myshopify.com','display','connected','{"inventory_read":true}');
update public.concierge_products set provenance=jsonb_build_object('connection_id',fixture.id(5,1),
 'shopify_variant_id','6001','inventory_item_id','9001') where id=fixture.id(3,1);
update public.concierge_products set provenance=jsonb_build_object('connection_id',fixture.id(5,2),
 'shopify_variant_id','6002','inventory_item_id','9002') where id=fixture.id(3,2);
-- A product form is explicit partner/catalog metadata, never parsed from a title.
update public.concierge_products set provenance=provenance||jsonb_build_object('stock_form',
 case id when fixture.id(3,3) then 'slab' when fixture.id(3,4) then 'sealed_box' else 'sealed_pack' end)
 where id in (fixture.id(3,1),fixture.id(3,2),fixture.id(3,3),fixture.id(3,4));
insert into public.assets(id,asset_type,title,creator_id,owner_id)
 values(fixture.id(4,4),'memorabilia','Proprietor asset',fixture.id(1,1),fixture.id(1,1));
create table public.social_posts(
 id uuid primary key default gen_random_uuid(),platform text not null,post_id text,posted_at timestamptz,
 content text,metadata jsonb,post_url text);
insert into public.concierge_partner_connections(id,org_id,channel,endpoint,mandate,status,consent)
 values(fixture.id(5,3),fixture.id(2,3),'instagram','publisher.invalid','display','connected','{"record_publications":true}');
