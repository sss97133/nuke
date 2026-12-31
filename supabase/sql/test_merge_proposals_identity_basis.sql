-- Disposable PG17: typed identity basis on merge_proposals, vehicle_platform_image_keys and
-- extract_platform_image_key (20261218120100), and its rollback.
-- Covers: the three nullable identity columns and their CHECKs (allowed bases, overlap in [0, 1]); existing proposal
-- rows are untouched (NULL identity fields); the extractor returns the eBay /g/<key>/ and Craigslist <slot>_<id> keys
-- and nothing for other URLs or NULL; the lookup table keys (platform, image_key, vehicle_id), allows one key on
-- several vehicles, rejects other platforms and unknown vehicles, cascades on vehicle delete, has RLS on with no
-- policy; the migration is idempotent; the rollback removes only the new objects and keeps proposal rows.
-- Synthetic fixtures only. Run from the repo root in an empty database named dm_refinement_<name>.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.merge_proposals') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION public.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;

-- guardrail-allow(center-key-fk): merge_proposals.vehicle_a_id/vehicle_b_id and vehicle_platform_image_keys.vehicle_id: synthetic stub of the live table in a disposable test database
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.merge_proposals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_a_id uuid NOT NULL REFERENCES public.vehicles(id),
  vehicle_b_id uuid NOT NULL REFERENCES public.vehicles(id),
  detection_source text NOT NULL,
  ai_decision text NOT NULL,
  status text DEFAULT 'pending',
  match_tier integer,
  UNIQUE (vehicle_a_id, vehicle_b_id)
);
INSERT INTO public.vehicles VALUES
  ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b'), ('00000000-0000-0000-0000-00000000000c');
INSERT INTO public.merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, match_tier) VALUES
  ('00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b', 'ingest-entity-resolution', 'REVIEW', 3);

\i supabase/migrations/20261218120100_merge_proposals_identity_basis.sql
\i supabase/migrations/20261218120100_merge_proposals_identity_basis.sql

-- Columns
SELECT public.assert_true((SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public'
  AND table_name = 'merge_proposals' AND column_name IN ('identity_basis', 'identity_overlap', 'identity_evidence')
  AND is_nullable = 'YES') = 3, 'three nullable identity columns added');
SELECT public.assert_true((SELECT format_type(atttypid, atttypmod) FROM pg_attribute
  WHERE attrelid = 'public.merge_proposals'::regclass AND attname = 'identity_overlap') = 'numeric(5,4)',
  'identity_overlap is numeric(5,4)');
SELECT public.assert_true((SELECT identity_basis IS NULL AND identity_overlap IS NULL AND identity_evidence IS NULL
  FROM public.merge_proposals), 'existing proposal keeps NULL identity fields');
SELECT public.assert_true((SELECT count(*) FROM pg_constraint WHERE conrelid = 'public.merge_proposals'::regclass
  AND conname IN ('merge_proposals_identity_basis_check', 'merge_proposals_identity_overlap_check') AND convalidated) = 2,
  'both identity CHECKs exist and are validated');

UPDATE public.merge_proposals SET identity_basis = 'photo_key', identity_overlap = 0.7500,
  identity_evidence = '{"platform":"ebay","shared_keys":3}';
UPDATE public.merge_proposals SET identity_basis = 'none', identity_overlap = 0;
UPDATE public.merge_proposals SET identity_basis = 'vin', identity_overlap = 1;
DO $$ BEGIN
  BEGIN
    UPDATE public.merge_proposals SET identity_basis = 'zip_price';
    RAISE EXCEPTION 'FAIL: unknown identity_basis accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    UPDATE public.merge_proposals SET identity_overlap = 1.5;
    RAISE EXCEPTION 'FAIL: overlap above 1 accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    UPDATE public.merge_proposals SET identity_overlap = -0.1;
    RAISE EXCEPTION 'FAIL: negative overlap accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
END $$;

-- Extractor
SELECT public.assert_true((SELECT platform = 'ebay' AND image_key = 'AbCdEfGh1234' FROM public.extract_platform_image_key(
  'https://i.ebayimg.com/images/g/AbCdEfGh1234/s-l1600.jpg')), 'eBay /g/<key>/ extracted');
