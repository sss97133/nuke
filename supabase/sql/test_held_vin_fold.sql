-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_held_vin -f this-file.sql
-- Contract for 20261223030000_fold_held_vin_pairs.sql. Synthetic rows only; never production.
-- vin_check_digit_ok and vin_model_year_pos10 are the live bodies (2026-12-22). propose_vehicle_merge and
-- merge_into_primary are stand-ins with the live gates this fold depends on.
--   * read batch: hands out same_car pairs only, counts the others by failed test, writes nothing, walks by proposal id;
--   * a reading is one new row, holder first: MERGE >= 0.90 approved, lower pending, SKIP rejected; the filed row stays;
--   * the fold merges approved rows only, re-runs the verdict first, and a dry run writes nothing;
--   * no merge_proposals row is updated or deleted by any function (a trigger refuses it);
--   * an unmerged pair is never merged again; facts carry no seller; all five functions are service_role only.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, trim text, vin text, mileage int, color text,
  interior_color text, transmission text, engine_size text, body_style text, is_public boolean DEFAULT true, data_quality_flags jsonb,
  user_id uuid, owner_id uuid, uploaded_by uuid, status text DEFAULT 'discovered', deleted_at timestamptz,
  merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.field_evidence (id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), field_name text NOT NULL,
  proposed_value text NOT NULL, source_type text NOT NULL, status text DEFAULT 'pending');
CREATE TABLE public.vehicle_events (id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text,
  event_status text, ended_at timestamptz, final_price numeric, seller_identifier text, metadata jsonb);
CREATE TABLE public.vehicle_user_permissions (vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, role text, is_active boolean);
CREATE TABLE public.vehicle_observations (id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), kind text,
  observed_at timestamptz DEFAULT now(), content_text text, structured_data jsonb, is_superseded boolean DEFAULT false, source_observation_id uuid,
  source_vin text, source_vin_taxonomy_revision_id uuid, source_vehicle_event_id uuid, source_comment_id uuid, source_snapshot_id uuid,
  extraction_method text);
CREATE TABLE public.merge_proposals (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_a_id uuid NOT NULL REFERENCES public.vehicles(id), vehicle_b_id uuid NOT NULL REFERENCES public.vehicles(id),
  detection_source text NOT NULL, ai_decision text NOT NULL CHECK (ai_decision IN ('MERGE', 'SKIP', 'REVIEW')), ai_confidence numeric,
  ai_reasoning text, preferred_primary text CHECK (preferred_primary IN ('A', 'B')), evidence jsonb,
  status text DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'executed', 'unmerged')), created_at timestamptz DEFAULT now(),
  match_tier int CHECK (match_tier BETWEEN 1 AND 4), match_reason text, confidence numeric CHECK (confidence BETWEEN 0 AND 1),
  ai_verified boolean DEFAULT false, human_verified boolean DEFAULT false, proposed_by text DEFAULT 'system', reviewed_at timestamptz,
  reviewed_by text, identity_basis text CHECK (identity_basis IN ('vin', 'chassis', 'photo_key', 'listing_id', 'none')), identity_evidence jsonb,
  UNIQUE (vehicle_a_id, vehicle_b_id));
CREATE FUNCTION public.refuse_change() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'merge_proposals is append-only here'; END $$;
CREATE TRIGGER append_only BEFORE UPDATE OR DELETE ON public.merge_proposals FOR EACH ROW EXECUTE FUNCTION public.refuse_change();
CREATE TABLE public.vehicle_merge_proposals (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), primary_vehicle_id uuid REFERENCES public.vehicles(id), duplicate_vehicle_id uuid REFERENCES public.vehicles(id),
  match_type text, confidence_score int, match_reasoning jsonb, ai_summary text, recommendation_reason text, status text, detected_by text,
  UNIQUE (primary_vehicle_id, duplicate_vehicle_id));

