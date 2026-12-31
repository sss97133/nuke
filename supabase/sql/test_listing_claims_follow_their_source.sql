-- PG17 contract for 20261223100000_listing_claims_follow_their_source.sql. EMPTY disposable dm_refinement_* database only; made-up rows.
-- The merge, its undo, the claim guard and the result matcher are the live bodies (fixtures/listing_claim_follow_owners_20261222.sql).
--   1. a merge moves the source row and leaves the claim; the fold lands the claim on the survivor, value unchanged, old row superseded
--   2. the undo brings the source back; the fold lands the claim on the duplicate again and the survivor keeps none of it
--   3. merge again after an undo works (no collision on unique_observation); a second pass does nothing
--   4. unfinished queue rows move with their source; a private survivor holds, a refused claim stays and does not stop the others
--   5. fold_held_vin_pairs no longer holds a pair for these claims, still holds it for any other keyed row
--   6. the queue and the functions are closed to anon and authenticated
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL
 THEN RAISE EXCEPTION 'Requires empty disposable dm_refinement_* database'; END IF;
END $$;
SET TimeZone = 'UTC';
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
 IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label; END $$;

-- guardrail-allow(center-key-fk): vehicles: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): vehicle_images: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): vehicle_observations: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): retained_listing_property_work: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): auction_events: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): auction_comments: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): observation_discoveries: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): vehicle_events: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): timeline_events: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): bat_listings: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): comment_discoveries: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): description_discoveries: disposable stub in an empty test database, only the columns the merge and the fold touch
-- guardrail-allow(center-key-fk): vehicle_merge_proposals: disposable stub in an empty test database, only the columns the merge and the fold touch
-- platform stubs
CREATE SCHEMA auth; CREATE SCHEMA cron;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT 'service_role'::text $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT NULL::uuid $$;
CREATE FUNCTION public.is_admin_or_moderator() RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE FUNCTION public.user_can_edit_vehicle(uuid, uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS $$ INSERT INTO cron.job(jobname,schedule,command) VALUES ($1,$2,$3) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid=$1 RETURNING true $$;
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer,
 p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text,
 p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$ SELECT $$;

CREATE TYPE public.observation_kind AS ENUM ('listing','sale_result','comment','specification','condition','activity');
CREATE TYPE public.confidence_level AS ENUM ('low','medium','high','verified');
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, status text, merged_into_vehicle_id uuid, deleted_at timestamptz, user_id uuid, owner_id uuid,
 uploaded_by uuid, image_count integer, vin text, make text, listing_url text, is_public boolean DEFAULT true, listing_kind text);
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY, vehicle_id uuid, merged_from_vehicle_id uuid, image_url text, file_hash text,
 is_superseded boolean, is_duplicate boolean);
CREATE TABLE public.observation_sources(id uuid PRIMARY KEY, slug text, base_trust_score numeric);
CREATE TABLE public.observation_properties(id uuid PRIMARY KEY, property_key text, namespace text, applies_to_kinds public.observation_kind[], deprecated_at timestamptz);
CREATE TABLE public.vehicle_observations(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), merged_from_vehicle_id uuid, observed_at timestamptz,
 ingested_at timestamptz DEFAULT now(), source_id uuid, source_url text, source_identifier text, kind public.observation_kind,
 content_text text, content_hash text, structured_data jsonb DEFAULT '{}', confidence public.confidence_level, confidence_score numeric,
 is_superseded boolean DEFAULT false, superseded_by uuid REFERENCES public.vehicle_observations(id), superseded_at timestamptz, lineage_chain uuid[],
 agent_tier text, agent_model text, agent_cost_cents numeric, extraction_method text, raw_source_ref text, property_id uuid,
 subject_type text DEFAULT 'vehicle', subject_id uuid, submitted_by_user_id uuid, source_vin text, source_vin_taxonomy_revision_id bigint,
 source_snapshot_id uuid, source_comment_id uuid, source_vehicle_event_id uuid, auction_event_id uuid,
 source_observation_id uuid REFERENCES public.vehicle_observations(id), component_subject_id uuid, observed_at_basis text, extraction_metadata jsonb,
 CONSTRAINT unique_observation UNIQUE (source_id, source_identifier, kind, content_hash));
