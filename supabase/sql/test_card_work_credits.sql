-- Contract test for 20261231235930_card_work_credits.sql. Local Postgres 17 only, never production:
-- psql -f this file into an empty database, from the repo root. It builds the stubs, applies the migration and asserts.
create role anon; create role authenticated; create role service_role bypassrls;
create schema private; grant usage on schema private to service_role;
create table public.profiles(id uuid primary key, username text, is_public boolean, state text);
create table public.actors(id uuid primary key, actor_type text not null, name text);
create table public.vehicles(id uuid primary key, is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid references public.vehicles(id), listing_kind text);
create table public.component_events(id uuid primary key default gen_random_uuid(), vehicle_id uuid references vehicles(id), component_table text, event_type text, actor_id uuid references actors(id), event_date date);
create table public.account_link_claims(id uuid primary key default gen_random_uuid(), user_id uuid, actor_id uuid, status text, verification_method text, reviewed_at timestamptz);
create table public.card_design_imprints(design_key text, frame_key text, primary key(design_key,frame_key));
insert into card_design_imprints values('d','house');
CREATE FUNCTION public.platform_actor_label(p_actor_id uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' AS $f$
  SELECT CASE WHEN p_actor_id IS NULL THEN NULL ELSE COALESCE(
    (SELECT jsonb_build_object('kind','user','profile_id',p.id,'handle',p.username,'actor_id',p_actor_id)
      FROM public.account_link_claims c JOIN public.profiles p ON p.id=c.user_id
      WHERE c.actor_id=p_actor_id AND c.status='approved' AND c.verification_method IN ('work_evidence','co_sign','authenticated_sign')
        AND p.is_public IS TRUE AND NULLIF(btrim(p.username),'') IS NOT NULL ORDER BY c.reviewed_at DESC,c.id LIMIT 1),
    (SELECT jsonb_build_object('kind','actor','actor_id',a.id,'role',a.actor_type,'label','unnamed party') FROM public.actors a WHERE a.id=p_actor_id)) END $f$;
revoke all on function platform_actor_label(uuid) from public;
CREATE TABLE private.card_print_editions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  design_key text NOT NULL,
  frame_key text NOT NULL,
  set_code text NOT NULL CHECK (btrim(set_code) <> ''),
  edition_code text NOT NULL CHECK (btrim(edition_code) <> ''),
  edition_name text NOT NULL CHECK (btrim(edition_name) <> ''),
  first_edition boolean NOT NULL,
  released_on date NOT NULL,
  edition_source_url text NOT NULL CHECK (edition_source_url LIKE 'https://%'),
  withdrawn_at timestamptz,
  FOREIGN KEY (design_key,frame_key) REFERENCES public.card_design_imprints(design_key,frame_key),
  UNIQUE (design_key,frame_key,set_code,edition_code)
);
CREATE TABLE private.card_print_runs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  edition_id uuid NOT NULL REFERENCES private.card_print_editions(id),
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id),
  run_code text NOT NULL CHECK (btrim(run_code) <> ''),
  run_size integer CHECK (run_size > 0),
  artwork_url text NOT NULL CHECK (artwork_url LIKE 'https://%'),
  artwork_sha256 text NOT NULL CHECK (artwork_sha256 ~ '^[a-f0-9]{64}$'),
  printed_on date NOT NULL,
  run_source_url text NOT NULL CHECK (run_source_url LIKE 'https://%'),
  withdrawn_at timestamptz,
  UNIQUE (edition_id,vehicle_id,run_code)
);
CREATE INDEX card_print_runs_vehicle_idx ON private.card_print_runs(vehicle_id);
CREATE TABLE private.card_print_copies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  run_id uuid NOT NULL REFERENCES private.card_print_runs(id),
  serial_no integer NOT NULL CHECK (serial_no > 0),
  issued_on date NOT NULL,
  issue_source_url text NOT NULL CHECK (issue_source_url LIKE 'https://%'),
  withdrawn_at timestamptz,
  UNIQUE (run_id,serial_no)
);
-- Stable identity, dates, measurements and source pointers are insert-only for
-- application roles. A publisher can withdraw an erroneous receipt from reads.
CREATE FUNCTION private.validate_card_print_copy() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE printed date; edition_released date; numbered_through integer;
BEGIN
  SELECT r.printed_on,e.released_on,r.run_size INTO STRICT printed,edition_released,numbered_through
  FROM private.card_print_runs r JOIN private.card_print_editions e ON e.id=r.edition_id
  WHERE r.id=NEW.run_id AND r.withdrawn_at IS NULL AND e.withdrawn_at IS NULL;
  IF NEW.serial_no > numbered_through OR NEW.issued_on < greatest(printed,edition_released) THEN
    RAISE EXCEPTION 'Copy falls outside its documented issue date or serial range' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.validate_card_print_copy() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER validate_card_print_copy BEFORE INSERT ON private.card_print_copies
