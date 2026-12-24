-- popup_vehicle_intel(uuid), search_vehicles_in_band (15 arguments) and retained_listing_property_result_matches: record
-- the edits production had and no file did.
--
-- WHY THIS NUMBER. 20261223070000 patches the popup body it finds, 20261223055626 sets the band body this starts from, and
-- 20261224010000 checks the md5 of all three.
-- No file on main made this change. It was made on production by hand, so a database built from main refuses a later file.
-- PRODUCTION: nothing is written. The bodies there are later ones, which this file accepts and leaves.
-- WHAT CHANGED
--   popup_vehicle_intel: SQL to PL/pgSQL with a forced generic plan, and the comment filter compares the enum, not its text.
--     Production's migration list has it as 20261222165626 and 20261222194039.
--   search_vehicles_in_band: the active listing event is read by primary key before the vehicle and its captured report.
--   retained_listing_property_result_matches: SQL to PL/pgSQL with the projection branch first, and the forced generic plan
--     production's migration list has as 20261222163541.
-- Undo: supabase/sql/revert_20261223060500_record_reader_plan_edits.sql
-- Contract: supabase/sql/test_replay_reader_gaps.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $popup$
DECLARE
  v_fn constant regprocedure := 'public.popup_vehicle_intel(uuid)'::regprocedure;
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       '9948da1e6e7c1710554ccf6403480293',  -- main before this file: 20261213051235
       'f3fdded18c6f72dd7a66577c0081e3b6',  -- recorded here
       'dc61332550bb5fd7fd81d017323649b7',  -- 20261223070000
       '5d6ba67148dbb466bb1086fad11671f7',  -- 20261223230500
       'a5267db127b27b481408c83433dc208e',  -- 20261224010000
       '839bec59956e91d91081048cbc5c727d'  -- production, 2026-12-24
     ) THEN
    RAISE EXCEPTION 'popup_vehicle_intel is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 <> '9948da1e6e7c1710554ccf6403480293' THEN RETURN; END IF;
  FOR r IN SELECT * FROM (VALUES
    (1, $was$ LANGUAGE sql$was$,
        $now$ LANGUAGE plpgsql$now$),
    (2, $was$ SET statement_timeout TO '10s'$was$,
        $now$ SET statement_timeout TO '10s'
 SET plan_cache_mode TO 'force_generic_plan'$now$),
    (3, $was$  -- popup_public_cohort_v1$was$,
        $now$DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
-- popup_public_cohort_v1$now$),
    (4, $was$        WHERE o.vehicle_id = p_vehicle_id AND o.kind::text = 'comment'$was$,
        $now$        WHERE o.vehicle_id = p_vehicle_id AND o.kind = 'comment'::public.observation_kind$now$),
    (5, $was$  WHERE EXISTS (SELECT 1 FROM ref);$was$,
        $now$  WHERE EXISTS (SELECT 1 FROM ref)
  ) AS _sub(_val);
  RETURN _res;
END;$now$)
  ) AS e(n, was, now) ORDER BY n LOOP
    IF (length(v_def) - length(replace(v_def, r.was, ''))) <> length(r.was) THEN
      RAISE EXCEPTION 'popup_vehicle_intel: edit % does not match exactly once', r.n;
    END IF;
    v_def := replace(v_def, r.was, r.now);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> 'f3fdded18c6f72dd7a66577c0081e3b6' THEN
    RAISE EXCEPTION 'popup_vehicle_intel did not become the recorded body';
  END IF;
END
$popup$;

