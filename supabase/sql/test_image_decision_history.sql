\set ON_ERROR_STOP on
-- Run only on a fresh disposable PostgreSQL 16 cluster:
-- psql -X -f supabase/sql/test_image_decision_history.sql
-- The tiny relations below are synthetic doubles. Never seed live testimony.
do $$ begin
  if to_regclass('public.vehicle_images') is not null or exists(select from pg_roles where rolname='service_role') then
    raise exception 'An empty disposable PostgreSQL cluster is required';
  end if;
end $$;
create role anon;
create role authenticated;
create role service_role bypassrls;
create table public.vehicles (id uuid primary key default gen_random_uuid());
create table public.vehicle_images (
  id uuid primary key default gen_random_uuid(), vehicle_id uuid references public.vehicles(id), taken_at timestamptz);
create table public.vehicle_observations (
  id uuid primary key default gen_random_uuid(), vehicle_id uuid references public.vehicles(id), is_superseded boolean default false);
create table public.observation_witnesses (
  id uuid primary key default gen_random_uuid(), image_id uuid references public.vehicle_images(id), observation_id uuid references public.vehicle_observations(id), witness_role text default 'primary',
  unique(observation_id,image_id,witness_role));
create index on public.observation_witnesses(image_id);
create table public.vehicle_field_consensus (
  id uuid primary key default gen_random_uuid(),vehicle_id uuid references public.vehicles(id),field_name text,consensus_value text,
  consensus_confidence numeric(4,3),resolution_method text,supporting_count int,conflicting_count int,
  source_observation_id uuid references public.vehicle_observations(id),supporting_observation_ids uuid[],conflicting_observation_ids uuid[],
  as_of_at timestamptz,resolved_at timestamptz,unique(vehicle_id,field_name));
create table public.vehicle_field_evidence (
  id uuid primary key default gen_random_uuid(),vehicle_id uuid references public.vehicles(id),field_name text,
  source_id uuid default gen_random_uuid(),source_type text,verified_by_user boolean,
  flagged_as_incorrect boolean,value_number numeric,value_text text,value_date date);
create table public.image_pipeline_stages (
  stage text primary key,producer text,required_version int,required boolean,uses_model boolean,description text);
create table public.image_stage_receipts (
  id bigint generated always as identity primary key,image_id uuid references public.vehicle_images(id) on delete cascade,
  stage text references public.image_pipeline_stages(stage),producer text,producer_version int,outcome text,
  attempt int,observed_at timestamptz,unique(image_id,stage,producer_version,attempt));
create table public.api_usage_logs(receipt_id bigint unique references public.image_stage_receipts(id),list_cost_usd numeric);
grant select on all tables in schema public to service_role;
alter default privileges grant all on tables to anon,authenticated,service_role;
alter default privileges grant all on sequences to anon,authenticated,service_role;

insert into public.vehicles default values;
insert into public.vehicle_images default values;
insert into public.vehicle_field_consensus(vehicle_id,field_name,consensus_value,consensus_confidence)
  select id,'engine','A',0.400 from public.vehicles;
\ir ../migrations/20261223145732_image_decision_history.sql
set plpgsql.check_asserts = on;

-- Exercise the ordinary INSERT path, refiling via UPDATE and a late decision.
do $$
declare
  v uuid := (select id from vehicles);
  img uuid; second_img uuid; late_img uuid; o uuid; unrelated uuid; rec bigint; j jsonb;
