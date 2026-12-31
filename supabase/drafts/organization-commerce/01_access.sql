-- Only commerce is exposed to PostgREST. No role is granted direct access to
-- the upstream identity, connection, grant, product or asset tables here.
begin;
set local statement_timeout='8s';
set local lock_timeout='2s';
create schema commerce;
create schema commerce_private;
revoke all on schema commerce,commerce_private from public,anon,authenticated,service_role;
grant usage on schema commerce to anon,authenticated,service_role;
grant usage on schema commerce_private to authenticated;
alter default privileges in schema commerce revoke execute on functions from public;
alter default privileges in schema commerce_private revoke execute on functions from public;

-- A relation to an org is insufficient. Assignments are evaluated at request
-- time, including end dates, rather than embedded in a long-lived token.
create function commerce_private.allowed(org uuid,capability text) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
  select auth.uid() is not null and capability in ('stock','link','editor') and (
    exists(select from public.business_ownership b where b.business_id=org
      and b.owner_id=auth.uid() and b.status='active' and b.acquisition_date<=current_date)
    or exists(select from public.organization_contributors c
      where c.organization_id=org and c.user_id=auth.uid() and c.actor_type='user'
        and c.status='active' and c.verified_at<=statement_timestamp()
        and c.verification_method in ('owner_approval','document')
        and c.verified_by is not null and c.verified_by<>c.user_id
        and (c.start_date is null or c.start_date<=current_date)
        and (c.end_date is null or c.end_date>current_date)
        and (c.role in ('owner','co_founder','manager')
             or (capability='stock' and c.role='employee')
             or (capability='editor' and c.role in ('photographer','moderator'))))
  )
$$;

-- A deliberately narrow projection of existing owner-signed releases. The
-- publisher sees a brief and terms, never the source asset id, contacts, raw
-- photos, owner identity, stock quantities, sale prices or private timeline.
create table commerce.permissions(
 id uuid primary key references public.asset_grants(id),
 organization_id uuid not null references public.organizations,
 purpose text not null check(purpose in ('inventory','caption')),
 basis text check(basis in ('personal','consignment')),
 check ((purpose='inventory')=(basis is not null)),
 brief text check(char_length(brief) between 1 and 2000),
 terms text not null check(char_length(btrim(terms)) between 1 and 1600),
 expires_at timestamptz not null, granted_at timestamptz not null,
 check ((purpose='caption')=(brief is not null)),
 unique(id,organization_id)
);
create index permissions_recipient on commerce.permissions(organization_id,purpose,expires_at);
alter table commerce.permissions enable row level security;

-- A release is valid only while its signer is still the qualified holder.
-- Any upstream scope/terms change invalidates this exact projection.
create function commerce_private.valid_permission(gid uuid, org uuid, why text) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select exists(select from commerce.permissions x join public.asset_grants g on g.id=x.id
   where x.id=gid and x.organization_id=org and x.purpose=why
    and g.status='active' and g.granted_at=x.granted_at and g.granted_at<=statement_timestamp()
    and g.expires_at=x.expires_at and g.expires_at>statement_timestamp() and g.terms=x.terms
    and g.scope->>'organization_id'=org::text and g.scope->>'purpose'=why
    and (g.scope->>'basis') is not distinct from x.basis
    and (x.basis is distinct from 'personal' or exists(select from public.business_ownership b
       where b.business_id=org and b.owner_id::text=g.scope->>'signer'
         and b.status='active' and b.acquisition_date<=current_date))
    and (g.scope->>'brief') is not distinct from x.brief
    and public.asset_holder_is(g.asset_id,(g.scope->>'signer')::uuid))
$$;
create function commerce_private.is_signer(gid uuid) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select exists(select from commerce.permissions x join public.asset_grants g on g.id=x.id
   where g.id=gid and g.scope->>'signer'=auth.uid()::text and public.asset_holder_is(g.asset_id,auth.uid()))
$$;
create policy permission_reader on commerce.permissions for select to authenticated using(
 commerce_private.valid_permission(id,organization_id,purpose) and
 (commerce_private.is_signer(id) or commerce_private.allowed(organization_id,
    case purpose when 'inventory' then 'stock' else 'editor' end)));
grant select on commerce.permissions to authenticated;

create function commerce.grant_access(p_asset_id uuid,p_organization_id uuid,p_purpose text,
  p_terms text,p_expires_at timestamptz,p_brief text default null,p_basis text default null)
returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare gid uuid; recipient text; at_time timestamptz:=statement_timestamp();
begin
  perform 1 from public.assets where id=p_asset_id for share;
  if public.asset_holder_is(p_asset_id,auth.uid()) is not true then
    raise insufficient_privilege using message='Only the qualified holder can release this asset';
  end if;
  if p_purpose is null or p_purpose not in ('inventory','caption')
     or (p_purpose='inventory')<>(p_basis is not null)
     or (p_basis is not null and p_basis not in ('consignment','personal'))
     or p_expires_at is null or not isfinite(p_expires_at) or p_expires_at<=at_time
     or nullif(btrim(p_terms),'') is null or (p_purpose='caption')<>(p_brief is not null)
     or (p_brief is not null and btrim(p_brief)='') then
    raise sqlstate 'PT400' using message='Specify terms and expiry plus an inventory basis or a caption brief';
  end if;
  if p_basis='personal' and not exists(select from public.business_ownership b
    where b.business_id=p_organization_id and b.owner_id=auth.uid() and b.status='active'
      and b.acquisition_date<=current_date) then
    raise insufficient_privilege using message='Personal stock requires a qualified proprietor';
  end if;
  select business_name into strict recipient from public.organizations where id=p_organization_id;
  insert into public.asset_grants(asset_id,grantee_name,scope,terms,expires_at,granted_at,status,events)
    values(p_asset_id,recipient,jsonb_build_object('organization_id',p_organization_id,'signer',auth.uid(),
          'purpose',p_purpose,'brief',p_brief,'basis',p_basis),p_terms,p_expires_at,at_time,'active',
          jsonb_build_array(jsonb_build_object('event','granted','at',at_time,'by',auth.uid())))
    returning id into gid;
  insert into commerce.permissions values(gid,p_organization_id,p_purpose,p_basis,p_brief,p_terms,p_expires_at,at_time);
  return gid;
end $$;

create function commerce.revoke_access(p_permission_id uuid) returns void
language plpgsql security definer set search_path=pg_catalog as $$
begin
  if commerce_private.is_signer(p_permission_id) is not true then
    raise insufficient_privilege using message='Only the holder who granted access can revoke it';
  end if;
  update public.asset_grants set status='revoked',updated_at=clock_timestamp(),
    events=events||jsonb_build_array(jsonb_build_object('event','revoked','at',clock_timestamp(),'by',auth.uid()))
    where id=p_permission_id and status='active';
end $$;

-- Helper schema is not exposed. Only predicates needed by policies are executable.
revoke all on all functions in schema commerce_private,commerce from public,anon,authenticated,service_role;
grant execute on function commerce_private.allowed(uuid,text),commerce_private.is_signer(uuid),
  commerce_private.valid_permission(uuid,uuid,text) to authenticated;
grant execute on function commerce.grant_access(uuid,uuid,text,text,timestamptz,text,text),
 commerce.revoke_access(uuid) to authenticated;
commit;
