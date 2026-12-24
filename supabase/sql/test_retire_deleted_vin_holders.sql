-- Isolated PostgreSQL 17 contract for 20261224070000_retire_deleted_vin_holders.sql. Synthetic rows only; never production.
-- Run in an empty, disposable dm_refinement_* database from the repo root:
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_deleted_holder -f supabase/sql/test_retire_deleted_vin_holders.sql
-- The merge, the unmerge, the VIN writer, the VIN uniqueness trigger and the held-VIN verdict are the migrations' own bodies, not stand-ins.
--   * only an empty holder of the 2026-03-10 batch, claimed by one live car with the same year, make and model, passes the verdict;
--   * the held-VIN and short-number paths are handed none of these pairs, and the reading passes at 0.90;
--   * a fold merges the deleted row into the live car and fills the VIN; a dry run writes nothing; a failed pair leaves nothing behind;
--   * the undo gives back the deleted row with its first deleted_at, status and VIN, and blanks the live car's VIN.
\set ON_ERROR_STOP on
\ir test_merge_into_primary_contract.sql

ALTER TABLE public.vehicles ADD COLUMN year int, ADD COLUMN make text, ADD COLUMN model text, ADD COLUMN trim text, ADD COLUMN mileage int,
  ADD COLUMN color text, ADD COLUMN interior_color text, ADD COLUMN transmission text, ADD COLUMN engine_size text, ADD COLUMN body_style text,
  ADD COLUMN is_public boolean DEFAULT true, ADD COLUMN data_quality_flags jsonb, ADD COLUMN profile_origin text, ADD COLUMN origin_metadata jsonb,
  ADD COLUMN listing_kind text;
ALTER TABLE public.vehicle_events ADD COLUMN event_status text, ADD COLUMN ended_at timestamptz, ADD COLUMN final_price numeric,
  ADD COLUMN seller_identifier text, ADD COLUMN metadata jsonb;
ALTER TABLE public.vehicle_observations ADD COLUMN content_text text, ADD COLUMN structured_data jsonb, ADD COLUMN property_id uuid;
ALTER TABLE public.merge_proposals ADD COLUMN detection_source text, ADD COLUMN ai_decision text, ADD COLUMN ai_confidence numeric,
  ADD COLUMN ai_reasoning text, ADD COLUMN preferred_primary text, ADD COLUMN created_at timestamptz DEFAULT now(), ADD COLUMN match_tier int,
  ADD COLUMN match_reason text, ADD COLUMN confidence numeric, ADD COLUMN ai_verified boolean DEFAULT false, ADD COLUMN human_verified boolean DEFAULT false,
  ADD COLUMN proposed_by text, ADD COLUMN reviewed_at timestamptz, ADD COLUMN reviewed_by text, ADD COLUMN identity_basis text,
  ADD COLUMN identity_evidence jsonb, ADD COLUMN executed_at timestamptz;
ALTER TABLE public.vehicle_merge_proposals ADD COLUMN match_reasoning jsonb, ADD COLUMN ai_summary text, ADD COLUMN recommended_primary uuid,
  ADD COLUMN recommendation_reason text;
CREATE TABLE public.field_evidence (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE CASCADE, field_name text, proposed_value text,
  source_type text, status text DEFAULT 'pending', supporting_signals jsonb, created_at timestamptz DEFAULT now());
CREATE TABLE public.superseded_rows (source_table text, row_id uuid, row_data jsonb, asserted_by text, source jsonb, reason text);
CREATE TABLE public.canonical_makes (canonical_name text, display_name text);
CREATE FUNCTION public.normalize_make(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT lower(btrim(t)) $$;
CREATE TABLE IF NOT EXISTS public.payment_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), scope_type text, scope_id uuid);
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['deal_jackets', 'journal_entries', 'qb_transactions', 'work_orders', 'vehicle_contributors', 'user_vehicle_links',
    'vehicle_user_relationships', 'organization_vehicles', 'image_sets', 'vehicle_resolver_aliases', 'vehicle_listings',
    'vehicle_builder_attribution', 'vehicle_field_sources'] LOOP
    EXECUTE format('CREATE TABLE IF NOT EXISTS public.%I (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, user_id uuid, role text,
      link_type text, organization_id uuid, relationship_type text, alias text, alias_type text, status text, field_name text)', t);
  END LOOP;