DO $band$
DECLARE
  v_fn constant regprocedure := 'public.search_vehicles_in_band(numeric,numeric,text[],integer,integer,text,boolean,boolean,integer,integer,text,text,boolean,timestamp with time zone,boolean)'::regprocedure;
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       '067b004c8f1b47a8d983999f528e9a0a',  -- main before this file: 20261223055626
       '3f8e507f3e7d81eb83b086db47f88eca',  -- recorded here
       '20d38b057268b3c39e2c5d7483a5ba7b',  -- 20261224010000
       '68cc833a623a06b97e800725fb5cc244'  -- 20261224030000, and production on 2026-12-24
     ) THEN
    RAISE EXCEPTION 'search_vehicles_in_band is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 <> '067b004c8f1b47a8d983999f528e9a0a' THEN RETURN; END IF;
  FOR r IN SELECT * FROM (VALUES
    (1, $was$    ) f ON true$was$,
        $now$    ) f ON true
    -- Wave 66C: Check the active listing event via PK before reading vehicles (TOAST description)
    -- or vehicle_observations (cold content_text). Eliminates ~51% of classified_asks_live hits first.
    JOIN LATERAL (
      SELECT a.id, a.event_status, a.source_listing_id,
        a.metadata->>'observation_id' AS origin, a.metadata->>'snapshot_id' AS snapshot
      FROM public.vehicle_events a
      WHERE a.id = f.event_id AND a.vehicle_id = s.vehicle_id AND a.event_type = 'listing'
        AND a.source_platform = s.discovery_source AND a.source_url = s.listing_url
        AND a.event_status = 'active' AND a.ended_at IS NULL AND a.sold_at IS NULL
        AND a.current_price = s.ad_ask
      LIMIT 1
    ) e ON true
    -- A missing, private or superseded report must not resurrect old vehicle
    -- prose. Keep the prior reader only for ads without a capture pointer.
    CROSS JOIN LATERAL (
      SELECT s.discovery_source = 'craigslist' AND
        (f.observation_id IS NOT NULL OR e.origin IS NOT NULL OR e.snapshot IS NOT NULL) AS bound
    ) capture
    JOIN LATERAL (
      SELECT x.id,
        CASE WHEN NOT capture.bound THEN x.listing_title END AS listing_title,
        CASE WHEN NOT capture.bound AND x.description_generated_at IS NULL THEN x.description END AS description
      FROM public.vehicles x
      WHERE x.id = s.vehicle_id AND x.is_public IS TRUE AND x.deleted_at IS NULL
        AND x.merged_into_vehicle_id IS NULL AND x.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND x.is_for_sale IS TRUE AND x.asking_price = s.ad_ask
        AND (s.asking_price = s.display_price OR x.sale_status IN ('available', 'for_sale'))
        -- Preserve the case of the opaque Craigslist /view token.
        AND CASE WHEN s.discovery_source = 'craigslist' THEN
          regexp_replace(x.listing_url, '^https://www\.', 'https://') =
          regexp_replace(s.listing_url, '^https://www\.', 'https://')
          ELSE public.canonical_listing_url(x.listing_url) = public.canonical_listing_url(s.listing_url) END
      LIMIT 1
    ) v ON true$now$),
    (2, $was$      WHERE s.discovery_source = 'craigslist' AND o.id = f.observation_id$was$,
        $now$      WHERE s.discovery_source = 'craigslist'
        AND f.observation_id IS NOT NULL
        AND f.observation_id::text = e.origin
        AND o.id = f.observation_id$now$),
    (3, $was$    ) report ON true
    JOIN LATERAL (
      SELECT x.id, x.listing_title, x.description, x.description_generated_at
      FROM public.vehicles x
      WHERE x.id = s.vehicle_id AND x.is_public IS TRUE AND x.deleted_at IS NULL
        AND x.merged_into_vehicle_id IS NULL AND x.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND x.is_for_sale IS TRUE AND x.asking_price = s.ad_ask
        AND (s.asking_price = s.display_price OR x.sale_status IN ('available', 'for_sale'))
        -- Preserve the case of the opaque Craigslist /view token.
        AND CASE WHEN s.discovery_source = 'craigslist' THEN
          regexp_replace(x.listing_url, '^https://www\.', 'https://') =
          regexp_replace(s.listing_url, '^https://www\.', 'https://')
          ELSE public.canonical_listing_url(x.listing_url) = public.canonical_listing_url(s.listing_url) END
        -- Check the matching words before fetching an event for every card
        -- in an all-years search. The event must still confirm the report.
        AND (NOT (coalesce(p_require_running, false) OR coalesce(p_require_driving, false))
          OR CASE WHEN s.discovery_source = 'craigslist' AND f.observation_id IS NOT NULL
            THEN left(report.body, 20000)
            ELSE concat_ws(' ', x.listing_title, CASE WHEN x.description_generated_at IS NULL THEN left(x.description, 20000) END)
          END ~* '\y(runs|running|drives|starts)\y')
      LIMIT 1
    ) v ON true
    JOIN LATERAL (
      SELECT a.id, a.event_status, a.source_listing_id,
        a.metadata->>'observation_id' AS origin, a.metadata->>'snapshot_id' AS snapshot
      FROM public.vehicle_events a
      WHERE a.id = f.event_id AND a.vehicle_id = v.id AND a.event_type = 'listing'
        AND a.source_platform = s.discovery_source AND a.source_url = s.listing_url
        AND a.event_status = 'active' AND a.ended_at IS NULL AND a.sold_at IS NULL
        AND a.current_price = s.ad_ask
      LIMIT 1
    ) e ON true
    -- A missing, private or superseded report must not resurrect old vehicle
    -- prose. Keep the prior reader only for ads without a capture pointer.$was$,
        $now$    ) report ON true$now$),
    (4, $was$      SELECT s.discovery_source = 'craigslist' AND
        (f.observation_id IS NOT NULL OR e.origin IS NOT NULL OR e.snapshot IS NOT NULL) AS bound
    ) capture
    CROSS JOIN LATERAL (
      SELECT CASE WHEN NOT capture.bound THEN v.listing_title END AS headline,$was$,
        $now$      SELECT v.listing_title AS headline,$now$),
    (5, $was$             WHEN v.description_generated_at IS NULL THEN v.description END AS description$was$,
        $now$             ELSE v.description END AS description$now$),
    (6, $was$        OR NOT capture.bound OR seller.description IS NOT NULL)$was$,
        $now$        OR ((NOT capture.bound OR seller.description IS NOT NULL)
            AND concat_ws(' ', seller.headline, left(seller.description, 20000)) ~* '\y(runs|running|drives|starts)\y'))$now$)
  ) AS e(n, was, now) ORDER BY n LOOP
    IF (length(v_def) - length(replace(v_def, r.was, ''))) <> length(r.was) THEN
      RAISE EXCEPTION 'search_vehicles_in_band: edit % does not match exactly once', r.n;
    END IF;
    v_def := replace(v_def, r.was, r.now);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '3f8e507f3e7d81eb83b086db47f88eca' THEN
    RAISE EXCEPTION 'search_vehicles_in_band did not become the recorded body';
  END IF;