CREATE FUNCTION public.vin_check_digit_ok(p text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO 'public', 'pg_temp' AS $function$
  SELECT CASE WHEN upper(coalesce(p, '')) !~ '^[A-HJ-NPR-Z0-9]{17}$' THEN false ELSE (
    SELECT substr(upper(p), 9, 1) = CASE WHEN sum(val * w) % 11 = 10 THEN 'X' ELSE (sum(val * w) % 11)::text END
    FROM (SELECT CASE WHEN ch ~ '[0-9]' THEN ch::int
                      ELSE (position(ch IN 'ABCDEFGHJKLMNPRSTUVWXYZ') - 1)::int END idx, ch, i,
                 ('{8,7,6,5,4,3,2,10,0,9,8,7,6,5,4,3,2}'::int[])[i] w
          FROM (SELECT substr(upper(p), i, 1) ch, i FROM generate_series(1, 17) i) c) c2
    CROSS JOIN LATERAL (SELECT CASE WHEN c2.ch ~ '[0-9]' THEN c2.idx
      ELSE ('{1,2,3,4,5,6,7,8,1,2,3,4,5,7,9,2,3,4,5,6,7,8,9}'::int[])[c2.idx + 1] END val) v) END
$function$;
CREATE FUNCTION public.vin_model_year_pos10(p_vin text) RETURNS integer LANGUAGE sql IMMUTABLE AS $function$
 select case when p_vin !~ '^[A-HJ-NPR-Z0-9]{17}$' then null else (
  with m as (select position(substr(p_vin,10,1) in 'ABCDEFGHJKLMNPRSTVWXY123456789') p)
  select case when p=0 then null else
    case when substr(p_vin,7,1) ~ '[A-Z]' then 2010 + p - 1 else 1980 + p - 1 end end from m) end $function$;

-- Stand-in: a decided pair yields null, an open one is returned.
CREATE FUNCTION public.propose_vehicle_merge(p_primary uuid, p_duplicate uuid, p_match_type text, p_confidence integer, p_reasoning jsonb,
  p_summary text DEFAULT NULL, p_recommendation_reason text DEFAULT NULL, p_requires_approval_from uuid DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE r record; v uuid;
BEGIN
  SELECT id, status INTO r FROM public.vehicle_merge_proposals WHERE (primary_vehicle_id, duplicate_vehicle_id) IN ((p_primary, p_duplicate), (p_duplicate, p_primary));
  IF FOUND THEN RETURN CASE WHEN r.status IN ('proposed', 'detected', 'approved') THEN r.id END; END IF;
  INSERT INTO public.vehicle_merge_proposals (primary_vehicle_id, duplicate_vehicle_id, match_type, confidence_score, match_reasoning, ai_summary,
    recommendation_reason, status, detected_by)
  VALUES (p_primary, p_duplicate, p_match_type, p_confidence, p_reasoning, p_summary, p_recommendation_reason, 'proposed', current_setting('app.writer', true))
  RETURNING id INTO v;
  RETURN v;
END $$;
-- Stand-in: the soft delete with its pointer. The Edsel is refused, to exercise a skipped merge.
CREATE FUNCTION public.merge_into_primary(primary_id uuid, dup_id uuid) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.vehicles WHERE id = dup_id AND make = 'Edsel') THEN RETURN '{"skipped":"vin_conflict"}'; END IF;
  UPDATE public.vehicle_merge_proposals SET status = 'merged' WHERE primary_vehicle_id = primary_id AND duplicate_vehicle_id = dup_id;
  UPDATE public.vehicles SET merged_into_vehicle_id = primary_id, status = 'merged', deleted_at = now() WHERE id = dup_id;
  RETURN '{"merged":true}';
END $$;

\ir ../migrations/20261223030000_fold_held_vin_pairs.sql
\ir ../migrations/20261223060000_held_vin_fold_keeps_claims.sql
RESET statement_timeout;
RESET lock_timeout;

CREATE FUNCTION pg_temp.v(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
-- A made-up North American VIN whose check digit and 2004 year character hold.
CREATE FUNCTION pg_temp.navin(n int) RETURNS text LANGUAGE sql AS $$
  SELECT c FROM (SELECT '1ZZZZ000' || d || '4Z' || lpad(n::text, 6, '0') AS c FROM unnest(string_to_array('0,1,2,3,4,5,6,7,8,9,X', ',')) d) x
   WHERE public.vin_check_digit_ok(c) $$;
-- Pair k: holder v(k) with the VIN, blank v(100+k) whose evidence states it, filed proposal v(200+k), blank first.
CREATE TEMP TABLE pair AS SELECT k, pg_temp.navin(k) AS vin FROM generate_series(1, 22) k;
INSERT INTO vehicles (id, year, make, model, vin) SELECT pg_temp.v(k), 2004, 'Ford', 'Mustang', vin FROM pair;
INSERT INTO vehicles (id, year, make, model) SELECT pg_temp.v(100 + k), 2004, 'FORD', 'Mustang GT' FROM pair;
INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type) SELECT pg_temp.v(100 + k), 'vin', lower(vin), 'bat_listing' FROM pair;
INSERT INTO merge_proposals (id, vehicle_a_id, vehicle_b_id, detection_source, ai_decision, match_tier, preferred_primary)
  SELECT pg_temp.v(200 + k), pg_temp.v(100 + k), pg_temp.v(k), 'field_evidence_pending_vin', 'REVIEW', 1, 'B' FROM pair;
INSERT INTO vehicle_events (vehicle_id, source_platform, event_status, ended_at, final_price, seller_identifier, metadata)
  VALUES (pg_temp.v(101), 'bat', 'sold', '2024-05-01', 21000, 'seller_x', '{"seller_username":"seller_x"}');
INSERT INTO vehicle_observations (vehicle_id, kind, content_text, structured_data) VALUES
  (pg_temp.v(101), 'listing', 'a long description, call 702-555-0100', '{"mileage":51000,"seller_username":"seller_x","description":"call 702-555-0100"}'),
  (pg_temp.v(101), 'listing', 'an array, not an object', '[1]');
-- 1 to 6 are read as MERGE, SKIP, a weak MERGE and three more MERGEs. The others each fail one test:
UPDATE vehicles SET make = 'Edsel' WHERE id IN (pg_temp.v(5), pg_temp.v(105));                          -- 5 same car, merge refused
UPDATE vehicles SET owner_id = pg_temp.v(900) WHERE id = pg_temp.v(7);                                  -- 7 owned
UPDATE vehicles SET is_public = false WHERE id = pg_temp.v(108);                                        -- 8 private beside public
INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type)
  VALUES (pg_temp.v(109), 'vin', pg_temp.navin(99), 'photo');                                           -- 9 states two VINs
