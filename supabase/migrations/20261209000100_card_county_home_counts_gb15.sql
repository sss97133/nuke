-- GB-15 round 4 (2026-12-08). card-county-fold counts each car once, in its home county (the county card_county(uuid) shows it in), from the indexed side table; membership for search stays on vehicle_location_observations.
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
-- r4: the card's county numbers fold from each car's HOME county (the one card_county(uuid) shows it in), so the home
-- table carries the home observation's ZIP too; zip_v = 1 marks rows probed with the ZIP (0 = probed before this).
ALTER TABLE public.card_county_vehicle_home ADD COLUMN IF NOT EXISTS zip text;
ALTER TABLE public.card_county_vehicle_home ADD COLUMN IF NOT EXISTS zip_v smallint NOT NULL DEFAULT 0;
COMMENT ON COLUMN public.card_county_vehicle_home.zip IS 'ZIP of the home observation (never from a photo GPS); same rule as card_county(uuid).zip';
CREATE INDEX IF NOT EXISTS card_county_vehicle_home_county_idx ON public.card_county_vehicle_home (county_fips) INCLUDE (vehicle_id, zip) WHERE county_fips IS NOT NULL;

-- r4_839_home_refresh forward patch of public.card_county_home_refresh(integer) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.card_county_home_refresh(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.card_county_home_refresh(integer)'::regprocedure;
  IF md5(src) <> '53f967492bc383500edc4612bd63b0c6' THEN RAISE EXCEPTION 'r4_839_home_refresh: live body md5 % is not the expected 53f967492bc383500edc4612bd63b0c6', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$  INSERT INTO public.card_county_vehicle_home AS x (vehicle_id, county_fips, probed_at)
  SELECT b.vehicle_id, h.county_fips, now()$gbq$, ''))) / length($gbq$  INSERT INTO public.card_county_vehicle_home AS x (vehicle_id, county_fips, probed_at)
  SELECT b.vehicle_id, h.county_fips, now()$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_home_refresh: anchor found % times', n; END IF;
  d := replace(d, $gbq$  INSERT INTO public.card_county_vehicle_home AS x (vehicle_id, county_fips, probed_at)
  SELECT b.vehicle_id, h.county_fips, now()$gbq$, $gbq$  INSERT INTO public.card_county_vehicle_home AS x (vehicle_id, county_fips, probed_at, zip, zip_v)
  SELECT b.vehicle_id, h.county_fips, now(), h.zip, 1$gbq$);
  n := (length(d) - length(replace(d, $gbq$           WHERE x2.vehicle_id IS NULL OR x2.probed_at < now() - interval '24 hours'
           ORDER BY x2.probed_at NULLS FIRST$gbq$, ''))) / length($gbq$           WHERE x2.vehicle_id IS NULL OR x2.probed_at < now() - interval '24 hours'
           ORDER BY x2.probed_at NULLS FIRST$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_home_refresh: anchor found % times', n; END IF;
  d := replace(d, $gbq$           WHERE x2.vehicle_id IS NULL OR x2.probed_at < now() - interval '24 hours'
           ORDER BY x2.probed_at NULLS FIRST$gbq$, $gbq$           WHERE x2.vehicle_id IS NULL OR x2.zip_v < 1 OR x2.probed_at < now() - interval '24 hours'
           ORDER BY x2.zip_v, x2.probed_at NULLS FIRST$gbq$);
  n := (length(d) - length(replace(d, $gbq$      SELECT o.county_fips FROM public.vehicle_location_observations o$gbq$, ''))) / length($gbq$      SELECT o.county_fips FROM public.vehicle_location_observations o$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_home_refresh: anchor found % times', n; END IF;
  d := replace(d, $gbq$      SELECT o.county_fips FROM public.vehicle_location_observations o$gbq$, $gbq$      SELECT o.county_fips,
             CASE WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$'
                  THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
        FROM public.vehicle_location_observations o$gbq$);
  n := (length(d) - length(replace(d, $gbq$DO UPDATE SET county_fips = EXCLUDED.county_fips, probed_at = EXCLUDED.probed_at;$gbq$, ''))) / length($gbq$DO UPDATE SET county_fips = EXCLUDED.county_fips, probed_at = EXCLUDED.probed_at;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_home_refresh: anchor found % times', n; END IF;
  d := replace(d, $gbq$DO UPDATE SET county_fips = EXCLUDED.county_fips, probed_at = EXCLUDED.probed_at;$gbq$, $gbq$DO UPDATE SET county_fips = EXCLUDED.county_fips, probed_at = EXCLUDED.probed_at,
                                                       zip = EXCLUDED.zip, zip_v = 1;$gbq$);
  EXECUTE d;
END $gb15$;

-- r4_839_county_fold forward patch of public.card_county_fold_run(integer) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.card_county_fold_run(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.card_county_fold_run(integer)'::regprocedure;
  IF md5(src) <> 'f1d839ba714a2fd21d0133d4c9f8445d' THEN RAISE EXCEPTION 'r4_839_county_fold: live body md5 % is not the expected f1d839ba714a2fd21d0133d4c9f8445d', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$    WITH located AS MATERIALIZED (
      SELECT DISTINCT ON (o.vehicle_id) o.vehicle_id,
             CASE WHEN btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$' THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
        FROM public.vehicle_location_observations o
       WHERE o.county_fips = v_fips AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
       ORDER BY o.vehicle_id, o.observed_at DESC NULLS LAST
    ), cars AS MATERIALIZED ($gbq$, ''))) / length($gbq$    WITH located AS MATERIALIZED (
      SELECT DISTINCT ON (o.vehicle_id) o.vehicle_id,
             CASE WHEN btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$' THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
        FROM public.vehicle_location_observations o
       WHERE o.county_fips = v_fips AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
       ORDER BY o.vehicle_id, o.observed_at DESC NULLS LAST
    ), cars AS MATERIALIZED ($gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_county_fold: anchor found % times', n; END IF;
  d := replace(d, $gbq$    WITH located AS MATERIALIZED (
      SELECT DISTINCT ON (o.vehicle_id) o.vehicle_id,
             CASE WHEN btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$' THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
        FROM public.vehicle_location_observations o
       WHERE o.county_fips = v_fips AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
       ORDER BY o.vehicle_id, o.observed_at DESC NULLS LAST
    ), cars AS MATERIALIZED ($gbq$, $gbq$    -- GB-15 r4: a car counts in ONE county, its home county (the newest listing place, a photo's GPS only when nothing
    -- else: the rule card_county(uuid) shows it under), read from the indexed side table. Counting every county a car was
    -- ever seen in scanned every observation of a metro county (> 25 s) and made one car count in several counties.
    -- Search is not affected: it reads vehicle_location_observations directly and every county a car was seen in
    -- still finds it there.
    WITH located AS MATERIALIZED (
      SELECT h.vehicle_id, h.zip
        FROM public.card_county_vehicle_home h
       WHERE h.county_fips = v_fips
    ), cars AS MATERIALIZED ($gbq$);
  n := (length(d) - length(replace(d, $gbq$ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 40);$gbq$, ''))) / length($gbq$ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 40);$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_county_fold: anchor found % times', n; END IF;
  d := replace(d, $gbq$ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 40);$gbq$, $gbq$ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 150);$gbq$);
  EXECUTE d;
END $gb15$;