END
$band$;

DO $retained$
DECLARE
  v_fn constant regprocedure := 'public.retained_listing_property_result_matches(uuid,uuid,uuid)'::regprocedure;
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       '28109d43b9f1619268d05a0ff07b2c05',  -- main before this file: 20261101003500
       '71da6566c72125dd4bcb7a9986c615bd',  -- recorded here
       'c30cff15e6a0c6dd50128f78704fba01',  -- 20261224010000
       '0b743b5942a3305eae321871ba964172'  -- production, 2026-12-24
     ) THEN
    RAISE EXCEPTION 'retained_listing_property_result_matches is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 <> '28109d43b9f1619268d05a0ff07b2c05' THEN RETURN; END IF;
  FOR r IN SELECT * FROM (VALUES
    (1, $was$ LANGUAGE sql$was$,
        $now$ LANGUAGE plpgsql$now$),
    (2, $was$-- retained_bat_sale_properties_v1
 SELECT EXISTS(SELECT FROM public.vehicle_observations p JOIN public.vehicle_observations o ON o.id=p_result
  WHERE p.id=p_source AND o.property_id=p_property AND (public.retained_description_property_matches(p,o) OR public.retained_listing_identity_matches(p,o) OR public.retained_craigslist_odometer_matches(p,o) OR public.retained_craigslist_year_matches(p,o) OR public.retained_description_year_matches(p,o) OR public.retained_description_identity_matches(p,o))) OR EXISTS(SELECT 1 FROM public.vehicle_observations o$was$,
        $now$BEGIN
  RETURN (
-- retained_bat_sale_properties_v1 (fast projection branch first)
   EXISTS(SELECT 1 FROM public.vehicle_observations o$now$),
    (3, $was$ AND o.structured_data->'independent_source'='false'::jsonb);$was$,
        $now$ AND o.structured_data->'independent_source'='false'::jsonb)
  OR EXISTS(SELECT FROM public.vehicle_observations p JOIN public.vehicle_observations o ON o.id=p_result
  WHERE p.id=p_source AND o.property_id=p_property AND (public.retained_description_property_matches(p,o) OR public.retained_listing_identity_matches(p,o) OR public.retained_craigslist_odometer_matches(p,o) OR public.retained_craigslist_year_matches(p,o) OR public.retained_description_year_matches(p,o) OR public.retained_description_identity_matches(p,o)))
  );
END;$now$)
  ) AS e(n, was, now) ORDER BY n LOOP
    IF (length(v_def) - length(replace(v_def, r.was, ''))) <> length(r.was) THEN
      RAISE EXCEPTION 'retained_listing_property_result_matches: edit % does not match exactly once', r.n;
    END IF;
    v_def := replace(v_def, r.was, r.now);
  END LOOP;
  EXECUTE v_def;
  EXECUTE 'ALTER FUNCTION ' || v_fn || ' SET plan_cache_mode = force_generic_plan';
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '71da6566c72125dd4bcb7a9986c615bd' THEN
    RAISE EXCEPTION 'retained_listing_property_result_matches did not become the recorded body';
  END IF;
END
$retained$;

COMMIT;
