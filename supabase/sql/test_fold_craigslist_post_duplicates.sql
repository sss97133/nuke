-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_cl_post_fold -f this-file.sql
-- Contract for 20261204223700_fold_craigslist_post_duplicates.sql. Synthetic rows only; never production.
-- propose_vehicle_merge is the live body (2026-12-04); merge_into_primary is a stand-in that soft-deletes the duplicate
-- and points it at the survivor, as the live writer does (its child moves are its own contract).
--   * verdicts: same_car (fields agree, a shared photo), different_car (post edited into another car: fields conflict,
--     photos disjoint), undecided_same_listing (fields conflict, every pair shares a photo), undecided_photos_differ,
--     undecided_weak_identity (agreement only through missing fields, no shared photo), same_car_owned;
--   * the survivor is the vehicle whose episode was seen last;
--   * a dry run writes nothing; execute merges same_car only, records rejected / detected / proposed rows with the
--     run id, never merges an owned pair, never overrides an earlier rejected decision; a second run walks nothing;
--   * both functions are service_role only.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
SET statement_timeout = '120s';
SET lock_timeout = '3s';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE FUNCTION public.canonical_listing_url(u text) RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE
  SET search_path TO 'pg_catalog' AS $function$
  select case when u is null or btrim(u) = '' then null else
    regexp_replace(regexp_replace(lower(split_part(split_part(btrim(u), '#', 1), '?', 1)),
                   '^https?://(www\.)?', 'https://'), '/+$', '') end
$function$;
-- Stand-in: the seen clock is the episode's created_at here.
CREATE FUNCTION public.classified_listing_seen_at(p_extraction_method text, p_metadata jsonb, p_extracted_at timestamptz,
  p_created_at timestamptz) RETURNS timestamptz LANGUAGE sql IMMUTABLE AS $$ SELECT p_created_at $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, vin text, canonical_make_id uuid,
  user_id uuid, owner_id uuid, uploaded_by uuid, image_count int DEFAULT 0, status text DEFAULT 'active',
  deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles (id), listing_url text, discovery_url text,
  is_public boolean DEFAULT true, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_events (id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id),
  source_platform text, source_listing_id text, source_url text, extraction_method text, metadata jsonb,
  extracted_at timestamptz, created_at timestamptz DEFAULT now());
CREATE INDEX idx_vehicle_events_source_url ON public.vehicle_events (source_url);
CREATE TABLE public.vehicle_images (id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), image_url text);
CREATE TABLE public.vehicle_user_permissions (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, role text, is_active boolean);
CREATE TABLE public.vehicle_merge_proposals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  primary_vehicle_id uuid REFERENCES public.vehicles (id), duplicate_vehicle_id uuid REFERENCES public.vehicles (id),
  match_type text NOT NULL CHECK (match_type = ANY (ARRAY['vin_exact','vin_fuzzy','year_make_model_exact','year_make_model_fuzzy','dropbox_duplicate','owner_same_user','exact_listing_url','manual_merge'])),
  confidence_score int CHECK (confidence_score BETWEEN 0 AND 100), match_reasoning jsonb, ai_summary text,
  recommended_primary uuid, recommendation_reason text,
  status text CHECK (status = ANY (ARRAY['detected','proposed','approved','rejected','merged','auto_merged','unmerged'])),
  visible_to_user_ids uuid[], requires_approval_from uuid, reviewed_by uuid, reviewed_at timestamptz, review_notes text,
  merged_at timestamptz, detected_at timestamptz, detected_by text, created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now(),
  UNIQUE (primary_vehicle_id, duplicate_vehicle_id));

-- Live body of propose_vehicle_merge (pg_get_functiondef, 2026-12-04).
CREATE OR REPLACE FUNCTION public.propose_vehicle_merge(p_primary uuid, p_duplicate uuid, p_match_type text, p_confidence integer, p_reasoning jsonb, p_summary text DEFAULT NULL::text, p_recommendation_reason text DEFAULT NULL::text, p_requires_approval_from uuid DEFAULT NULL::uuid)
 RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_id uuid;
  v_existing record;