CREATE TABLE public.retained_listing_property_work(source_observation_id uuid REFERENCES public.vehicle_observations(id),
 property_id uuid REFERENCES public.observation_properties(id), vehicle_id uuid NOT NULL, status text NOT NULL DEFAULT 'pending',
 observation_id uuid REFERENCES public.vehicle_observations(id), completed_at timestamptz, PRIMARY KEY (source_observation_id, property_id),
 CHECK ((status = 'done') = (observation_id IS NOT NULL AND completed_at IS NOT NULL)));

-- tables the merge and its carry step touch
CREATE TABLE public.auction_events(id uuid PRIMARY KEY, vehicle_id uuid, merged_from_vehicle_id uuid, source_url text);
CREATE TABLE public.auction_comments(id uuid PRIMARY KEY, vehicle_id uuid, merged_from_vehicle_id uuid, content_hash text);
CREATE TABLE public.observation_discoveries(id uuid PRIMARY KEY, vehicle_id uuid, merged_from_vehicle_id uuid);
CREATE TABLE public.vehicle_events(id uuid PRIMARY KEY, vehicle_id uuid, merged_from_vehicle_id uuid, source_platform text, source_listing_id text, source_url text);
CREATE TABLE public.timeline_events(id uuid PRIMARY KEY, vehicle_id uuid, merged_from_vehicle_id uuid, user_id uuid, event_type text, event_date date);
CREATE TABLE public.bat_listings(id uuid PRIMARY KEY, vehicle_id uuid, bat_listing_url text);
CREATE TABLE public.comment_discoveries(id uuid PRIMARY KEY, vehicle_id uuid);
CREATE TABLE public.description_discoveries(id uuid PRIMARY KEY, vehicle_id uuid);
CREATE TABLE public.vehicle_merge_proposals(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), primary_vehicle_id uuid NOT NULL, duplicate_vehicle_id uuid NOT NULL,
 match_type text, confidence_score integer, status text, detected_by text, detected_at timestamptz, reviewed_by uuid, merged_at timestamptz,
 merge_journal jsonb, pre_merge_dup_status text, unmerged_at timestamptz, unmerged_by uuid, UNIQUE (primary_vehicle_id, duplicate_vehicle_id));
CREATE TABLE public.merge_deleted_rows(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), proposal_id uuid, source_table text, row_id uuid, row_data jsonb,
 deleted_at timestamptz DEFAULT now(), restored_at timestamptz);
CREATE TABLE public.merge_proposals(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_a_id uuid, vehicle_b_id uuid, status text, evidence jsonb,
 ai_decision text, ai_verified boolean, ai_confidence numeric, ai_reasoning text, reviewed_by text, detection_source text, executed_at timestamptz);
DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['work_sessions','receipts','deal_jackets','journal_entries','qb_transactions','work_orders','vehicle_user_permissions',
  'vehicle_contributors','user_vehicle_links','vehicle_user_relationships','organization_vehicles','image_sets','vehicle_resolver_aliases',
  'vehicle_listings','vehicle_builder_attribution','vehicle_field_sources','payment_events'] LOOP
  EXECUTE format('CREATE TABLE public.%I(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, user_id uuid, role text, is_active boolean, status text, scope_type text, scope_id %s)',
   t, CASE WHEN t = 'payment_events' THEN 'uuid' ELSE 'text' END);
 END LOOP; END $$;

-- matchers of the claim shapes this test has no rows for: they never say yes
DO $$ DECLARE f text; BEGIN
 FOREACH f IN ARRAY ARRAY['retained_craigslist_odometer_matches','retained_craigslist_year_matches','retained_description_identity_matches',
  'retained_description_property_matches','retained_description_year_matches','retained_listing_identity_matches','retained_reported_work_matches'] LOOP
  EXECUTE format('CREATE FUNCTION public.%I(p public.vehicle_observations, n public.vehicle_observations) RETURNS boolean LANGUAGE sql STABLE AS $f$ SELECT false $f$', f);
 END LOOP; END $$;
