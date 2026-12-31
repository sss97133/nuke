begin;
set local statement_timeout='8s';
set local lock_timeout='2s';
-- A brief is limited to a piece of copy. One immutable row per submitted
-- version. The contact details and underlying asset stay outside PostgREST.
create table commerce.content_versions(
 id uuid primary key default gen_random_uuid(),
 permission_id uuid not null,organization_id uuid not null,
 revision integer not null check(revision>0),channel text not null check(channel ~ '^[a-z][a-z0-9_]{1,39}$'),
 caption text not null check(length(btrim(caption)) between 1 and 2200),
 created_at timestamptz not null default clock_timestamp(),
 unique(permission_id,revision),
 foreign key(permission_id,organization_id) references commerce.permissions(id,organization_id)
);
create index content_by_org on commerce.content_versions(organization_id,created_at desc);
create table commerce.content_approvals(
 version_id uuid primary key references commerce.content_versions,
 approved_at timestamptz not null default clock_timestamp()
);
-- A publication is a link to a separately observed post, never a request to
-- send one. Only the publisher's worker can attach an existing receipt.
create table commerce.publications(
 version_id uuid primary key references commerce.content_approvals,
 post_id uuid not null unique references public.social_posts,
 published_at timestamptz not null,recorded_at timestamptz not null default clock_timestamp()
);
alter table commerce.content_versions enable row level security;
alter table commerce.content_approvals enable row level security;
alter table commerce.publications enable row level security;
create policy read_content on commerce.content_versions for select to authenticated using(
 exists(select from commerce.permissions x where x.id=permission_id and x.purpose='caption'));
create policy submit_caption on commerce.content_versions for insert to authenticated with check(
 commerce_private.allowed(organization_id,'editor')
 and exists(select from commerce.permissions x where x.id=permission_id and x.purpose='caption'));
create policy read_approvals on commerce.content_approvals for select to authenticated using(
 exists(select from commerce.content_versions v where v.id=version_id));
create policy sign_caption on commerce.content_approvals for insert to authenticated with check(
 exists(select from commerce.content_versions v where v.id=version_id and commerce_private.is_signer(v.permission_id)));
create policy read_publications on commerce.publications for select to authenticated using(
 exists(select from commerce.content_versions v where v.id=version_id));
grant select,insert(permission_id,organization_id,revision,channel,caption) on commerce.content_versions to authenticated;
grant select,insert(version_id) on commerce.content_approvals to authenticated;
grant select on commerce.publications to authenticated;

create function commerce_private.content_step() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare v commerce.content_versions%rowtype; latest int; action text;
begin
 if tg_table_name='content_versions' then
   v:=new;
   if commerce_private.allowed(v.organization_id,'editor') is not true then raise insufficient_privilege; end if;
   action:='caption_submitted';
 else
   select * into v from commerce.content_versions where id=new.version_id;
   if not found or commerce_private.is_signer(v.permission_id) is not true then raise insufficient_privilege; end if;
   action:='caption_approved';
 end if;
 perform from public.asset_grants where id=v.permission_id for update;
 if commerce_private.valid_permission(v.permission_id,v.organization_id,'caption') is not true then
   raise insufficient_privilege using message='A current caption brief is required';
 end if;
 select coalesce(max(revision),0) into latest from commerce.content_versions where permission_id=v.permission_id;
 if v.revision<>latest+(action='caption_submitted')::int then
   raise sqlstate 'PT409' using message='Refresh the current caption before continuing';
 end if;
 if exists(select from commerce.publications p join commerce.content_versions cv on cv.id=p.version_id
           where cv.permission_id=v.permission_id) then
   raise sqlstate 'PT409' using message='This brief has already been used';
 end if;
 update public.asset_grants set updated_at=clock_timestamp(),events=events||jsonb_build_array(
    jsonb_build_object('event',action,'version_id',v.id,'revision',v.revision,'channel',v.channel,
                       'by',auth.uid(),'at',clock_timestamp())) where id=v.permission_id;
 return new;
end $$;
create trigger validate_caption before insert on commerce.content_versions for each row
 execute function commerce_private.content_step();
create trigger approve_version before insert on commerce.content_approvals for each row
 execute function commerce_private.content_step();

create function commerce.record_publication(p_version_id uuid,p_connection_id uuid,p_post_id uuid)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare v commerce.content_versions%rowtype; published timestamptz;
begin
 select * into strict v from commerce.content_versions where id=p_version_id;
 perform from public.asset_grants where id=v.permission_id for update;
 if commerce_private.valid_permission(v.permission_id,v.organization_id,'caption') is not true or
    not exists(select from public.concierge_partner_connections c where c.id=p_connection_id
      and c.org_id=v.organization_id and c.channel=v.channel and c.status='connected'
      and c.consent @> '{"record_publications":true}') then raise insufficient_privilege; end if;
 if exists(select from commerce.publications where version_id=v.id and post_id=p_post_id) then return; end if;
 select p.posted_at into published from public.social_posts p join commerce.content_approvals a on a.version_id=v.id
   where p.id=p_post_id and p.platform=v.channel and p.content=v.caption and p.metadata->>'connection_id'=p_connection_id::text
    and nullif(btrim(p.post_id),'') is not null and p.posted_at between a.approved_at and clock_timestamp()
    and not exists(select from commerce.content_versions later where later.permission_id=v.permission_id and later.revision>v.revision);
 if not found then raise sqlstate 'PT409' using message='A matching observed post and the latest approval are required'; end if;
 insert into commerce.publications(version_id,post_id,published_at) values(v.id,p_post_id,published);
 update public.asset_grants set updated_at=clock_timestamp(),events=events||jsonb_build_array(
   jsonb_build_object('event','published','at',published,'version_id',v.id,'channel',v.channel,
                      'connection_id',p_connection_id,'post_id',p_post_id)) where id=v.permission_id;
end $$;
revoke all on function commerce_private.content_step(),commerce.record_publication(uuid,uuid,uuid)
 from public,anon,authenticated,service_role;
grant execute on function commerce.record_publication(uuid,uuid,uuid) to service_role;
commit;