SELECT public.assert_true((SELECT platform = 'craigslist' AND image_key = '00i0i_abc123XYZ' FROM public.extract_platform_image_key(
  'https://images.craigslist.org/00i0i_abc123XYZ_600x450.jpg')), 'Craigslist <slot>_<id> extracted');
SELECT public.assert_true((SELECT count(*) FROM public.extract_platform_image_key('https://bringatrailer.com/wp-content/uploads/a.jpg')) = 0,
  'other platform URL yields no key');
SELECT public.assert_true((SELECT count(*) FROM public.extract_platform_image_key(NULL)) = 0, 'NULL URL yields no key');

-- Lookup table
SELECT public.assert_true((SELECT relrowsecurity FROM pg_class WHERE oid = 'public.vehicle_platform_image_keys'::regclass),
  'lookup table has RLS enabled');
SELECT public.assert_true((SELECT count(*) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'vehicle_platform_image_keys') = 0,
  'lookup table has no policy (service role only)');
SELECT public.assert_true(to_regclass('public.idx_vpik_vehicle_id') IS NOT NULL, 'vehicle_id index exists');
INSERT INTO public.vehicle_platform_image_keys (platform, image_key, vehicle_id) VALUES
  ('ebay', 'AbCdEfGh1234', '00000000-0000-0000-0000-00000000000a'),
  ('ebay', 'AbCdEfGh1234', '00000000-0000-0000-0000-00000000000b'),
  ('craigslist', '00i0i_abc123XYZ', '00000000-0000-0000-0000-00000000000c');
INSERT INTO public.vehicle_platform_image_keys (platform, image_key, vehicle_id) VALUES
  ('ebay', 'AbCdEfGh1234', '00000000-0000-0000-0000-00000000000a') ON CONFLICT DO NOTHING;
SELECT public.assert_true((SELECT count(*) FROM public.vehicle_platform_image_keys WHERE platform = 'ebay' AND image_key = 'AbCdEfGh1234') = 2,
  'one key can point at two vehicles (relist candidates), duplicate insert ignored');
DO $$ BEGIN
  BEGIN
    INSERT INTO public.vehicle_platform_image_keys (platform, image_key, vehicle_id)
    VALUES ('bat', 'x', '00000000-0000-0000-0000-00000000000a');
    RAISE EXCEPTION 'FAIL: unknown platform accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    INSERT INTO public.vehicle_platform_image_keys (platform, image_key, vehicle_id)
    VALUES ('ebay', 'y', '00000000-0000-0000-0000-0000000000ff');
    RAISE EXCEPTION 'FAIL: unknown vehicle accepted';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;
END $$;
DELETE FROM public.vehicles WHERE id = '00000000-0000-0000-0000-00000000000c';
SELECT public.assert_true((SELECT count(*) FROM public.vehicle_platform_image_keys WHERE platform = 'craigslist') = 0,
  'keys cascade when their vehicle is deleted');

-- Rollback
\i supabase/rollbacks/20261218120100_merge_proposals_identity_basis_down.sql
SELECT public.assert_true(to_regclass('public.vehicle_platform_image_keys') IS NULL
  AND to_regclass('public.idx_vpik_vehicle_id') IS NULL
  AND to_regprocedure('public.extract_platform_image_key(text)') IS NULL, 'rollback drops lookup table, index and extractor');
SELECT public.assert_true((SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public'
  AND table_name = 'merge_proposals' AND column_name LIKE 'identity_%') = 0, 'rollback drops the identity columns');
SELECT public.assert_true((SELECT count(*) FROM pg_constraint WHERE conrelid = 'public.merge_proposals'::regclass
  AND conname LIKE 'merge_proposals_identity_%') = 0, 'rollback drops the identity CHECKs');
SELECT public.assert_true((SELECT count(*) FROM public.merge_proposals) = 1, 'rollback keeps proposal rows');
SELECT 'test_merge_proposals_identity_basis: ok' AS result;