UPDATE field_evidence SET status = 'rejected' WHERE vehicle_id = pg_temp.v(110);                        -- 10 stated VIN was rejected
UPDATE vehicles SET vin = overlay(vin placing 'Z9' from 16) WHERE id = pg_temp.v(11);                   -- 11 check digit fails
UPDATE field_evidence f SET proposed_value = v.vin FROM vehicles v WHERE f.vehicle_id = pg_temp.v(111) AND v.id = pg_temp.v(11);
UPDATE vehicles SET year = 2006 WHERE id IN (pg_temp.v(12), pg_temp.v(112));                            -- 12 the VIN's year character says 2004
UPDATE vehicles SET data_quality_flags = '{"vin_structurally_suspect":true}' WHERE id = pg_temp.v(13);  -- 13 suspect VIN
UPDATE vehicles SET year = 2005 WHERE id = pg_temp.v(114);                                              -- 14 another year
UPDATE vehicles SET make = 'Mercury' WHERE id = pg_temp.v(115);                                         -- 15 another make
UPDATE vehicles SET model = 'Bronco' WHERE id = pg_temp.v(116);                                         -- 16 another model
UPDATE vehicles SET model = NULL WHERE id = pg_temp.v(117);                                             -- 17 no model stated
UPDATE vehicles SET status = 'merged', deleted_at = now() WHERE id = pg_temp.v(118);                    -- 18 merged already
INSERT INTO vehicle_merge_proposals (primary_vehicle_id, duplicate_vehicle_id, status) VALUES (pg_temp.v(19), pg_temp.v(119), 'unmerged');  -- 19 undone before
UPDATE vehicles SET vin = 'SHORT123' WHERE id = pg_temp.v(20);                                          -- 20 short chassis number
UPDATE field_evidence SET proposed_value = 'SHORT123' WHERE vehicle_id = pg_temp.v(120);
UPDATE vehicles SET vin = NULL WHERE id = pg_temp.v(21);                                                -- 21 holder lost its VIN
INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision)                 -- 22 a row exists the other way round
  VALUES (pg_temp.v(22), pg_temp.v(122), 'another_detector', 'REVIEW');

