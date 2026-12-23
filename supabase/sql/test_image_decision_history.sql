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
  id uuid primary key default gen_random_uuid(), vehicle_id uuid references public.vehicles(id), is_superseded boolean default false,
  source_id uuid, kind text, subject_type text default 'vehicle', structured_data jsonb,
  source_url text, confidence_score numeric, ingested_at timestamptz default now(), observed_at timestamptz);
create table public.observation_sources(id uuid primary key,slug text);
create function public.observation_is_public(text,jsonb) returns boolean language sql immutable as 'select true';
create table public.observation_witnesses (
  id uuid primary key default gen_random_uuid(), image_id uuid references public.vehicle_images(id), observation_id uuid references public.vehicle_observations(id), witness_role text default 'primary',
  unique(observation_id,image_id,witness_role));
create index on public.observation_witnesses(image_id);
create table public.vehicle_field_consensus (
  id uuid primary key default gen_random_uuid(),vehicle_id uuid references public.vehicles(id),field_name text,consensus_value text,
  consensus_confidence numeric(4,3),resolution_method text,supporting_count int,conflicting_count int,
  source_observation_id uuid references public.vehicle_observations(id),supporting_observation_ids uuid[],conflicting_observation_ids uuid[],
  all_values jsonb,updated_at timestamptz,as_of_at timestamptz,resolved_at timestamptz,unique(vehicle_id,field_name));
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
-- Installed resolver fixture from pg_get_functiondef before the projection change.
-- Use the real ranking, conflict rules and no-op guard in the contract.
CREATE OR REPLACE FUNCTION public.detect_field_conflicts(p_vehicle_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_as_of timestamptz := statement_timestamp();
  -- Mechanical grammar is a disclosure guard, never an architecture decoder.
  v_engine_grammar text := $engine$^((replacement|rebuilt|refurbished|modified|supercharged|turbocharged|turbo|fuel[ -]injected|carbureted|numbers[ -]matching|matching[ -]numbers|dohc|sohc|ohv|ohc|flathead|big[ -]block|small[ -]block|hi[ -]po|high[ -]performance|a[ -]code)[ -]+)*([0-9]{1,4}([.][0-9]{1,3})?[ -]?(ci|cc|l|liters?|litres?|cubic[ -](inch|inches))([ -]+(hi[ -]po|high[ -]performance|coyote))?([ -]+(v[ -]?(2|4|6|8|10|12|16)|inline[ -]?(3|4|5|6|three|four|five|six)|flat[ -]?(2|4|6|two|four|six)|straight[ -]?(4|6|8|four|six|eight)|single[ -]cylinder|twin[ -]cylinder|v[ -]twin))?|(v[ -]?(2|4|6|8|10|12|16)|inline[ -]?(3|4|5|6|three|four|five|six)|flat[ -]?(2|4|6|two|four|six)|straight[ -]?(4|6|8|four|six|eight)|single[ -]cylinder|twin[ -]cylinder|v[ -]twin))([ -]+engine)?$$engine$;
  v_conflicts integer := 0;
  v_changing_fields text[] := ARRAY['mileage','reported_mileage','color','exterior_color',
    'interior_color','engine','engine_type','engine_size','fuel_type','transmission','drivetrain',
    'title_status','title_text','condition_rating','condition_class','body_style',
    'asking_price','currency','location_token','listing_status'];
  v_fields text[] := ARRAY['year','make','model','vin','mileage','reported_mileage',
    'color','exterior_color','interior_color','engine','engine_type','engine_size','fuel_type',
    'transmission','drivetrain','title_status','title_text','condition_rating',
    'condition_class','body_style','asking_price','currency','location_token','listing_status'];
BEGIN
  IF p_vehicle_id IS NULL THEN
    RAISE EXCEPTION 'detect_field_conflicts requires one vehicle' USING ERRCODE = '22023';
  END IF;
  -- Serialize a direct replay with this vehicle's scheduled replay. The metric
  -- drain already holds this parent lock; repeat acquisition is harmless.
  PERFORM 1 FROM public.vehicles WHERE id = p_vehicle_id FOR NO KEY UPDATE;
  IF NOT FOUND THEN RETURN 0; END IF;

  WITH obs AS MATERIALIZED (
    SELECT o.id, o.source_id, o.kind, o.confidence_score, o.observed_at, o.ingested_at,
           o.source_url, o.structured_data, s.id AS src_id, s.slug
    FROM public.vehicle_observations o
    LEFT JOIN public.observation_sources s ON s.id = o.source_id
    WHERE o.vehicle_id = p_vehicle_id
      AND o.kind IN ('listing','sale_result','specification')
      AND (o.kind = 'listing' OR (o.structured_data -> 'engine_size') IS NOT NULL)
      AND o.subject_type = 'vehicle' AND o.is_superseded IS NOT TRUE
      AND public.observation_is_public(o.kind, o.structured_data)
      AND jsonb_typeof(o.structured_data) = 'object'
      AND (o.observed_at + interval '0') <= v_as_of AND o.ingested_at <= v_as_of
  ), ranked AS (
    SELECT
      r.field_name, r.id, r.field_value, r.confidence_score, r.observed_at, r.ingested_at, r.slug,
      row_number() OVER w AS position,
      first_value(r.id) OVER w AS best_id,
      first_value(r.field_value) OVER w AS best_value,
      first_value(r.confidence_score) OVER w AS best_confidence,
      first_value(r.observed_at) OVER w AS best_observed_at
    FROM (
      SELECT o.id, o.confidence_score, o.observed_at, o.ingested_at,
             o.slug, kv.key AS field_name, kv.value #>> '{}' AS field_value
      FROM obs o
      CROSS JOIN LATERAL (
        SELECT key, value FROM jsonb_each(o.structured_data) WHERE o.kind = 'listing'
        UNION ALL
        SELECT 'engine_size', o.structured_data -> 'engine_size' WHERE o.kind <> 'listing'
      ) kv
      WHERE kv.key = ANY(v_fields)
        AND jsonb_typeof(kv.value) IN ('string','number','boolean')
        AND nullif(btrim(kv.value #>> '{}'), '') IS NOT NULL
        AND (kv.key <> 'engine_size' OR (jsonb_typeof(kv.value) = 'string'
          AND length(btrim(kv.value #>> '{}')) BETWEEN 1 AND 120
          AND btrim(kv.value #>> '{}') ~* v_engine_grammar
          AND o.src_id IS NOT NULL AND o.source_url ~ '^https?://[^[:space:]]+$'))
    ) r
    WINDOW w AS (PARTITION BY r.field_name
      ORDER BY CASE WHEN r.field_name = ANY(v_changing_fields) THEN r.observed_at END DESC NULLS LAST,
               r.confidence_score DESC NULLS LAST, r.observed_at DESC,
               r.ingested_at DESC, r.id)
  ), computed AS MATERIALIZED (
    SELECT r.field_name, r.best_id AS id, r.best_value AS field_value, r.best_confidence AS confidence_score,
      CASE WHEN r.field_name = ANY(v_changing_fields)
            AND count(*) FILTER (WHERE r.field_value <> r.best_value AND r.observed_at = r.best_observed_at) = 0
           THEN 'most_recent'
           WHEN count(*) FILTER (WHERE r.field_value <> r.best_value) = 0 THEN 'unanimous'
           ELSE 'unresolved' END AS resolution_method,
      count(*) FILTER (WHERE r.field_value = r.best_value)::integer AS supporting,
      count(*) FILTER (WHERE r.field_value <> r.best_value)::integer AS conflicting,
      count(*) FILTER (WHERE r.field_value <> r.best_value
        AND r.observed_at = r.best_observed_at)::integer AS latest_conflicting,
      jsonb_agg(jsonb_build_object('value',r.field_value,
        'confidence',r.confidence_score,'source',r.slug,
        'observed_at',r.observed_at,'ingested_at',r.ingested_at)
        ORDER BY r.position) AS all_values
    FROM ranked r
    GROUP BY r.field_name, r.best_id, r.best_value, r.best_confidence, r.best_observed_at
  ), upserted AS (
    INSERT INTO public.vehicle_field_consensus
      (vehicle_id,field_name,consensus_value,consensus_confidence,resolution_method,
       supporting_count,conflicting_count,all_values,source_observation_id,as_of_at)
    SELECT p_vehicle_id, field_name, field_value, confidence_score, resolution_method,
           supporting, conflicting, all_values, id, v_as_of
    FROM computed
    ON CONFLICT (vehicle_id, field_name) DO UPDATE SET
      consensus_value = EXCLUDED.consensus_value,
      consensus_confidence = EXCLUDED.consensus_confidence,
      resolution_method = EXCLUDED.resolution_method,
      supporting_count = EXCLUDED.supporting_count,
      conflicting_count = EXCLUDED.conflicting_count,
      all_values = EXCLUDED.all_values,
      source_observation_id = EXCLUDED.source_observation_id,
      as_of_at = EXCLUDED.as_of_at,
      updated_at = v_as_of
    WHERE vehicle_field_consensus.resolution_method <> 'manual'
      AND (
        vehicle_field_consensus.consensus_value IS DISTINCT FROM EXCLUDED.consensus_value
        OR vehicle_field_consensus.consensus_confidence IS DISTINCT FROM EXCLUDED.consensus_confidence
        OR vehicle_field_consensus.resolution_method IS DISTINCT FROM EXCLUDED.resolution_method
        OR vehicle_field_consensus.supporting_count IS DISTINCT FROM EXCLUDED.supporting_count
        OR vehicle_field_consensus.conflicting_count IS DISTINCT FROM EXCLUDED.conflicting_count
        OR vehicle_field_consensus.all_values IS DISTINCT FROM EXCLUDED.all_values
        OR vehicle_field_consensus.source_observation_id IS DISTINCT FROM EXCLUDED.source_observation_id
      )
  ), retired AS (
    -- Retire derived state whose last eligible testimony was superseded/relinked.
    -- Original testimony and manual decisions remain untouched.
    DELETE FROM public.vehicle_field_consensus c
    WHERE c.vehicle_id = p_vehicle_id AND c.resolution_method <> 'manual'
      AND c.field_name = ANY(v_fields)
      AND NOT EXISTS (SELECT 1 FROM computed k WHERE k.field_name = c.field_name)
  )
  SELECT coalesce(count(*) FILTER (WHERE
    (field_name = ANY(v_changing_fields) AND latest_conflicting > 0)
    OR (NOT (field_name = ANY(v_changing_fields)) AND conflicting > 0)
  ), 0)::integer INTO v_conflicts
  FROM computed;

  RETURN coalesce(v_conflicts, 0);
END;
$function$
;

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

-- Exercise the ranked resolver, including images which did not win.
do $$
declare
  v uuid; first_id uuid; agreeing_id uuid; dissenting_id uuid; img_a uuid; img_b uuid;
  a jsonb; b jsonb; n int;
begin
  insert into vehicles default values returning id into v;
  insert into vehicle_observations(vehicle_id,kind,structured_data,observed_at,confidence_score)
    values (v,'listing','{"color":"blue"}',now()-interval '1 day',0.9) returning id into first_id;
  perform public.detect_field_conflicts(v);
  insert into vehicle_images(vehicle_id) values (v) returning id into img_a;
  insert into vehicle_observations(vehicle_id,kind,structured_data,observed_at,confidence_score)
    values (v,'listing','{"color":"blue"}',now()-interval '2 days',0.5) returning id into agreeing_id;
  insert into observation_witnesses(image_id,observation_id) values (img_a,agreeing_id);
  perform public.detect_field_conflicts(v);
  a := image_decision_history(img_a);
  assert a#>>'{decisions,0,after_state,supporting}'='2';
  assert a#>>'{decisions,0,evidence,0,after,0}'='support';
  insert into vehicle_images(vehicle_id) values (v) returning id into img_b;
  insert into vehicle_observations(vehicle_id,kind,structured_data,observed_at,confidence_score)
    values (v,'listing','{"color":"red"}',now()-interval '3 days',0.6) returning id into dissenting_id;
  insert into observation_witnesses(image_id,observation_id) values (img_b,dissenting_id);
  perform public.detect_field_conflicts(v);
  b := image_decision_history(img_b);
  assert b#>>'{decisions,0,after_state,conflicting}'='1';
  assert b#>>'{decisions,0,evidence,0,after,0}'='conflict';
  assert b#>>'{decisions,0,after_state,value}'='blue';
  assert (select source_observation_id=first_id from vehicle_field_consensus where vehicle_id=v);
  select count(*) into n from vehicle_field_decision_history where vehicle_id=v;
  perform public.detect_field_conflicts(v);
  assert n=3 and n=(select count(*) from vehicle_field_decision_history where vehicle_id=v);
end $$;
insert into public.vehicle_field_evidence(vehicle_id,field_name,value_text,source_id,verified_by_user)
  select vehicle_id,'color','red',unnest(conflicting_observation_ids),true
  from public.vehicle_field_consensus where field_name='color';
do $$ begin
  assert not exists (
    select from public.observation_witnesses w join public.vehicle_observations o on o.id=w.observation_id
    cross join lateral jsonb_array_elements(public.image_decision_history(w.image_id)->'decisions') d
    where o.structured_data ? 'color' and d#>>'{after_state,conflicting}'='1'
      and d#>>'{decision_value,status}' is distinct from 'awaiting_review');
end $$;