CREATE FUNCTION public.retained_listing_profile_source(text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;

\ir fixtures/listing_claim_follow_owners_20261222.sql
CREATE TRIGGER trg_retained_listing_property_source_insert BEFORE INSERT ON public.vehicle_observations FOR EACH ROW
 WHEN (NEW.source_observation_id IS NOT NULL OR NEW.extraction_method = ANY (ARRAY['retained_listing_property_projection_v1','retained_listing_reported_work_v1']))
 EXECUTE FUNCTION public.validate_retained_listing_property_source();
CREATE TRIGGER trg_retained_listing_property_source_update BEFORE UPDATE ON public.vehicle_observations FOR EACH ROW
 WHEN (OLD.source_observation_id IS NOT NULL OR NEW.source_observation_id IS NOT NULL)
 EXECUTE FUNCTION public.validate_retained_listing_property_source();

-- the live fold_held_vin_pairs, so the migration's guard runs against what production holds
CREATE FUNCTION public.held_vin_verdict(uuid, uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{"class":"same_car"}'::jsonb $$;
CREATE FUNCTION public.propose_vehicle_merge(p_primary uuid, p_duplicate uuid, p_match_type text, p_confidence integer, p_reasoning jsonb,
 p_summary text DEFAULT NULL, p_recommendation_reason text DEFAULT NULL, p_requires_approval_from uuid DEFAULT NULL) RETURNS uuid LANGUAGE sql AS $$
 INSERT INTO public.vehicle_merge_proposals(primary_vehicle_id,duplicate_vehicle_id,match_type,confidence_score,status)
 VALUES (p_primary,p_duplicate,p_match_type,p_confidence,'proposed') RETURNING id $$;
\ir fixtures/fold_held_vin_pairs_20261222.sql

CREATE FUNCTION pg_temp.v(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
INSERT INTO vehicles(id,status) SELECT pg_temp.v(n),'active' FROM generate_series(1,30) n;
INSERT INTO observation_sources VALUES (pg_temp.v(900),'bat',0.9);
INSERT INTO observation_properties VALUES (pg_temp.v(901),'exterior_color','core','{specification}',NULL),(pg_temp.v(902),'interior_color','core','{specification}',NULL);

-- a source listing on a vehicle, and its two claims as the projection writes them, with their done queue rows
CREATE FUNCTION pg_temp.listing(p_vehicle int, p_n int) RETURNS void LANGUAGE plpgsql AS $$
DECLARE k text; src uuid := pg_temp.v(1000 + p_n); f text; mode text; claim uuid; p public.vehicle_observations%ROWTYPE;
BEGIN
 INSERT INTO vehicle_observations(id,vehicle_id,observed_at,ingested_at,source_id,source_url,source_identifier,kind,content_hash,structured_data,confidence_score,extraction_method)
 VALUES (src,pg_temp.v(p_vehicle),'2026-03-01Z','2026-03-02Z',pg_temp.v(900),'https://bringatrailer.com/listing/made-up-'||p_n||'/','made-up-'||p_n,'listing','h'||p_n,
  jsonb_build_object('color','Made-up Green','interior_color','Made-up Tan'),0.9,'html_match') RETURNING * INTO p;
 FOREACH k IN ARRAY ARRAY['exterior_color','interior_color'] LOOP
  f := CASE k WHEN 'exterior_color' THEN 'color' ELSE k END; mode := 'retained_listing_'||k||'_v1'; claim := gen_random_uuid();
  INSERT INTO vehicle_observations(id,vehicle_id,observed_at,source_id,source_url,source_identifier,kind,content_hash,structured_data,confidence_score,
   extraction_method,raw_source_ref,property_id,source_observation_id,agent_cost_cents)
  VALUES (claim,p.vehicle_id,p.ingested_at,p.source_id,p.source_url,mode||':'||src,'specification','c'||p_n||k,
   jsonb_build_object(k,p.structured_data->f,'source_observation_id',src,'claim_role','listing_claim','observed_at_basis','source_testimony_recorded_at',
    'source_field',f,'property_key',k,'projection_version',mode,'analysis_kind','retained_listing_property_projection','source_recorded_at',p.ingested_at,
    'source_observed_at',p.observed_at,'source_confidence_score',p.confidence_score,'source_extraction_method',p.extraction_method,'factory_configuration_status','unknown','current_configuration_status','unknown','independent_source',false),
   0.6,'retained_listing_property_projection_v1','vehicle_observations:'||src,(SELECT id FROM observation_properties WHERE property_key=k),src,0);
  INSERT INTO retained_listing_property_work VALUES (src,(SELECT id FROM observation_properties WHERE property_key=k),p.vehicle_id,'done',claim,now());
 END LOOP;
END $$;
CREATE FUNCTION pg_temp.claims(p_vehicle int) RETURNS bigint LANGUAGE sql AS $$
 SELECT count(*) FROM vehicle_observations o WHERE o.vehicle_id=pg_temp.v(p_vehicle) AND o.extraction_method='retained_listing_property_projection_v1' AND NOT o.is_superseded $$;
CREATE FUNCTION pg_temp.matched(p_vehicle int) RETURNS bigint LANGUAGE sql AS $$   -- done queue rows whose result the live matcher accepts
 SELECT count(*) FROM retained_listing_property_work w WHERE w.vehicle_id=pg_temp.v(p_vehicle) AND w.status='done'
  AND retained_listing_property_result_matches(w.source_observation_id,w.property_id,w.observation_id) $$;
CREATE FUNCTION pg_temp.mergepair(p int, d int) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN
 INSERT INTO vehicle_merge_proposals(primary_vehicle_id,duplicate_vehicle_id,match_type,status) VALUES (pg_temp.v(p),pg_temp.v(d),'vin_exact','approved')
  ON CONFLICT (primary_vehicle_id,duplicate_vehicle_id) DO UPDATE SET status='approved';
 r := merge_into_primary(pg_temp.v(p),pg_temp.v(d));
 IF (SELECT merged_into_vehicle_id FROM vehicles WHERE id=pg_temp.v(d)) IS DISTINCT FROM pg_temp.v(p) THEN RAISE EXCEPTION 'merge did not happen: %', r; END IF;
 RETURN r; END $$;

-- one pair merged before the trigger existed: the backfill must queue it
SELECT pg_temp.listing(2,1); SELECT pg_temp.mergepair(1,2);
SELECT pg_temp.ok('before: the merge moves the source and strands both claims on the duplicate',
 (SELECT vehicle_id FROM vehicle_observations WHERE id=pg_temp.v(1001))=pg_temp.v(1) AND pg_temp.claims(1)=0 AND pg_temp.claims(2)=2 AND pg_temp.matched(2)=0);

\ir ../migrations/20261223100000_listing_claims_follow_their_source.sql
RESET statement_timeout; RESET lock_timeout;
SELECT pg_temp.ok('the backfill queued the earlier merge, the job is scheduled once', (SELECT backfill AND done_at IS NULL FROM retained_listing_follow_queue WHERE vehicle_id=pg_temp.v(2))
 AND (SELECT count(*) FROM retained_listing_follow_queue)=1 AND (SELECT count(*) FROM cron.job)=1);

-- 1. forward
CREATE TEMP TABLE t AS SELECT retained_listing_follow_tick() r;
SELECT pg_temp.ok('the tick moved both claims to the survivor', (SELECT (r->>'moved')::int=2 AND (r->>'refused')::int=0 AND (r->>'errors')::int=0 FROM t) AND pg_temp.claims(1)=2 AND pg_temp.claims(2)=0);
SELECT pg_temp.ok('the queue rows point at the new claims and the live matcher accepts them', pg_temp.matched(1)=2);
SELECT pg_temp.ok('values, clocks and source are unchanged; the old row is superseded by the new one', (SELECT count(*)=2 AND bool_and(
   n.structured_data=o.structured_data AND n.observed_at=o.observed_at AND n.source_identifier=o.source_identifier AND n.source_url=o.source_url
   AND n.confidence_score=o.confidence_score AND n.merged_from_vehicle_id IS NULL AND o.superseded_at IS NOT NULL)
  FROM vehicle_observations o JOIN vehicle_observations n ON n.id=o.superseded_by WHERE o.vehicle_id=pg_temp.v(2) AND n.vehicle_id=pg_temp.v(1)));
SELECT pg_temp.ok('a second pass does nothing', (follow_retained_listing_source(pg_temp.v(2))->>'moved')::int=0 AND (follow_retained_listing_source(pg_temp.v(1))->>'moved')::int=0
 AND (retained_listing_follow_tick()->>'vehicles')::int=0);

-- 2. undo, with claims of the survivor's own beside them
SELECT pg_temp.listing(1,2);
SELECT unmerge_vehicle((SELECT id FROM vehicle_merge_proposals WHERE duplicate_vehicle_id=pg_temp.v(2)),'contract test');
SELECT pg_temp.ok('the undo queues the earlier survivor', (SELECT done_at IS NULL AND NOT backfill FROM retained_listing_follow_queue WHERE vehicle_id=pg_temp.v(1)));
SELECT pg_temp.ok('the undo itself brought the source back', (SELECT vehicle_id FROM vehicle_observations WHERE id=pg_temp.v(1001))=pg_temp.v(2));
SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('the duplicate has its two claims again, the survivor only its own two', pg_temp.claims(2)=2 AND pg_temp.matched(2)=2 AND pg_temp.claims(1)=2 AND pg_temp.matched(1)=2
 AND NOT EXISTS (SELECT 1 FROM vehicle_observations o JOIN vehicle_observations p ON p.id=o.source_observation_id WHERE NOT o.is_superseded AND o.vehicle_id<>p.vehicle_id));

-- 3. and merged once more
SELECT pg_temp.mergepair(1,2); SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('merge after undo: no key collision, all four claims on the survivor', pg_temp.claims(1)=4 AND pg_temp.matched(1)=4 AND pg_temp.claims(2)=0);

-- 3b. and undone once more: the merge journal names a row the fold has since re-pointed; the end state is the same as after the first undo
SELECT unmerge_vehicle((SELECT id FROM vehicle_merge_proposals WHERE duplicate_vehicle_id=pg_temp.v(2)),'contract test'); SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('undo after a second merge: each vehicle has its own two claims', pg_temp.claims(2)=2 AND pg_temp.matched(2)=2 AND pg_temp.claims(1)=2 AND pg_temp.matched(1)=2
 AND NOT EXISTS (SELECT 1 FROM vehicle_observations o JOIN vehicle_observations p ON p.id=o.source_observation_id WHERE NOT o.is_superseded AND o.vehicle_id<>p.vehicle_id));

-- 3c. a deadline already past still tries one claim, says there is more, and the next pass finishes
SELECT pg_temp.listing(20,30); SELECT pg_temp.mergepair(19,20);
SELECT pg_temp.ok('past its deadline a vehicle moves one claim and comes back', (SELECT (r->>'moved')::int=1 AND (r->>'more')::boolean FROM follow_retained_listing_source(pg_temp.v(20),40,clock_timestamp()-interval '1 second') r));
SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('and the rest lands on the next pass', pg_temp.claims(19)=2 AND pg_temp.matched(19)=2);

-- 4a. work not finished yet moves with its source
SELECT pg_temp.listing(4,3);
UPDATE retained_listing_property_work SET status='pending', observation_id=NULL, completed_at=NULL WHERE source_observation_id=pg_temp.v(1003) AND property_id=pg_temp.v(902);
SELECT pg_temp.mergepair(3,4); SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('the pending queue row names the survivor', (SELECT vehicle_id=pg_temp.v(3) AND status='pending' FROM retained_listing_property_work WHERE source_observation_id=pg_temp.v(1003) AND property_id=pg_temp.v(902)));
SELECT unmerge_vehicle((SELECT id FROM vehicle_merge_proposals WHERE duplicate_vehicle_id=pg_temp.v(4)),'contract test'); SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('and the duplicate again after the undo', (SELECT vehicle_id=pg_temp.v(4) FROM retained_listing_property_work WHERE source_observation_id=pg_temp.v(1003) AND property_id=pg_temp.v(902)));
-- 4b. a private survivor
UPDATE vehicles SET is_public=false WHERE id=pg_temp.v(5); SELECT pg_temp.listing(6,4); SELECT pg_temp.mergepair(5,6); SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('a private survivor holds the claims where they are, counted', pg_temp.claims(6)=2 AND pg_temp.claims(5)=0 AND (SELECT held=2 AND done_at IS NOT NULL FROM retained_listing_follow_queue WHERE vehicle_id=pg_temp.v(6)));
-- 4c. one claim whose source no longer says the value
SELECT pg_temp.listing(8,5); UPDATE vehicle_observations SET structured_data=structured_data||'{"color":"Made-up Blue"}' WHERE id=pg_temp.v(1005);
SELECT pg_temp.mergepair(7,8); SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('a refused claim stays and is counted, the other one lands', pg_temp.claims(8)=1 AND pg_temp.claims(7)=1 AND (SELECT moved=1 AND refused=1 FROM retained_listing_follow_queue WHERE vehicle_id=pg_temp.v(8)));
-- 4d. a superseded source: nothing current to follow
SELECT pg_temp.listing(10,6); UPDATE vehicle_observations SET is_superseded=true WHERE id=pg_temp.v(1006); SELECT pg_temp.mergepair(9,10); SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('a claim whose source is superseded is left alone', pg_temp.claims(9)=0);
-- 4e. more claims than one pass takes
SELECT pg_temp.listing(12,n) FROM generate_series(100,124) n; SELECT pg_temp.mergepair(11,12);
SELECT pg_temp.ok('a large vehicle comes back on the next tick', (retained_listing_follow_tick()->>'moved')::int=40 AND (SELECT done_at IS NULL FROM retained_listing_follow_queue WHERE vehicle_id=pg_temp.v(12)));
SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('and finishes there', pg_temp.claims(11)=50 AND pg_temp.matched(11)=50 AND (SELECT done_at IS NOT NULL AND moved=50 FROM retained_listing_follow_queue WHERE vehicle_id=pg_temp.v(12)));

-- 5. held-VIN pairs: 13<-14 listing claims only; 15<-16 also a row keyed another way; 17<-18 claims, private holder
SELECT pg_temp.listing(14,7), pg_temp.listing(16,8), pg_temp.listing(18,9);
INSERT INTO vehicle_observations(vehicle_id,kind,content_hash,source_vin) VALUES (pg_temp.v(16),'comment','keyed','made-up');
UPDATE vehicles SET is_public=false WHERE id=pg_temp.v(17);
INSERT INTO merge_proposals(id,vehicle_a_id,vehicle_b_id,status,ai_decision,ai_verified,ai_confidence,detection_source)
 SELECT pg_temp.v(800+n),pg_temp.v(n),pg_temp.v(n+1),'approved','MERGE',true,0.95,'held_vin_v1' FROM unnest(ARRAY[13,15,17]) n;
CREATE TEMP TABLE h AS SELECT fold_held_vin_pairs(true,10) r;
SELECT pg_temp.ok('only the pair whose keyed rows all follow is merged', (SELECT count(*)=1 AND bool_and(merged_into_vehicle_id=pg_temp.v(13)) FROM vehicles WHERE id IN (pg_temp.v(14),pg_temp.v(16),pg_temp.v(18)) AND merged_into_vehicle_id IS NOT NULL)
 AND (SELECT r::text LIKE '%holds derived claims%' FROM h));
SELECT retained_listing_follow_tick();
SELECT pg_temp.ok('and its claims land on the holder', pg_temp.claims(13)=2 AND pg_temp.matched(13)=2);

-- 6. grants
SELECT pg_temp.ok('closed to anon and authenticated', NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon','authenticated']) r WHERE
 has_table_privilege(r,'public.retained_listing_follow_queue','SELECT,INSERT,UPDATE,DELETE')
 OR has_function_privilege(r,'public.follow_retained_listing_source(uuid,integer,timestamptz)','EXECUTE') OR has_function_privilege(r,'public.retained_listing_follow_tick(integer)','EXECUTE')
 OR has_function_privilege(r,'public.fold_held_vin_pairs(boolean,integer,uuid)','EXECUTE')));
SELECT pg_temp.ok('every superseded claim names a successor with the same value', NOT EXISTS (SELECT 1 FROM vehicle_observations o LEFT JOIN vehicle_observations n ON n.id=o.superseded_by
 WHERE o.extraction_method='retained_listing_property_projection_v1' AND o.is_superseded AND n.structured_data IS DISTINCT FROM o.structured_data));

-- 7. the tick waits out a burst, pauses under lasting load, and never starves a new merge (20261223160000)
\ir ../migrations/20261223160000_follow_tick_waits_out_the_burst.sql
SELECT pg_temp.ok('a quiet database is not busy', NOT retained_listing_follow_busy());
CREATE TEMP TABLE burst AS SELECT clock_timestamp() + interval '700 ms' AS until;
CREATE OR REPLACE FUNCTION public.retained_listing_follow_busy() RETURNS boolean LANGUAGE sql VOLATILE AS 'SELECT clock_timestamp() < (SELECT until FROM pg_temp.burst)';
UPDATE retained_listing_follow_queue SET done_at=NULL, queued_at=now() WHERE vehicle_id=pg_temp.v(2);
UPDATE burst SET until=clock_timestamp()+interval '700 ms';
SELECT pg_temp.ok('a short burst is waited out', (SELECT NOT r ? 'paused' AND (r->>'vehicles')::int>=1 AND NOT (r->>'overdue')::boolean FROM (SELECT retained_listing_follow_tick() r) x));
UPDATE retained_listing_follow_queue SET done_at=NULL, queued_at=now(), backfill=false WHERE vehicle_id=pg_temp.v(2);
UPDATE burst SET until='infinity';
SELECT pg_temp.ok('lasting load pauses the run', retained_listing_follow_tick()->>'paused'='load');
SELECT pg_temp.ok('and leaves the row waiting', (SELECT done_at IS NULL FROM retained_listing_follow_queue WHERE vehicle_id=pg_temp.v(2)));
UPDATE retained_listing_follow_queue SET queued_at=now()-interval '2 hours', backfill=true WHERE vehicle_id=pg_temp.v(2);
SELECT pg_temp.ok('an old backfill row still yields to load', retained_listing_follow_tick()->>'paused'='load');
UPDATE retained_listing_follow_queue SET backfill=false WHERE vehicle_id=pg_temp.v(2);
SELECT pg_temp.ok('a new merge an hour old is served under load', (SELECT (r->>'overdue')::boolean AND (r->>'vehicles')::int>=1 AND (r->>'ms')::numeric<1500 FROM (SELECT retained_listing_follow_tick() r) x));
SELECT pg_temp.ok('and it leaves the queue', (SELECT done_at IS NOT NULL FROM retained_listing_follow_queue WHERE vehicle_id=pg_temp.v(2)));
SELECT pg_temp.ok('the busy check is closed to anon and authenticated', NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon','authenticated']) r
 WHERE has_function_privilege(r,'public.retained_listing_follow_busy()','EXECUTE') OR has_function_privilege(r,'public.retained_listing_follow_tick(integer)','EXECUTE')));
