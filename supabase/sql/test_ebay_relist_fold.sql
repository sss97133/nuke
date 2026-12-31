-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_ebay_relist -f this-file.sql
-- Contract for 20261222212000_fold_ebay_relists.sql. Synthetic rows only; never production.
-- release_revision_item, resolve_revision_item, extract_platform_image_key and text_redact_contact are the live bodies
-- (2026-12-22). propose_vehicle_merge and merge_into_primary are stand-ins with the live gates this fold depends on.
--   * read batch: hands out same_car pairs only, files nothing, leases them a day, defers the rest 30 days with the reason;
--   * a pair another detector proposed is left to that proposal, whose row does not change;
--   * a reading is one new row: MERGE >= 0.90 approved, lower pending, SKIP rejected; a second reading files nothing;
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
  interior_color text, transmission text, body_style text, user_id uuid, owner_id uuid, uploaded_by uuid,
  status text DEFAULT 'discovered', deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_events (id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text, source_listing_id text, metadata jsonb);
CREATE TABLE public.vehicle_images (id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), image_url text, is_superseded boolean);
CREATE TABLE public.vehicle_user_permissions (vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, role text, is_active boolean);
CREATE TABLE public.vehicle_observations (id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), kind text, observed_at timestamptz DEFAULT now(),
  source_identifier text, extraction_method text, content_text text, structured_data jsonb, is_superseded boolean DEFAULT false);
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
CREATE TABLE public.import_queue (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), status text, next_action text, outcome text, outcome_at timestamptz,
  outcome_detail jsonb, revision_source text, revision_reason text, revision_detail jsonb, next_attempt_at timestamptz, locked_by text,
  locked_at timestamptz, created_at timestamptz DEFAULT now(), updated_at timestamptz);

CREATE FUNCTION public.release_revision_item(p_id uuid, p_next_action text, p_retry_after interval DEFAULT '01:00:00', p_detail jsonb DEFAULT '{}')
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  UPDATE public.import_queue SET locked_by = NULL, locked_at = NULL, next_action = p_next_action,
         next_attempt_at = now() + p_retry_after, revision_detail = coalesce(revision_detail, '{}') || p_detail, updated_at = now()
  WHERE id = p_id AND outcome IS NULL;
$function$;
CREATE FUNCTION public.resolve_revision_item(p_id uuid, p_outcome text, p_detail jsonb DEFAULT '{}')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
BEGIN
  IF p_outcome NOT IN ('landed_whole','non_vehicle','dead_page','duplicate_of') THEN
    RAISE EXCEPTION 'resolve_revision_item: outcome % is not landed_whole, non_vehicle, dead_page or duplicate_of', p_outcome;
  END IF;
  UPDATE public.import_queue SET
    status = CASE WHEN p_outcome = 'landed_whole' THEN 'complete' ELSE 'resolved' END,
    outcome = p_outcome, outcome_at = now(), outcome_detail = p_detail,
    locked_by = NULL, locked_at = NULL, updated_at = now()
  WHERE id = p_id;
END $function$;
CREATE FUNCTION public.extract_platform_image_key(p_url text) RETURNS TABLE(platform text, image_key text)
LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT SET search_path TO 'pg_catalog', 'pg_temp' AS $function$
  SELECT 'ebay'::text, substring(p_url FROM '/g/([^/]+)/')
  WHERE p_url LIKE '%/g/%' AND substring(p_url FROM '/g/([^/]+)/') IS NOT NULL
  UNION ALL
  SELECT 'craigslist'::text, substring(p_url FROM 'images\.craigslist\.org/([^/_]+_[^/_]+)')
  WHERE p_url LIKE '%images.craigslist.org/%'
    AND substring(p_url FROM 'images\.craigslist\.org/([^/_]+_[^/_]+)') IS NOT NULL;