BEGIN
  IF p_primary IS NULL OR p_duplicate IS NULL OR p_primary = p_duplicate THEN
    RAISE EXCEPTION 'need two different vehicles' USING ERRCODE = '22023';
  END IF;
  IF coalesce(btrim(p_match_type), '') = '' THEN
    RAISE EXCEPTION 'match_type is required' USING ERRCODE = '22023';
  END IF;
  IF p_confidence IS NULL OR p_confidence < 0 OR p_confidence > 100 THEN
    RAISE EXCEPTION 'confidence must be 0 to 100' USING ERRCODE = '22023';
  END IF;
  IF p_reasoning IS NULL OR jsonb_typeof(p_reasoning) <> 'object' OR p_reasoning = '{}'::jsonb THEN
    RAISE EXCEPTION 'a proposal needs its evidence in p_reasoning (a non-empty JSON object)' USING ERRCODE = '22023';
  END IF;
  IF (SELECT count(*) FROM vehicles
       WHERE id IN (p_primary, p_duplicate) AND status IS DISTINCT FROM 'merged' AND deleted_at IS NULL) <> 2 THEN
    RAISE EXCEPTION 'both vehicles must exist and be live (not merged, not deleted)' USING ERRCODE = '22023';
  END IF;
  SELECT id, status INTO v_existing FROM vehicle_merge_proposals
   WHERE (primary_vehicle_id = p_primary AND duplicate_vehicle_id = p_duplicate)
      OR (primary_vehicle_id = p_duplicate AND duplicate_vehicle_id = p_primary)
   ORDER BY created_at DESC LIMIT 1;
  IF FOUND THEN
    IF v_existing.status IN ('proposed', 'detected', 'pending', 'approved') THEN
      RETURN v_existing.id;
    END IF;
    RETURN NULL;
  END IF;
  INSERT INTO vehicle_merge_proposals (
    primary_vehicle_id, duplicate_vehicle_id, match_type, confidence_score, match_reasoning, ai_summary,
    recommended_primary, recommendation_reason, status, requires_approval_from, visible_to_user_ids,
    detected_at, detected_by)
  VALUES (
    p_primary, p_duplicate, btrim(p_match_type), p_confidence, p_reasoning, nullif(btrim(p_summary), ''),
    p_primary, nullif(btrim(p_recommendation_reason), ''), 'proposed', p_requires_approval_from,
    CASE WHEN p_requires_approval_from IS NULL THEN NULL ELSE ARRAY[p_requires_approval_from] END,
    now(), coalesce(nullif(btrim(current_setting('app.writer', true)), ''), 'propose_vehicle_merge'))
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

-- Stand-in for merge_into_primary: the owned gate and the soft delete with its pointer, as the live writer does.
CREATE FUNCTION public.merge_into_primary(primary_id uuid, dup_id uuid) RETURNS jsonb LANGUAGE plpgsql
  SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM vehicles WHERE id IN (primary_id, dup_id) AND (user_id IS NOT NULL OR owner_id IS NOT NULL OR uploaded_by IS NOT NULL))
     AND NOT EXISTS (SELECT 1 FROM vehicle_merge_proposals WHERE primary_vehicle_id = primary_id AND duplicate_vehicle_id = dup_id
                     AND status = 'approved' AND reviewed_by IS NOT NULL) THEN
    RETURN jsonb_build_object('skipped', 'owned_requires_approval');
  END IF;
  UPDATE vehicle_merge_proposals SET status = 'merged', merged_at = now()
   WHERE primary_vehicle_id = primary_id AND duplicate_vehicle_id = dup_id;
  UPDATE vehicles SET merged_into_vehicle_id = primary_id, status = 'merged', deleted_at = now() WHERE id = dup_id;
  RETURN jsonb_build_object('merged', true);
END $$;

\ir ../migrations/20261204211700_listing_url_vehicle_ids_craigslist_post.sql
RESET statement_timeout;
RESET lock_timeout;

