-- Disposable PG17 only (database name dm_refinement_*), run from the repository root:
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_live_value -f supabase/sql/test_live_lot_title_and_value.sql
-- Contract for 20261230230100_live_lot_title_and_value.sql on the BaT board fixture, over the reader bodies live before it:
-- a lot with only a listing_title comes back titled; a relisted lot whose value is filed under its car's id shows it; a
-- value from an earlier auction is not shown; no row is added, dropped or lengthened; a second run changes nothing; the
-- undo restores both bodies.
\set ON_ERROR_STOP on
\ir test_market_pulse_live_snapshot_identity.sql
\ir ../migrations/20261228170325_pulse_listing_units.sql
\ir ../migrations/20261228181530_extended_listing_units.sql

ALTER TABLE public.vehicles_before_units ADD COLUMN IF NOT EXISTS listing_title text;
DO $$ BEGIN
  EXECUTE 'CREATE OR REPLACE VIEW public.vehicles AS SELECT x.*, b.listing_title FROM ('
    || rtrim(pg_get_viewdef('public.vehicles'::regclass), '; ') || ') x JOIN public.vehicles_before_units b ON b.id = x.id';
END $$;
SELECT public.refresh_market_pulse_live_snapshot();
CREATE TEMP TABLE value_bodies AS SELECT oid, md5(prosrc) body, proacl FROM pg_proc
  WHERE oid IN ('market_pulse_live()'::regprocedure, 'market_pulse_live_build()'::regprocedure);
CREATE TEMP TABLE value_before AS SELECT public.market_pulse_live() j;

\ir ../migrations/20261230230100_live_lot_title_and_value.sql
CREATE TEMP TABLE value_once AS SELECT oid, md5(prosrc) body FROM pg_proc WHERE oid IN (SELECT oid FROM value_bodies);
\ir ../migrations/20261230230100_live_lot_title_and_value.sql
DO $$ BEGIN
  ASSERT (SELECT bool_and(o.body = md5(p.prosrc)) FROM value_once o JOIN pg_proc p USING (oid)), 'a second run changes nothing';
  ASSERT (SELECT bool_and(b.proacl IS NOT DISTINCT FROM p.proacl) FROM value_bodies b JOIN pg_proc p USING (oid)), 'grants unchanged';
  ASSERT (SELECT bool_and(b.body <> md5(p.prosrc)) FROM value_bodies b JOIN pg_proc p USING (oid)), 'both readers changed';
END $$;

-- One plain lot loses its title and keeps listing_title. One relisted lot has a value under its car's id only.
CREATE TEMP TABLE picked AS
SELECT (SELECT (a->>0)::uuid FROM value_before, jsonb_array_elements(j->'auctions') a
        WHERE rtrim(a->>10,'/') = 'https://bringatrailer.com/listing/current-1') AS plain,
       (SELECT (j#>>'{identity_links,https://bringatrailer.com/listing/relisted-200,canonical_vehicle_id}')::uuid FROM value_before) AS car,
       (SELECT (a->>5)::timestamptz FROM value_before, jsonb_array_elements(j->'auctions') a
        WHERE rtrim(a->>10,'/') = 'https://bringatrailer.com/listing/relisted-200') AS closes;
DO $$ BEGIN ASSERT (SELECT plain IS NOT NULL AND car IS NOT NULL AND closes IS NOT NULL FROM picked), 'the fixture has both lots'; END $$;
UPDATE public.vehicles_before_units SET title = NULL, listing_title = 'Stored in the other column' WHERE id = (SELECT plain FROM picked);
DELETE FROM public.hammer_predictions;
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_low, predicted_hammer, predicted_high, price_tier, comp_count, predicted_at)
SELECT car, 31, 10, 20, 30, 'a', 7, closes - interval '40 days' FROM picked;
SELECT public.refresh_market_pulse_live_snapshot();

CREATE FUNCTION pg_temp.lot(p_slug text) RETURNS jsonb LANGUAGE sql AS $f$
  SELECT a FROM jsonb_array_elements(public.market_pulse_live()->'auctions') a
  WHERE rtrim(a->>10,'/') = 'https://bringatrailer.com/listing/' || p_slug $f$;
DO $$ BEGIN
  ASSERT pg_temp.lot('current-1')->>11 = 'Stored in the other column', 'the title falls back';
  ASSERT pg_temp.lot('relisted-200')->>13 IS NULL, 'a value from an earlier auction is not shown';
END $$;

-- A relisted lot read from its own live page: a title held only in its listing_title is used, and the title of the car's
-- older record is not borrowed.
BEGIN;
CREATE TEMP TABLE relisted AS SELECT key::uuid AS car, (value#>>'{source_listing_claims,monitor_vehicle_id}')::uuid AS listing,
  value#>>'{source_listing_claims,source_url}' AS url
FROM value_before, jsonb_each(j->'native_state') WHERE value#>>'{source_listing_claims,monitor_vehicle_id}' IS NOT NULL LIMIT 1;
DO $$ BEGIN ASSERT (SELECT count(*) = 1 AND bool_and(car <> listing) FROM relisted), 'the fixture has a relisted lot read live'; END $$;
UPDATE public.vehicles_before_units SET title = NULL, listing_title = 'This listing' WHERE id = (SELECT listing FROM relisted);
UPDATE public.vehicles_before_units SET title = 'An older listing', listing_title = 'An older listing' WHERE id = (SELECT car FROM relisted);
DO $$ DECLARE v text := (SELECT a->>11 FROM jsonb_array_elements(public.market_pulse_live()->'auctions') a, relisted r WHERE rtrim(a->>10,'/') = rtrim(r.url,'/'));
BEGIN ASSERT v = 'This listing', 'title: ' || coalesce(v, 'none'); END $$;
ROLLBACK;
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_low, predicted_hammer, predicted_high, price_tier, comp_count, predicted_at)
SELECT car, 31, 100, 200, 300, 'b', 9, closes - interval '7 days' FROM picked
UNION ALL SELECT car, 33, 1, 2, 3, 'd', 1, closes - interval '1 day' FROM picked;
DO $$ BEGIN
  ASSERT pg_temp.lot('relisted-200')#>>'{0}' = (SELECT car::text FROM picked), 'the row still carries the car''s id';
  ASSERT (SELECT jsonb_agg(v ORDER BY n) FROM jsonb_array_elements(pg_temp.lot('relisted-200')) WITH ORDINALITY x(v, n) WHERE n BETWEEN 13 AND 17)
    = '[100, 200, 300, "b", 9]'::jsonb, 'its listing-time value is found under that id, and a later model is not';
  ASSERT (SELECT bool_and(jsonb_array_length(a) = jsonb_array_length(j->'columns')) FROM (SELECT public.market_pulse_live() j) x,
    jsonb_array_elements(j->'auctions') a), 'every row has one value per column';
  ASSERT (SELECT jsonb_agg(a->>10 ORDER BY a->>10) FROM value_before, jsonb_array_elements(j->'auctions') a)
    = (SELECT jsonb_agg(a->>10 ORDER BY a->>10) FROM jsonb_array_elements(public.market_pulse_live()->'auctions') a), 'the same lots';
END $$;

\ir ../rollbacks/20261230230100_live_lot_title_and_value_down.sql
DO $$ BEGIN
  ASSERT (SELECT bool_and(b.body = md5(p.prosrc)) FROM value_bodies b JOIN pg_proc p USING (oid)), 'the undo restores both readers';
END $$;
