-- Disposable PG17: 20261231085500_comment_ownership_claims files who says they had the car, on the car, and keeps it there.
-- Chains the reader's test (the contract of October, its key and the reader), puts the live comment gate in front of the
-- observations, and stand-ins with live lines for the two ways cars are merged and the one that undoes it. Every sentence below is
-- made up; nobody is quoted.
-- Checked: refused before the key is live; a second run of the file changes nothing; a claim lands with its speaker, its lot and its
-- exact words; the same comments again write nothing; a claim that cannot land waits, says for what, and lands when that is there; a
-- reading that changed supersedes, one that is gone withdraws, one that comes back stands again, one a person took back does not; a
-- claim follows its comment through both merges and the undo; a merge that commits in the middle of a run is not lost; the walk reads
-- each comment once, ties included, then what landed since; it steps aside while auctions close; its check; who may run it; the undo.
-- And 20261231121500: each comment is read once, by the job that reads them all for phone numbers, and asked there; the walk reads what it is handed; a changed rule
-- makes the claims it stands under due again; two rules stop reading what is not about having had the car.
-- And 20261231204500: four rules look at what stands before the claim, for another car or somebody else's words.
\set ON_ERROR_STOP on
\ir test_comment_ownership_reader.sql
CREATE EXTENSION IF NOT EXISTS dblink;
TRUNCATE public.vehicle_observations, public.auction_comments CASCADE;

-- the live columns, keys, gate and tables this migration reads or writes, on top of what that test left
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS deleted_at timestamptz;
ALTER TABLE public.auction_events ADD COLUMN IF NOT EXISTS merged_from_vehicle_id uuid REFERENCES public.vehicles(id);
ALTER TABLE public.auction_comments ADD COLUMN IF NOT EXISTS source_url text, ADD COLUMN IF NOT EXISTS created_at timestamptz DEFAULT now(),
  ADD COLUMN IF NOT EXISTS merged_from_vehicle_id uuid REFERENCES public.vehicles(id);
CREATE INDEX idx_auction_comments_created_at ON public.auction_comments (created_at DESC);
ALTER TABLE public.vehicle_observations ADD COLUMN IF NOT EXISTS analysis_deferred boolean NOT NULL DEFAULT false, ADD COLUMN IF NOT EXISTS observed_at_basis text
    CHECK (observed_at_basis IS NULL OR observed_at_basis = ANY (ARRAY['event_time', 'source_capture_time', 'source_publication_time', 'source_analysis_time'])),
  ADD CONSTRAINT unique_observation UNIQUE (source_id, source_identifier, kind, content_hash);
INSERT INTO public.observation_sources (slug, display_name, category, tier, base_trust_score, supported_observations) VALUES
  ('bat', 'Bring a Trailer', 'auction', 1, 0.90, ARRAY['listing', 'comment']::public.observation_kind[]),
  ('cars-and-bids', 'Cars & Bids', 'auction', 1, 0.85, ARRAY['listing', 'comment']::public.observation_kind[]) ON CONFLICT (slug) DO NOTHING;
-- the comment branch of validate_comment_observation_source() and its two triggers as live on 2026-12-30
CREATE FUNCTION public.validate_comment_observation_source() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' SET "TimeZone" TO 'UTC' AS $function$
DECLARE
  c public.auction_comments%ROWTYPE;
BEGIN
  IF NEW.source_comment_id IS NULL THEN
    IF TG_OP = 'UPDATE' AND OLD.source_comment_id IS NOT NULL THEN
      RAISE EXCEPTION 'a sourced comment claim cannot lose its source link' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;
  SELECT * INTO c FROM public.auction_comments WHERE id = NEW.source_comment_id FOR SHARE;
  IF NOT FOUND OR c.vehicle_id IS NULL OR NEW.vehicle_id IS DISTINCT FROM c.vehicle_id
    OR c.posted_at IS NULL OR c.bid_amount IS NOT NULL OR c.comment_type = 'bid'
    OR nullif(btrim(c.comment_text), '') IS NULL
    OR NOT EXISTS (SELECT 1 FROM public.auction_events ae WHERE ae.id = c.auction_event_id AND ae.vehicle_id = c.vehicle_id)
    OR NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = c.vehicle_id AND v.is_public IS TRUE) THEN
    RAISE EXCEPTION 'invalid public comment source relation' USING ERRCODE = '23514';
  END IF;
  IF NEW.kind::text IS DISTINCT FROM 'comment' OR NEW.observed_at IS DISTINCT FROM c.posted_at
    OR NEW.confidence_score IS NULL OR NEW.confidence_score < 0 OR NEW.confidence_score > 0.6
    OR NEW.structured_data->'is_inferred' IS DISTINCT FROM 'true'::jsonb
    OR nullif(btrim(NEW.content_text), '') IS NULL OR strpos(c.comment_text, NEW.content_text) = 0 THEN
    RAISE EXCEPTION 'comment claim must retain exact source quote, event clock and inferred qualification' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$function$;
CREATE TRIGGER trg_validate_comment_observation_source_insert BEFORE INSERT ON public.vehicle_observations FOR EACH ROW WHEN (NEW.source_comment_id IS NOT NULL)
  EXECUTE FUNCTION public.validate_comment_observation_source();
CREATE TRIGGER trg_validate_comment_observation_source_update
  BEFORE UPDATE OF source_comment_id, vehicle_id, kind, content_text, observed_at, confidence_score, structured_data, source_id, source_identifier, source_url, content_hash, extraction_method,
    ingested_at, id, subject_type, subject_id, is_superseded, superseded_by ON public.vehicle_observations FOR EACH ROW WHEN (OLD.source_comment_id IS NOT NULL OR NEW.source_comment_id IS NOT NULL)
  EXECUTE FUNCTION public.validate_comment_observation_source();
CREATE TABLE public.listing_observations (id bigserial PRIMARY KEY, auction_event_id uuid REFERENCES public.auction_events(id), read_id bigint, type_key text NOT NULL, value_text text NOT NULL,
  extractor text NOT NULL DEFAULT 'rules', value_from date, value_to date);
CREATE TABLE public.job_assay_readings (jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms integer, attempted_at timestamptz, attempt_error text, refresh_every interval NOT NULL,
  fresh_for interval NOT NULL, run_started_at timestamptz, CHECK (refresh_every > '00:00:00'::interval AND fresh_for > refresh_every), CHECK ((assayed_at IS NULL) = (elapsed_ms IS NULL) AND elapsed_ms >= 0));
CREATE TABLE public.done_checks (key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0), said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30),
  added_at timestamptz NOT NULL DEFAULT now(), closed_at timestamptz, closed_reason text CHECK (length(btrim(closed_reason)) >= 20), CHECK ((closed_at IS NULL) = (closed_reason IS NULL)));
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid serial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES ($1, $2, $3) ON CONFLICT (jobname) DO UPDATE SET schedule = $2, command = $3 RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = $1 RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, owner text, purpose text, max_runtime_ms integer, max_runs_per_hour integer, max_daily_db_share numeric, budget_basis text, defined_in text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval,
  p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL) RETURNS public.job_registry
LANGUAGE sql AS $$ INSERT INTO public.job_registry VALUES (p_jobname, p_owner, p_purpose, p_max_runtime_ms, p_max_runs_per_hour, p_max_daily_db_share, p_budget_basis, p_defined_in) RETURNING * $$;
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('auction_close_yield', '{"jobs": ["vehicle-parse-repair"], "runs_on": ["bat-live"], "minutes_after_end": 15}');
CREATE TABLE public.closing_now (x integer);
CREATE FUNCTION public.auction_close_yield(p_job text) RETURNS boolean LANGUAGE plpgsql STABLE AS $$ BEGIN
  IF NOT (SELECT config_value -> 'jobs' FROM public.platform_config WHERE config_key = 'auction_close_yield') ? p_job THEN RAISE EXCEPTION '% is on neither list', p_job; END IF;
  RETURN EXISTS (SELECT 1 FROM public.closing_now);
END $$;