CREATE TEMP TABLE filed AS SELECT md5(string_agg(m::text, '|' ORDER BY id)) AS h FROM merge_proposals m;
CREATE TEMP TABLE out AS SELECT held_vin_read_batch(50) AS j;
SELECT pg_temp.ok('batch hands out the six same_car pairs', (SELECT array_agg(right(x ->> 'pair_id', 3)::int ORDER BY x ->> 'pair_id')
  FROM out, jsonb_array_elements(j -> 'pairs') x) = ARRAY[201, 202, 203, 204, 205, 206]);
SELECT pg_temp.ok('the others are counted by failed test', (SELECT j -> 'undecided' FROM out) =
  '{"owned":1,"visibility":1,"vin_not_equal":2,"vin_check_digit":1,"vin_year":1,"vin_suspect":1,"year":1,"make":1,"model":2,"not_live":1,"decided_before":1,"vin_shape":1,"vin_not_equal,vin_shape":1}');
SELECT pg_temp.ok('a pair another detector holds is not walked', (SELECT j ->> 'seen' = '21' AND j ->> 'last' = pg_temp.v(221)::text FROM out));
SELECT pg_temp.ok('the walk resumes after an id and ends', held_vin_read_batch(2, pg_temp.v(202)) ->> 'last' = pg_temp.v(204)::text
  AND held_vin_read_batch(2, pg_temp.v(221)) = '{"pairs":[],"undecided":{},"seen":0,"last":null}');
SELECT pg_temp.ok('facts carry the sale and the mileage, no seller, description or phone',
  j::text !~ 'seller|description|555-0100' AND j::text ~ '51000' AND j::text ~ '21000') FROM out;

SELECT pg_temp.ok('readings file as decided', ARRAY[
  record_held_vin_reading(pg_temp.v(201), 'MERGE', 0.97, 'same car in both listings', 'claude-sonnet-5-5'),
  record_held_vin_reading(pg_temp.v(202), 'SKIP', 0.95, 'the listings describe two cars', 'claude-sonnet-5-5'),
  record_held_vin_reading(pg_temp.v(203), 'MERGE', 0.80, 'probably the same car', 'claude-sonnet-5-5'),
  record_held_vin_reading(pg_temp.v(204), 'MERGE', 0.97, 'same car in both listings', 'claude-sonnet-5-5'),
  record_held_vin_reading(pg_temp.v(205), 'MERGE', 0.97, 'same car in both listings', 'claude-sonnet-5-5'),
  record_held_vin_reading(pg_temp.v(206), 'MERGE', 0.90, 'same car in both listings', 'claude-sonnet-5-5'),
  record_held_vin_reading(pg_temp.v(207), 'MERGE', 0.97, 'same car in both listings', 'claude-sonnet-5-5')]
  = ARRAY['approved', 'rejected', 'pending', 'approved', 'approved', 'approved', 'changed_since_read']);
SELECT pg_temp.ok('the filed rows are as they were', (SELECT h FROM filed) =
  (SELECT md5(string_agg(m::text, '|' ORDER BY id)) FROM merge_proposals m WHERE detection_source <> 'held_vin_v1'));
SELECT pg_temp.ok('a reading is its own row, holder first', (SELECT vehicle_a_id = pg_temp.v(1) AND preferred_primary = 'A' AND ai_verified AND NOT human_verified
  AND identity_basis = 'vin' AND evidence ->> 'from_proposal' = pg_temp.v(201)::text FROM merge_proposals WHERE vehicle_b_id = pg_temp.v(101)));
SELECT pg_temp.ok('a second reading files nothing', record_held_vin_reading(pg_temp.v(201), 'SKIP', 0.99, 'a later opinion', 'claude-sonnet-5-5') = 'already_proposed'
  AND record_held_vin_reading(pg_temp.v(202), 'MERGE', 0.99, 'a later opinion', 'claude-sonnet-5-5') = 'already_proposed');
SELECT pg_temp.ok('a read pair is not handed out again', held_vin_read_batch(50) -> 'pairs' = '[]');
DO $$ BEGIN
  PERFORM record_held_vin_reading('00000000-0000-4000-8000-000000000203', 'MERGE', 0.99, 'same car in both listings', 'a person');
  RAISE EXCEPTION 'Contract failed: a reader that is not a model was accepted';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'PASS only a model signs a reading'; END $$;