END $$;
-- The live indexes and trigger that let a deleted row hold a VIN.
CREATE UNIQUE INDEX vehicles_vin_unique_17char_v2 ON public.vehicles (vin) WHERE vin IS NOT NULL AND length(vin) = 17 AND status IS DISTINCT FROM 'merged';
CREATE UNIQUE INDEX vehicles_vin_unique_short_v2 ON public.vehicles (vin, make) WHERE vin IS NOT NULL AND length(vin) < 17 AND status IS DISTINCT FROM 'merged';
DROP TRIGGER IF EXISTS trg_enforce_vin_uniqueness ON public.vehicles;
CREATE TRIGGER trg_enforce_vin_uniqueness BEFORE INSERT OR UPDATE OF vin ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.enforce_vin_uniqueness();

CREATE FUNCTION public.vin_check_digit_ok(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT p !~ '^1BAD' $$;
CREATE FUNCTION public.vin_model_year_pos10(p_vin text) RETURNS integer LANGUAGE sql IMMUTABLE AS $$ SELECT 1994 $$;
CREATE FUNCTION public.extract_platform_image_key(p_url text) RETURNS TABLE(platform text, image_key text) LANGUAGE sql IMMUTABLE AS $$
  SELECT 'ebay'::text, substring(p_url FROM '/g/([^/]+)/') WHERE p_url LIKE '%/g/%' $$;

\ir ../migrations/20261021180000_propose_vehicle_merge_writer.sql
\ir ../migrations/20261223190000_correct_vehicle_vin_printed_letter_o.sql
\ir ../migrations/20261223030000_fold_held_vin_pairs.sql
\ir ../migrations/20261223140000_held_vin_evidence_files_a_pair.sql
\ir ../migrations/20261223170000_held_serial_files_a_pair.sql
DROP FUNCTION public.fold_held_vin_pairs(boolean, integer, uuid);
\ir ../migrations/20261223200000_pair_readers_pass_unread_guesses.sql
\ir ../migrations/20261224060000_short_serial_pairs.sql
CREATE TEMP TABLE dh_before AS SELECT oid, md5(prosrc) AS h FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prokind = 'f';
\ir ../migrations/20261224070000_retire_deleted_vin_holders.sql
SET statement_timeout = '60s';
SET lock_timeout = '5s';
SELECT pg_temp.ok('no function that was there before is changed', count(*) > 20 AND bool_and(md5(p.prosrc) = b.h)) FROM dh_before b LEFT JOIN pg_proc p USING (oid);
SELECT pg_temp.ok('all eight functions are service_role only', count(*) = 8 AND bool_and(has_function_privilege('service_role', p.oid, 'EXECUTE')
    AND NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')))
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND NOT EXISTS (SELECT 1 FROM dh_before b WHERE b.oid = p.oid);

-- Pair k: live car l(k), deleted holder h(k). l(k) states h(k)'s VIN, except 7, which states the VIN of pair 6's holder.
CREATE FUNCTION pg_temp.l(k int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('dddddddd-0000-4000-8000-' || lpad(k::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.h(k int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('eeeeeeee-0000-4000-8000-' || lpad(k::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.n(k int) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN k = 15 THEN '1BADZZ96ZRS800015' ELSE 'WP0ZZZ96ZRS8' || lpad(k::text, 5, '0') END $$;
CREATE TEMP TABLE dh_pair (k int PRIMARY KEY, what text, why text);
INSERT INTO dh_pair VALUES (1, 'the plain case', NULL), (2, 'another model', 'model'), (3, 'the holder has an event', 'holder_has_history'),
  (5, 'deleted on another day', 'holder_not_of_batch'), (6, 'the first of two claimants', 'claimed_twice'), (7, 'the second of two claimants', 'claimed_twice'),
  (9, 'another year', 'year'), (10, 'the holder has a receipt by scope', 'holder_has_history'), (11, 'read as another car', NULL), (12, 'read with doubt', NULL),
  (13, 'the holder gains a photo before the fold', NULL), (14, 'the VIN write fails', NULL), (15, 'a check digit that fails', 'vin_check_digit'),
  (16, 'the live car has an owner', 'owned'), (17, 'an active holder', NULL);
INSERT INTO vehicles (id, year, make, model, status, uploaded_by, image_count)
  SELECT pg_temp.l(k), CASE k WHEN 9 THEN 1990 ELSE 1994 END, 'Porsche', CASE k WHEN 2 THEN '968' ELSE '911 Turbo' END, 'active',
         CASE k WHEN 16 THEN pg_temp.l(999) END, 0 FROM dh_pair;
INSERT INTO vehicles (id, year, make, model, vin, status, is_public, deleted_at, data_quality_flags, listing_url, image_count)
  SELECT pg_temp.h(k), 1994, 'Porsche', '911 Turbo', pg_temp.n(k), CASE k WHEN 17 THEN 'active' ELSE 'inactive' END, false,
         CASE k WHEN 5 THEN '2026-02-11 09:00+00' ELSE '2026-03-10 18:00+00' END::timestamptz,
         '{"flag_reason":"conceptcarz_event_sparse_data"}', 'conceptcarz://event/' || k, 0 FROM dh_pair WHERE k <> 7;
-- 4: another deletion reason. 8: a holder that is live, which is the held-VIN path's pair. 18: the live car is itself deleted.
INSERT INTO vehicles (id, year, make, model, status, deleted_at)
  SELECT pg_temp.l(k), 1994, 'Porsche', '911 Turbo', 'active', CASE k WHEN 18 THEN now() END FROM unnest(ARRAY[4, 8, 18]) k;
INSERT INTO vehicles (id, year, make, model, vin, status, deleted_at, data_quality_flags) SELECT pg_temp.h(k), 1994, 'Porsche', '911 Turbo', pg_temp.n(k), 'inactive',
  CASE WHEN k <> 8 THEN '2026-03-10 18:00+00'::timestamptz END, jsonb_build_object('flag_reason', CASE k WHEN 4 THEN 'wrong_car' ELSE 'conceptcarz_event_sparse_data' END)
  FROM unnest(ARRAY[4, 8, 18]) k;
INSERT INTO vehicle_events (id, vehicle_id, source_platform, source_listing_id) VALUES (gen_random_uuid(), pg_temp.h(3), 'bonhams', 'lot-3');
INSERT INTO receipts (scope_type, scope_id) VALUES ('vehicle', pg_temp.h(10)::text);
SELECT pg_temp.ok('today the deleted row refuses the VIN on the live car', (SELECT r ->> 'status' = 'held_by' FROM correct_vehicle_vin(pg_temp.l(1), NULL, pg_temp.n(1),
  jsonb_build_object('type', 'lot_page', 'ref', '1', 'chassis_text', pg_temp.n(1), 'url', 'https://example.test/lot/1', 'fill_empty', 'true', 'asserted_by', 'test'),
  'the lot page states this VIN') r));
INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type, supporting_signals)
  SELECT pg_temp.l(k), 'vin', pg_temp.n(CASE k WHEN 7 THEN 6 ELSE k END), 'bonhams', jsonb_build_object('url', 'https://example.test/lot/' || k)
    FROM (SELECT k FROM dh_pair UNION SELECT unnest(ARRAY[4, 8, 18])) x;
SELECT pg_temp.ok('the evidence trigger pairs only the live holder', array_agg(vehicle_a_id) = ARRAY[pg_temp.l(8)]) FROM merge_proposals WHERE detection_source LIKE 'field_evidence%';

SELECT pg_temp.ok('the call files each claim on a deleted row of the batch', file_deleted_holder_pairs(array_agg(pg_temp.l(k))) = 15) FROM generate_series(1, 18) k;
SELECT pg_temp.ok('a second call files nothing', file_deleted_holder_pairs(array_agg(pg_temp.l(k))) = 0) FROM generate_series(1, 18) k;
SELECT pg_temp.ok('another deletion reason, a live holder and a deleted car are not filed', NOT EXISTS (SELECT 1 FROM merge_proposals
  WHERE detection_source = 'field_evidence_deleted_holder' AND vehicle_a_id IN (pg_temp.l(4), pg_temp.l(8), pg_temp.l(18))));
SELECT pg_temp.ok(format('pair %s (%s): %s', k, what, coalesce(why, 'same car')), v -> 'failed' = CASE WHEN why IS NULL THEN '[]' ELSE jsonb_build_array(why) END)
  FROM (SELECT p.*, deleted_holder_verdict(pg_temp.l(k), pg_temp.h(CASE k WHEN 7 THEN 6 ELSE k END)) v FROM dh_pair p) x ORDER BY k;
SELECT pg_temp.ok('a deleted live car and a live holder fail', deleted_holder_verdict(pg_temp.l(18), pg_temp.h(18)) -> 'failed' ? 'live_car_not_live'
  AND deleted_holder_verdict(pg_temp.l(8), pg_temp.h(8)) -> 'failed' ? 'holder_not_of_batch' AND deleted_holder_verdict(pg_temp.l(1), pg_temp.l(1)) ->> 'class' = 'undecided');
DO $$ BEGIN PERFORM file_deleted_holder_pairs(array_fill(pg_temp.l(1), ARRAY[501])); RAISE EXCEPTION 'Contract failed: 501 ids were taken';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'PASS 501 ids are refused'; END $$;

-- Every table that a merge moves counts as history: one row in it makes the holder not empty.
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['vehicle_images', 'vehicle_observations', 'vehicle_events', 'auction_events', 'auction_comments', 'observation_discoveries', 'timeline_events',
    'bat_listings', 'comment_discoveries', 'description_discoveries', 'receipts', 'deal_jackets', 'journal_entries', 'qb_transactions', 'work_orders',
    'vehicle_user_permissions', 'vehicle_contributors', 'user_vehicle_links', 'vehicle_user_relationships', 'organization_vehicles', 'image_sets',
    'vehicle_resolver_aliases', 'vehicle_listings', 'vehicle_builder_attribution', 'vehicle_field_sources'] LOOP
    BEGIN
      EXECUTE format('INSERT INTO public.%I (id, vehicle_id) VALUES (gen_random_uuid(), $1)', t) USING pg_temp.h(1);
      IF NOT deleted_holder_has_history(pg_temp.h(1)) THEN RAISE EXCEPTION 'Contract failed: a row in % is not seen', t; END IF;
      RAISE EXCEPTION USING ERRCODE = 'ZZ001';
    EXCEPTION WHEN SQLSTATE 'ZZ001' THEN NULL; END;
  END LOOP;
  INSERT INTO work_sessions (vehicle_id, start_time) VALUES (pg_temp.h(1), now());
  IF NOT deleted_holder_has_history(pg_temp.h(1)) THEN RAISE EXCEPTION 'Contract failed: work_sessions'; END IF;
  DELETE FROM work_sessions WHERE vehicle_id = pg_temp.h(1);
  INSERT INTO payment_events (scope_type, scope_id) VALUES ('vehicle', pg_temp.h(1));
  IF NOT deleted_holder_has_history(pg_temp.h(1)) THEN RAISE EXCEPTION 'Contract failed: payment_events'; END IF;
  DELETE FROM payment_events;
  IF deleted_holder_has_history(pg_temp.h(1)) THEN RAISE EXCEPTION 'Contract failed: an empty row has history'; END IF;
  RAISE NOTICE 'PASS each of the tables a merge moves counts as history';
END $$;

-- Reading.
CREATE TEMP TABLE dh_batch AS SELECT deleted_holder_read_batch(50) AS j;
CREATE TEMP TABLE dh_read AS SELECT p.k, (x ->> 'pair_id')::uuid AS pair_id, x FROM dh_batch, jsonb_array_elements(j -> 'pairs') x
  JOIN merge_proposals m ON m.id = (x ->> 'pair_id')::uuid JOIN dh_pair p ON pg_temp.l(p.k) = m.vehicle_a_id;
SELECT pg_temp.ok('the reader is handed the sound pairs', array_agg(k ORDER BY k) = ARRAY[1, 11, 12, 13, 14, 17]) FROM dh_read;
SELECT pg_temp.ok('and the others are counted by reason', j ->> 'seen' = '15' AND j -> 'undecided' = '{"model":1,"year":1,"owned":1,"claimed_twice":2,"vin_check_digit":1,"holder_has_history":2,"holder_not_of_batch":1}') FROM dh_batch;
SELECT pg_temp.ok('each side carries where it comes from', x -> 'a' ->> 'lot_page' = 'https://example.test/lot/1' AND x -> 'b' ->> 'source_line' = 'conceptcarz://event/1') FROM dh_read WHERE k = 1;
SELECT pg_temp.ok('the other two readers are handed none', NOT EXISTS (SELECT 1 FROM (SELECT held_vin_read_batch(50) j UNION ALL SELECT short_serial_read_batch(50)) r,
  jsonb_array_elements(r.j -> 'pairs') x JOIN dh_read d ON d.pair_id = (x.value ->> 'pair_id')::uuid));
SELECT pg_temp.ok('readings are kept by decision', array_agg(record_deleted_holder_reading(pair_id, CASE k WHEN 11 THEN 'SKIP' ELSE 'MERGE' END,
  CASE k WHEN 12 THEN 0.80 ELSE 0.95 END, 'the lot page and the row name one car', 'claude-sonnet-5-5') ORDER BY k)
  = ARRAY['approved', 'rejected', 'pending', 'approved', 'approved', 'approved']) FROM dh_read;
SELECT pg_temp.ok('a pair is read once', record_deleted_holder_reading(pair_id, 'MERGE', 0.99, 'the same car once more', 'claude-sonnet-5-5') = 'already_proposed') FROM dh_read WHERE k = 1;
SELECT pg_temp.ok('a pair that fails the verdict cannot be recorded', record_deleted_holder_reading(m.id, 'MERGE', 0.99, 'the same car, says the reader', 'claude-sonnet-5-5') = 'changed_since_read')
  FROM merge_proposals m WHERE m.vehicle_a_id = pg_temp.l(2) AND m.detection_source = 'field_evidence_deleted_holder';
SELECT pg_temp.ok('nothing read is handed out again', deleted_holder_read_batch(50) -> 'pairs' = '[]');

-- Fold. Between reading and fold, 13's holder gains a photo; 14's VIN write is refused after its merge.
INSERT INTO vehicle_images (id, vehicle_id, image_url) VALUES (gen_random_uuid(), pg_temp.h(13), 'https://example.test/13.jpg');
CREATE FUNCTION public.refuse_vin_14() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
  IF NEW.id = 'dddddddd-0000-4000-8000-000000000014' THEN RAISE EXCEPTION 'refused for the test'; END IF; RETURN NEW; END $$;
CREATE TRIGGER refuse_vin_14 BEFORE UPDATE OF vin ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.refuse_vin_14();
CREATE FUNCTION pg_temp.dh_state(p_k int[]) RETURNS text LANGUAGE sql AS $$
  SELECT md5(string_agg(j, '|' ORDER BY j)) FROM (
    SELECT to_jsonb(v)::text j FROM vehicles v WHERE p_k IS NULL OR v.id IN (SELECT pg_temp.l(k) FROM unnest(p_k) k UNION SELECT pg_temp.h(k) FROM unnest(p_k) k)
    UNION ALL SELECT to_jsonb(m)::text FROM merge_proposals m WHERE p_k IS NULL OR m.vehicle_a_id IN (SELECT pg_temp.l(k) FROM unnest(p_k) k UNION SELECT pg_temp.h(k) FROM unnest(p_k) k)
    UNION ALL SELECT to_jsonb(p)::text FROM vehicle_merge_proposals p WHERE p_k IS NULL OR p.primary_vehicle_id IN (SELECT pg_temp.l(k) FROM unnest(p_k) k)
    UNION ALL SELECT to_jsonb(s)::text FROM superseded_rows s WHERE p_k IS NULL OR s.row_id IN (SELECT pg_temp.l(k) FROM unnest(p_k) k)) x $$;
CREATE TEMP TABLE dh_was AS SELECT pg_temp.dh_state(NULL) AS everything, pg_temp.dh_state(ARRAY[13, 14]) AS failed, (SELECT to_jsonb(v) FROM vehicles v WHERE id = pg_temp.h(1)) AS h1,
  (SELECT to_jsonb(v) FROM vehicles v WHERE id = pg_temp.l(1)) AS l1;
CREATE TEMP TABLE dh_dry AS SELECT fold_deleted_holder_pairs(false, 50) AS r;
SELECT pg_temp.ok('a dry run counts and writes nothing', r ->> 'approved_seen' = '4' AND r -> 'merged' = '[]' AND everything = pg_temp.dh_state(NULL)) FROM dh_dry, dh_was;
SELECT pg_temp.ok('the other folds take none of them', NOT EXISTS (SELECT 1 FROM vehicles WHERE id::text LIKE 'eeeeeeee%' AND merged_into_vehicle_id IS NOT NULL))
  FROM (SELECT fold_held_vin_pairs(true, 50), fold_short_serial_pairs(true, 50)) x;
SELECT set_config('app.writer', 'the caller', false);
CREATE TEMP TABLE dh_wet AS SELECT fold_deleted_holder_pairs(true, 50) AS r;
SELECT pg_temp.ok('the fold merges two and skips two', jsonb_array_length(r -> 'merged') = 2 AND jsonb_array_length(r -> 'skipped') = 2) FROM dh_wet;
SELECT pg_temp.ok('the caller''s writer name is given back', current_setting('app.writer') = 'the caller');
SELECT pg_temp.ok(format('pair %s: the deleted row points at the live car, which has the VIN', k), h.merged_into_vehicle_id = l.id AND h.status = 'merged' AND h.deleted_at IS NOT NULL
    AND l.vin = pg_temp.n(k) AND l.deleted_at IS NULL AND l.status = 'active' AND l.is_public)
  FROM unnest(ARRAY[1, 17]) k JOIN vehicles h ON h.id = pg_temp.h(k) JOIN vehicles l ON l.id = pg_temp.l(k);
SELECT pg_temp.ok('the proposal is this fold''s own, merged, with its journal and what the undo needs', count(*) = 2 AND bool_and(status = 'merged' AND merge_journal IS NOT NULL
    AND detected_by = 'fold_deleted_holder_pairs' AND (match_reasoning ->> 'holder_deleted_at')::timestamptz = '2026-03-10 18:00+00' AND match_reasoning ->> 'holder_status' = pre_merge_dup_status))
  FROM vehicle_merge_proposals WHERE primary_vehicle_id IN (pg_temp.l(1), pg_temp.l(17));
SELECT pg_temp.ok('the reading is marked executed', count(*) = 2) FROM merge_proposals WHERE detection_source = 'deleted_holder_v1' AND status = 'executed';
SELECT pg_temp.ok('the VIN cites the lot page', source ->> 'url' = 'https://example.test/lot/1' AND asserted_by = 'fold_deleted_holder_pairs') FROM superseded_rows WHERE row_id = pg_temp.l(1);
SELECT pg_temp.ok('a holder that gained a photo is skipped', r -> 'skipped' @> jsonb_build_array(jsonb_build_object('live', pg_temp.l(13), 'why', 'verdict ["holder_has_history"]'))) FROM dh_wet;
SELECT pg_temp.ok('a failed VIN write is reported and its merge rolled back', r -> 'skipped' @> jsonb_build_array(jsonb_build_object('live', pg_temp.l(14), 'why', 'refused for the test'))
  AND failed = pg_temp.dh_state(ARRAY[13, 14])) FROM dh_wet, dh_was;

-- Undo.
CREATE TEMP TABLE dh_pid AS SELECT id FROM vehicle_merge_proposals WHERE primary_vehicle_id = pg_temp.l(1);
SELECT pg_temp.ok('unmerge_vehicle alone refuses this pair', unmerge_vehicle(id, 'a plain unmerge is refused') ->> 'error' = 'vin_shared') FROM dh_pid;
DO $$ BEGIN PERFORM undo_deleted_holder_fold(id, 'short') FROM dh_pid; RAISE EXCEPTION 'Contract failed: an undo without a reason ran';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'PASS an undo needs its reason'; END $$;
SELECT undo_deleted_holder_fold(id, 'the two are different cars') FROM dh_pid;
SELECT pg_temp.ok('the undo gives the deleted row back as it was', to_jsonb(v) - 'updated_at' = h1 - 'updated_at') FROM vehicles v, dh_was WHERE v.id = pg_temp.h(1);
SELECT pg_temp.ok('and the live car without its VIN', to_jsonb(v) - 'updated_at' = l1 - 'updated_at') FROM vehicles v, dh_was WHERE v.id = pg_temp.l(1);
SELECT pg_temp.ok('the caller''s writer name is given back after the undo', current_setting('app.writer') = 'the caller');
SELECT pg_temp.ok('the undone pair is never folded again', fold_deleted_holder_pairs(true, 50) -> 'merged' = '[]' AND deleted_holder_verdict(pg_temp.l(1), pg_temp.h(1)) -> 'failed' ? 'decided_before');
DO $$ BEGIN PERFORM undo_deleted_holder_fold(id, 'the two are different cars') FROM dh_pid; RAISE EXCEPTION 'Contract failed: a second undo ran';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'PASS an undo runs once'; END $$;
SELECT 'retire deleted VIN holders contract passed' AS result;