FOR EACH ROW EXECUTE FUNCTION private.validate_card_print_copy();

ALTER TABLE private.card_print_editions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.card_print_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.card_print_copies ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.card_print_editions,private.card_print_runs,private.card_print_copies FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON private.card_print_editions,private.card_print_runs,private.card_print_copies TO anon,authenticated,service_role;
GRANT USAGE ON SCHEMA private TO service_role;
GRANT INSERT,UPDATE(withdrawn_at) ON private.card_print_editions,private.card_print_runs,private.card_print_copies TO service_role;
CREATE POLICY visible_editions ON private.card_print_editions FOR SELECT
  USING (withdrawn_at IS NULL AND released_on <= CURRENT_DATE);
CREATE POLICY visible_runs ON private.card_print_runs FOR SELECT USING (
  withdrawn_at IS NULL AND printed_on <= CURRENT_DATE
  AND EXISTS (SELECT FROM private.card_print_editions e WHERE e.id=card_print_runs.edition_id)
  AND EXISTS (SELECT FROM public.vehicles v WHERE v.id=card_print_runs.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
              AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item')
);
CREATE POLICY visible_copies ON private.card_print_copies FOR SELECT USING (
  withdrawn_at IS NULL AND issued_on <= CURRENT_DATE AND EXISTS (SELECT FROM private.card_print_runs r WHERE r.id=card_print_copies.run_id)
);

create table public.actor_capabilities(id uuid primary key default gen_random_uuid(), actor_id uuid, capability_type text, derivation text, direct_count int, corroborating_count int, against_count int, first_demonstrated date, last_demonstrated date);
-- open work stub: two pages, one task that needs two skills, one with no state, one skill nobody in the test has
create function public.open_requirements_read(p_after uuid, p_limit integer, p_kind text) returns jsonb language sql stable as $f$
 select case when p_after is null then '{"next_after":"00000000-0000-0000-0000-000000000009","rows":[
  {"requirement_id":"t1","area_band":{"state":"NV"},"capability_keys":[{"key":"welding_tig","from":"a"},{"key":"welding_tig","from":"b"},{"key":"paint"}]},
  {"requirement_id":"t2","area_band":{"state":"CA"},"capability_keys":[{"key":"welding_tig"}]}]}'::jsonb
 else '{"next_after":null,"rows":[
  {"requirement_id":"t3","area_band":{"state":"nv"},"capability_keys":[{"key":"welding_tig"}]},
  {"requirement_id":"t4","area_band":{},"capability_keys":[{"key":"glass"}]},{"requirement_id":"t5","capability_keys":[]}]}'::jsonb end $f$;
\ir ../migrations/20261215204500_reference_citations.sql
\ir ../migrations/20261231235930_card_work_credits.sql
do $$ begin
 assert (select status='enforced' and citation_column='basis' from reference_table_registry where table_name='trade_card_rules'),'rules table registered on its basis';
 assert not exists(select 1 from reference_table_registry_violations() where table_name='trade_card_rules'),'no citation violation';
 raise notice 'CITED OK';