begin
  assert public.image_decision_history((select id from vehicle_images))->>'coverage' = 'no_checkpoint';
  assert public.image_decision_history(gen_random_uuid()) is null;
  insert into vehicle_images(taken_at) values (now()-interval '1 year') returning id into img;
  j := public.image_decision_history(img);
  assert j->>'coverage' = 'from_arrival' and j#>'{checkpoints,0,prior_fields}' = 'null'::jsonb;
  assert j#>'{processing,known_list_cost_usd}' = 'null'::jsonb and j->'decisions' = '[]'::jsonb;
  update vehicle_images set vehicle_id = v where id = img;
  update vehicle_images set vehicle_id = v where id = img;
  insert into vehicle_images(vehicle_id) values (v) returning id into second_img;
  insert into vehicle_images(vehicle_id) values (v) returning id into late_img;
  insert into vehicle_observations(vehicle_id) values (v) returning id into o;
  insert into observation_witnesses(image_id,observation_id) values (img,o),(second_img,o);
  assert public.image_decision_history(img)->>'observation_status' = 'no_linked_transition';
  insert into observation_witnesses(image_id,observation_id,witness_role) values (img,o,'context');
  update vehicle_field_consensus set consensus_value = 'B' where vehicle_id = v;
  update vehicle_field_consensus set consensus_value = 'C',consensus_confidence=0.8,source_observation_id=o,
    supporting_observation_ids=array[o,o] where vehicle_id = v;
  update vehicle_field_consensus set resolved_at = clock_timestamp() where vehicle_id = v;
  insert into observation_witnesses(image_id,observation_id) values (late_img,o);
  insert into image_pipeline_stages(stage,uses_model) values ('synthetic',true);
  insert into image_stage_receipts(image_id,stage,producer_version,attempt) values (img,'synthetic',1,1) returning id into rec;
  insert into api_usage_logs values (rec,0.015);
  insert into image_stage_receipts(image_id,stage,producer_version,attempt) values (img,'synthetic',1,2);
  j := public.image_decision_history(img);
  assert jsonb_array_length(j->'checkpoints') = 2 and j#>>'{checkpoints,1,prior_fields,engine,value}' = 'A';
  assert j#>>'{decisions,0,before_state,value}' = 'B' and j#>>'{decisions,0,after_state,value}' = 'C';
  assert j#>>'{decisions,0,link_status}' = 'shared_basis' and jsonb_array_length(j->'decisions') = 1;
  assert j#>>'{decisions,0,decision_id}' = public.image_decision_history(second_img)#>>'{decisions,0,decision_id}';
  assert public.image_decision_history(late_img)->>'observation_status' = 'late_links_only';
  assert public.image_decision_history(late_img)#>>'{decisions,0,link_status}' = 'late_link';
  assert j#>>'{processing,known_list_cost_usd}' = '0.015' and j#>>'{processing,priced}' = '1';
  assert j#>>'{processing,attempts}' = '2' and j->'economic_value_usd' = 'null'::jsonb;
  insert into vehicle_field_evidence(vehicle_id,field_name,value_text,verified_by_user)
    values (v,'engine','C',true);
  assert public.image_decision_history(img)#>>'{decisions,0,decision_value,status}' = 'awaiting_review';
  insert into vehicles default values returning id into unrelated;
  update vehicle_images set vehicle_id=unrelated where id=second_img;
  update vehicle_images set vehicle_id=null where id=second_img;
  assert public.image_decision_history(second_img)#>>'{checkpoints,2,event_kind}' = 'unfiled';
  assert public.image_decision_history(second_img)#>'{checkpoints,1,prior_fields}' = '{}'::jsonb;
end $$;

-- Distinct committed transactions. A later correction must reverse the gain.
create view test_result as select public.image_decision_history(image_id) as j
  from public.image_stage_receipts where stage='synthetic' and attempt=1;
update public.vehicle_field_evidence set value_text='B';
do $$ begin
  assert (select j#>>'{decisions,0,decision_value,status}' from test_result) = 'awaiting_review';
end $$;
update public.vehicle_field_evidence set verified_by_user=false;
update public.vehicle_field_evidence set verified_by_user=true;
do $$ begin
  assert (select j#>>'{decisions,0,decision_value,loss_reduction}' from test_result) = '-1';
end $$;
update public.vehicle_field_evidence set value_text='C', verified_by_user=false;
update public.vehicle_field_evidence set verified_by_user=true;
insert into public.vehicle_field_evidence(vehicle_id,field_name,value_text,source_id,verified_by_user)
  select i.vehicle_id,'engine','A',i.id,true from public.vehicle_images i
  join public.image_stage_receipts r on r.image_id=i.id where r.stage='synthetic' and r.attempt=1;
do $$ begin
  assert not exists(select from public.observation_witnesses w
    where public.image_decision_history(w.image_id)#>>'{decisions,0,decision_value,loss_reduction}' is distinct from '1');
end $$;
do $$ begin
  assert (select j#>>'{decisions,0,decision_value,loss_reduction}' from test_result) = '1';
end $$;
insert into public.vehicle_field_evidence(vehicle_id,field_name,value_text,verified_by_user)
  select vehicle_id,'engine','D',true from public.vehicle_field_consensus;
do $$ begin
  assert (select j#>>'{decisions,0,decision_value,status}' from test_result) = 'conflicting_reviews';
end $$;
update public.vehicle_field_evidence set verified_by_user=false;
update public.vehicle_observations set is_superseded=true;
do $$ begin
  assert (select j#>>'{decisions,0,decision_value,status}' from test_result) = 'awaiting_review';
  assert (select j#>>'{decisions,0,link_status}' from test_result) = 'withdrawn';
  assert public.decision_loss_change('engine','B','B','C')->>'loss_reduction' = '0';
  assert public.decision_loss_change('engine',null,'B','C')->>'status' = 'missing_comparison';
  assert public.decision_loss_change('estimate_usd','200','156','150')->>'loss_reduction' = '44';
  assert public.decision_loss_change('estimate_usd','bad','156','150')->>'status' = 'unsupported_amount';
  assert not has_function_privilege('authenticated','public.image_decision_history(uuid)','EXECUTE');
  assert not has_table_privilege('anon','public.vehicle_decision_checkpoints','SELECT');
  assert not has_table_privilege('service_role','public.vehicle_field_decision_history','UPDATE');
end $$;
set role service_role;
do $$ begin
  assert (select count(public.image_decision_history(id)) from public.vehicle_images) = 4;
end $$;
reset role;

-- A broken passive receipt must not undo the upload or leave half a pair.
begin;
alter table public.image_stage_receipts add check (stage <> 'decision_checkpoint') not valid;
do $$
declare img uuid;
begin
  insert into public.vehicle_images default values returning id into img;
  assert public.image_decision_history(img)->>'coverage' = 'no_checkpoint';
  assert not exists(select from public.image_stage_receipts where image_id=img);
end $$;
rollback;