-- How cars are merged, live: events and comments move with a stamp; one function leaves the claims behind, the other relinks them after the
-- comments. The undo moves observations first; its first lines are the live ones, word for word.
CREATE TABLE public.vehicle_merge_proposals (id uuid PRIMARY KEY, primary_vehicle_id uuid REFERENCES public.vehicles(id), duplicate_vehicle_id uuid REFERENCES public.vehicles(id), status text DEFAULT 'merged');
CREATE FUNCTION pg_temp.merge_cars(p_dup uuid, p_primary uuid, p_relinks boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  UPDATE public.auction_events SET vehicle_id = p_primary, merged_from_vehicle_id = p_dup WHERE vehicle_id = p_dup;
  UPDATE public.auction_comments SET vehicle_id = p_primary, merged_from_vehicle_id = p_dup WHERE vehicle_id = p_dup;
  IF p_relinks THEN UPDATE public.vehicle_observations SET vehicle_id = p_primary, merged_from_vehicle_id = p_dup WHERE vehicle_id = p_dup AND is_superseded = false; END IF;
  UPDATE public.vehicles SET is_public = false WHERE id = p_dup;
END $$;
CREATE FUNCTION public.unmerge_vehicle(p_proposal_id uuid, p_reason text DEFAULT NULL::text) RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE
  v_primary_id UUID; v_dup_id UUID; v_observations_returned INT := 0; v_events_returned INT := 0; v_comments_returned INT := 0;
BEGIN
  SELECT primary_vehicle_id, duplicate_vehicle_id INTO v_primary_id, v_dup_id FROM vehicle_merge_proposals WHERE id = p_proposal_id AND status = 'merged';

  UPDATE vehicle_observations SET vehicle_id = v_dup_id, merged_from_vehicle_id = NULL WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_observations_returned = ROW_COUNT;

  UPDATE auction_events SET vehicle_id = v_dup_id, merged_from_vehicle_id = NULL WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_events_returned = ROW_COUNT;

  UPDATE auction_comments SET vehicle_id = v_dup_id, merged_from_vehicle_id = NULL WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_comments_returned = ROW_COUNT;
  UPDATE vehicle_merge_proposals SET status = 'unmerged' WHERE id = p_proposal_id;
  RETURN jsonb_build_object('observations', v_observations_returned, 'events', v_events_returned, 'comments', v_comments_returned);
END
$function$;

-- cars 1 to 9, a lot each, three people; what is said, a minute apart
CREATE FUNCTION pg_temp.u(kind integer, n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-0000-' || lpad(kind::text, 4, '0') || '-' || lpad(n::text, 12, '0'))::uuid $$;
INSERT INTO public.vehicles (id, year, make, model, is_public) SELECT pg_temp.u(21, n), 1972, 'Datsun', '240Z', true FROM generate_series(1, 9) n;
INSERT INTO public.external_identities (id, platform, handle) VALUES (pg_temp.u(24, 1), 'bat', 'once_had_it'), (pg_temp.u(24, 2), 'bat', 'sells_it'), (pg_temp.u(24, 3), 'cars_and_bids', 'once_had_it');
INSERT INTO public.auction_events (id, vehicle_id, source, outcome, seller_external_identity_id) SELECT pg_temp.u(23, n), pg_temp.u(21, n), 'bat', 'sold', pg_temp.u(24, 2) FROM generate_series(1, 9) n;
CREATE FUNCTION pg_temp.say(n integer, car integer, who integer, t text, minute integer DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.auction_comments (id, auction_event_id, vehicle_id, platform, is_seller, posted_at, created_at, comment_text, external_identity_id, source_url)
  VALUES (pg_temp.u(25, n), pg_temp.u(23, car), pg_temp.u(21, car), CASE who WHEN 3 THEN 'cars_and_bids' ELSE 'bat' END, who = 2, '2024-06-10 15:00+00', '2024-07-01 00:00+00'::timestamptz + make_interval(mins => coalesce(minute, n)),
    t, pg_temp.u(24, who), 'https://example.test/lot/' || car) $$;
-- what stands: car, relation, the days the start and the end can lie between
CREATE FUNCTION pg_temp.stands(p_n integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', right(o.vehicle_id::text, 1), o.structured_data ->> 'ownership_relation', (o.structured_data ->> 'window_start_earliest') || '..' || (o.structured_data ->> 'window_start_latest')), ', '
           ORDER BY o.structured_data ->> 'ownership_relation') FROM public.vehicle_observations o WHERE o.source_comment_id = pg_temp.u(25, p_n) AND NOT o.is_superseded $$;
CREATE FUNCTION pg_temp.everything() RETURNS text LANGUAGE sql AS $$ SELECT md5(string_agg(o.xmin::text || to_jsonb(o)::text, '|' ORDER BY o.id)) FROM public.vehicle_observations o $$;
CREATE FUNCTION pg_temp.all_said() RETURNS uuid[] LANGUAGE sql AS $$ SELECT array_agg(c.id ORDER BY c.id) FROM public.auction_comments c $$;
SELECT pg_temp.say(1, 1, 1, 'Hi all. I owned this car from 1985 to 1990 and it never let me down.');
SELECT pg_temp.say(2, 1, 2, 'Thanks for asking. I bought it from a friend in Aug. 2020 and have put 900 miles on it.');
SELECT pg_temp.say(3, 1, 1, 'Beautiful. Good luck with the sale.');
SELECT pg_temp.say(4, 2, 1, 'My dad bought this car new and drove it until 1988. I owned this car from 1989 to 1995.');
SELECT pg_temp.say(5, 3, 3, 'I owned this car in the late ‘70’s.');
SELECT pg_temp.say(6, 1, 1, 'I owned one just like this from 1985 to 1990.');
INSERT INTO public.auction_comments (id, auction_event_id, vehicle_id, platform, comment_type, bid_amount, posted_at, created_at, comment_text, external_identity_id)
  VALUES (pg_temp.u(25, 7), pg_temp.u(23, 1), pg_temp.u(21, 1), 'bat', 'bid', 9000, '2024-06-10 15:00+00', '2024-07-01 00:07+00', 'I owned this car from 1985 to 1990.', pg_temp.u(24, 1));

-- 1. Refused while the key is not live; nothing of it stays.
CREATE TEMP TABLE claims_before AS SELECT p.proname, pg_get_functiondef(p.oid) AS def, obj_description(p.oid, 'pg_proc') AS says FROM pg_proc p WHERE p.proname IN ('unmerge_vehicle', 'guard_ownership_claim_update');
UPDATE public.observation_properties SET namespace = 'deprecated', deprecated_at = now() WHERE property_key = 'ownership_relation';
\set ON_ERROR_STOP off
\ir ../migrations/20261231085500_comment_ownership_claims.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('refused while the key is not live, and nothing of it stays', to_regclass('public.comment_walks') IS NULL AND to_regprocedure('public.land_comment_ownership_claims(uuid[])') IS NULL
  AND NOT EXISTS (SELECT 1 FROM cron.job) AND NOT EXISTS (SELECT 1 FROM public.done_checks));
UPDATE public.observation_properties SET namespace = 'core', deprecated_at = NULL WHERE property_key = 'ownership_relation';

-- 2. Applied, then applied again.
\ir ../migrations/20261231085500_comment_ownership_claims.sql
CREATE TEMP TABLE once AS SELECT p.proname, pg_get_functiondef(p.oid) AS def FROM pg_proc p WHERE p.proname IN ('unmerge_vehicle', 'guard_ownership_claim_update', 'claims_follow_their_comment',
  'land_comment_ownership_claims', 'comment_ownership_walk', 'comment_ownership_check');
\ir ../migrations/20261231085500_comment_ownership_claims.sql
SELECT pg_temp.ok('applying it twice changes nothing: six functions, one trigger, one key, one job, one budget, one name on the list, one reader', (SELECT count(*) = 6 FROM once)
  AND NOT EXISTS (SELECT 1 FROM once o JOIN pg_proc p ON p.proname = o.proname WHERE pg_get_functiondef(p.oid) <> o.def) AND (SELECT count(*) = 1 FROM cron.job) AND (SELECT count(*) = 1 FROM public.job_registry)
  AND (SELECT count(*) = 1 FROM pg_trigger WHERE tgname = 'trg_claims_follow_their_comment') AND (SELECT count(*) = 1 FROM pg_constraint WHERE conname = 'comment_walk_waiting_comment_id_fkey')
  AND (SELECT config_value -> 'jobs' = '["vehicle-parse-repair", "comment-ownership-walk"]' FROM public.platform_config) AND (SELECT count(*) = 1 FROM public.comment_walks) AND (SELECT count(*) = 1 FROM public.done_checks));
SELECT pg_temp.ok('the undo of a merge has its one new condition and nothing else changed', (SELECT replace(o.def, E'\n     AND NOT (source_comment_id IS NOT NULL AND structured_data ? ''ownership_relation'');  -- trg_claims_follow_their_comment brings those back', ';') = b.def
  FROM once o JOIN claims_before b USING (proname) WHERE proname = 'unmerge_vehicle'));

-- 3. What lands.
CREATE FUNCTION pg_temp.waits(p_n integer) RETURNS text LANGUAGE sql AS $$ SELECT w.waits_for FROM public.comment_walk_waiting w WHERE w.reader = 'ownership' AND w.comment_id = pg_temp.u(25, p_n) $$;
CREATE FUNCTION pg_temp.w() RETURNS public.comment_walks LANGUAGE sql AS $$ SELECT x FROM public.comment_walks x WHERE x.reader = 'ownership' $$;
CREATE TEMP TABLE first_landing AS SELECT public.land_comment_ownership_claims(pg_temp.all_said()) AS did;
SELECT pg_temp.ok('five statements in four of the seven comments, and all five land', (SELECT (did ->> 'found')::integer = 5 AND jsonb_array_length(did -> 'landed') = 5 AND did ->> 'waiting' = '0' FROM first_landing)
  AND (SELECT count(*) = 5 FROM public.vehicle_observations) AND NOT EXISTS (SELECT 1 FROM public.comment_walk_waiting));
SELECT pg_temp.ok('who said what, about when', pg_temp.stands(1) = '1 owner_past 1985-01-01..1985-12-31' AND pg_temp.stands(2) = '1 owner_current 2020-08-01..2020-08-31'
  AND pg_temp.stands(4) = '2 family 1971-07-01..1973-12-31, 2 owner_past 1989-01-01..1989-12-31' AND pg_temp.stands(5) = '3 owner_past 1971-01-01..1979-12-31'
  AND pg_temp.stands(3) IS NULL AND pg_temp.stands(6) IS NULL AND pg_temp.stands(7) IS NULL);
SELECT pg_temp.ok('the row: the car, the comment''s clock and what it is, the site, the page, the speaker, the exact words, inferred', (
  SELECT o.vehicle_id = pg_temp.u(21, 1) AND o.observed_at = '2024-06-10 15:00+00' AND o.observed_at_basis = 'source_publication_time' AND o.kind = 'comment' AND s.slug = 'bat' AND o.source_url = 'https://example.test/lot/1'
     AND o.source_identifier = 'comment-ownership:' || o.source_comment_id || ':owner_past' AND o.observer_id = pg_temp.u(24, 1) AND p.property_key = 'ownership_relation'
     AND strpos(c.comment_text, o.content_text) > 0 AND o.content_text LIKE 'I owned this car from 1985 to 1990%' AND length(o.content_hash) = 64 AND o.confidence_score = 0.60 AND o.extraction_method = 'stated_ownership_claims_v1'
     AND o.analysis_deferred AND NOT o.is_superseded AND o.merged_from_vehicle_id IS NULL AND o.structured_data ->> 'source_lot_id' = pg_temp.u(23, 1)::text AND o.structured_data ->> 'detector' = 'stated_ownership_claims:owned-this'
     AND o.structured_data ->> 'claim_contract' = 'ownership_claim_v1' AND o.structured_data ->> 'window_end_latest' = '1990-12-31'
    FROM public.vehicle_observations o JOIN public.auction_comments c ON c.id = o.source_comment_id JOIN public.observation_sources s ON s.id = o.source_id JOIN public.observation_properties p ON p.id = o.property_id
   WHERE o.source_comment_id = pg_temp.u(25, 1)));
SELECT pg_temp.ok('a comment on the other site carries that site''s source', (SELECT s.slug = 'cars-and-bids' FROM public.vehicle_observations o JOIN public.observation_sources s ON s.id = o.source_id WHERE o.source_comment_id = pg_temp.u(25, 5)));
SELECT pg_temp.ok('the contract''s reader finds them: somebody else said they had it, and when', (SELECT count(*) = 1 FROM public.identity_vehicle_relation(pg_temp.u(24, 1), pg_temp.u(21, 1)) r WHERE r.relation = 'claimed_owner_past'
  AND r.valid_from_earliest = '1985-01-01' AND r.valid_to_latest = '1990-12-31'));
CREATE TEMP TABLE as_landed AS SELECT pg_temp.everything() AS body;
CREATE TEMP TABLE second_landing AS SELECT public.land_comment_ownership_claims(pg_temp.all_said()) AS did;
SELECT pg_temp.ok('the same comments again write nothing', (SELECT did = '{"found": 5, "landed": [], "moved": 0, "superseded": 0, "waiting": 0}' FROM second_landing) AND pg_temp.everything() = (SELECT body FROM as_landed));
SELECT pg_temp.ok('no comments, nothing', public.land_comment_ownership_claims('{}') = '{"found": 0, "landed": [], "moved": 0, "superseded": 0, "waiting": 0}');

-- 4. What cannot land waits, says for what, and lands once that is there.
UPDATE public.vehicles SET is_public = false WHERE id = pg_temp.u(21, 4);
UPDATE public.vehicles SET deleted_at = now() WHERE id = pg_temp.u(21, 5);
SELECT pg_temp.say(n, car, 1, 'I owned this car from 1985 to 1990.') FROM (VALUES (10, 6), (11, 6), (12, 6), (13, 4), (14, 5), (15, 6), (16, 6), (17, 6)) AS x (n, car);
UPDATE public.auction_comments SET auction_event_id = NULL WHERE id = pg_temp.u(25, 10);
UPDATE public.auction_comments SET auction_event_id = pg_temp.u(23, 7) WHERE id = pg_temp.u(25, 11);
UPDATE public.auction_comments SET external_identity_id = NULL WHERE id = pg_temp.u(25, 12);
UPDATE public.auction_comments SET platform = 'barnfinds' WHERE id = pg_temp.u(25, 15);
UPDATE public.auction_comments SET comment_text = 'BOOM ' || comment_text WHERE id = pg_temp.u(25, 17);
CREATE FUNCTION public.fx_gate() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'not this one' USING ERRCODE = '23514'; END $$;
CREATE TRIGGER fx_gate BEFORE INSERT ON public.vehicle_observations FOR EACH ROW WHEN (NEW.source_comment_id = '00000000-0000-0000-0025-000000000016') EXECUTE FUNCTION public.fx_gate();
-- a text the reader fails on, and what it can do while it reads
CREATE TEMP TABLE real_reader AS SELECT pg_get_functiondef('public.may_state_ownership(text)'::regprocedure) AS def;
SELECT replace(def, 'public.may_state_ownership(', 'public.may_state_ownership_really(') FROM real_reader \gexec
CREATE OR REPLACE FUNCTION public.may_state_ownership(p_text text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  IF p_text LIKE 'BOOM%' THEN RETURN 1 / 0 = 0; END IF;
  IF p_text LIKE 'MEANWHILE%' THEN PERFORM public.dblink_exec('merge', 'COMMIT'); END IF;
  RETURN public.may_state_ownership_really(p_text);
END $$;
CREATE TEMP TABLE third_landing AS SELECT public.land_comment_ownership_claims(pg_temp.all_said()) AS did;
SELECT pg_temp.ok('eight comments wait, each for its own reason; the text the reader fails on holds up none of the others', (SELECT array_agg(pg_temp.waits(n) ORDER BY n) FROM generate_series(10, 17) n)
    = ARRAY['lot', 'lot on the same car', 'speaker', 'public car', 'public car', 'source', 'the gate', 'the reader'] AND (SELECT count(*) = 8 FROM public.comment_walk_waiting) AND pg_temp.everything() = (SELECT body FROM as_landed)
  AND (SELECT did -> 'landed' = '[]' AND did ->> 'waiting' = '8' FROM third_landing));
SELECT pg_temp.ok('the two that failed say how', (SELECT note = 'not this one' FROM public.comment_walk_waiting WHERE waits_for = 'the gate') AND (SELECT note = 'division by zero' FROM public.comment_walk_waiting WHERE waits_for = 'the reader'));
SELECT pg_temp.ok('due again in a day, after a first refusal by a gate in ten minutes', (SELECT bool_and(CASE waits_for WHEN 'the gate' THEN next_try - now() BETWEEN interval '9 minutes' AND interval '10 minutes'
  ELSE next_try - now() BETWEEN interval '23 hours' AND interval '24 hours' END) FROM public.comment_walk_waiting));
SELECT public.land_comment_ownership_claims(ARRAY[pg_temp.u(25, 16)]);
SELECT pg_temp.ok('refused again: a day', (SELECT next_try > now() + interval '23 hours' FROM public.comment_walk_waiting WHERE waits_for = 'the gate'));
UPDATE public.vehicles SET is_public = true, deleted_at = NULL;
UPDATE public.auction_comments SET auction_event_id = pg_temp.u(23, 6), external_identity_id = pg_temp.u(24, 1), platform = 'bat', comment_text = replace(comment_text, 'BOOM ', '') WHERE vehicle_id = pg_temp.u(21, 6);
DROP TRIGGER fx_gate ON public.vehicle_observations;
SELECT pg_temp.ok('nothing is due before its time', (SELECT count(*) = 8 FROM public.comment_walk_waiting WHERE next_try > now()));
CREATE TEMP TABLE fourth_landing AS SELECT public.land_comment_ownership_claims(ARRAY(SELECT comment_id FROM public.comment_walk_waiting)) AS did;
SELECT pg_temp.ok('once each has what it waited for, all eight land and the list is empty', (SELECT jsonb_array_length(did -> 'landed') = 8 FROM fourth_landing) AND NOT EXISTS (SELECT 1 FROM public.comment_walk_waiting)
  AND (SELECT count(*) = 8 FROM generate_series(10, 17) n WHERE pg_temp.stands(n) LIKE '% owner_past 1985-01-01..1985-12-31'));
INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for) VALUES ('ownership', pg_temp.u(25, 3), 'speaker');
DELETE FROM public.auction_comments WHERE id = pg_temp.u(25, 3);
SELECT pg_temp.ok('a comment that is gone waits for nothing', NOT EXISTS (SELECT 1 FROM public.comment_walk_waiting));

-- 5. The reading changes, and what stands with it. Nothing is deleted or rewritten.
UPDATE public.vehicles SET year = 1978 WHERE id = pg_temp.u(21, 3);
CREATE TEMP TABLE reread AS SELECT public.land_comment_ownership_claims(ARRAY[pg_temp.u(25, 5)]) AS did;
SELECT pg_temp.ok('the car is a 1978 after all: the late seventies begin later, and the new reading supersedes the old one', (SELECT did ->> 'superseded' = '1' AND jsonb_array_length(did -> 'landed') = 1 FROM reread)
  AND pg_temp.stands(5) = '3 owner_past 1977-01-01..1979-12-31' AND (SELECT count(*) = 2 AND count(*) FILTER (WHERE o.is_superseded AND n.id = o.superseded_by AND o.superseded_at IS NOT NULL
    AND o.processing_metadata = '{"read_otherwise": "stated_ownership_claims_v1"}') = 1 FROM public.vehicle_observations o LEFT JOIN public.vehicle_observations n ON n.id = o.superseded_by WHERE o.source_comment_id = pg_temp.u(25, 5)));
UPDATE public.vehicles SET year = 1972 WHERE id = pg_temp.u(21, 3);
SELECT public.land_comment_ownership_claims(ARRAY[pg_temp.u(25, 5)]);
SELECT pg_temp.ok('... and a 1972 again: the first row stands again, no third is written', pg_temp.stands(5) = '3 owner_past 1971-01-01..1979-12-31' AND (SELECT count(*) = 2 AND count(*) FILTER (WHERE is_superseded) = 1
  AND bool_and(is_superseded = (superseded_by IS NOT NULL)) FROM public.vehicle_observations WHERE source_comment_id = pg_temp.u(25, 5)));
UPDATE public.evidence_claim_patterns SET active = false WHERE rule_key IN ('owned-this', 'past-owner-of-this');
SELECT public.land_comment_ownership_claims(ARRAY[pg_temp.u(25, 1), pg_temp.u(25, 4)]);
SELECT pg_temp.ok('the rule is switched off: what it read is withdrawn, what another rule read in the same comment stands', pg_temp.stands(1) IS NULL AND pg_temp.stands(4) = '2 family 1971-07-01..1973-12-31'
  AND (SELECT is_superseded AND superseded_by IS NULL FROM public.vehicle_observations WHERE source_comment_id = pg_temp.u(25, 1)));
UPDATE public.evidence_claim_patterns SET active = true WHERE rule_key IN ('owned-this', 'past-owner-of-this');
SELECT public.land_comment_ownership_claims(ARRAY[pg_temp.u(25, 1), pg_temp.u(25, 4)]);
SELECT pg_temp.ok('... and on again: the same rows stand', pg_temp.stands(1) = '1 owner_past 1985-01-01..1985-12-31' AND pg_temp.stands(4) LIKE '2 family %, 2 owner_past %' AND (SELECT count(*) = 3 FROM public.vehicle_observations
  WHERE source_comment_id IN (pg_temp.u(25, 1), pg_temp.u(25, 4))));
UPDATE public.vehicle_observations SET is_superseded = true, superseded_at = now() WHERE source_comment_id = pg_temp.u(25, 1);
SELECT pg_temp.ok('what somebody else took back stays taken back', (SELECT d -> 'landed' = '[]' AND d ->> 'waiting' = '0' FROM public.land_comment_ownership_claims(ARRAY[pg_temp.u(25, 1)]) d) AND pg_temp.stands(1) IS NULL);
UPDATE public.vehicle_observations SET is_superseded = false, superseded_at = NULL WHERE source_comment_id = pg_temp.u(25, 1);
SELECT pg_temp.refused('a claim''s words cannot be rewritten', format('UPDATE public.vehicle_observations SET content_text = ''I owned this car'' WHERE source_comment_id = %L', pg_temp.u(25, 1)), 'immutable testimony');
SELECT pg_temp.refused('a claim cannot go to a car its comment does not stand under', format('UPDATE public.vehicle_observations SET vehicle_id = %L WHERE source_comment_id = %L', pg_temp.u(21, 9), pg_temp.u(25, 1)), 'invalid public comment source');
SELECT pg_temp.refused('... nor with the stamp of a merge', format('UPDATE public.vehicle_observations SET vehicle_id = %L, merged_from_vehicle_id = vehicle_id WHERE source_comment_id = %L', pg_temp.u(21, 9), pg_temp.u(25, 1)), 'invalid public comment source');

-- 6. Cars merge, both ways, and are taken apart again.
INSERT INTO public.vehicle_merge_proposals (id, primary_vehicle_id, duplicate_vehicle_id) VALUES (pg_temp.u(26, 1), pg_temp.u(21, 8), pg_temp.u(21, 1)), (pg_temp.u(26, 2), pg_temp.u(21, 8), pg_temp.u(21, 2));
SELECT pg_temp.merge_cars(pg_temp.u(21, 1), pg_temp.u(21, 8), false), pg_temp.merge_cars(pg_temp.u(21, 2), pg_temp.u(21, 8), true);
SELECT pg_temp.ok('after the merge the first car''s claims stand where they stood and are due at once; the second car''s went along', pg_temp.stands(1) LIKE '1 %' AND pg_temp.stands(2) LIKE '1 %' AND pg_temp.stands(4) LIKE '8 %, 8 %'
  AND (SELECT array_agg(right(comment_id::text, 1) || ' ' || waits_for ORDER BY comment_id) = ARRAY['1 its claim to follow', '2 its claim to follow', '4 its claim to follow'] AND bool_and(next_try <= now()) FROM public.comment_walk_waiting));
SELECT public.comment_ownership_walk(0, 1);
SELECT pg_temp.ok('one run later they stand on the car their comments stand under, with the car they came from, and nothing waits', (SELECT bool_and(o.vehicle_id = pg_temp.u(21, 8) AND o.merged_from_vehicle_id = c.merged_from_vehicle_id)
  AND count(*) = 4 FROM public.vehicle_observations o JOIN public.auction_comments c ON c.id = o.source_comment_id WHERE c.vehicle_id = pg_temp.u(21, 8)) AND NOT EXISTS (SELECT 1 FROM public.comment_walk_waiting));
CREATE TEMP TABLE apart AS SELECT public.unmerge_vehicle(pg_temp.u(26, 1)) AS first, public.unmerge_vehicle(pg_temp.u(26, 2)) AS second;
SELECT pg_temp.ok('the undo of both goes through; the claims wait for their comments, which went back', (SELECT first = '{"observations": 0, "events": 1, "comments": 4}' AND second = '{"observations": 0, "events": 1, "comments": 1}' FROM apart)
  AND pg_temp.stands(1) LIKE '8 %' AND (SELECT count(*) = 3 AND bool_and(waits_for = 'its claim to follow') FROM public.comment_walk_waiting));
SELECT public.comment_ownership_walk(0, 1);
SELECT pg_temp.ok('the undo does not make the cars public again: until somebody does, the claims wait for that', (SELECT count(*) = 3 AND bool_and(waits_for = 'public car') FROM public.comment_walk_waiting) AND pg_temp.stands(1) LIKE '8 %');
UPDATE public.vehicles SET is_public = true;
UPDATE public.comment_walk_waiting SET next_try = now();
SELECT public.comment_ownership_walk(0, 1);
SELECT pg_temp.ok('then each claim is back on its own car, and says no more that it came from a merge', pg_temp.stands(1) LIKE '1 %' AND pg_temp.stands(2) LIKE '1 %' AND pg_temp.stands(4) LIKE '2 %, 2 %'
  AND NOT EXISTS (SELECT 1 FROM public.vehicle_observations WHERE merged_from_vehicle_id IS NOT NULL) AND NOT EXISTS (SELECT 1 FROM public.comment_walk_waiting));

-- 7. A merge that commits while a run reads that very comment is not lost.
SELECT dblink_connect('merge', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user));
UPDATE public.auction_comments SET comment_text = 'MEANWHILE. ' || comment_text WHERE id = pg_temp.u(25, 13);
SELECT dblink_exec('merge', 'BEGIN');
SELECT dblink_exec('merge', format('UPDATE public.auction_events SET vehicle_id = %1$L, merged_from_vehicle_id = %2$L WHERE vehicle_id = %2$L', pg_temp.u(21, 9), pg_temp.u(21, 4)));
SELECT dblink_exec('merge', format('UPDATE public.auction_comments SET vehicle_id = %1$L, merged_from_vehicle_id = %2$L WHERE vehicle_id = %2$L', pg_temp.u(21, 9), pg_temp.u(21, 4)));
SELECT pg_temp.ok('the run saw the comment on its old car and had nothing to do', (SELECT d ->> 'found' = '1' AND d ->> 'moved' = '0' AND d ->> 'waiting' = '0' FROM public.land_comment_ownership_claims(ARRAY[pg_temp.u(25, 13)]) d));
SELECT pg_temp.ok('the merge''s word is still on the list', pg_temp.waits(13) = 'its claim to follow' AND pg_temp.stands(13) LIKE '4 %');
UPDATE public.auction_comments SET comment_text = replace(comment_text, 'MEANWHILE. ', '') WHERE id = pg_temp.u(25, 13);
SELECT public.comment_ownership_walk(0, 1);
SELECT pg_temp.ok('and the next run moves the claim', pg_temp.stands(13) LIKE '9 %' AND pg_temp.waits(13) IS NULL);
-- one that is still under way: its comment is locked
SELECT dblink_exec('merge', 'BEGIN');
SELECT pg_temp.say(18, 7, 1, 'I owned this car from 1985 to 1990.'), pg_temp.say(19, 7, 1, 'I owned this car from 1985 to 1991.');
SELECT dblink_exec('merge', format('UPDATE public.auction_comments SET is_seller = false WHERE id = %L', pg_temp.u(25, 18)));
SET lock_timeout = '100ms';
SELECT public.land_comment_ownership_claims(ARRAY[pg_temp.u(25, 18), pg_temp.u(25, 19)]);
RESET lock_timeout;
SELECT pg_temp.ok('a comment that somebody holds waits ten minutes and holds up no other', pg_temp.waits(18) = 'the gate' AND pg_temp.stands(18) IS NULL AND pg_temp.stands(19) LIKE '7 %'
  AND (SELECT next_try < now() + interval '11 minutes' AND note LIKE '%lock timeout%' FROM public.comment_walk_waiting));
SELECT dblink_exec('merge', 'COMMIT');
UPDATE public.comment_walk_waiting SET next_try = now();

-- 8. The walk: every comment once, newest landed first, those that landed in one moment too; then what lands after.
TRUNCATE public.vehicle_observations CASCADE;
DELETE FROM public.comment_walk_waiting;
UPDATE public.comment_walks SET down_to = '-infinity', landed_before = 'infinity', after_id = NULL, done_at = NULL, read_n = 0, found_n = 0, landed_n = 0, last_landed = '{}';
SELECT pg_temp.say(n, 9, 1, 'I owned this car from 1985 to 1990.', 30) FROM generate_series(30, 36) n;
CREATE TEMP TABLE runs (n serial, did jsonb, stood jsonb);
SELECT dblink_exec('merge', 'BEGIN');
SELECT * FROM dblink('merge', $q$SELECT reader FROM public.comment_walks FOR UPDATE$q$) AS t (reader text);
SELECT pg_temp.ok('two runs at once: the second leaves', public.comment_ownership_walk(0, 3) = '{"busy": true}');
SELECT dblink_exec('merge', 'COMMIT'), dblink_disconnect('merge');
DO $$ BEGIN
  FOR i IN 1..20 LOOP
    INSERT INTO runs (did) VALUES (public.comment_ownership_walk(0, 3));
    UPDATE runs SET stood = to_jsonb(pg_temp.w()) WHERE stood IS NULL;
    EXIT WHEN (SELECT (r.did ->> 'done')::boolean FROM runs r ORDER BY r.n DESC LIMIT 1);
  END LOOP;
END $$;
SELECT pg_temp.ok('three at a time, and each comment read exactly once', (SELECT max((did ->> 'read')::integer) = (SELECT count(*) FROM public.auction_comments) AND count(*) = (SELECT count(*) / 3 + 1 FROM public.auction_comments) FROM runs)
  AND (SELECT (pg_temp.w()).landed_n) = (SELECT count(*) FROM public.vehicle_observations) AND (SELECT count(*) = 0 FROM public.vehicle_observations WHERE is_superseded));
SELECT pg_temp.ok('the first run takes the newest and stops among seven that landed in one moment', (SELECT stood ->> 'landed_before' LIKE '2024-07-01T00:30:00%' AND stood ->> 'after_id' = pg_temp.u(25, 32)::text FROM runs WHERE n = 1)
  AND (SELECT count(*) = 7 FROM generate_series(30, 36) n WHERE pg_temp.stands(n) LIKE '9 %'));
SELECT pg_temp.ok('what the batch of all comments would land is what the walk landed', (SELECT d -> 'landed' = '[]' AND (d ->> 'found')::integer = (SELECT count(*) FROM public.vehicle_observations) FROM public.land_comment_ownership_claims(pg_temp.all_said()) d));
SELECT pg_temp.ok('read once, it goes from every minute to every ten', (SELECT schedule = '1-59/10 * * * *' FROM cron.job) AND (SELECT done_at IS NOT NULL AND landed_before = 'infinity' AND down_to = pass_began - interval '10 minutes' FROM pg_temp.w()));
SELECT pg_temp.say(40, 9, 2, 'I bought it from a friend in Aug. 2020.');
UPDATE public.auction_comments SET created_at = now() WHERE id = pg_temp.u(25, 40);
SELECT pg_temp.ok('a comment that landed since is read by the next run, and only what landed since', (SELECT d ->> 'landed' = '1' FROM public.comment_ownership_walk(0, 1000) d) AND pg_temp.stands(40) = '9 owner_current 2020-08-01..2020-08-31'
  AND (SELECT (pg_temp.w()).read_n) = (SELECT count(*) FROM public.auction_comments));
SELECT pg_temp.ok('... and an empty run writes nothing', (SELECT d ->> 'landed' = '0' FROM public.comment_ownership_walk(0, 1000) d) AND (SELECT schedule = '1-59/10 * * * *' FROM cron.job));
UPDATE public.comment_walks SET down_to = '-infinity', landed_before = 'infinity', after_id = NULL, done_at = NULL WHERE reader = 'ownership';
SELECT public.comment_ownership_walk(0, 3);
SELECT pg_temp.ok('set back to the start, it runs every minute again', (SELECT schedule = '* * * * *' FROM cron.job));
SELECT count_sql AS counts FROM public.done_checks \gset
SELECT left_n AS some_left, of_n AS some_of FROM (:counts) x \gset
SELECT public.comment_ownership_walk(5000, 1000);
SELECT left_n AS none_left FROM (:counts) x \gset
SELECT pg_temp.ok('the open count: days still to read, then none', :some_left > 0 AND :some_left <= :some_of AND :none_left = 0);

-- 9. While auctions close it does nothing.
INSERT INTO public.closing_now VALUES (1);
CREATE TEMP TABLE quiet AS SELECT to_jsonb(pg_temp.w()) AS was;
SELECT command FROM cron.job \gexec
SELECT pg_temp.ok('its command does nothing while auctions close', (SELECT was = to_jsonb(pg_temp.w()) FROM quiet));
DELETE FROM public.closing_now;
SELECT command FROM cron.job \gexec
SELECT pg_temp.ok('... and runs when they have', (SELECT was <> to_jsonb(pg_temp.w()) FROM quiet));
RESET client_min_messages;
RESET lock_timeout;

-- 10. Its own check: what sellers say in comments beside what their listing says of the same lot.
SELECT pg_temp.ok('it filed its check with its first runs: too few pairs to say', (SELECT reading ->> 'status' = 'partial' AND reading ->> 'reason' LIKE 'fewer than 40%' AND assayed_at IS NOT NULL AND refresh_every = '1 hour' AND fresh_for = '3 hours'
  FROM public.job_assay_readings WHERE jobname = 'comment-ownership-walk'));
INSERT INTO public.auction_events (id, vehicle_id, source, outcome) SELECT pg_temp.u(23, n), pg_temp.u(21, 7), 'bat', 'sold' FROM generate_series(101, 150) n;
INSERT INTO public.auction_comments (id, auction_event_id, vehicle_id, platform, is_seller, posted_at, created_at, comment_text, external_identity_id)
  SELECT pg_temp.u(25, n), pg_temp.u(23, n), pg_temp.u(21, 7), 'bat', true, '2024-06-10 15:00+00', now(), 'I bought it from a friend in Aug. 2020.', pg_temp.u(24, 2) FROM generate_series(101, 150) n;
INSERT INTO public.listing_observations (auction_event_id, type_key, value_text, value_from, value_to)
  SELECT pg_temp.u(23, n), 'seller.held', 'since', CASE WHEN n <= 141 THEN '2020-01-01'::date WHEN n <= 146 THEN '2019-08-01' ELSE '2010-01-01' END, CASE WHEN n <= 141 THEN '2020-12-31'::date WHEN n <= 146 THEN '2019-08-31' ELSE '2010-12-31' END
    FROM generate_series(101, 150) n;
SELECT public.comment_ownership_walk(0, 1000);
SELECT pg_temp.ok('46 of 50 the same or within 13 months: passed', (SELECT d ->> 'status' = 'passed' AND d -> 'reason' = 'null' AND d -> 'sellers_beside_their_listing' = '{"of": 50, "agree": 41, "within_13_months": 5, "differ": 4}' FROM public.comment_ownership_check() d));
SELECT pg_temp.ok('within the hour it is not filed again', (SELECT reading ->> 'status' = 'partial' FROM public.job_assay_readings));
UPDATE public.job_assay_readings SET attempted_at = now() - interval '1 hour';
SELECT public.comment_ownership_walk(0, 1000);
SELECT pg_temp.ok('... an hour later it is', (SELECT reading ->> 'status' = 'passed' AND elapsed_ms >= 0 FROM public.job_assay_readings));
UPDATE public.listing_observations SET value_from = '2010-01-01', value_to = '2010-12-31' WHERE auction_event_id > pg_temp.u(23, 135);
SELECT pg_temp.ok('35 of 50: failed', (SELECT d ->> 'status' = 'failed' AND d ->> 'reason' LIKE 'sellers and their own listings%' FROM public.comment_ownership_check() d));
UPDATE public.comment_walks SET touched_at = now() - interval '7 hours';
SELECT pg_temp.ok('no run for seven hours: failed', (SELECT d ->> 'status' = 'failed' AND d ->> 'reason' = 'no run in six hours' FROM public.comment_ownership_check() d));
UPDATE public.comment_walks SET touched_at = now();
INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for) SELECT 'ownership', c.id, 'the gate' FROM public.auction_comments c ORDER BY c.id LIMIT 21;
SELECT pg_temp.ok('gates that refuse 21 of about a hundred: failed, and it says so', (SELECT d ->> 'status' = 'failed' AND d ->> 'reason' LIKE 'the gates refuse%' AND d #>> '{waiting,the gate}' = '21' FROM public.comment_ownership_check() d));
DELETE FROM public.comment_walk_waiting;

-- 11. Who may run it.
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.land_comment_ownership_claims(uuid[])', 'public.comment_ownership_walk(integer, integer)', 'public.comment_ownership_check()', 'public.claims_follow_their_comment()'] LOOP
    PERFORM pg_temp.ok(f || ': service_role only', has_function_privilege('service_role', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE'));
  END LOOP;
  FOREACH f IN ARRAY ARRAY['public.comment_walks', 'public.comment_walk_waiting'] LOOP
    PERFORM pg_temp.ok(f || ': read by service_role, written by nobody else', has_table_privilege('service_role', f, 'SELECT') AND NOT has_table_privilege('service_role', f, 'INSERT, UPDATE, DELETE')
      AND NOT has_table_privilege('anon', f, 'SELECT') AND NOT has_table_privilege('authenticated', f, 'SELECT') AND (SELECT relrowsecurity FROM pg_class WHERE oid = f::regclass));
  END LOOP;
END $$;
SET ROLE service_role;
SELECT pg_temp.ok('service_role runs it: it goes over what landed in the last minutes and writes nothing', (SELECT d ->> 'landed' = '0' AND d ->> 'done' = 'true' FROM public.comment_ownership_walk(0, 1000) d));
RESET ROLE;

-- 12. 20261231121500: a comment is read once, by the job that goes through all of them for phone numbers, and asked both questions then.
-- That job's run as live on 2026-12-31 (20261230223700), word for word: the migration refuses any other. Its writer is a stand-in that notes what it gets.
CREATE TABLE public.contact_points_fill (relation text PRIMARY KEY CHECK (relation IN ('vehicle_observations', 'auction_comments')), pass_began timestamptz NOT NULL DEFAULT now(),
  down_to timestamptz NOT NULL DEFAULT '-infinity', landed_before timestamptz NOT NULL DEFAULT 'infinity', after_id uuid, read_n bigint NOT NULL DEFAULT 0, found_n bigint NOT NULL DEFAULT 0, touched_at timestamptz, done_at timestamptz);
INSERT INTO public.contact_points_fill (relation) VALUES ('vehicle_observations'), ('auction_comments');
CREATE FUNCTION public.may_hold_contact(p_text text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT p_text ~ '@' $$;
CREATE TABLE public.held_contacts (id uuid);
CREATE FUNCTION public.contact_points_land(p_relation text, p_ids uuid[]) RETURNS integer LANGUAGE sql AS $$
  WITH x AS (INSERT INTO public.held_contacts SELECT unnest(p_ids) RETURNING 1) SELECT count(*)::integer FROM x $$;
CREATE FUNCTION public.contact_points_fill_tick(p_relation text, p_ms integer DEFAULT 3000, p_n integer DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  f public.contact_points_fill;
  v_started timestamptz := clock_timestamp();
  v_limit integer := coalesce(p_n, CASE p_relation WHEN 'vehicle_observations' THEN 200 ELSE 2000 END);
  v_rows uuid[];
  v_n integer;
  v_t timestamptz;
  v_id uuid;
BEGIN
  SELECT * INTO f FROM public.contact_points_fill x WHERE x.relation = p_relation FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('relation', p_relation, 'busy', true); END IF;
  IF f.landed_before = 'infinity' THEN f.pass_began := now(); END IF;
  LOOP
    -- The last row of a batch is the oldest and, among those that landed at the same moment, the one with the highest id.
    IF p_relation = 'vehicle_observations' THEN
      SELECT array_agg(r.id), count(*), (array_agg(r.t ORDER BY r.t, r.id DESC))[1], (array_agg(r.id ORDER BY r.t, r.id DESC))[1] INTO v_rows, v_n, v_t, v_id
        FROM (SELECT o.id, o.ingested_at AS t FROM public.vehicle_observations o
               WHERE o.kind = 'listing' AND o.ingested_at >= f.down_to AND o.ingested_at <= f.landed_before AND (o.ingested_at < f.landed_before OR o.id > f.after_id)
               ORDER BY o.ingested_at DESC, o.id LIMIT v_limit) r;
    ELSE
      SELECT array_agg(r.id) FILTER (WHERE r.comment_type IS DISTINCT FROM 'bid' AND public.may_hold_contact(r.comment_text)), count(*),
             (array_agg(r.t ORDER BY r.t, r.id DESC))[1], (array_agg(r.id ORDER BY r.t, r.id DESC))[1] INTO v_rows, v_n, v_t, v_id
        FROM (SELECT c.id, c.created_at AS t, c.comment_type, c.comment_text FROM public.auction_comments c
               WHERE c.created_at >= f.down_to AND c.created_at <= f.landed_before AND (c.created_at < f.landed_before OR c.id > f.after_id)
               ORDER BY c.created_at DESC, c.id LIMIT v_limit) r;
    END IF;
    f.found_n := f.found_n + public.contact_points_land(p_relation, v_rows);
    f.read_n := f.read_n + v_n;
    IF v_n < v_limit THEN
      f.done_at := coalesce(f.done_at, now());
      f.down_to := f.pass_began - interval '10 minutes';
      f.landed_before := 'infinity';
      f.after_id := NULL;
      EXIT;
    END IF;
    f.landed_before := v_t;
    f.after_id := v_id;
    EXIT WHEN clock_timestamp() - v_started > make_interval(secs => p_ms / 1000.0);
  END LOOP;
  UPDATE public.contact_points_fill x
     SET pass_began = f.pass_began, down_to = f.down_to, landed_before = f.landed_before, after_id = f.after_id,
         read_n = f.read_n, found_n = f.found_n, touched_at = now(), done_at = f.done_at
   WHERE x.relation = p_relation;
  -- Both tables read once: from every minute to every ten. A run reads about 2,400 listings, and a busy day lands 66,000.
  IF NOT EXISTS (SELECT 1 FROM public.contact_points_fill x WHERE x.done_at IS NULL) THEN
    PERFORM cron.schedule(j.jobname, '*/10 * * * *', j.command) FROM cron.job j WHERE j.jobname = 'contact-points-fill' AND j.schedule <> '*/10 * * * *';
  END IF;
  RETURN jsonb_build_object('relation', p_relation, 'read', f.read_n, 'found', f.found_n, 'done', f.done_at IS NOT NULL);
END $f$;
CREATE FUNCTION public.job_registry_set_budget(p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT NULL, p_min_runs_for_rate integer DEFAULT NULL) RETURNS public.job_registry LANGUAGE sql AS $$
  UPDATE public.job_registry SET max_runs_per_hour = p_max_runs_per_hour, max_daily_db_share = p_max_daily_db_share, budget_basis = p_budget_basis WHERE jobname = p_jobname RETURNING * $$;
INSERT INTO public.job_registry (jobname, purpose) VALUES ('contact-points-fill', 'a stand-in');

SELECT pg_temp.say(n, 7, 1, t) FROM (VALUES (50, 'I sold this car for Eddie at the big auction in 2009.'), (51, 'I sold this car for $20,000 in 2010.'), (52, 'Years ago I owned this car from 1985 to 1990.')) AS x (n, t);
UPDATE public.comment_walks SET down_to = '-infinity', landed_before = 'infinity', after_id = NULL, done_at = NULL WHERE reader = 'ownership';
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('before it, Eddie''s agent is an owner', pg_temp.stands(50) = '7 owner_past' AND pg_temp.stands(51) = '7 owner_past' AND pg_temp.stands(52) LIKE '7 owner_past 1985-01-01%' AND (SELECT done_at IS NOT NULL FROM pg_temp.w()));
-- 24 comments that landed before all the others, each a minute before the last: 1 the seller, 2 good wishes, 3 a bid, 4 somebody who had the car, and so on.
-- 220 landed in the same moment as 216. The old walk has read eight of them, the phone-number read sixteen and all that is newer.
SELECT pg_temp.say(200 + n, 9, CASE n % 4 WHEN 1 THEN 2 ELSE 1 END, CASE WHEN n = 18 THEN 'Beautiful. Write to me at someone@example.test.' WHEN n % 4 = 1 THEN 'I bought it from a friend in Aug. 2020.' WHEN n % 4 = 2 THEN 'Beautiful. Good luck with the sale.'
  ELSE 'I owned this car from 1985 to 1990.' END, CASE n WHEN 20 THEN -16 ELSE -n END) FROM generate_series(1, 24) n;
UPDATE public.auction_comments SET comment_type = 'bid', bid_amount = 9000 WHERE id IN (SELECT pg_temp.u(25, 200 + n) FROM generate_series(3, 23, 4) n);
UPDATE public.comment_walks SET landed_before = '2024-07-01 00:00+00', after_id = NULL, down_to = '-infinity', done_at = NULL WHERE reader = 'ownership';
SELECT public.comment_ownership_walk(0, 8);
SELECT count(*) AS newer FROM public.auction_comments WHERE created_at >= '2024-07-01 00:00+00' \gset
SELECT public.contact_points_fill_tick('auction_comments', 0, :newer + 16);
CREATE FUNCTION pg_temp.landed_at(p_n integer) RETURNS timestamptz LANGUAGE sql AS $$ SELECT c.created_at FROM public.auction_comments c WHERE c.id = pg_temp.u(25, p_n) $$;
CREATE FUNCTION pg_temp.f() RETURNS public.contact_points_fill LANGUAGE sql AS $$ SELECT x FROM public.contact_points_fill x WHERE x.relation = 'auction_comments' $$;
CREATE FUNCTION pg_temp.with_claims() RETURNS uuid[] LANGUAGE sql AS $$ SELECT array_agg(DISTINCT o.source_comment_id ORDER BY o.source_comment_id) FROM public.vehicle_observations o $$;
CREATE FUNCTION pg_temp.listed() RETURNS uuid[] LANGUAGE sql AS $$ SELECT array_agg(x.comment_id ORDER BY x.comment_id) FROM public.comment_walk_waiting x WHERE x.reader = 'ownership' AND x.next_try <= now() $$;
SELECT pg_temp.ok('where the two reads stand before it', (SELECT landed_before = pg_temp.landed_at(208) AND after_id = pg_temp.u(25, 208) FROM pg_temp.w()) AND (SELECT landed_before = pg_temp.landed_at(216) AND after_id = pg_temp.u(25, 216) FROM pg_temp.f())
  AND pg_temp.stands(201) IS NOT NULL AND pg_temp.stands(208) IS NOT NULL AND pg_temp.stands(209) IS NULL);
CREATE FUNCTION pg_temp.bodies_and_rules() RETURNS text LANGUAGE sql AS $$ SELECT string_agg(p.prosrc, '|' ORDER BY p.proname) || (SELECT string_agg(to_jsonb(e)::text, '|' ORDER BY e.id) FROM public.evidence_claim_patterns e) FROM pg_proc p
  WHERE p.oid IN ('public.comment_ownership_walk(integer, integer)'::regprocedure, 'public.contact_points_fill_tick(text, integer, integer)'::regprocedure) $$;
CREATE FUNCTION pg_temp.around() RETURNS text LANGUAGE sql AS $$ SELECT concat_ws('|', (SELECT to_jsonb(j) FROM cron.job j), (SELECT string_agg(to_jsonb(r)::text, '|' ORDER BY r.jobname) FROM public.job_registry r), (SELECT to_jsonb(d) FROM public.done_checks d), to_jsonb(pg_temp.w()),
  (SELECT string_agg(to_jsonb(x)::text, '|' ORDER BY x.comment_id) FROM public.comment_walk_waiting x)) $$;
UPDATE cron.job SET active = false;
CREATE TEMP TABLE looks AS SELECT pg_temp.bodies_and_rules() AS before, NULL::text AS after, NULL::text AS around, NULL::text AS stood;
UPDATE looks SET stood = (SELECT md5(string_agg(o.id::text, '|' ORDER BY o.id)) FROM public.vehicle_observations o WHERE o.source_comment_id <> pg_temp.u(25, 50) AND NOT o.is_superseded);
\ir ../migrations/20261231121500_comments_read_once.sql
UPDATE looks SET after = pg_temp.bodies_and_rules(), around = pg_temp.around();
SELECT pg_temp.ok('what the other read had gone past is left to the walk, and it goes on from where it stood', (SELECT down_to = pg_temp.landed_at(216) AND landed_before = pg_temp.landed_at(208) AND after_id = pg_temp.u(25, 208) AND done_at IS NULL FROM pg_temp.w()));
SELECT pg_temp.ok('a rule changed: every comment a claim was read from is due again, and nothing else', pg_temp.listed() = pg_temp.with_claims());
SELECT pg_temp.ok('six runs an hour, a budget to match, and a paused job stays paused', (SELECT schedule = '1-59/10 * * * *' AND NOT active FROM cron.job) AND (SELECT max_runs_per_hour = 10 AND max_daily_db_share = 0.02 AND purpose LIKE '%contact-points-fill%' FROM public.job_registry WHERE jobname = 'comment-ownership-walk')
  AND (SELECT purpose LIKE '%comment-ownership-walk%' FROM public.job_registry WHERE jobname = 'contact-points-fill'));
SELECT pg_temp.ok('no claim for whoever sold it for a person; one for whoever got a price for it, or had a reason', NOT EXISTS (
  SELECT 1 FROM (VALUES ('I sold this car for Eddie at the big auction in 2009.', 0), ('I sold this car at the big auction for Eddie in 2009.', 0), ('I sold this for him last month.', 0), ('I sold this truck for my dad in 2010.', 0),
    ('We sold this car for its first owner.', 0), ('I sold it to the current owner for Mark.', 0), ('I sold this car for $20,000 in 2010.', 1), ('I sold this car for less than that.', 1), ('I sold this one last year for north of 40k.', 1),
    ('I sold this car for twenty grand.', 1), ('I sold this car for the price of a new Civic.', 1), ('I sold this car in 2004 for exactly what I paid.', 1), ('I sold this car for college tuition.', 1), ('I sold this car for my son’s college fund.', 1),
    ('I sold this car to a dealer for cash.', 1), ('I sold this car. For years I missed it.', 1)) AS x (t, claims)
   WHERE (SELECT count(*) FROM public.stated_ownership_claims(x.t, '2024-06-10', false, 1972)) <> x.claims));
SELECT pg_temp.ok('no claim for a seller who had something done to it, or found it for somebody; one for a seller who got it', NOT EXISTS (
  SELECT 1 FROM (VALUES ('I got it into the dealer''s shop around May of this year.', 0), ('I got it wrapped for my business in December 2020.', 0), ('We got it accepted for the auction about six months ago, and my brother helped.', 0), ('My friend was looking, and I found the car for him a few years ago.', 0),
    ('My friend had always wanted one, so I found him the car in 2011.', 0), ('I got it back in 2017.', 1), ('I got it used in 2010.', 1), ('We got it home in 1976.', 1), ('The second owner bought it in 1978 and I got the car from him in 2021.', 1), ('The family had it from new. I found it in 2007.', 1), ('My uncle told me about it. In 2019, I found this car.', 1)) AS x (t, claims)
   WHERE (SELECT count(*) FROM public.stated_ownership_claims(x.t, '2024-06-10', true, 1972)) <> x.claims));
SELECT pg_temp.ok('the question loses nothing: whatever the reader reads, for a seller or for anybody else, it lets through', NOT EXISTS (
  SELECT 1 FROM public.auction_comments c CROSS JOIN (VALUES (true), (false)) s (is_seller)
   WHERE EXISTS (SELECT 1 FROM public.stated_ownership_claims(c.comment_text, '2024-06-10', s.is_seller, 1972)) AND public.may_state_ownership(c.comment_text, s.is_seller) IS NOT TRUE));
SELECT pg_temp.ok('... it knows who speaks, takes blanks as the reader does, and turns the rest away', public.may_state_ownership(E'I owned \n this car in 1985.', false) AND public.may_state_ownership('I bought it in 2020.', true) AND NOT public.may_state_ownership('I bought it in 2020.', false)
  AND NOT public.may_state_ownership('I owned one just like it.', false) AND NOT public.may_state_ownership('Beautiful. Good luck with the sale.', false) AND public.may_state_ownership(NULL, false) = false);
SELECT count_sql AS counts FROM public.done_checks \gset
SELECT left_n AS open_before FROM (:counts) x \gset
-- both go on: the phone-number read three at a time to its end, then the walk
TRUNCATE public.comment_walk_waiting, public.held_contacts;
DO $$ BEGIN FOR i IN 1..20 LOOP EXIT WHEN (public.contact_points_fill_tick('auction_comments', 0, 3) ->> 'done')::boolean; END LOOP; END $$;
SELECT pg_temp.ok('it hands over whoever says they had the car: not its seller, not a bid, and none it had gone past; phone numbers as before', pg_temp.listed() = ARRAY[pg_temp.u(25, 220), pg_temp.u(25, 224)]
  AND (SELECT bool_and(waits_for = 'to be read') FROM public.comment_walk_waiting) AND (SELECT array_agg(id) FROM public.held_contacts) = ARRAY[pg_temp.u(25, 218)] AND (SELECT read_n = (SELECT count(*) FROM public.auction_comments) AND done_at IS NOT NULL FROM pg_temp.f()));
SELECT read_n AS read_before, landed_n AS landed_before_n FROM pg_temp.w() \gset
SELECT pg_temp.ok('with no time at all the walk still gets a batch further', (SELECT did ->> 'done' = 'false' FROM (SELECT public.comment_ownership_walk(0, 3) AS did) x) AND (SELECT read_n = :read_before + 3 AND landed_before = pg_temp.landed_at(211) FROM pg_temp.w()));
SELECT public.comment_ownership_walk(5000, 3);
SELECT pg_temp.ok('it reads its own part once, nine comments with the one both have, and is done', (SELECT read_n = :read_before + 9 AND done_at IS NOT NULL AND landed_n = :landed_before_n + 4 FROM pg_temp.w()) AND pg_temp.listed() IS NULL);
SELECT pg_temp.ok('everybody who had the car is on it, each once', (SELECT bool_and(pg_temp.stands(n) LIKE '9 owner_past 1985-01-01..1985-12-31') FROM unnest(ARRAY[204, 208, 212, 216, 220, 224]) n));
SELECT pg_temp.ok('... no seller who was not read before, and no bid', (SELECT bool_and(pg_temp.stands(n) IS NULL) FROM unnest(ARRAY[209, 213, 217, 221, 203, 207, 211, 215, 219, 223]) n) AND pg_temp.stands(201) IS NOT NULL AND pg_temp.stands(205) IS NOT NULL);
SELECT left_n AS open_after FROM (:counts) x \gset
SELECT pg_temp.ok('the open count: days nobody has asked about yet, then none', :open_before > 0 AND :open_after = 0);
-- what lands from now on comes through the one read
SELECT pg_temp.say(60, 9, 1, 'I owned this car from 1985 to 1990.'), pg_temp.say(61, 9, 2, 'I bought it from a friend in Aug. 2020.');
UPDATE public.auction_comments SET created_at = now() WHERE id IN (pg_temp.u(25, 60), pg_temp.u(25, 61));
SELECT read_n AS read_then FROM pg_temp.w() \gset
SELECT public.contact_points_fill_tick('auction_comments', 0, 1000);
SELECT public.comment_ownership_walk(0, 1000);
SELECT pg_temp.ok('a comment that lands later is handed over by the next read, and the walk reads none by itself', pg_temp.stands(60) LIKE '9 owner_past 1985%' AND pg_temp.stands(61) IS NULL AND (SELECT read_n = :read_then FROM pg_temp.w()) AND pg_temp.listed() IS NULL);
SELECT public.contact_points_fill_tick('auction_comments', 0, 1000);
CREATE TEMP TABLE as_it_was AS SELECT pg_temp.everything() AS was;
SELECT public.comment_ownership_walk(0, 1000);
SELECT pg_temp.ok('... handed over twice it writes nothing', (SELECT was FROM as_it_was) = pg_temp.everything());
-- the rule that changed: what the walk does with the comments that claims were read from
SELECT pg_temp.ok('a rule is saved again: they are due', (SELECT count(*) = 0 FROM public.comment_walk_waiting));
UPDATE public.evidence_claim_patterns SET active = active WHERE rule_key = 'sold-this' AND claim_kind = 'ownership_relation';
SELECT pg_temp.ok('... all of them, whatever became of the claim', pg_temp.listed() = pg_temp.with_claims());
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('the agent''s claim is withdrawn and every other stands as it stood', pg_temp.stands(50) IS NULL AND pg_temp.stands(51) = '7 owner_past' AND pg_temp.listed() IS NULL
  AND (SELECT count(*) = 1 AND bool_and(is_superseded AND superseded_by IS NULL) FROM public.vehicle_observations WHERE source_comment_id = pg_temp.u(25, 50))
  AND (SELECT stood FROM looks) = (SELECT md5(string_agg(o.id::text, '|' ORDER BY o.id)) FROM public.vehicle_observations o WHERE NOT o.is_superseded AND o.source_comment_id NOT IN (SELECT pg_temp.u(25, n) FROM unnest(ARRAY[60, 212, 216, 220, 224]) n)));
UPDATE public.evidence_claim_patterns SET active = active WHERE claim_kind IS DISTINCT FROM 'ownership_relation';
SELECT pg_temp.ok('a rule of another reader makes nothing due', pg_temp.listed() IS NULL);
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.may_state_ownership(text, boolean)', 'public.claims_follow_their_rules()', 'public.comment_ownership_walk(integer, integer)'] LOOP
    PERFORM pg_temp.ok(f || ': service_role only', has_function_privilege('service_role', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE'));
  END LOOP;
END $$;
UPDATE looks SET around = pg_temp.around();
\ir ../migrations/20261231121500_comments_read_once.sql
SELECT pg_temp.ok('applied again it changes nothing', pg_temp.bodies_and_rules() = (SELECT after FROM looks) AND pg_temp.around() = (SELECT around FROM looks));
\ir ../rollbacks/20261231121500_comments_read_once_down.sql
SELECT pg_temp.ok('undone: both runs and the rules are what they were, and the walk goes on by itself, every minute', pg_temp.bodies_and_rules() = (SELECT before FROM looks) AND (SELECT done_at IS NULL AND down_to = '-infinity' FROM pg_temp.w())
  AND (SELECT schedule = '* * * * *' FROM cron.job) AND to_regprocedure('public.may_state_ownership(text, boolean)') IS NULL AND to_regprocedure('public.claims_follow_their_rules()') IS NULL
  AND NOT EXISTS (SELECT 1 FROM public.comment_walk_waiting WHERE waits_for = 'to be read'));
CREATE TEMP TABLE undone AS SELECT pg_temp.bodies_and_rules() || pg_temp.around() AS was;
\ir ../rollbacks/20261231121500_comments_read_once_down.sql
SELECT pg_temp.ok('undone twice: nothing more', pg_temp.bodies_and_rules() || pg_temp.around() = (SELECT was FROM undone));
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('... and it files again what the old rule reads', pg_temp.stands(50) = '7 owner_past' AND pg_temp.stands(217) LIKE '9 owner_current 2020%' AND NOT EXISTS (SELECT 1 FROM public.vehicle_observations WHERE is_superseded));
UPDATE public.comment_walks SET down_to = '-infinity', landed_before = 'infinity', after_id = NULL, done_at = NULL WHERE reader = 'ownership';
SELECT public.comment_ownership_walk(5000, 1000);
\set ON_ERROR_STOP off
UPDATE public.evidence_claim_patterns SET refuse_pattern = refuse_pattern || '|\mfor sure\M' WHERE rule_key = 'sold-this';
\ir ../migrations/20261231121500_comments_read_once.sql
ROLLBACK;
UPDATE public.evidence_claim_patterns SET refuse_pattern = left(refuse_pattern, -length('|\mfor sure\M')) WHERE rule_key = 'sold-this';
SELECT set_config('looks.tick', pg_get_functiondef('public.contact_points_fill_tick(text, integer, integer)'::regprocedure), false) IS NOT NULL AS kept;
CREATE OR REPLACE FUNCTION public.contact_points_fill_tick(p_relation text, p_ms integer DEFAULT 3000, p_n integer DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
\ir ../migrations/20261231121500_comments_read_once.sql
ROLLBACK;
SELECT current_setting('looks.tick') \gexec
\set ON_ERROR_STOP on
SELECT pg_temp.ok('refused, and nothing of it stays, when somebody has changed a rule or the other job''s run since', pg_temp.bodies_and_rules() = (SELECT before FROM looks) AND to_regprocedure('public.may_state_ownership(text, boolean)') IS NULL);
DROP FUNCTION pg_temp.bodies_and_rules(), pg_temp.around(), pg_temp.f(), pg_temp.listed(), pg_temp.with_claims(), pg_temp.landed_at(integer);

-- 12b. 20261231170500: the job that reads all comments hands one over while the walk runs. Two sessions, as in production.
\ir ../migrations/20261231121500_comments_read_once.sql
\setenv PGDATABASE :DBNAME
-- a bid: no walk ever has it in hand
SELECT c.id AS a_bid FROM public.auction_comments c WHERE c.comment_type = 'bid' ORDER BY c.id LIMIT 1 \gset
\set hand_one 'SET lock_timeout = ''300ms''; INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for) VALUES (''ownership'', ''' :a_bid ''', ''to be read'') ON CONFLICT DO NOTHING'
\setenv HAND_ONE :hand_one
BEGIN;
SELECT public.comment_ownership_walk(5000, 1000);
\set before `"$DB_CONTRACT_PSQL" -X -q -v ON_ERROR_STOP=1 -c "$HAND_ONE" 2>&1 | grep -c "lock timeout"`
ROLLBACK;
SELECT pg_temp.ok('without it the hand-over waits for the walk and gives up', :'before' = '1');
\ir ../migrations/20261231170500_comment_walk_shares_its_row.sql
\ir ../migrations/20261231170500_comment_walk_shares_its_row.sql
BEGIN;
SELECT public.comment_ownership_walk(5000, 1000);
\set after `"$DB_CONTRACT_PSQL" -X -q -v ON_ERROR_STOP=1 -c "$HAND_ONE" 2>&1 && echo handed`
\set second `"$DB_CONTRACT_PSQL" -X -q -A -t -c "SELECT public.comment_ownership_walk(5000, 1000)" 2>&1`
ROLLBACK;
SELECT pg_temp.ok('with it the comment is handed over while the walk runs', :'after' = 'handed' AND (SELECT count(*) = 1 FROM public.comment_walk_waiting x WHERE x.comment_id = :'a_bid'));
SELECT pg_temp.ok('and a second walk still keeps out', :'second' = '{"busy": true}');
DELETE FROM public.comment_walk_waiting x WHERE x.comment_id = :'a_bid';
-- 20261231184500: a changed rule hands over every comment a claim was read from. The walk reads them in portions against the clock.
CREATE FUNCTION pg_temp.handed(p_run text) RETURNS bigint LANGUAGE sql AS $$ SELECT count(*) FROM public.comment_walk_waiting x WHERE x.comment_id BETWEEN pg_temp.u(25, 2001) AND pg_temp.u(25, 2060) $$;
BEGIN;
SELECT pg_temp.say(n, 7, 1, 'I sold this car in 2005.') FROM generate_series(2001, 2060) n;
DELETE FROM public.comment_walk_waiting;
INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for, next_try) SELECT 'ownership', pg_temp.u(25, n), 'to be read', now() FROM generate_series(2001, 2060) n;
SELECT public.comment_ownership_walk(0, 1000);
SELECT pg_temp.ok('before it, a run whose time is up has read all sixty in one go', pg_temp.handed('before') = 0);
ROLLBACK;
\ir ../migrations/20261231184500_comment_walk_reads_in_portions.sql
\ir ../migrations/20261231184500_comment_walk_reads_in_portions.sql
BEGIN;
SELECT pg_temp.say(n, 7, 1, 'I sold this car in 2005.') FROM generate_series(2001, 2060) n;
DELETE FROM public.comment_walk_waiting;
INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for, next_try) SELECT 'ownership', pg_temp.u(25, n), 'to be read', now() FROM generate_series(2001, 2060) n;
SELECT public.comment_ownership_walk(0, 1000);
SELECT pg_temp.ok('with it, it stops after 25 and leaves the others for the next run', pg_temp.handed('after') = 35 AND pg_temp.stands(2001) = '7 owner_past');
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('which reads them', pg_temp.handed('next') = 0 AND pg_temp.stands(2060) = '7 owner_past');
ROLLBACK;
\ir ../rollbacks/20261231184500_comment_walk_reads_in_portions_down.sql
SELECT pg_temp.ok('its undo gives back the body', (SELECT md5(p.prosrc) = '23456d19a080e3d1c6f69a6bf7b54d33' FROM pg_proc p WHERE p.proname = 'comment_ownership_walk'));
DROP FUNCTION pg_temp.handed(text);
\ir ../rollbacks/20261231170500_comment_walk_shares_its_row_down.sql
SELECT pg_temp.ok('its undo gives back the body', (SELECT md5(p.prosrc) = 'd44118c4ccf529beb2d06460307c978e' FROM pg_proc p WHERE p.proname = 'comment_ownership_walk'));
-- 12c. 20261231173500: statements about another car, another person, a part or a look at an auction; and a sentence cut at "Mr.".
CREATE TEMP TABLE tells (t text, before integer, after integer);
INSERT INTO tells VALUES
  ('I owned this https://example.com/listing/1966-coupe/ back in the day.', 1, 0), ('I sold this https://example.com/listing/1966-coupe/ because I needed the money.', 1, 0), ('I owned this (almost) exact truck in the 70s.', 1, 0),
  ('My dad bought this "exact" car new in 1956.', 1, 0), ('It was my old car he was racing against.', 1, 0), ('I first looked at this thinking it was my old car.', 1, 0), ('I owned this special edition and loved it, just buy a new one.', 1, 0),
  ('I am a former owner and still would love to have one.', 1, 0), ('I just bought it and would love to connect as the first owner of this beauty if you like.', 1, 0), ('Parking it will bring the same return as the first owner of this one.', 1, 0),
  ('I sold this complete front and rear coil-over suspension to the previous owner.', 1, 0), ('My wife bought this silly looking scooter thing and loves it.', 1, 0), ('A buyer asked, so I inspected this car in detail when it was offered at Mecum.', 1, 0),
  ('I sold this car with the original engine.', 1, 1), ('I sold this truck and kept the wheels.', 1, 1), ('I sold this Camaro with its 302 engine in 1985.', 1, 1), ('I sold this kit car in 1999.', 1, 1), ('I sold this one to a friend, spare parts included.', 1, 1),
  ('As the original owner of this car I can answer questions.', 1, 1), ('I am the previous owner of this car and would love to have it back.', 1, 1), ('This was my old car, he was racing it for years.', 1, 1), ('This is my old car. They were kind to it.', 1, 1),
  ('I owned this one, and I would still love to have it.', 1, 1), ('I inspected this car for its buyer in 2019.', 1, 1), ('My dad bought this car new in 1956.', 1, 1), ('My wife bought this car and did her thing with it.', 1, 1);
CREATE FUNCTION pg_temp.told(p_t text) RETURNS text LANGUAGE sql AS $$ SELECT coalesce(string_agg(r.words, ' / '), '') FROM public.stated_ownership_claims(p_t, '2024-06-10', false, 1972) r $$;
CREATE FUNCTION pg_temp.wrong(p_with boolean) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(x.t, ' / ') FROM tells x WHERE (SELECT count(*) FROM public.stated_ownership_claims(x.t, '2024-06-10', false, 1972)) <> CASE WHEN p_with THEN x.after ELSE x.before END $$;
SELECT pg_temp.say(n, 7, 1, t) FROM (VALUES (960, 'I sold this complete front and rear coil-over suspension to the previous owner.'), (961, 'I sold this car to Mr. Becker in 2005.')) AS x (n, t);
SELECT public.land_comment_ownership_claims(ARRAY[pg_temp.u(25, 960), pg_temp.u(25, 961)]);
SELECT pg_temp.ok('before it, a suspension makes an owner and a name is cut at Mr.', pg_temp.stands(960) = '7 owner_past' AND pg_temp.wrong(false) IS NULL AND pg_temp.told('I sold this car to Mr. Becker in 2005.') = 'I sold this car to Mr.');
CREATE TEMP TABLE rules_before AS SELECT e.id, to_jsonb(e) AS body FROM public.evidence_claim_patterns e;
TRUNCATE public.comment_walk_waiting;
\ir ../migrations/20261231173500_comment_rules_tell_other_cars.sql
SELECT pg_temp.ok('none of those is a claim now, and everybody who had the car still is', pg_temp.wrong(true) IS NULL);
SELECT pg_temp.ok('the whole sentence is quoted, on either side of a short form, and no more than the sentence', pg_temp.told('I sold this car to Mr. Becker in 2005. He loved it.') = 'I sold this car to Mr. Becker in 2005.'
  AND pg_temp.told('It came from Dr. Hale and I owned this car until 2010.') = 'It came from Dr. Hale and I owned this car until 2010.' AND pg_temp.told('He got it from Dr. Hale. I owned this car until 2010. Nice.') = 'I owned this car until 2010.');
SELECT pg_temp.ok('every comment a claim was read from is due again', (SELECT count(*) FROM public.comment_walk_waiting w WHERE w.waits_for = 'to be read') = (SELECT count(DISTINCT o.source_comment_id) FROM public.vehicle_observations o WHERE o.source_identifier LIKE 'comment-ownership:%'));
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('and the next run withdraws the one about a part and quotes the other whole; nothing is deleted', coalesce(pg_temp.stands(960), '') = '' AND pg_temp.stands(961) LIKE '7 owner_past%'
  AND EXISTS (SELECT 1 FROM public.vehicle_observations o WHERE o.source_comment_id = pg_temp.u(25, 960) AND o.is_superseded) AND EXISTS (SELECT 1 FROM public.vehicle_observations o WHERE o.source_comment_id = pg_temp.u(25, 961) AND NOT o.is_superseded AND o.content_text = 'I sold this car to Mr. Becker in 2005.'));
\ir ../migrations/20261231173500_comment_rules_tell_other_cars.sql
SELECT pg_temp.ok('applied again it changes nothing', pg_temp.wrong(true) IS NULL AND NOT EXISTS (SELECT 1 FROM public.comment_walk_waiting w WHERE w.waits_for = 'to be read'));
-- 12d. 20261231204500: what stands before the claim brings in another car or quotes somebody else; and more words near it that say it is not this car, or nobody's.
CREATE TEMP TABLE told_before AS TABLE tells;
TRUNCATE tells;
INSERT INTO tells VALUES
  ('I had a ''67 coupe in high school and drove it every single day until the clutch gave out one winter morning. I sold this car to a friend when I left.', 1, 0),
  ('My 71 Cutlass was the slow one and it never once started in the cold, not even with a fresh battery in it. I owned this car for two summers.', 1, 0),
  ('We bought a white convertible and drove it to the lake every weekend that summer and the whole of the next one. I sold this car to pay for school.', 1, 0), ('When they ask, you can say, "I used to own this car," and smile.', 1, 0),
  ('I owned this car in bright orange back in 1970 and wrecked it.', 1, 0), ('I sold this car on the other site: https://example.com/listing/1971-coupe/ last summer.', 1, 0), ('I owned this car and have another in the barn.', 1, 0),
  ('I sold this car as a salesman at the dealership.', 1, 0), ('We sold this car when it was new.', 1, 0), ('Thanks for your comments as the original owner of this coupe.', 1, 0),
  ('I worked on this program as one of the designers.', 1, 0), ('If anyone sees the build sheet, this was my car in 1970.', 1, 0), ('I am not saying this was my car, only that it looks like it.', 1, 0),
  ('I was sure this was my car until I saw the wheels.', 1, 0), ('Who knows, maybe this is my old car!', 1, 0), ('This was my mom''s car, the only difference is that hers had tan seats.', 1, 0),
  ('This was my uncle''s car (his was a 1977).', 1, 0), ('I owned this car from new and sold it to my neighbor in 1980. It was white then, and he had a 1965 pickup.', 1, 1),
  ('I sold this car on this site two years ago. The listing is still up.', 1, 1), ('I owned this car until 2010. My other one is a 1965 Mustang.', 1, 1), ('This is my old car. My wife calls it "the beast".', 1, 1),
  ('This was my car until I sold it in 2015.', 1, 1), ('I owned this car and sold it to a friend who still has it.', 1, 1), ('This was my dad''s car. He had it painted at the factory color.', 1, 1),
  ('I worked on this car at a shop in 2001.', 1, 1), ('As the original owner of this car I read your comments with a smile.', 1, 1), ('It came with a letter from the first owner. I owned this car for ten years.', 1, 1);
SELECT pg_temp.say(n, 7, 1, t) FROM (VALUES (970, 'I am not saying this was my car, only that it looks like it.'), (971, 'This was my car until I sold it in 2015.')) AS x (n, t);
SELECT public.land_comment_ownership_claims(ARRAY[pg_temp.u(25, 970), pg_temp.u(25, 971)]);
SELECT pg_temp.ok('before it, somebody who says it was not theirs is filed as a past owner', pg_temp.stands(970) = '7 owner_past' AND pg_temp.wrong(false) IS NULL);
CREATE TEMP TABLE rules_then AS SELECT e.id, to_jsonb(e) AS body FROM public.evidence_claim_patterns e;
TRUNCATE public.comment_walk_waiting;
\ir ../migrations/20261231204500_comment_rules_read_before_the_claim.sql
SELECT pg_temp.ok('none of those is a claim now, and everybody who had the car still is', pg_temp.wrong(true) IS NULL);
DO $$ BEGIN
  UPDATE public.evidence_claim_patterns SET refuse_before = 'x' WHERE claim_kind = 'ownership_relation' AND needs_window;
  RAISE EXCEPTION 'FAILED: a rule that needs a date took words to look for before the claim';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'ok - a rule that needs a date cannot be given words to look for before the claim'; END $$;
SELECT pg_temp.ok('every comment a claim was read from is due again', (SELECT count(*) FROM public.comment_walk_waiting w WHERE w.waits_for = 'to be read') = (SELECT count(DISTINCT o.source_comment_id) FROM public.vehicle_observations o WHERE o.source_identifier LIKE 'comment-ownership:%'));
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('and the next run withdraws it and leaves the owner; nothing is deleted', coalesce(pg_temp.stands(970), '') = '' AND pg_temp.stands(971) = '7 owner_past'
  AND EXISTS (SELECT 1 FROM public.vehicle_observations o WHERE o.source_comment_id = pg_temp.u(25, 970) AND o.is_superseded));
\ir ../migrations/20261231204500_comment_rules_read_before_the_claim.sql
SELECT pg_temp.ok('applied again it changes nothing', pg_temp.wrong(true) IS NULL AND NOT EXISTS (SELECT 1 FROM public.comment_walk_waiting w WHERE w.waits_for = 'to be read'));
-- 12e. 20261231211500: said without a time, it is filed after an agent has read the comment. The store is a stand-in with the live columns and checks, and so are the
-- other kinds' functions its two switches call; what a claim and an answer do to a row there is written out here (claim_evidence_judgments() has its own contract).
ALTER TABLE public.platform_config ADD COLUMN IF NOT EXISTS updated_at timestamptz;
INSERT INTO public.platform_config (config_key, config_value) VALUES ('evidence_judgment_daily_caps', '{"car_question": 10}');
CREATE TABLE public.evidence_judgment_requests (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), department text NOT NULL, question_kind text NOT NULL, subject_table text NOT NULL, subject_id uuid NOT NULL,
  vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, params jsonb NOT NULL, answer_schema jsonb NOT NULL, priority integer NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'pending' CHECK (status = ANY (ARRAY['pending', 'claimed', 'answered', 'cancelled', 'withdrawn'])), trigger_evidence_dedupe_key text, producer_agent text NOT NULL,
  producer_script text NOT NULL, producer_version text NOT NULL, run_id uuid NOT NULL, dedupe_key text NOT NULL UNIQUE, created_at timestamptz NOT NULL DEFAULT now(), claimed_at timestamptz, claimed_by text,
  answered_at timestamptz, answer jsonb, answer_agent text, answer_model text, answer_version text, cancelled_at timestamptz, cancelled_reason text, cancelled_by_run_id uuid,
  answer_history jsonb NOT NULL DEFAULT '[]', lifecycle jsonb NOT NULL DEFAULT '[]', question_hash text, retire_kind text, superseded_by uuid, answer_observation_id uuid REFERENCES public.vehicle_observations(id));
CREATE FUNCTION public.evidence_judgment_transition(p_from text, p_to text, p_run_id uuid, p_actor text, p_kind text, p_reason text) RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'pg_catalog' AS $$
  SELECT jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('at', now(), 'from', p_from, 'to', p_to, 'run_id', p_run_id, 'actor', p_actor, 'kind', p_kind, 'reason', p_reason))) $$;
CREATE FUNCTION public.receipt_part_visible_ineligibility(uuid) RETURNS text[] LANGUAGE sql AS $$ SELECT '{receipt}'::text[] $$;
CREATE FUNCTION public.fact_doubt_ineligibility(uuid) RETURNS text[] LANGUAGE sql AS $$ SELECT '{doubt}'::text[] $$;
CREATE FUNCTION public.car_question_ineligibility(uuid) RETURNS text[] LANGUAGE sql AS $$ SELECT '{car}'::text[] $$;
CREATE FUNCTION public.receipt_part_visible_answer_problems(text, jsonb, jsonb) RETURNS text[] LANGUAGE sql IMMUTABLE AS $$ SELECT '{receipt}'::text[] $$;
CREATE FUNCTION public.fact_doubt_answer_problems(jsonb, jsonb) RETURNS text[] LANGUAGE sql IMMUTABLE AS $$ SELECT '{doubt}'::text[] $$;
CREATE FUNCTION public.car_question_answer_problems(jsonb, jsonb) RETURNS text[] LANGUAGE sql IMMUTABLE AS $$ SELECT '{car}'::text[] $$;
CREATE FUNCTION pg_temp.asked(p_n integer) RETURNS text LANGUAGE sql AS $$ SELECT string_agg(concat_ws(' ', q.status, q.params ->> 'relation', q.answer ->> 'answer'), ', ' ORDER BY q.params ->> 'relation') FROM public.evidence_judgment_requests q WHERE q.subject_id = pg_temp.u(25, p_n) $$;
CREATE FUNCTION pg_temp.answer(p_n integer, p_what text) RETURNS void LANGUAGE sql AS $$
  UPDATE public.evidence_judgment_requests q SET status = 'answered', answered_at = now(), answer = jsonb_build_object('answer', p_what) WHERE q.subject_id = pg_temp.u(25, p_n) $$;
CREATE FUNCTION pg_temp.claim_of(p_n integer) RETURNS uuid LANGUAGE sql AS $$ SELECT o.id FROM public.vehicle_observations o WHERE o.source_comment_id = pg_temp.u(25, p_n) AND NOT o.is_superseded $$;
CREATE FUNCTION pg_temp.linked(p_n integer) RETURNS boolean LANGUAGE sql AS $$ SELECT bool_and(q.answer_observation_id = pg_temp.claim_of(p_n)) FROM public.evidence_judgment_requests q WHERE q.subject_id = pg_temp.u(25, p_n) $$;
CREATE FUNCTION pg_temp.read_out(VARIADIC p_n integer[]) RETURNS jsonb LANGUAGE sql AS $$ SELECT public.land_comment_ownership_claims(ARRAY(SELECT pg_temp.u(25, n) FROM unnest(p_n) n)) $$;
-- 980 to 984 stand already when it comes
SELECT pg_temp.say(n, car, 1, t) FROM (VALUES (980, 7, 'I owned this car and loved every mile of it.'), (981, 7, 'We sold this car to a very nice gentleman up north.'), (982, 7, 'I sold this car and have missed it ever since.'),
  (983, 7, 'I owned this car from 1985 to 1990 and drove it daily.'), (984, 3, 'I owned this car and loved every minute of it.')) AS x (n, car, t);
SELECT pg_temp.read_out(980, 981, 982, 983, 984);
SELECT pg_temp.ok('before it, a statement without a time stands as soon as a rule has read it', (SELECT bool_and(pg_temp.stands(n) LIKE '_ owner_past%') FROM generate_series(980, 984) n));
CREATE TEMP TABLE stood AS SELECT n, pg_temp.claim_of(n) AS id FROM generate_series(980, 984) n;
CREATE TEMP TABLE bodies_then AS SELECT p.oid, p.prosrc, obj_description(p.oid, 'pg_proc') AS says FROM pg_proc p WHERE p.oid = 'public.land_comment_ownership_claims(uuid[])'::regprocedure;
CREATE TEMP TABLE marks_then AS SELECT e.id, to_jsonb(e) AS body FROM public.evidence_claim_patterns e;
TRUNCATE public.comment_walk_waiting;
\ir ../migrations/20261231211500_undated_ownership_words_read_first.sql
SELECT pg_temp.ok('five rules are marked, no seller''s and none that says it outright', (SELECT array_agg(e.rule_key ORDER BY e.rule_key) FROM public.evidence_claim_patterns e WHERE e.second_reading)
  = ARRAY['family-had-this', 'owned-this', 'sold-this', 'this-was-my-car', 'worked-on-this']);
SELECT pg_temp.ok('what stands and is now in doubt is first in line; what gives a time is due like the others', (SELECT bool_and((w.next_try = '-infinity') = (w.comment_id <> pg_temp.u(25, 983))) AND count(*) = 5
  FROM public.comment_walk_waiting w WHERE w.comment_id BETWEEN pg_temp.u(25, 980) AND pg_temp.u(25, 984)));
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('the walk asks about them and leaves them standing meanwhile, the same rows', (SELECT array_agg(pg_temp.asked(n) ORDER BY n) FROM generate_series(980, 984) n) = ARRAY['pending owner_past', 'pending owner_past', 'pending owner_past', NULL, 'pending owner_past']
  AND (SELECT bool_and(pg_temp.claim_of(s.n) = s.id AND pg_temp.waits(s.n) IS NULL) FROM stood s));
-- new ones: without a time, with one, outright, a relative's, a shop's, on a car that is not public, two things in one comment
UPDATE public.vehicles SET is_public = false WHERE id = pg_temp.u(21, 5);
SELECT pg_temp.say(n, car, 1, t) FROM (VALUES (985, 7, 'What a sight. I owned this car and loved every mile of it. Good luck with the auction!'), (986, 7, 'I owned this car from 1985 to 1990.'), (987, 7, 'I am the previous owner of this car.'),
  (988, 7, 'This was my dad''s car.'), (989, 7, 'I worked on this car at the shop.'), (990, 5, 'I owned this car and loved every mile of it.'), (991, 7, 'I owned this car from 1985 to 1990. This was my dad''s car.')) AS x (n, car, t);
CREATE TEMP TABLE first_reading AS SELECT pg_temp.read_out(985, 986, 987, 988, 989, 990, 991) AS did;
SELECT pg_temp.ok('with a time or said outright it lands at once and nobody is asked', pg_temp.stands(986) LIKE '7 owner_past 1985%' AND pg_temp.stands(987) = '7 owner_past' AND pg_temp.asked(986) IS NULL AND pg_temp.asked(987) IS NULL);
SELECT pg_temp.ok('without one it waits for a second reading, and is asked about', (SELECT bool_and(pg_temp.stands(n) IS NULL AND pg_temp.waits(n) = 'a second reading') FROM unnest(ARRAY[985, 988, 989]) n)
  AND (SELECT array_agg(pg_temp.asked(n) ORDER BY n) FROM unnest(ARRAY[985, 988, 989]) n) = ARRAY['pending owner_past', 'pending family', 'pending shop'] AND (SELECT did ->> 'found' = '8' AND did ->> 'waiting' = '5' FROM first_reading));
SELECT pg_temp.ok('two things in one comment: the one with a time lands, the other is asked about', pg_temp.stands(991) LIKE '7 owner_past 1985%' AND pg_temp.waits(991) = 'a second reading' AND pg_temp.asked(991) = 'pending family');
SELECT pg_temp.ok('nobody is asked about what could not be filed anyway', pg_temp.waits(990) = 'public car' AND pg_temp.asked(990) IS NULL);
SELECT pg_temp.ok('the question has the sentence, the comment around it and the car in words; it names no person and no car, and says who raised it', (SELECT q.department = 'comment_ownership' AND q.question_kind = 'ownership_statement'
    AND q.subject_table = 'auction_comments' AND q.params = '{"car": "1972 Datsun 240Z", "rule": "owned-this", "relation": "owner_past", "sentence": "I owned this car and loved every mile of it.", "comment": "What a sight. I owned this car and loved every mile of it. Good luck with the auction!"}'
    AND q.vehicle_id IS NULL AND q.user_id IS NULL AND q.lifecycle -> 0 ->> 'kind' = 'raised' AND q.lifecycle -> 0 ->> 'run_id' = q.run_id::text AND q.producer_script = 'land_comment_ownership_claims'
  FROM public.evidence_judgment_requests q WHERE q.subject_id = pg_temp.u(25, 985)));
CREATE TEMP TABLE store_then AS SELECT md5(string_agg(q.xmin::text || to_jsonb(q)::text, '|' ORDER BY q.id)) AS store, pg_temp.everything() AS body FROM public.evidence_judgment_requests q;
SELECT pg_temp.read_out(980, 981, 982, 983, 984, 985, 986, 987, 988, 989, 991);
SELECT pg_temp.ok('read again before anybody has answered: no second question, and nothing else is written', (SELECT md5(string_agg(q.xmin::text || to_jsonb(q)::text, '|' ORDER BY q.id)) FROM public.evidence_judgment_requests q) = (SELECT store FROM store_then)
  AND pg_temp.everything() = (SELECT body FROM store_then));
SELECT pg_temp.ok('the switches know the kind, and the others as before', (SELECT public.evidence_judgment_ineligibility(q.id) = '{}' FROM public.evidence_judgment_requests q WHERE q.subject_id = pg_temp.u(25, 985))
  AND public.evidence_judgment_ineligibility(pg_temp.u(99, 1)) = '{no_request}' AND public.evidence_judgment_answer_problems('ownership_statement', '{}', '{"answer": "dealer"}') = '{}'
  AND (SELECT bool_and(cardinality(public.evidence_judgment_answer_problems('ownership_statement', '{}', a)) = 1) FROM unnest(ARRAY['{"answer": "maybe"}', '{"says": "owner"}', '"owner"', 'null', '{"answer": null}']::jsonb[]) a)
  AND public.evidence_judgment_answer_problems('ownership_statement', '{}', NULL) <> '{}' AND public.evidence_judgment_answer_problems('car_question', '{}', '{}') = '{car}' AND public.evidence_judgment_answer_problems('x', '{}', '{}') = ARRAY['unknown question_kind x']);
-- the answers
SELECT pg_temp.answer(985, 'owner'), pg_temp.answer(988, 'owner'), pg_temp.answer(989, 'cannot_tell'), pg_temp.answer(980, 'owner'), pg_temp.answer(981, 'dealer'), pg_temp.answer(982, 'none');
SELECT pg_temp.ok('an answer puts its comment first in line', (SELECT count(*) = 6 AND bool_and(w.waits_for = 'to be read') FROM public.comment_walk_waiting w WHERE w.next_try = '-infinity'));
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('read as an owner''s: filed; a relative''s car stays a relative''s when the reader says owner', pg_temp.stands(985) = '7 owner_past' AND pg_temp.stands(988) = '7 family');
SELECT pg_temp.ok('the reader cannot tell: not filed', pg_temp.stands(989) IS NULL);
SELECT pg_temp.ok('what stood and was confirmed is the same row still', pg_temp.claim_of(980) = (SELECT id FROM stood WHERE n = 980));
SELECT pg_temp.ok('what stood as an owner''s and was a dealer''s sale stands as that now, in the same words; the old row is superseded, not deleted', pg_temp.stands(981) = '7 dealer'
  AND (SELECT o.content_text = b.content_text AND b.is_superseded AND NOT o.structured_data ? 'relation_detail' FROM public.vehicle_observations o, public.vehicle_observations b WHERE o.id = pg_temp.claim_of(981) AND b.id = (SELECT id FROM stood WHERE n = 981)));
SELECT pg_temp.ok('what stood and is about something else is taken back', pg_temp.stands(982) IS NULL AND (SELECT o.is_superseded FROM public.vehicle_observations o WHERE o.id = (SELECT id FROM stood WHERE n = 982)));
SELECT pg_temp.ok('the question points at the claim its answer stands behind', pg_temp.linked(980) AND pg_temp.linked(981) AND pg_temp.linked(985) AND pg_temp.linked(988)
  AND (SELECT count(*) = 0 FROM public.evidence_judgment_requests q WHERE q.subject_id IN (pg_temp.u(25, 982), pg_temp.u(25, 989)) AND q.answer_observation_id IS NOT NULL));
SELECT pg_temp.ok('and nothing of it waits any more', (SELECT bool_and(pg_temp.waits(n) IS NULL) FROM unnest(ARRAY[980, 981, 982, 985, 988, 989]) n));
CREATE TEMP TABLE settled AS SELECT pg_temp.everything() AS body;
SELECT pg_temp.read_out(980, 981, 982, 985, 988, 989);
SELECT pg_temp.ok('read once more: the same, nobody is asked again', pg_temp.everything() = (SELECT body FROM settled) AND pg_temp.asked(989) = 'answered shop cannot_tell' AND pg_temp.waits(989) IS NULL);
SELECT pg_temp.answer(982, 'owner');
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('an answer put right gives the first row back', pg_temp.claim_of(982) = (SELECT id FROM stood WHERE n = 982));
UPDATE public.evidence_judgment_requests q SET status = 'withdrawn' WHERE q.subject_id = pg_temp.u(25, 988);
SELECT pg_temp.read_out(988);
SELECT pg_temp.ok('an answer that was withdrawn counts for nothing, and takes nothing back', pg_temp.stands(988) = '7 family');
-- the car becomes public: now it is asked about
UPDATE public.vehicles SET is_public = true WHERE id = pg_temp.u(21, 5);
SELECT pg_temp.read_out(990);
SELECT pg_temp.ok('asked about once it could be filed', pg_temp.waits(990) = 'a second reading' AND pg_temp.asked(990) = 'pending owner_past');
-- the comment goes to another car while its question is open
BEGIN;
UPDATE public.auction_events SET vehicle_id = pg_temp.u(21, 6), merged_from_vehicle_id = pg_temp.u(21, 3) WHERE id = pg_temp.u(23, 3);
UPDATE public.auction_comments SET vehicle_id = pg_temp.u(21, 6), merged_from_vehicle_id = pg_temp.u(21, 3) WHERE id = pg_temp.u(25, 984);
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('a claim whose question is open moves with its comment', pg_temp.stands(984) = '6 owner_past' AND pg_temp.asked(984) = 'pending owner_past');
ROLLBACK;
-- an answer that comes in while a run has that very comment in hand
UPDATE public.comment_walk_waiting SET next_try = now() WHERE comment_id = pg_temp.u(25, 990);
SELECT dblink_connect('merge', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user));
UPDATE public.auction_comments SET comment_text = 'MEANWHILE. ' || comment_text WHERE id = pg_temp.u(25, 990);
SELECT dblink_exec('merge', 'BEGIN');
SELECT dblink_exec('merge', format('UPDATE public.evidence_judgment_requests SET status = ''answered'', answer = ''{"answer": "owner"}'' WHERE subject_id = %L', pg_temp.u(25, 990)));
SELECT pg_temp.read_out(990);
SELECT dblink_disconnect('merge');
UPDATE public.auction_comments SET comment_text = replace(comment_text, 'MEANWHILE. ', '') WHERE id = pg_temp.u(25, 990);
SELECT pg_temp.ok('that run does not put it off for a day', pg_temp.stands(990) IS NULL AND (SELECT w.next_try = '-infinity' AND w.waits_for = 'to be read' FROM public.comment_walk_waiting w WHERE w.comment_id = pg_temp.u(25, 990)));
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('and the next files it', pg_temp.stands(990) = '5 owner_past');
BEGIN;
UPDATE public.auction_comments SET comment_text = 'Never mind.' WHERE id = pg_temp.u(25, 991);
SELECT pg_temp.ok('a question whose words are gone is not handed out', (SELECT public.evidence_judgment_ineligibility(q.id) = '{words_changed}' FROM public.evidence_judgment_requests q WHERE q.subject_id = pg_temp.u(25, 991)));
ROLLBACK;
SELECT pg_temp.ok('600 a day beside the other caps, and what lies two days unread is counted', (SELECT config_value = '{"car_question": 10, "ownership_statement": 600}' FROM public.platform_config WHERE config_key = 'evidence_judgment_daily_caps')
  AND (SELECT closed_at IS NULL AND count_sql LIKE '%ownership_statement%' FROM public.done_checks WHERE key = 'ownership-statements-get-read'));
SELECT format('SELECT pg_temp.ok(%L, (%s) = 0)', 'nothing is that old yet', count_sql) FROM public.done_checks WHERE key = 'ownership-statements-get-read' \gexec
UPDATE public.evidence_judgment_requests SET created_at = now() - interval '3 days' WHERE subject_id = pg_temp.u(25, 984);
SELECT format('SELECT pg_temp.ok(%L, (%s) = 1)', 'one is now', count_sql) FROM public.done_checks WHERE key = 'ownership-statements-get-read' \gexec
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.ownership_statement_ineligibility(uuid)', 'public.ownership_statement_answer_problems(jsonb)', 'public.ownership_statement_answered()', 'public.land_comment_ownership_claims(uuid[])'] LOOP
    PERFORM pg_temp.ok(f || ': no visitor and no signed-in person runs it', NOT has_function_privilege('anon', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE'));
  END LOOP;
END $$;
UPDATE public.platform_config SET config_value = config_value || '{"ownership_statement": 30}' WHERE config_key = 'evidence_judgment_daily_caps';
DELETE FROM public.comment_walk_waiting;
\ir ../migrations/20261231211500_undated_ownership_words_read_first.sql
SELECT pg_temp.ok('applied again it hands nothing over and leaves a cap somebody has changed', NOT EXISTS (SELECT 1 FROM public.comment_walk_waiting) AND (SELECT config_value ->> 'ownership_statement' = '30' FROM public.platform_config WHERE config_key = 'evidence_judgment_daily_caps'));
SELECT pg_temp.say(992, 7, 1, 'I owned this car and loved every mile of it.');
SELECT pg_temp.read_out(992);
\ir ../rollbacks/20261231211500_undated_ownership_words_read_first_down.sql
SELECT pg_temp.ok('undone: what waited for a second reading is due by the rules alone', pg_temp.waits(992) = 'to be read' AND NOT EXISTS (SELECT 1 FROM public.comment_walk_waiting w WHERE w.waits_for = 'a second reading'));
\ir ../rollbacks/20261231211500_undated_ownership_words_read_first_down.sql
SELECT pg_temp.ok('undone: the writer, its note and the rules are what they were; the switches do not know the kind; the cap is gone and the count closed',
  (SELECT p.prosrc = b.prosrc AND obj_description(p.oid, 'pg_proc') = b.says FROM pg_proc p JOIN bodies_then b USING (oid)) AND NOT EXISTS (SELECT 1 FROM public.evidence_claim_patterns e JOIN marks_then m USING (id) WHERE to_jsonb(e) <> m.body)
  AND public.evidence_judgment_answer_problems('ownership_statement', '{}', '{}') = ARRAY['unknown question_kind ownership_statement'] AND (SELECT config_value = '{"car_question": 10}' FROM public.platform_config WHERE config_key = 'evidence_judgment_daily_caps')
  AND (SELECT closed_at IS NOT NULL FROM public.done_checks WHERE key = 'ownership-statements-get-read') AND to_regprocedure('public.ownership_statement_answered()') IS NULL
  AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_ownership_statement_answered'));
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('and the rules alone decide again: what an answer had held back or renamed stands as they read it', pg_temp.stands(992) = '7 owner_past' AND pg_temp.stands(981) = '7 owner_past');
DELETE FROM public.done_checks WHERE key = 'ownership-statements-get-read';
DELETE FROM public.platform_config WHERE config_key = 'evidence_judgment_daily_caps';
DROP TABLE public.evidence_judgment_requests, stood, bodies_then, marks_then, first_reading, store_then, settled;
DROP FUNCTION pg_temp.asked(integer), pg_temp.answer(integer, text), pg_temp.linked(integer), pg_temp.claim_of(integer), pg_temp.read_out(integer[]);
\ir ../rollbacks/20261231204500_comment_rules_read_before_the_claim_down.sql
\ir ../rollbacks/20261231204500_comment_rules_read_before_the_claim_down.sql
SELECT pg_temp.ok('its undo gives back the rules and the reader', pg_temp.wrong(false) IS NULL AND NOT EXISTS (SELECT 1 FROM public.evidence_claim_patterns e JOIN rules_then b USING (id) WHERE to_jsonb(e) <> b.body));
TRUNCATE tells;
INSERT INTO tells TABLE told_before;
DROP TABLE rules_then, told_before;
\ir ../rollbacks/20261231173500_comment_rules_tell_other_cars_down.sql
\ir ../rollbacks/20261231173500_comment_rules_tell_other_cars_down.sql
SELECT pg_temp.ok('its undo gives back the rules and the reader', pg_temp.wrong(false) IS NULL AND pg_temp.told('I sold this car to Mr. Becker in 2005.') = 'I sold this car to Mr.'
  AND NOT EXISTS (SELECT 1 FROM public.evidence_claim_patterns e JOIN rules_before b USING (id) WHERE to_jsonb(e) <> b.body));
SELECT public.comment_ownership_walk(5000, 1000);
DROP FUNCTION pg_temp.wrong(boolean), pg_temp.told(text);
\ir ../rollbacks/20261231121500_comments_read_once_down.sql
-- all read once more, so that what stands is what the rules of the first file say
UPDATE public.comment_walks SET down_to = '-infinity', landed_before = 'infinity', after_id = NULL, done_at = NULL WHERE reader = 'ownership';
SELECT public.comment_ownership_walk(5000, 1000);

-- 13. The undo, what it leaves, and the file once more.
CREATE TEMP TABLE standing AS SELECT pg_temp.everything() AS body, (SELECT count(*) FROM public.vehicle_observations) AS n;
DROP FUNCTION pg_temp.w();
\ir ../rollbacks/20261231085500_comment_ownership_claims_down.sql
SELECT pg_temp.ok('undone: no function, table, trigger or job of it, one name fewer on the list, its count closed', to_regprocedure('public.land_comment_ownership_claims(uuid[])') IS NULL
  AND to_regprocedure('public.comment_ownership_walk(integer, integer)') IS NULL AND to_regprocedure('public.comment_ownership_check()') IS NULL AND to_regprocedure('public.claims_follow_their_comment()') IS NULL
  AND to_regclass('public.comment_walks') IS NULL AND to_regclass('public.comment_walk_waiting') IS NULL AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_claims_follow_their_comment') AND NOT EXISTS (SELECT 1 FROM cron.job)
  AND (SELECT config_value -> 'jobs' = '["vehicle-parse-repair"]' FROM public.platform_config) AND (SELECT closed_at IS NOT NULL FROM public.done_checks) AND NOT EXISTS (SELECT 1 FROM public.job_assay_readings));
SELECT pg_temp.ok('undone: the guard and the undo of a merge are what they were, word for word, note included', (SELECT count(*) = 2 AND bool_and(pg_get_functiondef(p.oid) = b.def AND obj_description(p.oid, 'pg_proc') IS NOT DISTINCT FROM b.says)
  FROM claims_before b JOIN pg_proc p USING (proname)));
SELECT pg_temp.ok('undone: the claims stand', pg_temp.everything() = (SELECT body FROM standing));
-- why the undo of a merge had to change: without it, a claim that came along stops it
INSERT INTO public.vehicle_merge_proposals (id, primary_vehicle_id, duplicate_vehicle_id) VALUES (pg_temp.u(26, 3), pg_temp.u(21, 8), pg_temp.u(21, 2));
SELECT pg_temp.merge_cars(pg_temp.u(21, 2), pg_temp.u(21, 8), true);
SELECT pg_temp.refused('without this migration a claim that came along with a merge stops its undo', format('SELECT public.unmerge_vehicle(%L)', pg_temp.u(26, 3)), 'immutable testimony');
\ir ../migrations/20261231085500_comment_ownership_claims.sql
CREATE FUNCTION pg_temp.w() RETURNS public.comment_walks LANGUAGE sql AS $$ SELECT x FROM public.comment_walks x WHERE x.reader = 'ownership' $$;
SELECT pg_temp.ok('with it, it goes through', public.unmerge_vehicle(pg_temp.u(26, 3)) = '{"observations": 0, "events": 1, "comments": 1}');
UPDATE public.vehicles SET is_public = true;
SELECT public.comment_ownership_walk(5000, 1000);
SELECT pg_temp.ok('applied again it reads everything again, finds what stands and adds nothing; its count is open again', (SELECT count(*) FROM public.vehicle_observations) = (SELECT n FROM standing) AND (SELECT landed_n = 0 AND found_n = (SELECT count(*) FROM public.vehicle_observations o WHERE NOT o.is_superseded)
  AND done_at IS NOT NULL FROM pg_temp.w()) AND pg_temp.stands(4) LIKE '2 %, 2 %' AND (SELECT closed_at IS NULL FROM public.done_checks));
\echo comment_ownership_claims: ok
