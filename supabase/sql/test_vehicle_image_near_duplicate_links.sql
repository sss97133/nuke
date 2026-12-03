-- link_near_duplicate_vehicle_images (20261203004700): a listing re-upload of the owner's photo (pHash within the rule,
-- no capture clock) is marked is_duplicate of the owner's row; two burst frames of one subject (clocks seconds apart)
-- stay two photos; a copy holding a reviewed reading or the cover is held, never marked; a far hash stays distinct;
-- each copy links straight to its nearest canonical (no chaining); only a gallery-eligible row is a canonical; a dry run
-- writes nothing; each mark writes one capture_exact_copy_log row and one run row; revert_duplicate_image_run restores
-- the rows; record_vehicle_image_phashes fills only empty hashes; the job picks only vehicles hashed since their last
-- link run; service role only; re-applying the migration is a no-op.
-- guardrail-allow(center-key-fk): vehicle_images.vehicle_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): image_observations.image_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): monitored_auctions.vehicle_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): vehicle_image_byte_mismatches.image_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): activity_calls.vehicle_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): capture_exact_copy_log.image_id: synthetic fixture table in a disposable test database
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_vehicle_image_near_duplicate%' OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires empty disposable dm_refinement_vehicle_image_near_duplicate* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;

-- the live shapes these writers read (2026-12-02), cut to the columns they touch
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, image_count int, user_id uuid);
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY, vehicle_id uuid, user_id uuid, image_url text, file_hash text,
  file_size bigint, source text, is_external boolean, exif_data jsonb, taken_at timestamptz, phash text, dhash text,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(), gallery_ok boolean DEFAULT true,
  is_primary boolean DEFAULT false, is_duplicate boolean DEFAULT false, duplicate_of uuid, is_superseded boolean DEFAULT false);
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT coalesce(($1).is_duplicate, false) = false AND coalesce(($1).is_superseded, false) = false AND ($1).gallery_ok $$;
CREATE TABLE public.image_observations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid, is_active boolean, agent_version text);
CREATE TABLE public.monitored_auctions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, is_live boolean, auction_end_time timestamptz);
CREATE TABLE public.vehicle_image_byte_mismatches(image_id uuid PRIMARY KEY);
CREATE FUNCTION public.vehicle_image_holds_wrong_bytes(p_image_id uuid) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT EXISTS (SELECT 1 FROM public.vehicle_image_byte_mismatches WHERE image_id = p_image_id) $$;
CREATE TABLE public.activity_calls(vehicle_id uuid, at timestamptz DEFAULT clock_timestamp());
CREATE FUNCTION public.compute_vehicle_activity(p_vehicle uuid) RETURNS timestamptz LANGUAGE plpgsql AS
$$ BEGIN INSERT INTO public.activity_calls(vehicle_id) VALUES (p_vehicle); RETURN now(); END $$;
CREATE TABLE public.capture_exact_copy_log (run_id uuid NOT NULL, image_id uuid NOT NULL, original_id uuid NOT NULL,
  user_id uuid NOT NULL, file_hash text NOT NULL, prior jsonb NOT NULL, signature text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(), reverted_at timestamptz, PRIMARY KEY (run_id, image_id));
ALTER TABLE public.capture_exact_copy_log ENABLE ROW LEVEL SECURITY;
\i supabase/migrations/20261122000500_retire_duplicate_vehicle_image.sql

