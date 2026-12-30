-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_board_record -f this-file.sql
-- Contract for 20261231005300_held_vin_fold_waits_for_board_record.sql. Runs the held-VIN contracts first.
--   * a VIN filed on the board's row files the pair, and the reader may answer it while the lot runs;
--   * before the migration that pair merges while the lot runs, and the next board pass inserts a second row for the lot;
--   * after it the pair waits while the board or the watcher holds the lot, and only then: a close that names the row does not hold it;
--   * board_record_pair_ready() is true only while the fold waits and the close header reads a merged record;
--   * the wait changes no row, the pair stays approved, and it merges once nothing reads the row;
--   * a pair that is no board record merges as before; a second run and the undo behave.
\ir test_same_vin_reference_fold.sql
ALTER TABLE public.vehicles ADD COLUMN sale_status text, ADD COLUMN listing_url text;
CREATE UNIQUE INDEX ON public.vehicles (listing_url) WHERE deleted_at IS NULL AND listing_url IS NOT NULL;
ALTER TABLE public.vehicle_observations ADD COLUMN vehicle_match_signals jsonb;
CREATE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$ BEGIN RETURN NULL; END $$;
CREATE TABLE public.monitored_auctions (vehicle_id uuid REFERENCES public.vehicles(id), is_live boolean, auction_end_time timestamptz);

-- Pair k: the car v(1000+k) with the VIN, the board's row v(1100+k) for its new lot.
CREATE TEMP TABLE bp (k int PRIMARY KEY, what text, sale_status text, watched boolean, close_names int, why text, ended interval);
INSERT INTO bp (k, what, sale_status, watched, close_names, why) VALUES
  (1, 'on the board', 'auction_live', NULL, NULL, 'lot still running'),
  (2, 'off the board, still watched', 'ended', true, NULL, 'lot still running'),
  (3, 'closed, the car''s close names it', 'ended', false, 3, NULL),
  (4, 'closed, nothing reads it', 'ended', false, NULL, NULL),
  (5, 'closed but still on the board', 'auction_live', false, 5, 'lot still running'),
  (6, 'no board record', NULL, NULL, NULL, NULL),
  (7, 'before the migration', 'auction_live', true, NULL, NULL);
INSERT INTO bp VALUES
  (8, 'the clock ran out an hour ago and bidding may go on', 'not_sold', false, NULL, 'lot still running', '1 hour'),
  (9, 'ended over a day ago', 'not_sold', false, NULL, NULL, '25 hours');
INSERT INTO vehicles (id, year, make, model, vin) SELECT pg_temp.v(1000 + k), 2004, 'Ford', 'Mustang', pg_temp.navin(500 + k) FROM bp;
INSERT INTO vehicles (id, year, make, model, sale_status, listing_url)
  SELECT pg_temp.v(1100 + k), 2004, 'FORD', 'Mustang GT', sale_status, 'https://bringatrailer.com/listing/lot-' || k FROM bp;
INSERT INTO monitored_auctions SELECT pg_temp.v(1100 + k), watched, now() - ended FROM bp WHERE watched IS NOT NULL;
INSERT INTO vehicle_observations (vehicle_id, kind, extraction_method, is_superseded, vehicle_match_signals)
  SELECT pg_temp.v(1000 + k), 'sale_result', 'bat_public_live_v1', false, jsonb_build_object('monitor_vehicle_id', pg_temp.v(1100 + close_names))
    FROM bp WHERE close_names IS NOT NULL;

-- What extract-bat-core writes, and the reader's answer.
INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type) SELECT pg_temp.v(1100 + k), 'vin', pg_temp.navin(500 + k), 'bat' FROM bp;
SELECT pg_temp.ok('the VIN on the board record files the pair', count(*) = 9) FROM bp JOIN merge_proposals m
  ON m.vehicle_a_id = pg_temp.v(1100 + k) AND m.vehicle_b_id = pg_temp.v(1000 + k) AND m.status = 'pending' AND m.detection_source = 'field_evidence_pending_vin';
SELECT pg_temp.ok('the reader may answer while the lot runs', bool_and(record_held_vin_reading(m.id, 'MERGE', 0.97, 'same VIN, year and model', 'claude-sonnet-5-5') = 'approved'))
  FROM bp JOIN merge_proposals m ON m.vehicle_a_id = pg_temp.v(1100 + k) AND m.vehicle_b_id = pg_temp.v(1000 + k);
CREATE FUNCTION pg_temp.fold_one(n int) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r jsonb; v_id uuid; v_before uuid;
BEGIN
  SELECT id INTO v_id FROM merge_proposals WHERE vehicle_a_id = pg_temp.v(1000 + n) AND vehicle_b_id = pg_temp.v(1100 + n);
  SELECT id INTO v_before FROM merge_proposals WHERE id < v_id ORDER BY id DESC LIMIT 1;
  r := fold_held_vin_pairs(true, 1, v_before);
  IF (r ->> 'last')::uuid IS DISTINCT FROM v_id THEN RAISE EXCEPTION 'took another pair: %', r; END IF;
  RETURN r -> 'skipped' -> 0 ->> 'why';