$function$;
CREATE FUNCTION public.text_redact_contact(p_text text) RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $function$
  SELECT regexp_replace(regexp_replace(p_text,
    '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}', '[contact through Nuke]', 'g'),
    '(\(\d{3}\)|\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', '[contact through Nuke]', 'g')
$function$;
-- Stand-in: NULL for a pair already closed, the open row's id when one exists, else a new proposed row.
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

\ir ../migrations/20261222212000_fold_ebay_relists.sql
RESET statement_timeout;
RESET lock_timeout;

CREATE FUNCTION pg_temp.v(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
-- Pair k: holder v(k) with the VIN, listed v(100+k) without it, queue row v(200+k). Four photos each, all shared.
CREATE TEMP TABLE pair AS SELECT k, 'TESTVNMBR' || lpad(k::text, 8, '0') AS vin FROM generate_series(1, 14) k;
INSERT INTO vehicles (id, year, make, model, vin) SELECT pg_temp.v(k), 2004, 'Ford', 'Mustang', vin FROM pair;
INSERT INTO vehicles (id, year, make, model) SELECT pg_temp.v(100 + k), 2004, 'FORD', 'Mustang GT' FROM pair;
INSERT INTO vehicle_events (vehicle_id, source_platform, source_listing_id, metadata)
  SELECT pg_temp.v(100 + k), 'ebay_motors', (9000 + k)::text, jsonb_build_object('listing_vin', lower(vin), 'seller_username', 'seller_x') FROM pair;
INSERT INTO vehicle_images (vehicle_id, image_url)
  SELECT pg_temp.v(side + k), 'https://i.ebayimg.com/images/g/K' || k || 'n' || n || '/s-l1600.jpg'
    FROM pair, generate_series(1, 4) n, (VALUES (0), (100)) s(side);
INSERT INTO import_queue (id, vehicle_id, status, next_action, revision_source, revision_reason, revision_detail)
  SELECT pg_temp.v(200 + k), pg_temp.v(100 + k), 'revision', 'relink', 'extract-ebay-motors', 'duplicate_key',
         jsonb_build_object('holders', jsonb_build_array(pg_temp.v(k))) FROM pair;
INSERT INTO vehicle_observations (vehicle_id, kind, source_identifier, extraction_method, content_text, structured_data) VALUES
  (pg_temp.v(101), 'listing', '9001', 'ebay_browse_search_v1', '2004 Ford Mustang GT call 702-555-0100', '{"year":2004,"seller_username":"seller_x"}'),
  (pg_temp.v(101), 'listing', '9001', 'ebay_browse_api_v1', 'a long seller description', '{"mileage":51000}');
-- 1 to 3 are read as MERGE, SKIP and a weak MERGE. The others:
UPDATE vehicle_images SET image_url = replace(image_url, '/g/', '/g/other') WHERE vehicle_id = pg_temp.v(104);          -- 4 no shared photo
UPDATE vehicles SET owner_id = pg_temp.v(900) WHERE id = pg_temp.v(5);                                                  -- 5 owned
UPDATE vehicle_events SET metadata = '{"listing_vin":"TESTVNMBR99999999"}' WHERE vehicle_id = pg_temp.v(106);           -- 6 another VIN
INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision)                                 -- 7 proposed elsewhere,
  VALUES (pg_temp.v(107), pg_temp.v(7), 'ingest-entity-resolution', 'REVIEW');                                          --   the other way round
UPDATE vehicles SET year = 2005 WHERE id = pg_temp.v(110);                                                              -- 10 another year
UPDATE vehicles SET make = 'Edsel' WHERE id IN (pg_temp.v(11), pg_temp.v(111));                                         -- 11 merge refused
UPDATE vehicles SET status = 'merged', merged_into_vehicle_id = pg_temp.v(12), deleted_at = now() WHERE id = pg_temp.v(112);  -- 12 merged already
UPDATE import_queue SET revision_detail = jsonb_build_object('holders', jsonb_build_array(pg_temp.v(13), pg_temp.v(1))) WHERE id = pg_temp.v(213);
UPDATE import_queue SET revision_detail = '{"holders":"not a list"}' WHERE id = pg_temp.v(214);                         -- 14 malformed holders

