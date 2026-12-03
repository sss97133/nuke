-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_card_zones -f this-file.sql (from the repo root)
-- Contract for 20261203191500_card_zones_title_cyl_seller.sql on the card_frame_zones table of 20261202233000.
-- Proves: the seller, title and cylinders zones are '*' rows anon reads with every column the iOS decoder
-- (CardZoneRule) requires filled; the house, tech and battle rows name where those frames print them; the state row no longer
-- claims the seller; the migration runs twice to the same rows.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.card_frame_zones') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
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

-- The table as 20261202233000 made it, with the state row as it stood.
CREATE TABLE public.card_frame_zones (
  frame_key text NOT NULL, zone_key text NOT NULL CHECK (zone_key ~ '^[a-z0-9_]+$'), ord smallint NOT NULL,
  school_element text NOT NULL, conversion text NOT NULL, reader text NOT NULL, reasoning text NOT NULL,
  run_id text NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), retired_at timestamptz,
  PRIMARY KEY (frame_key, zone_key));
ALTER TABLE public.card_frame_zones ENABLE ROW LEVEL SECURITY;
CREATE POLICY card_frame_zones_read ON public.card_frame_zones FOR SELECT USING (true);
GRANT SELECT ON public.card_frame_zones TO anon, authenticated;
INSERT INTO public.card_frame_zones (frame_key, zone_key, ord, school_element, conversion, reader, reasoning, run_id)
VALUES ('*', 'state', 1, 'Stage tag / card-type tab',
        'Trim and body, then the price state: Live · high bid, For sale · asking, Sold · date.',
        'vehicles.trim, vehicles.canonical_body_style; the feed row''s state', 'x', 'card-zones-20261202');

\i supabase/migrations/20261203191500_card_zones_title_cyl_seller.sql
CREATE TEMP TABLE first_pass AS SELECT frame_key, zone_key, ord, conversion FROM public.card_frame_zones;
\i supabase/migrations/20261203191500_card_zones_title_cyl_seller.sql

SET ROLE anon;
SELECT pg_temp.ok('anon reads the three * claim zones',
  (SELECT count(*) FROM public.card_frame_zones
    WHERE frame_key = '*' AND zone_key IN ('seller', 'title', 'cylinders') AND retired_at IS NULL) = 3);
SELECT pg_temp.ok('every live row fills what CardZoneRule decodes',
  NOT EXISTS (SELECT FROM public.card_frame_zones WHERE retired_at IS NULL
    AND (btrim(school_element) = '' OR btrim(conversion) = '' OR btrim(reader) = '' OR btrim(reasoning) = '')));
SELECT pg_temp.ok('house, tech and battle say where they print the claims',
  (SELECT count(*) FROM public.card_frame_zones
    WHERE frame_key IN ('house', 'tech', 'battle') AND zone_key = 'claims' AND reader = '*') = 3);
SELECT pg_temp.ok('a tapped claim reads its * row on every frame (no frame row shadows it)',
  NOT EXISTS (SELECT FROM public.card_frame_zones
    WHERE frame_key <> '*' AND zone_key IN ('seller', 'title', 'cylinders') AND retired_at IS NULL));
SELECT pg_temp.ok('the claim zones read vehicle_card_face',
  (SELECT bool_and(reader LIKE '%vehicle_card_face%') FROM public.card_frame_zones
    WHERE frame_key = '*' AND zone_key IN ('seller', 'title', 'cylinders')));
SELECT pg_temp.ok('the state row hands the seller to its own zone',
  (SELECT conversion LIKE '%own zone (seller)%' FROM public.card_frame_zones WHERE frame_key = '*' AND zone_key = 'state'));
SELECT pg_temp.ok('zone ords are unique among * rows',
  (SELECT count(*) = count(DISTINCT ord) FROM public.card_frame_zones WHERE frame_key = '*'));
RESET ROLE;
SELECT pg_temp.ok('a second run leaves the same rows',
  NOT EXISTS ((SELECT frame_key, zone_key, ord, conversion FROM public.card_frame_zones)
              EXCEPT (SELECT * FROM first_pass))
  AND (SELECT count(*) FROM public.card_frame_zones) = (SELECT count(*) FROM first_pass));