END $$;
CREATE FUNCTION pg_temp.merged(n int) RETURNS boolean LANGUAGE sql AS $$
  SELECT merged_into_vehicle_id IS NOT DISTINCT FROM pg_temp.v(1000 + n) AND deleted_at IS NOT NULL FROM vehicles WHERE id = pg_temp.v(1100 + n) $$;

DO $$ BEGIN PERFORM pg_temp.ok('before: a running lot merges', pg_temp.fold_one(7) IS NULL); END $$;
SELECT pg_temp.ok('and its board row is deleted', pg_temp.merged(7));
INSERT INTO vehicles (id, year, make, model, sale_status, listing_url) VALUES (pg_temp.v(1199), 2004, 'FORD', 'Mustang GT', 'auction_live', 'https://bringatrailer.com/listing/lot-7')
  ON CONFLICT (listing_url) WHERE deleted_at IS NULL AND listing_url IS NOT NULL DO NOTHING;
SELECT pg_temp.ok('so the next board pass makes it again', EXISTS (SELECT 1 FROM vehicles WHERE id = pg_temp.v(1199)));

CREATE TEMP TABLE body AS SELECT pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure) AS was;
\ir ../migrations/20261231005300_held_vin_fold_waits_for_board_record.sql
CREATE TEMP TABLE body_after AS SELECT pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure) AS is_now;
\ir ../migrations/20261231005300_held_vin_fold_waits_for_board_record.sql
SELECT pg_temp.ok('a second run changes nothing', is_now = pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure)) FROM body_after;
SELECT pg_temp.ok('service_role only: ' || proname, has_function_privilege('service_role', oid, 'EXECUTE') AND NOT has_function_privilege('anon', oid, 'EXECUTE')
  AND NOT has_function_privilege('authenticated', oid, 'EXECUTE')) FROM pg_proc WHERE proname IN ('fold_held_vin_pairs', 'board_record_pair_ready');
-- The filing asks this first. The header change of 20261231005310 leaves its marker in the reader's body.
SET ROLE service_role;
SELECT pg_temp.ok('not ready while the close header needs a separate record', NOT board_record_pair_ready());
RESET ROLE;
CREATE OR REPLACE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$ BEGIN RETURN NULL; /* merged_tracker_v1 */ END $$;
SET ROLE service_role;
SELECT pg_temp.ok('ready once both are live', board_record_pair_ready());
RESET ROLE;

CREATE TEMP TABLE held_before AS SELECT k, md5(v::text) AS h FROM bp JOIN vehicles v ON v.id = pg_temp.v(1100 + k) WHERE why IS NOT NULL;
CREATE TEMP TABLE fold_answers AS SELECT k, pg_temp.fold_one(k) AS got FROM bp WHERE k <> 7;
SELECT pg_temp.ok(format('%s: %s', b.what, coalesce(b.why, 'merges')), a.got IS NOT DISTINCT FROM b.why AND pg_temp.merged(b.k) = (b.why IS NULL))
  FROM bp b JOIN fold_answers a USING (k) ORDER BY k;
SELECT pg_temp.ok('a wait changes no record', count(*) = 4 AND bool_and(md5(v::text) = h)) FROM held_before JOIN vehicles v ON v.id = pg_temp.v(1100 + k);
SELECT pg_temp.ok('and the pair stays approved', count(*) = 4 AND bool_and(m.status = 'approved')) FROM bp JOIN merge_proposals m
  ON m.vehicle_a_id = pg_temp.v(1000 + k) AND m.vehicle_b_id = pg_temp.v(1100 + k) WHERE why IS NOT NULL;

-- The lot closes and leaves the board; the watcher lets go of the other.
UPDATE vehicles SET sale_status = 'ended' WHERE id = pg_temp.v(1101);
UPDATE monitored_auctions SET auction_end_time = now() - interval '25 hours' WHERE vehicle_id = pg_temp.v(1108);
UPDATE monitored_auctions SET is_live = false WHERE vehicle_id = pg_temp.v(1102);
UPDATE vehicles SET sale_status = 'ended' WHERE id = pg_temp.v(1105);
CREATE TEMP TABLE later AS SELECT k, pg_temp.fold_one(k) AS got FROM bp WHERE k IN (1, 2, 5, 8);
SELECT pg_temp.ok('after the close they merge', bool_and(got IS NULL AND pg_temp.merged(k))) FROM later;

\ir ../rollbacks/20261231005300_held_vin_fold_waits_for_board_record_down.sql
SELECT pg_temp.ok('the undo puts the body back', was = pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure)) FROM body;
SELECT pg_temp.ok('and the filing has no answer to go on', to_regprocedure('public.board_record_pair_ready()') IS NULL);
-- A later rewrite of the fold that drops the wait also stops the filing.
\ir ../migrations/20261231005300_held_vin_fold_waits_for_board_record.sql
SELECT pg_temp.ok('ready again', board_record_pair_ready());
DO $$ DECLARE d text; BEGIN SELECT was INTO d FROM body; EXECUTE d; END $$;
SELECT pg_temp.ok('a fold without the wait is not ready', NOT board_record_pair_ready());