CREATE FUNCTION pg_temp.v(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.share(slug text, post text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT 'https://www.craigslist.org/view/d/' || slug || '/tok' || post $$;
-- make ids
CREATE TEMP TABLE mk AS SELECT 'chevrolet'::text AS name, gen_random_uuid() AS id UNION ALL SELECT 'ford', gen_random_uuid()
  UNION ALL SELECT 'mercedes', gen_random_uuid() UNION ALL SELECT 'toyota', gen_random_uuid();

INSERT INTO public.vehicles (id, year, make, model, canonical_make_id, created_at, user_id) VALUES
  -- post 8000000001: same car (title edited), shared photo; vehicle 2 seen later -> survivor
  (pg_temp.v(1), 1972, 'Chevrolet', 'C10', (SELECT id FROM mk WHERE name = 'chevrolet'), '2026-10-01', NULL),
  (pg_temp.v(2), 1972, 'Chevrolet', 'C10 Cheyenne', (SELECT id FROM mk WHERE name = 'chevrolet'), '2026-10-05', NULL),
  -- post 8000000002: post edited into another car: year and model conflict, disjoint photos
  (pg_temp.v(3), 1978, 'Chevrolet', 'Nova', (SELECT id FROM mk WHERE name = 'chevrolet'), '2026-11-06', NULL),
  (pg_temp.v(4), 1988, 'Chevrolet', 'G20', (SELECT id FROM mk WHERE name = 'chevrolet'), '2026-11-24', NULL),
  -- post 8000000003: same listing, fields disagree (1996 vs 1998), same photos
  (pg_temp.v(5), 1996, 'Mercedes-Benz', 'SL500', (SELECT id FROM mk WHERE name = 'mercedes'), '2026-11-01', NULL),
  (pg_temp.v(6), 1998, 'Mercedes-Benz', 'SL500', (SELECT id FROM mk WHERE name = 'mercedes'), '2026-11-02', NULL),
  -- post 8000000004: fields agree, photos disjoint
  (pg_temp.v(7), 1987, 'Ford', 'F-250', (SELECT id FROM mk WHERE name = 'ford'), '2026-11-01', NULL),
  (pg_temp.v(8), 1987, 'Ford', 'F-250', (SELECT id FROM mk WHERE name = 'ford'), '2026-11-02', NULL),
  -- post 8000000005: agreement only through a missing make, no photos
  (pg_temp.v(9), 1998, NULL, 'K3500', NULL, '2026-11-01', NULL),
  (pg_temp.v(10), 1998, 'GMC', 'K3500', NULL, '2026-11-02', NULL),
  -- post 8000000006: same car, but one record is owned
  (pg_temp.v(11), 1983, 'Chevrolet', 'C10', (SELECT id FROM mk WHERE name = 'chevrolet'), '2026-11-01', '20000000-0000-0000-0000-000000000001'),
  (pg_temp.v(12), 1983, 'Chevrolet', 'C10 Shortbed', (SELECT id FROM mk WHERE name = 'chevrolet'), '2026-11-02', NULL),
  -- post 8000000007: same car, but an earlier decision rejected the pair
  (pg_temp.v(13), 2001, 'Toyota', 'Tacoma', (SELECT id FROM mk WHERE name = 'toyota'), '2026-11-01', NULL),
  (pg_temp.v(14), 2001, 'Toyota', 'Tacoma', (SELECT id FROM mk WHERE name = 'toyota'), '2026-11-02', NULL),
  -- post 8000000008: one vehicle only
  (pg_temp.v(15), 2005, 'Ford', 'Mustang', (SELECT id FROM mk WHERE name = 'ford'), '2026-11-01', NULL),
  -- post 8000000009: two copies of one Mustang (shared photo) and the post edited into a 1990 Bronco (disjoint photos)
  (pg_temp.v(16), 1966, 'Ford', 'Mustang', (SELECT id FROM mk WHERE name = 'ford'), '2026-11-01', NULL),
  (pg_temp.v(17), 1966, 'Ford', 'Mustang', (SELECT id FROM mk WHERE name = 'ford'), '2026-11-02', NULL),
  (pg_temp.v(18), 1990, 'Ford', 'Bronco', (SELECT id FROM mk WHERE name = 'ford'), '2026-11-03', NULL),
  -- post 8000000010: the same words in another order are not a model conflict; photos disjoint (12 vs 1)
  (pg_temp.v(19), 1972, 'Chevrolet', 'Chevrolet GMC C10 C-10 SquareBody', (SELECT id FROM mk WHERE name = 'chevrolet'), '2026-11-01', NULL),
  (pg_temp.v(20), 1972, 'Chevrolet', 'Chevrolet C10 C-10 gmc SquareBody', (SELECT id FROM mk WHERE name = 'chevrolet'), '2026-11-02', NULL);

INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_listing_id, source_url, extraction_method, created_at) VALUES
  (pg_temp.v(1), 'craigslist', '8000000001', pg_temp.share('tempe-1972-chevrolet-c10', '1'), 'ingest:craigslist-capture', '2026-10-01'),
  (pg_temp.v(2), 'craigslist', '8000000001', pg_temp.share('tempe-1972-chevrolet-c10-cheyenne', '1'), 'ingest:craigslist-capture', '2026-11-20'),
  (pg_temp.v(3), 'craigslist', '8000000002', pg_temp.share('aberdeen-1978-chevy-nova-rare', '2'), 'ingest:craigslist-capture', '2026-11-06'),
  (pg_temp.v(4), 'craigslist', '8000000002', pg_temp.share('hoquiam-1988-chevy-getaway-camper-g20', '2'), 'ingest:craigslist-capture', '2026-11-24'),
  (pg_temp.v(5), 'craigslist', '8000000003', pg_temp.share('springfield-1998-mercedes-sl500', '3'), 'ingest:craigslist-capture', '2026-11-01'),
  (pg_temp.v(6), 'craigslist', '8000000003', pg_temp.share('springfield-1998-mercedes-sl500-price', '3'), 'ingest:craigslist-capture', '2026-11-02'),
  (pg_temp.v(7), 'craigslist', '8000000004', pg_temp.share('fillmore-1987-ford-f250-lariat', '4'), 'ingest:craigslist-capture', '2026-11-01'),
  (pg_temp.v(8), 'craigslist', '8000000004', pg_temp.share('fillmore-1987-ford-f250-lariat-v8', '4'), 'ingest:craigslist-capture', '2026-11-02'),
  (pg_temp.v(9), 'craigslist', NULL, 'https://flagstaff.craigslist.org/cto/d/flagstaff-5000/8000000005.html', NULL, '2026-11-01'),
  (pg_temp.v(10), 'craigslist', NULL, 'https://flagstaff.craigslist.org/cto/d/leupp-4500-gmc-k3500/8000000005.html', NULL, '2026-11-02'),
  (pg_temp.v(11), 'craigslist', '8000000006', pg_temp.share('carlsborg-1983-chevrolet-c10', '6'), 'ingest:craigslist-capture', '2026-11-01'),
  (pg_temp.v(12), 'craigslist', '8000000006', pg_temp.share('carlsborg-1983-chevrolet-c10-shortbed', '6'), 'ingest:craigslist-capture', '2026-11-02'),
  (pg_temp.v(13), 'craigslist', '8000000007', pg_temp.share('austin-2001-toyota-tacoma', '7'), 'ingest:craigslist-capture', '2026-11-01'),
  (pg_temp.v(14), 'craigslist', '8000000007', pg_temp.share('austin-2001-toyota-tacoma-4x4', '7'), 'ingest:craigslist-capture', '2026-11-02'),
  (pg_temp.v(15), 'craigslist', '8000000008', pg_temp.share('reno-2005-ford-mustang', '8'), 'ingest:craigslist-capture', '2026-11-01'),
  (pg_temp.v(16), 'craigslist', '8000000009', pg_temp.share('ocala-1966-ford-mustang', '9'), 'ingest:craigslist-capture', '2026-11-01'),
  (pg_temp.v(17), 'craigslist', '8000000009', pg_temp.share('ocala-1966-ford-mustang-coupe', '9'), 'ingest:craigslist-capture', '2026-11-25'),
  (pg_temp.v(18), 'craigslist', '8000000009', pg_temp.share('ocala-1990-ford-bronco-4x4', '9'), 'ingest:craigslist-capture', '2026-11-10'),
  (pg_temp.v(19), 'craigslist', '8000000010', pg_temp.share('tempe-1972-c10-cheyenne-super-chevy', '10'), 'ingest:craigslist-capture', '2026-11-01'),
  (pg_temp.v(20), 'craigslist', '8000000010', pg_temp.share('chandler-1972-c10-cheyenne-super-chevy', '10'), 'ingest:craigslist-capture', '2026-11-02');

INSERT INTO public.vehicle_images (vehicle_id, image_url) VALUES
  (pg_temp.v(1), 'https://images.craigslist.org/00A0A_aaaaaaaaaa1_0t20CI_1200x900.jpg'),
  (pg_temp.v(2), 'https://images.craigslist.org/00A0A_aaaaaaaaaa1_0t20CI_600x450.jpg'),
  (pg_temp.v(2), 'https://images.craigslist.org/00B0B_bbbbbbbbbb2_0t20CI_1200x900.jpg'),
  (pg_temp.v(3), 'https://images.craigslist.org/00C0C_ccccccccccc_0t20CI_1200x900.jpg'),
  (pg_temp.v(4), 'https://images.craigslist.org/00D0D_ddddddddddd_0t20CI_1200x900.jpg'),
  (pg_temp.v(5), 'https://images.craigslist.org/00E0E_eeeeeeeeeee_0t20CI_1200x900.jpg'),
  (pg_temp.v(6), 'https://images.craigslist.org/00E0E_eeeeeeeeeee_0t20CI_1200x900.jpg'),
  (pg_temp.v(7), 'https://images.craigslist.org/00F0F_fffffffffff_0t20CI_1200x900.jpg'),
  (pg_temp.v(8), 'https://images.craigslist.org/00G0G_ggggggggggg_0t20CI_1200x900.jpg'),
  (pg_temp.v(13), 'https://images.craigslist.org/00H0H_hhhhhhhhhhh_0t20CI_1200x900.jpg'),
  (pg_temp.v(14), 'https://images.craigslist.org/00H0H_hhhhhhhhhhh_0t20CI_1200x900.jpg'),
  (pg_temp.v(16), 'https://images.craigslist.org/00I0I_iiiiiiiiiii_0t20CI_1200x900.jpg'),
  (pg_temp.v(17), 'https://images.craigslist.org/00I0I_iiiiiiiiiii_0t20CI_1200x900.jpg'),
  (pg_temp.v(18), 'https://images.craigslist.org/00J0J_jjjjjjjjjjj_0t20CI_1200x900.jpg'),
  (pg_temp.v(19), 'https://images.craigslist.org/00K0K_kkkkkkkkkkk_0t20CI_1200x900.jpg'),
  (pg_temp.v(20), 'https://images.craigslist.org/00L0L_lllllllllll_0t20CI_1200x900.jpg');
INSERT INTO public.vehicle_merge_proposals (primary_vehicle_id, duplicate_vehicle_id, match_type, confidence_score, status, detected_by)
VALUES (pg_temp.v(13), pg_temp.v(14), 'exact_listing_url', 90, 'rejected', 'earlier-review');

SET statement_timeout = '60s';
SET lock_timeout = '5s';
\ir ../migrations/20261204223700_fold_craigslist_post_duplicates.sql
-- A second application changes nothing and passes its own guard.
\ir ../migrations/20261204223700_fold_craigslist_post_duplicates.sql
RESET statement_timeout;
RESET lock_timeout;

SELECT pg_temp.ok('verdicts per post',
  (SELECT jsonb_object_agg(p, public.craigslist_post_duplicate_verdict(p) ->> 'class')
   FROM unnest(ARRAY['8000000001','8000000002','8000000003','8000000004','8000000005','8000000006','8000000007','8000000008','8000000009','8000000010']) p)
  = '{"8000000001":"same_car","8000000002":"different_car","8000000003":"undecided_same_listing",
      "8000000004":"undecided_photos_differ","8000000005":"undecided_weak_identity","8000000006":"same_car_owned",
      "8000000007":"same_car","8000000008":"single","8000000009":"undecided_conflict",
      "8000000010":"undecided_photos_differ"}'::jsonb);
SELECT pg_temp.ok('survivor is the vehicle seen last',
  (public.craigslist_post_duplicate_verdict('8000000001') ->> 'survivor')::uuid = pg_temp.v(2));

CREATE TEMP TABLE dry AS SELECT public.fold_craigslist_post_duplicates('test-run', false, 50) AS r;
-- post 8000000007 carries a decision on every member already (the earlier rejection), so it is not walked
SELECT pg_temp.ok('dry run counts the eight undecided groups and writes nothing',
  (SELECT (r -> 'classes') = '{"same_car":1,"different_car":1,"undecided_same_listing":1,"undecided_photos_differ":2,"undecided_weak_identity":1,"undecided_conflict":1,"same_car_owned":1}'::jsonb
     AND (r ->> 'groups')::int = 8 FROM dry)
  AND (SELECT count(*) FROM public.vehicle_merge_proposals) = 1
  AND NOT EXISTS (SELECT 1 FROM public.vehicles WHERE merged_into_vehicle_id IS NOT NULL));

CREATE TEMP TABLE run1 AS SELECT public.fold_craigslist_post_duplicates('test-run', true, 50) AS r;
SELECT pg_temp.ok('same car merged into the survivor through a proposal carrying the run id and the evidence',
  (SELECT merged_into_vehicle_id = pg_temp.v(2) AND status = 'merged' AND deleted_at IS NOT NULL FROM public.vehicles WHERE id = pg_temp.v(1))
  AND (SELECT status = 'merged' AND detected_by = 'test-run' AND match_reasoning ->> 'class' = 'same_car'
       FROM public.vehicle_merge_proposals WHERE primary_vehicle_id = pg_temp.v(2) AND duplicate_vehicle_id = pg_temp.v(1))
  AND (SELECT (r ->> 'merged')::int = 1 FROM run1));
SELECT pg_temp.ok('different car: both stand, one rejected decision with the run id',
  (SELECT count(*) FROM public.vehicles WHERE id IN (pg_temp.v(3), pg_temp.v(4)) AND deleted_at IS NULL) = 2
  AND (SELECT status = 'rejected' AND detected_by = 'test-run' AND reviewed_at IS NOT NULL
       FROM public.vehicle_merge_proposals WHERE primary_vehicle_id = pg_temp.v(4) AND duplicate_vehicle_id = pg_temp.v(3)));
SELECT pg_temp.ok('undecided groups: both stand, detected rows for review',
  (SELECT count(*) FROM public.vehicles WHERE id IN (pg_temp.v(5), pg_temp.v(6), pg_temp.v(7), pg_temp.v(8), pg_temp.v(9), pg_temp.v(10))
     AND deleted_at IS NULL) = 6
  AND (SELECT count(*) FROM public.vehicle_merge_proposals WHERE status = 'detected' AND detected_by = 'test-run') = 5);
SELECT pg_temp.ok('mixed group judged per pair: the copy is detected, the edited-in car rejected, nothing merged',
  (SELECT count(*) FROM public.vehicles WHERE id IN (pg_temp.v(16), pg_temp.v(17), pg_temp.v(18)) AND deleted_at IS NULL) = 3
  AND (SELECT status FROM public.vehicle_merge_proposals WHERE primary_vehicle_id = pg_temp.v(17) AND duplicate_vehicle_id = pg_temp.v(16)) = 'detected'
  AND (SELECT status FROM public.vehicle_merge_proposals WHERE primary_vehicle_id = pg_temp.v(17) AND duplicate_vehicle_id = pg_temp.v(18)) = 'rejected');
SELECT pg_temp.ok('reordered model words with disjoint photos are detected, never rejected',
  (SELECT status FROM public.vehicle_merge_proposals WHERE primary_vehicle_id = pg_temp.v(20) AND duplicate_vehicle_id = pg_temp.v(19)) = 'detected');
SELECT pg_temp.ok('app.writer is not left set after the run',
  coalesce(current_setting('app.writer', true), '') = '');
SELECT pg_temp.ok('owned same car: proposed and left for the owner',
  (SELECT count(*) FROM public.vehicles WHERE id IN (pg_temp.v(11), pg_temp.v(12)) AND deleted_at IS NULL) = 2
  AND (SELECT status = 'proposed' FROM public.vehicle_merge_proposals WHERE duplicate_vehicle_id IN (pg_temp.v(11), pg_temp.v(12))));
SELECT pg_temp.ok('an earlier rejected decision is never overridden',
  (SELECT count(*) FROM public.vehicles WHERE id IN (pg_temp.v(13), pg_temp.v(14)) AND deleted_at IS NULL) = 2
  AND (SELECT status FROM public.vehicle_merge_proposals WHERE primary_vehicle_id = pg_temp.v(13) AND duplicate_vehicle_id = pg_temp.v(14)) = 'rejected');

CREATE TEMP TABLE run2 AS SELECT public.fold_craigslist_post_duplicates('test-run-2', true, 50) AS r;
SELECT pg_temp.ok('a second run walks no decided group and writes nothing',
  (SELECT (r ->> 'groups')::int = 0 FROM run2)
  AND NOT EXISTS (SELECT 1 FROM public.vehicle_merge_proposals WHERE detected_by = 'test-run-2'));

SELECT pg_temp.ok('both functions are service_role only',
  has_function_privilege('service_role', 'public.fold_craigslist_post_duplicates(text,boolean,integer,text[])', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.fold_craigslist_post_duplicates(text,boolean,integer,text[])', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.fold_craigslist_post_duplicates(text,boolean,integer,text[])', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.craigslist_post_duplicate_verdict(text)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.craigslist_post_duplicate_verdict(text)', 'EXECUTE'));