CREATE FUNCTION pg_temp.assert_true(ok boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'contract failed: %', msg; END IF; END $$;
CREATE FUNCTION pg_temp.i(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
-- flip the bits of a 16-hex hash set in mask (distinct regions keep the pairwise distances exact)
CREATE FUNCTION pg_temp.f(h text, mask bigint) RETURNS text LANGUAGE sql IMMUTABLE AS
$$ SELECT lpad(to_hex((('x' || h)::bit(64)::bigint) # mask), 16, '0') $$;

\i supabase/migrations/20261203004700_vehicle_image_near_duplicate_links.sql
\i supabase/migrations/20261203004700_vehicle_image_near_duplicate_links.sql
\i supabase/migrations/20261203012500_near_duplicate_linker_pair_join.sql
\i supabase/migrations/20261203012500_near_duplicate_linker_pair_join.sql
SELECT pg_temp.assert_true((SELECT count(*) = 1 FROM public.image_near_duplicate_rules WHERE active), 'one active rule; re-apply is a no-op');
INSERT INTO public.image_near_duplicate_rules(rule_id, hash_algo, max_phash_distance, max_dhash_distance, max_clock_gap_seconds, verified)
VALUES ('contract', 'test', 2, 4, 1, '{"by": "contract"}');

-- vehicle 901: owner originals (is_external false, clocked) and listing copies (is_external true, no clock)
INSERT INTO public.vehicles VALUES (pg_temp.i(901), 0, pg_temp.i(800)), (pg_temp.i(902), 0, NULL);
INSERT INTO public.vehicle_images(id, vehicle_id, user_id, image_url, source, is_external, taken_at, phash, file_size, is_primary, gallery_ok) VALUES
 (pg_temp.i(1),  pg_temp.i(901), pg_temp.i(800), 'https://s/o1.heic', 'capture_relay_ios', false, '2026-10-28 17:00:00+00', 'f0f0f0f0f0f0f0f0', 3000, false, true),
 -- another frame: 4 bits away (0xF00), 2 s later -> a different photo
 (pg_temp.i(2),  pg_temp.i(901), pg_temp.i(800), 'https://s/o2.heic', 'capture_relay_ios', false, '2026-10-28 17:00:02+00', pg_temp.f('f0f0f0f0f0f0f0f0', 3840), 3000, false, true),
 -- the same frame as o1 through iPhoto, same second, holds a reviewed reading -> held
 (pg_temp.i(3),  pg_temp.i(901), pg_temp.i(800), 'https://s/i3.jpeg', 'iphoto', false, '2026-10-28 17:00:00.4+00', pg_temp.f('f0f0f0f0f0f0f0f0', 1), 2000, false, true),
 -- the same frame as o1 through the SSD sweep, zone-shifted 4 h, no reading -> linked to o1
 (pg_temp.i(4),  pg_temp.i(901), pg_temp.i(800), 'https://s/d4.jpg', 'ssd_blast', false, '2026-10-28 21:00:00+00', pg_temp.f('f0f0f0f0f0f0f0f0', 196608), 1000, false, true),
 -- listing copy of o1 (3 bits) -> linked to o1, the nearest canonical
 (pg_temp.i(5),  pg_temp.i(901), NULL, 'https://l/IMG_1.jpg', 'bat_import', true, NULL, pg_temp.f('f0f0f0f0f0f0f0f0', 50331648), 500, false, true),
 -- listing copy of o2 (exactly o2's hash) -> linked to o2, not chained to o1
 (pg_temp.i(6),  pg_temp.i(901), NULL, 'https://l/IMG_2.jpg', 'bat_import', true, NULL, pg_temp.f('f0f0f0f0f0f0f0f0', 3840), 500, false, true),
 -- a listing photo of something else -> distinct
 (pg_temp.i(7),  pg_temp.i(901), NULL, 'https://l/other.jpg', 'bat_import', true, NULL, '0f0f0f0f0f0f0f0f', 500, false, true),
 -- the cover: a listing copy of the far photo o8 below -> held as the cover
 (pg_temp.i(8),  pg_temp.i(901), pg_temp.i(800), 'https://s/o8.heic', 'capture_relay_ios', false, '2026-10-29 10:00:00+00', '123456789abcdef0', 3000, false, true),
 (pg_temp.i(9),  pg_temp.i(901), NULL, 'https://l/IMG_9.jpg', 'bat_import', true, NULL, pg_temp.f('123456789abcdef0', 1), 500, true, true),
 -- an owner row hidden from the gallery: never a canonical, so its listing copy stays visible
 (pg_temp.i(10), pg_temp.i(901), pg_temp.i(800), 'https://s/o10.heic', 'capture_relay_ios', false, '2026-10-30 10:00:00+00', 'aaaaaaaaaaaaaaaa', 3000, false, false),
 (pg_temp.i(11), pg_temp.i(901), NULL, 'https://l/IMG_11.jpg', 'bat_import', true, NULL, pg_temp.f('aaaaaaaaaaaaaaaa', 1), 500, false, true),
 -- burst frame of o1 within the hash bounds (2 bits) but 3 s later -> a different photo
 (pg_temp.i(15), pg_temp.i(901), pg_temp.i(800), 'https://s/o15.heic', 'capture_relay_ios', false, '2026-10-28 17:00:03+00', pg_temp.f('f0f0f0f0f0f0f0f0', 48), 3000, false, true),
 -- a printed form of the same vendor: pHash 1 from o1, dHash 6 away -> a different photo
 (pg_temp.i(14), pg_temp.i(901), NULL, 'https://l/IMG_14.jpg', 'bat_import', true, NULL, pg_temp.f('f0f0f0f0f0f0f0f0', 2), 500, false, true),
 -- not yet hashed, and one with no picture
 (pg_temp.i(12), pg_temp.i(901), NULL, 'https://l/IMG_12.jpg', 'bat_import', true, NULL, NULL, 500, false, true),
 (pg_temp.i(13), pg_temp.i(901), pg_temp.i(800), '', 'imessage_thread', true, '2026-10-30 11:00:00+00', NULL, NULL, false, false);
INSERT INTO public.image_observations(image_id, is_active, agent_version) VALUES (pg_temp.i(3), true, 'reviewed_image_analysis_v1');
-- dHash: every row near its pHash twin except o14 (6 bits off); the unhashed row 12 has none
UPDATE public.vehicle_images SET dhash = 'aaaa0000aaaa0000' WHERE phash IS NOT NULL; -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
UPDATE public.vehicle_images SET dhash = pg_temp.f('aaaa0000aaaa0000', 63) WHERE id = pg_temp.i(14); -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture

-- service role only
SELECT pg_temp.assert_true(NOT has_function_privilege('anon', 'public.link_near_duplicate_vehicle_images(uuid, text, boolean, integer, text)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.record_vehicle_image_phashes(uuid, jsonb, text, text)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.vehicle_photo_identity_counts(uuid)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.revert_duplicate_image_run(uuid, uuid, integer)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.link_near_duplicate_vehicle_images(uuid, text, boolean, integer, text)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.link_near_duplicates_due(integer, integer)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.record_vehicle_image_phashes(uuid, jsonb, text, text)', 'EXECUTE'),
  'executable by service_role only');

-- hash landing fills only empty values and refuses malformed hashes
DO $$ BEGIN
  PERFORM public.record_vehicle_image_phashes(pg_temp.i(901), '[{"image_id":"00000000-0000-4000-8000-000000000012","phash":"XYZ","dhash":"0000000000000000"}]', 'test', 'contract');
  RAISE EXCEPTION 'contract failed: a malformed hash was accepted';
EXCEPTION WHEN invalid_parameter_value THEN NULL; END $$;
SELECT public.record_vehicle_image_phashes(pg_temp.i(901), jsonb_build_array(
  jsonb_build_object('image_id', pg_temp.i(12), 'phash', 'ffffffff00000000', 'dhash', '00000000ffffffff'),
  jsonb_build_object('image_id', pg_temp.i(1), 'phash', '0000000000000000', 'dhash', '0000000000000000'),
  jsonb_build_object('image_id', pg_temp.i(2), 'phash', '0000000000000000', 'dhash', '0000000000000000')), 'test-algo', 'contract') AS h \gset
SELECT pg_temp.assert_true((:'h')::jsonb->>'upserted' = '1'
  AND (SELECT phash = 'ffffffff00000000' AND dhash = '00000000ffffffff' FROM vehicle_images WHERE id = pg_temp.i(12))
  AND (SELECT phash = 'f0f0f0f0f0f0f0f0' AND dhash = 'aaaa0000aaaa0000' FROM vehicle_images WHERE id = pg_temp.i(1))
  AND (SELECT count(*) = 1 AND bool_and(kind = 'hash' AND rows_in = 3 AND rows_written = 1 AND hash_algo = 'test-algo')
         FROM image_near_duplicate_runs WHERE vehicle_id = pg_temp.i(901)),
  'only the empty hash filled; one hash run row');

-- dry run: the plan, and nothing written
SELECT public.link_near_duplicate_vehicle_images(pg_temp.i(901), 'contract', true, 100, 'contract') AS d \gset
SELECT pg_temp.assert_true((:'d')::jsonb->>'status' = 'dry_run' AND ((:'d')::jsonb->>'links')::int = 3 AND ((:'d')::jsonb->>'held')::int = 2,
  format('dry run plans 3 links and 2 held: %s', :'d'));
SELECT pg_temp.assert_true(NOT EXISTS (SELECT 1 FROM vehicle_images WHERE is_duplicate) AND NOT EXISTS (SELECT 1 FROM capture_exact_copy_log)
  AND (SELECT count(*) FROM image_near_duplicate_runs WHERE kind = 'link') = 0, 'dry run wrote nothing');

-- the job finds the hashed vehicle, links it, and does not come back until it is hashed again
SELECT public.link_near_duplicates_due(5, 100) AS j \gset
SELECT pg_temp.assert_true(((:'j')::jsonb->>'vehicles')::int = 1, format('job visited the hashed vehicle: %s', :'j'));
SELECT pg_temp.assert_true(((public.link_near_duplicates_due(5, 100))->>'vehicles')::int = 0, 'job is idle until new hashes land');
-- the job ran under the active migration rule; re-run under the contract rule finds nothing new
SELECT pg_temp.assert_true((SELECT is_duplicate AND duplicate_of = pg_temp.i(1) FROM vehicle_images WHERE id = pg_temp.i(5)), 'listing copy of o1 linked to o1');
SELECT pg_temp.assert_true((SELECT is_duplicate AND duplicate_of = pg_temp.i(2) FROM vehicle_images WHERE id = pg_temp.i(6)), 'listing copy of o2 linked to o2, not chained to o1');
SELECT pg_temp.assert_true((SELECT is_duplicate AND duplicate_of = pg_temp.i(1) FROM vehicle_images WHERE id = pg_temp.i(4)), 'zone-shifted SSD copy linked to o1');
SELECT pg_temp.assert_true((SELECT NOT is_duplicate FROM vehicle_images WHERE id = pg_temp.i(2)), 'another frame stays its own photo');
SELECT pg_temp.assert_true((SELECT NOT is_duplicate FROM vehicle_images WHERE id = pg_temp.i(15)), 'a burst frame 3 s apart stays its own photo');
SELECT pg_temp.assert_true((SELECT NOT is_duplicate FROM vehicle_images WHERE id = pg_temp.i(3)), 'copy holding a reading is held');
SELECT pg_temp.assert_true((SELECT NOT is_duplicate AND is_primary FROM vehicle_images WHERE id = pg_temp.i(9)), 'the cover is held');
SELECT pg_temp.assert_true((SELECT NOT is_duplicate FROM vehicle_images WHERE id = pg_temp.i(7)), 'a different photo stays distinct');
SELECT pg_temp.assert_true((SELECT NOT is_duplicate FROM vehicle_images WHERE id = pg_temp.i(14)), 'pHash alone is not enough: a dHash 6 bits off stays distinct');
SELECT pg_temp.assert_true((SELECT NOT is_duplicate FROM vehicle_images WHERE id = pg_temp.i(11)), 'no canonical that the gallery hides');
SELECT pg_temp.assert_true((SELECT count(*) = 3 AND bool_and(writer = 'link_near_duplicate_vehicle_images' AND matched_on = 'phash'
    AND match_value LIKE 'phash_distance=%;dhash_distance=%' AND before_image->>'id' = image_id::text AND actor IS NULL)
  FROM capture_exact_copy_log), 'one log row per mark, with distance and before-image');
SELECT pg_temp.assert_true((SELECT count(*) = 1 AND bool_and(rows_written = 3) FROM image_near_duplicate_runs WHERE kind = 'link'), 'one link run row');
SELECT pg_temp.assert_true((SELECT count(*) = 1 FROM activity_calls), 'activity recomputed once (a clocked owner copy was marked)');

SELECT public.vehicle_photo_identity_counts(pg_temp.i(901)) AS c \gset
SELECT pg_temp.assert_true(((:'c')::jsonb->>'rows')::int = 15 AND ((:'c')::jsonb->>'near_duplicate_groups')::int = 2
  AND ((:'c')::jsonb->'near_duplicate_copies_by_pair'->>'bat_import -> capture_relay_ios')::int = 2
  AND ((:'c')::jsonb->>'not_assessed_no_picture')::int = 1,
  format('breakdown reader: %s', :'c'));

-- revert restores every mark of the run
SELECT run_id AS run FROM image_near_duplicate_runs WHERE kind = 'link' \gset
SELECT public.revert_duplicate_image_run(:'run', pg_temp.i(700), 200) AS rv \gset
SELECT pg_temp.assert_true(((:'rv')::jsonb->>'restored')::int = 3 AND ((:'rv')::jsonb->>'remaining')::int = 0
  AND NOT EXISTS (SELECT 1 FROM vehicle_images WHERE is_duplicate), format('revert restored the run: %s', :'rv'));

-- refusals
SELECT pg_temp.assert_true(public.link_near_duplicate_vehicle_images(pg_temp.i(901), 'contract', true, 100, 'nope')->>'reason' = 'no_rule', 'unknown rule refused');
DO $$ BEGIN
  PERFORM public.link_near_duplicate_vehicle_images(pg_temp.i(901), ' ');
  RAISE EXCEPTION 'contract failed: a blank actor was accepted';
EXCEPTION WHEN null_value_not_allowed THEN NULL; END $$;

-- the due-vehicle reader: a monitored lot with an account holder, still unhashed; a lot without one is not visited
INSERT INTO public.monitored_auctions(vehicle_id, is_live, auction_end_time) VALUES (pg_temp.i(901), true, now() + interval '5 days'), (pg_temp.i(902), true, now() + interval '5 days');
UPDATE public.vehicle_images SET phash = NULL WHERE id = pg_temp.i(7);
INSERT INTO public.vehicle_images(id, vehicle_id, image_url, source, is_external) -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
VALUES (pg_temp.i(30), pg_temp.i(902), 'https://l/x.jpg', 'bat_import', true);
SELECT pg_temp.assert_true((SELECT count(*) = 1 AND bool_and(vehicle_id = pg_temp.i(901)) FROM public.image_near_duplicate_due_vehicles(3)),
  'due reader lists the account holder''s lot only');
SELECT pg_temp.assert_true((SELECT count(*) = 1 FROM public.image_perceptual_hash_pending(pg_temp.i(901), 10)), 'pending lists the unhashed row with a picture only');

\echo 'test_vehicle_image_near_duplicate_links: all assertions passed'