end $$;
\set ON_ERROR_STOP 1
insert into profiles values('00000000-0000-0000-0000-0000000000a1','sky',true,'nv'),('00000000-0000-0000-0000-0000000000a2','shy',false,'CA');
insert into actors values('00000000-0000-0000-0000-0000000000b1','individual','S'),('00000000-0000-0000-0000-0000000000b2','upholsterer','E'),('00000000-0000-0000-0000-0000000000b3','painter','T');
insert into account_link_claims(user_id,actor_id,status,verification_method) values('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','approved','work_evidence'),('00000000-0000-0000-0000-0000000000a2','00000000-0000-0000-0000-0000000000b2','approved','co_sign');
insert into vehicles values('00000000-0000-0000-0000-0000000000c1',true,null,null,null),('00000000-0000-0000-0000-0000000000c2',false,null,null,null);
insert into component_events(vehicle_id,component_table,event_type,actor_id,event_date) values
('00000000-0000-0000-0000-0000000000c1','manifold','installed','00000000-0000-0000-0000-0000000000b1','2026-03-15'),
('00000000-0000-0000-0000-0000000000c1','manifold','installed','00000000-0000-0000-0000-0000000000b1','2026-03-16'),
('00000000-0000-0000-0000-0000000000c1','seat','repaired','00000000-0000-0000-0000-0000000000b2','2026-04-01'),
('00000000-0000-0000-0000-0000000000c1','paint','purchased','00000000-0000-0000-0000-0000000000b3','2026-04-01'),
('00000000-0000-0000-0000-0000000000c1','hood','painted',null,'2026-04-01'),
('00000000-0000-0000-0000-0000000000c2','hood','painted','00000000-0000-0000-0000-0000000000b1','2026-04-01');
set role service_role;
insert into private.card_print_editions values('00000000-0000-0000-0000-0000000000e1','d','house','S1','1','One',true,'2026-03-20','https://x',null);
insert into private.card_print_runs values('00000000-0000-0000-0000-0000000000f1','00000000-0000-0000-0000-0000000000e1','00000000-0000-0000-0000-0000000000c1','A',5,'https://x',repeat('a',64),'2026-03-20','https://x',null,'NV'),
 ('00000000-0000-0000-0000-0000000000f2','00000000-0000-0000-0000-0000000000e1','00000000-0000-0000-0000-0000000000c1','B',5,'https://x',repeat('b',64),'2026-05-01','https://x',null,null);
insert into private.card_print_copies values('00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000f2',1,'2026-05-02','https://x',null);
do $$ begin insert into private.card_print_workers values('00000000-0000-0000-0000-0000000000f1','00000000-0000-0000-0000-0000000000b3',null,'x',null,false,1,'[]','2026-01-01','2026-01-01','{00000000-0000-0000-0000-0000000000b3}'); raise exception 'FAIL forged credit accepted'; exception when insufficient_privilege then raise notice 'ok forged credit refused'; end $$;
do $$ begin update private.card_print_workers set jobs=9; raise exception 'FAIL edit accepted'; exception when insufficient_privilege then raise notice 'ok edit refused'; end $$;
set role anon;
do $$ declare n int; begin
 select count(*) into n from work_credits('00000000-0000-0000-0000-0000000000c1'); assert n=2,'two workers, buyer and unattributed excluded';
 assert (select handle='sky' and jobs=2 and print_runs=2 from work_credits('00000000-0000-0000-0000-0000000000c1') where role='individual'),'named, 2 jobs, 2 prints';
 assert (select handle is null and profile_id is null and print_runs=1 from work_credits('00000000-0000-0000-0000-0000000000c1') where role='upholsterer'),'private person unnamed';
 assert (select count(*) from work_credits('00000000-0000-0000-0000-0000000000c2'))=0,'private car hidden';
 assert (select count(*) from work_credits(null,'00000000-0000-0000-0000-0000000000b1'))=1,'person direction, private car hidden';
 assert (select count(*) from work_credits())=0,'no key returns nothing';
 assert (select jobs from work_credits('00000000-0000-0000-0000-0000000000c1',null,'2026-03-15'))=1,'as-of';
 assert (select count(*) from card_print_worker_credits('00000000-0000-0000-0000-0000000000d1'))=2,'copy credits';
end $$;
reset role;
set role service_role;
-- a second edition a year of work later: the same person is no rookie there, and the first edition keeps its mark
insert into private.card_print_editions values('00000000-0000-0000-0000-0000000000e2','d','house','S2','1','Two',true,'2026-06-01','https://x',null);
insert into private.card_print_runs values('00000000-0000-0000-0000-0000000000f3','00000000-0000-0000-0000-0000000000e2','00000000-0000-0000-0000-0000000000c1','A',50,'https://x',repeat('c',64),'2026-06-01','https://x',null,null);
reset role;
do $$ begin
 assert (select bool_and(rookie) and count(*)=2 from private.card_print_workers where actor_id='00000000-0000-0000-0000-0000000000b1' and run_id<>'00000000-0000-0000-0000-0000000000f3'),'every run of the first edition is a rookie';
 assert (select not rookie from private.card_print_workers where actor_id='00000000-0000-0000-0000-0000000000b1' and run_id='00000000-0000-0000-0000-0000000000f3'),'second edition is not';
 assert (select state='NV' and rookie and run_size=5 and copies_recorded=1 from card_print_worker_credits('00000000-0000-0000-0000-0000000000d1') where handle='sky'),'rookie, state, run size and population on the copy';
 assert (select state is null and rookie from card_print_worker_credits('00000000-0000-0000-0000-0000000000d1') where role='upholsterer'),'private person: rookie, unplaced';
 raise notice 'ROOKIE OK';
