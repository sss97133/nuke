-- Rollback for 20261209000100_card_county_home_counts_gb15.sql (GB-15 r4). Restores the round-3 function bodies; drops no data.
-- r4_839_county_fold UNDO: inverse replace restores the exact previous body (md5 f1d839ba714a2fd21d0133d4c9f8445d)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.card_county_fold_run(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.card_county_fold_run(integer)'::regprocedure;
  IF md5(src) = 'f1d839ba714a2fd21d0133d4c9f8445d' THEN RAISE NOTICE 'r4_839_county_fold_undo: already applied'; RETURN; END IF;
  n := (length(d) - length(replace(d, $gbq$ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 150);$gbq$, ''))) / length($gbq$ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 150);$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_county_fold_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 150);$gbq$, $gbq$ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 40);$gbq$);
  n := (length(d) - length(replace(d, $gbq$    -- GB-15 r4: a car counts in ONE county, its home county (the newest listing place, a photo's GPS only when nothing
    -- else: the rule card_county(uuid) shows it under), read from the indexed side table. Counting every county a car was
    -- ever seen in scanned every observation of a metro county (> 25 s) and made one car count in several counties.
    -- Search is not affected: it reads vehicle_location_observations directly and every county a car was seen in
    -- still finds it there.
    WITH located AS MATERIALIZED (
      SELECT h.vehicle_id, h.zip
        FROM public.card_county_vehicle_home h
       WHERE h.county_fips = v_fips
    ), cars AS MATERIALIZED ($gbq$, ''))) / length($gbq$    -- GB-15 r4: a car counts in ONE county, its home county (the newest listing place, a photo's GPS only when nothing
    -- else: the rule card_county(uuid) shows it under), read from the indexed side table. Counting every county a car was
    -- ever seen in scanned every observation of a metro county (> 25 s) and made one car count in several counties.
    -- Search is not affected: it reads vehicle_location_observations directly and every county a car was seen in
    -- still finds it there.
    WITH located AS MATERIALIZED (
      SELECT h.vehicle_id, h.zip
        FROM public.card_county_vehicle_home h
       WHERE h.county_fips = v_fips
    ), cars AS MATERIALIZED ($gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_county_fold_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$    -- GB-15 r4: a car counts in ONE county, its home county (the newest listing place, a photo's GPS only when nothing
    -- else: the rule card_county(uuid) shows it under), read from the indexed side table. Counting every county a car was
    -- ever seen in scanned every observation of a metro county (> 25 s) and made one car count in several counties.
    -- Search is not affected: it reads vehicle_location_observations directly and every county a car was seen in
    -- still finds it there.
    WITH located AS MATERIALIZED (
      SELECT h.vehicle_id, h.zip
        FROM public.card_county_vehicle_home h
       WHERE h.county_fips = v_fips
    ), cars AS MATERIALIZED ($gbq$, $gbq$    WITH located AS MATERIALIZED (
      SELECT DISTINCT ON (o.vehicle_id) o.vehicle_id,
             CASE WHEN btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$' THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
        FROM public.vehicle_location_observations o
       WHERE o.county_fips = v_fips AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
       ORDER BY o.vehicle_id, o.observed_at DESC NULLS LAST
    ), cars AS MATERIALIZED ($gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = 'f1d839ba714a2fd21d0133d4c9f8445d' FROM pg_proc WHERE oid = 'public.card_county_fold_run(integer)'::regprocedure;

-- r4_839_home_refresh UNDO: inverse replace restores the exact previous body (md5 53f967492bc383500edc4612bd63b0c6)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.card_county_home_refresh(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.card_county_home_refresh(integer)'::regprocedure;
  IF md5(src) = '53f967492bc383500edc4612bd63b0c6' THEN RAISE NOTICE 'r4_839_home_refresh_undo: already applied'; RETURN; END IF;
  n := (length(d) - length(replace(d, $gbq$DO UPDATE SET county_fips = EXCLUDED.county_fips, probed_at = EXCLUDED.probed_at,
                                                       zip = EXCLUDED.zip, zip_v = 1;$gbq$, ''))) / length($gbq$DO UPDATE SET county_fips = EXCLUDED.county_fips, probed_at = EXCLUDED.probed_at,
                                                       zip = EXCLUDED.zip, zip_v = 1;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_home_refresh_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$DO UPDATE SET county_fips = EXCLUDED.county_fips, probed_at = EXCLUDED.probed_at,
                                                       zip = EXCLUDED.zip, zip_v = 1;$gbq$, $gbq$DO UPDATE SET county_fips = EXCLUDED.county_fips, probed_at = EXCLUDED.probed_at;$gbq$);
  n := (length(d) - length(replace(d, $gbq$      SELECT o.county_fips,
             CASE WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$'
                  THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
        FROM public.vehicle_location_observations o$gbq$, ''))) / length($gbq$      SELECT o.county_fips,
             CASE WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$'
                  THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
        FROM public.vehicle_location_observations o$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_home_refresh_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$      SELECT o.county_fips,
             CASE WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$'
                  THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
        FROM public.vehicle_location_observations o$gbq$, $gbq$      SELECT o.county_fips FROM public.vehicle_location_observations o$gbq$);
  n := (length(d) - length(replace(d, $gbq$           WHERE x2.vehicle_id IS NULL OR x2.zip_v < 1 OR x2.probed_at < now() - interval '24 hours'
           ORDER BY x2.zip_v, x2.probed_at NULLS FIRST$gbq$, ''))) / length($gbq$           WHERE x2.vehicle_id IS NULL OR x2.zip_v < 1 OR x2.probed_at < now() - interval '24 hours'
           ORDER BY x2.zip_v, x2.probed_at NULLS FIRST$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_home_refresh_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$           WHERE x2.vehicle_id IS NULL OR x2.zip_v < 1 OR x2.probed_at < now() - interval '24 hours'
           ORDER BY x2.zip_v, x2.probed_at NULLS FIRST$gbq$, $gbq$           WHERE x2.vehicle_id IS NULL OR x2.probed_at < now() - interval '24 hours'
           ORDER BY x2.probed_at NULLS FIRST$gbq$);
  n := (length(d) - length(replace(d, $gbq$  INSERT INTO public.card_county_vehicle_home AS x (vehicle_id, county_fips, probed_at, zip, zip_v)
  SELECT b.vehicle_id, h.county_fips, now(), h.zip, 1$gbq$, ''))) / length($gbq$  INSERT INTO public.card_county_vehicle_home AS x (vehicle_id, county_fips, probed_at, zip, zip_v)
  SELECT b.vehicle_id, h.county_fips, now(), h.zip, 1$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r4_839_home_refresh_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$  INSERT INTO public.card_county_vehicle_home AS x (vehicle_id, county_fips, probed_at, zip, zip_v)
  SELECT b.vehicle_id, h.county_fips, now(), h.zip, 1$gbq$, $gbq$  INSERT INTO public.card_county_vehicle_home AS x (vehicle_id, county_fips, probed_at)
  SELECT b.vehicle_id, h.county_fips, now()$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = '53f967492bc383500edc4612bd63b0c6' FROM pg_proc WHERE oid = 'public.card_county_home_refresh(integer)'::regprocedure;

-- columns zip / zip_v and the county index are additive; they are left in place by this rollback (dropping them: r4_839_schema_undo)