UPDATE vehicles SET vin = pg_temp.navin(77) WHERE id = pg_temp.v(4);   -- 4: the holder's VIN was corrected after the reading
CREATE TEMP TABLE before AS SELECT md5(string_agg(x::text, '|' ORDER BY id)) AS h FROM vehicles x;
SELECT pg_temp.ok('dry run sees the approved pairs', (fold_held_vin_pairs() ->> 'approved_seen')::int = 4);
SELECT pg_temp.ok('dry run writes nothing', (SELECT count(*) FROM vehicle_merge_proposals) = 1
  AND (SELECT h FROM before) = (SELECT md5(string_agg(x::text, '|' ORDER BY id)) FROM vehicles x));
-- 1 carries a claim derived from its listing, 6 one from a snapshot: neither can follow a merge, so both pairs wait
-- until the claim is withdrawn.
INSERT INTO vehicle_observations (vehicle_id, kind, source_observation_id) VALUES (pg_temp.v(101), 'specification', gen_random_uuid());
INSERT INTO vehicle_observations (vehicle_id, kind, source_snapshot_id) VALUES (pg_temp.v(106), 'specification', gen_random_uuid());
SELECT pg_temp.ok('a vehicle holding derived claims is held back', fold_held_vin_pairs() -> 'skipped' @>
  jsonb_build_array(jsonb_build_object('listed', pg_temp.v(101), 'why', 'holds derived claims'),
                    jsonb_build_object('listed', pg_temp.v(106), 'why', 'holds derived claims')));
UPDATE vehicle_observations SET is_superseded = true WHERE source_observation_id IS NOT NULL OR source_snapshot_id IS NOT NULL;
CREATE TEMP TABLE run AS SELECT fold_held_vin_pairs(true, 50) AS j;
SELECT pg_temp.ok('execute merges 1 and 6 only', (SELECT array_agg(right(id::text, 3)::int ORDER BY id) FROM vehicles
  WHERE merged_into_vehicle_id IS NOT NULL) = ARRAY[101, 106] AND (SELECT jsonb_array_length(j -> 'merged') FROM run) = 2);
SELECT pg_temp.ok('a changed pair and a refused merge are skipped with the reason', (SELECT string_agg(x ->> 'why', ';' ORDER BY x ->> 'listed')
  FROM run, jsonb_array_elements(j -> 'skipped') x) = 'verdict ["vin_not_equal"];merge_into_primary: vin_conflict');
SELECT pg_temp.ok('a refused merge leaves no proposal behind', NOT EXISTS (SELECT 1 FROM vehicle_merge_proposals WHERE duplicate_vehicle_id = pg_temp.v(105)));
SELECT pg_temp.ok('the merge is journaled by its writer', (SELECT detected_by = 'fold_held_vin_pairs' AND status = 'merged' AND match_type = 'vin_exact'
  FROM vehicle_merge_proposals WHERE duplicate_vehicle_id = pg_temp.v(101)));
SELECT pg_temp.ok('app.writer is put back', coalesce(current_setting('app.writer', true), '') = '');
SELECT pg_temp.ok('a run after the last id sees nothing', (fold_held_vin_pairs(true, 50, 'ffffffff-ffff-4fff-bfff-ffffffffffff') ->> 'approved_seen')::int = 0);

-- 6 is unmerged: its approved reading still stands, and must not merge it again.
UPDATE vehicle_merge_proposals SET status = 'unmerged' WHERE duplicate_vehicle_id = pg_temp.v(106);
UPDATE vehicles SET status = 'discovered', deleted_at = NULL, merged_into_vehicle_id = NULL WHERE id = pg_temp.v(106);
SELECT pg_temp.ok('an unmerged pair is left alone', fold_held_vin_pairs(true, 50) -> 'merged' = '[]'
  AND (SELECT status = 'discovered' FROM vehicles WHERE id = pg_temp.v(106)));
SELECT pg_temp.ok('service_role only', bool_and(has_function_privilege('service_role', oid, 'EXECUTE')
  AND NOT has_function_privilege('anon', oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', oid, 'EXECUTE')) AND count(*) = 5)
  FROM pg_proc WHERE proname IN ('held_vin_verdict', 'vehicle_stated_facts', 'held_vin_read_batch', 'record_held_vin_reading', 'fold_held_vin_pairs');