end $$;
do $$ begin
 assert (select count(*) from private.card_print_workers where run_id='00000000-0000-0000-0000-0000000000f1')=1,'run A froze only work done by its print date';
 update profiles set is_public=false; 
 assert (select count(handle) from card_print_worker_credits('00000000-0000-0000-0000-0000000000d1'))=0,'handle stops showing when profile goes private';
 raise notice 'ALL OK';
end $$;
update profiles set is_public=true; -- test.sql left them private
insert into actors select ('10000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'welder','w'||i from generate_series(1,30) i;
insert into profiles select ('20000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'w'||i,i<>29, case when i in (5,30) then ' nv' when i=28 then null else 'CA' end from generate_series(1,30) i;
insert into account_link_claims(user_id,actor_id,status,verification_method) select ('20000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,('10000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'approved','co_sign' from generate_series(1,30) i;
-- w1 is best; w5 (NV) is mid-field; w30 (NV) has photos but no accepted work; w2 has conflicts
insert into actor_capabilities(actor_id,capability_type,derivation,direct_count,corroborating_count,against_count) select ('10000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'welding_tig','evidence_fold',case when i=30 then 0 else 40-i end,case when i=30 then 900 else 1 end,case when i=2 then 30 else 0 end from generate_series(1,30) i;
insert into actor_capabilities(actor_id,capability_type,derivation,direct_count,corroborating_count,against_count) values('10000000-0000-0000-0000-000000000001','paint','evidence_fold',5,0,0),('10000000-0000-0000-0000-000000000003','welding_tig','legacy_hand_entered',999,0,0);
set role anon;
do $$ begin
 assert (select card='top_billing' and nation_rank=1 and nation_people=29 from trade_standings('welding_tig') where handle='w1'),'w1 top billing';
 assert (select count(*) from trade_standings('welding_tig') where card='top_billing')=2,'top 10% of 29 = 2';
 assert (select nation_rank>20 and card='ranked' from trade_standings('welding_tig') where handle='w2'),'conflicts cost rank';
 assert (select card='regional_intro' and state='NV' and state_people=1 and state_rank=1 from trade_standings('welding_tig') where handle='w5'),'w5 introduced in NV';
 assert (select card='unproven' and nation_rank is null and state_rank is null from trade_standings('welding_tig') where handle='w30'),'900 photos do not rank';
 assert (select card='ranked' and state_rank is null and state_people is null from trade_standings('welding_tig') where handle='w28'),'no state, no introduction';
 assert (select handle is null and state is null from trade_standings('welding_tig','10000000-0000-0000-0000-000000000029')),'private person unnamed, unplaced';
 assert (select card='regional_intro' from trade_standings('paint')),'first ranked painter in the state is introduced, not top billing';
 assert (select count(*)=2 and max(nation_people) filter (where capability_type='welding_tig')=29 from trade_standings(null,'10000000-0000-0000-0000-000000000001')),'one person keeps the full field';
 assert (select count(*) from trade_standings())=0,'no key returns nothing';
 begin update trade_card_rules set value=0; raise exception 'FAIL'; exception when insufficient_privilege then null; end;
 raise notice 'STANDINGS OK';
end $$;
reset role;
update trade_card_rules set value=0 where rule_key='intro_state_max_people';
do $$ begin assert (select card='ranked' from trade_standings('welding_tig') where handle='w5'),'a rule row changes the card'; raise notice 'TUNING OK'; end $$;
set role anon;
do $$ begin
 assert (select array_agg(capability_type)='{welding_tig,paint}' from worker_fit('10000000-0000-0000-0000-000000000001')),'best standing first; alone in paint has no share';
 assert (select ahead_of_share=1 and open_tasks=3 and next_step='take_open_work' from worker_fit('10000000-0000-0000-0000-000000000001') where capability_type='welding_tig'),'both pages, each task once';
 assert (select places->0->>'state'='NV' and (places->0->>'open_tasks')::int=2 and (places->0->>'ranked_people')::int=1 from worker_fit('10000000-0000-0000-0000-000000000001') where capability_type='welding_tig'),'the state short on the skill comes first';
 assert (select next_step='take_a_job_and_get_it_accepted' and nation_rank is null and ahead_of_share is null from worker_fit('10000000-0000-0000-0000-000000000030')),'unproven person is shown the way in';
 assert (select count(*) from worker_fit(null))=0,'no person';
 raise notice 'FIT OK';
end $$;
reset role;