CREATE TEMP TABLE out AS SELECT ebay_relist_read_batch(50) AS j;
SELECT pg_temp.ok('batch hands out the six same_car pairs', (SELECT array_agg(right(x ->> 'queue_id', 3)::int ORDER BY x ->> 'queue_id')
  FROM out, jsonb_array_elements(j -> 'pairs') x) = ARRAY[201, 202, 203, 208, 209, 211]);
SELECT pg_temp.ok('the others are counted by reason', (SELECT j -> 'undecided' FROM out) =
  '{"photos":1,"owned":1,"vin_not_equal_17":1,"proposed_elsewhere":1,"year":1,"no_single_holder":2}');
SELECT pg_temp.ok('a listing merged earlier closes its row', (SELECT j ->> 'already_merged' FROM out) = '1'
  AND (SELECT status = 'resolved' AND outcome = 'duplicate_of' FROM import_queue WHERE id = pg_temp.v(212)));
SELECT pg_temp.ok('reading files nothing', (SELECT count(*) FROM merge_proposals) = 1 AND (SELECT count(*) FROM vehicle_merge_proposals) = 0);
SELECT pg_temp.ok('undecided rows wait 30 days with the reason', (SELECT next_attempt_at > now() + interval '29 days'
  AND revision_detail #>> '{relist_verdict,failed,0}' = 'photos' FROM import_queue WHERE id = pg_temp.v(204)));
SELECT pg_temp.ok('handed-out rows are leased a day', (SELECT next_attempt_at BETWEEN now() + interval '23 hours' AND now() + interval '25 hours'
  FROM import_queue WHERE id = pg_temp.v(201)));
SELECT pg_temp.ok('a second batch is empty', ebay_relist_read_batch(50) -> 'pairs' = '[]');
SELECT pg_temp.ok('facts carry no seller, description or phone', j::text !~ 'seller|description|555-0100' AND j::text ~ '51000') FROM out;

SELECT pg_temp.ok('readings file as decided', ARRAY[
  record_ebay_relist_reading(pg_temp.v(201), 'MERGE', 0.97, 'same car in both listings', 'claude-sonnet-5-5'),
  record_ebay_relist_reading(pg_temp.v(202), 'SKIP', 0.95, 'the listings describe two cars', 'claude-sonnet-5-5'),
  record_ebay_relist_reading(pg_temp.v(203), 'MERGE', 0.80, 'probably the same car', 'claude-sonnet-5-5'),
  record_ebay_relist_reading(pg_temp.v(208), 'MERGE', 0.97, 'same car in both listings', 'claude-sonnet-5-5'),
  record_ebay_relist_reading(pg_temp.v(209), 'MERGE', 0.97, 'same car in both listings', 'claude-sonnet-5-5'),
  record_ebay_relist_reading(pg_temp.v(211), 'MERGE', 0.97, 'same car in both listings', 'claude-sonnet-5-5')]
  = ARRAY['approved', 'rejected', 'pending', 'approved', 'approved', 'approved']);
SELECT pg_temp.ok('a second reading files nothing', record_ebay_relist_reading(pg_temp.v(201), 'SKIP', 0.99, 'a later opinion', 'claude-sonnet-5-5') = 'already_proposed'
  AND (SELECT ai_decision = 'MERGE' AND ai_verified AND NOT human_verified AND vehicle_a_id = pg_temp.v(1) FROM merge_proposals WHERE vehicle_b_id = pg_temp.v(101)));
SELECT pg_temp.ok('a rejected pair cannot be read again', record_ebay_relist_reading(pg_temp.v(202), 'MERGE', 0.99, 'a later opinion', 'claude-sonnet-5-5') = 'changed_since_read');
SELECT pg_temp.ok('the proposal names no seller', NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m::text ~ 'seller_x'));
DO $$ BEGIN
  PERFORM record_ebay_relist_reading('00000000-0000-4000-8000-000000000203', 'MERGE', 0.99, 'same car in both listings', 'a person');
  RAISE EXCEPTION 'Contract failed: a reader that is not a model was accepted';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'PASS only a model signs a reading'; END $$;

UPDATE vehicles SET vin = 'TESTVNMBR77777777' WHERE id = pg_temp.v(8);   -- 8: the holder's VIN was corrected after the reading
CREATE TEMP TABLE before AS SELECT md5(string_agg(q::text, '|' ORDER BY id)) AS h FROM import_queue q;
SELECT pg_temp.ok('dry run sees the approved pairs', (fold_ebay_relists() ->> 'approved_seen')::int = 4);
SELECT pg_temp.ok('dry run writes nothing', (SELECT count(*) FROM vehicle_merge_proposals) = 0
  AND (SELECT h FROM before) = (SELECT md5(string_agg(q::text, '|' ORDER BY id)) FROM import_queue q));
CREATE TEMP TABLE run AS SELECT fold_ebay_relists(true, 50) AS j;
SELECT pg_temp.ok('execute merges 1 and 9 only', (SELECT array_agg(right(id::text, 3)::int ORDER BY id) FROM vehicles
  WHERE status = 'merged' AND id <> pg_temp.v(112)) = ARRAY[101, 109] AND (SELECT jsonb_array_length(j -> 'merged') FROM run) = 2);
SELECT pg_temp.ok('a changed pair and a refused merge are skipped with the reason', (SELECT string_agg(x ->> 'why', ';' ORDER BY x ->> 'listed')
  FROM run, jsonb_array_elements(j -> 'skipped') x) = 'verdict ["vin_not_equal_17"];merge_into_primary: vin_conflict');
SELECT pg_temp.ok('a refused merge leaves no proposal behind', NOT EXISTS (SELECT 1 FROM vehicle_merge_proposals WHERE duplicate_vehicle_id = pg_temp.v(111)));
SELECT pg_temp.ok('the merge is journaled by its writer and the queue row closed', (SELECT detected_by = 'fold_ebay_relists' AND status = 'merged'
  FROM vehicle_merge_proposals WHERE duplicate_vehicle_id = pg_temp.v(101)) AND (SELECT outcome = 'duplicate_of' FROM import_queue WHERE id = pg_temp.v(201)));
SELECT pg_temp.ok('app.writer is put back', coalesce(current_setting('app.writer', true), '') = '');

-- 9 is unmerged, and its queue row opened again by a later landing.
UPDATE vehicle_merge_proposals SET status = 'unmerged' WHERE duplicate_vehicle_id = pg_temp.v(109);
UPDATE vehicles SET status = 'discovered', deleted_at = NULL, merged_into_vehicle_id = NULL WHERE id = pg_temp.v(109);
UPDATE import_queue SET status = 'revision', outcome = NULL, next_attempt_at = now() WHERE id = pg_temp.v(209);
SELECT pg_temp.ok('an unmerged pair is left alone', fold_ebay_relists(true, 50) -> 'merged' = '[]'
  AND (SELECT status = 'discovered' FROM vehicles WHERE id = pg_temp.v(109)));
SELECT pg_temp.ok('a further run has nothing to do', (fold_ebay_relists(true, 50) ->> 'approved_seen')::int = 0);
SELECT pg_temp.ok('service_role only', bool_and(has_function_privilege('service_role', oid, 'EXECUTE')
  AND NOT has_function_privilege('anon', oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', oid, 'EXECUTE')) AND count(*) = 5)
  FROM pg_proc WHERE proname IN ('ebay_relist_verdict', 'ebay_relist_facts', 'ebay_relist_read_batch', 'record_ebay_relist_reading', 'fold_ebay_relists');
