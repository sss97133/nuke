-- classified_ask_finds: record the two fast paths production has and no file did.
--
-- WHY THIS NUMBER. 20261224010000 changes this function only from the body with md5(prosrc) f2c0b7d1. The files
-- on main end at e742f3be (20261216082700). The step between was made on production by hand, so a database built
-- from main stops at 20261224010000. That file has been applied and is not edited. This one is numbered before it.
--
-- WHAT WAS ADDED BY HAND, both for a board with no low-ask, private-seller or make filter:
--   1. Every sort but 'position' (production's migration list has it as 20261222055824, classified_ask_finds_ios_opt):
--      the page comes from the columns classified_asks_live_board_scan covers, not from the wide rows.
--   2. 'position', to offset 500 (no record): the same, then the first limit + offset + 64 rows are checked for
--      parts-only ads, and the full query runs only when that check cannot settle the page.
--
-- PRODUCTION: nothing is written. The body there is a later one, which this file accepts and leaves.
-- KNOWN FAULT, recorded as it was: 'position' leaves a parts-only ad out of a short page. 20261225002000 fixes it.
-- Undo: supabase/sql/revert_20261223235900_classified_ask_finds_fast_paths.sql
-- Contract: supabase/sql/test_classified_ask_finds_short_page.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $fast_paths$
DECLARE
  v_fn constant regprocedure := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       'e742f3be9f7bc8537a4b35372fac1087',  -- main before this file
       'f2c0b7d17556fecb926574048b4f5f75',  -- with both fast paths
       'd01f4539c8443ab6271eef436672a81d',  -- after 20261224010000
       'cdc0f102dfb1b457e85097bcdb41d3fd',  -- production, 2026-12-24
       'b23b9ccc0dc4862a34a5f86cfd777549'   -- after 20261225002000
     ) THEN
    RAISE EXCEPTION 'classified_ask_finds is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 = 'e742f3be9f7bc8537a4b35372fac1087' THEN
    FOR r IN SELECT * FROM (VALUES
    ($was$  v_out jsonb;
$was$,
     $now$  v_out jsonb;
  v_pos_fallback boolean := false;
$now$),
    ($was$    END IF;
  ELSE
$was$,
     $now$    END IF;
  ELSIF NOT p_low_ask AND NOT p_ebay_private AND p_make IS NULL AND v_sort <> 'position' THEN
    -- Index-Only Scan fast path on classified_asks_live_board_scan:
    -- references only the 17 covered columns (no f.card, f.witnessed_at, f.observation_id, f.year),
    -- avoiding 6,500+ heap disk reads on broad filtered windows (e.g. p_hours=720, p_min_taste=60).
    WITH base AS MATERIALIZED (
      SELECT f.vehicle_id, f.event_id, f.source_platform, f.current_price, f.tier, f.seen_at, f.listed_at,
        f.region_code, f.taste, f.position_share, f.exit7,
        CASE WHEN p_lat IS NOT NULL AND f.latitude IS NOT NULL THEN
          round((3958.8 * 2 * asin(least(1.0, sqrt(
            power(sin(radians(f.latitude - p_lat) / 2), 2)
            + cos(radians(p_lat)) * cos(radians(f.latitude)) * power(sin(radians(f.longitude - p_lng) / 2), 2)))))::numeric)
        END AS distance_mi
      FROM public.classified_asks_live f
      WHERE f.seen_at >= v_since AND f.live_until > now()
        AND (p_radius_mi IS NULL OR f.latitude BETWEEN p_lat - p_radius_mi / 68.0 AND p_lat + p_radius_mi / 68.0)
        AND (p_tier IS NULL OR f.tier = p_tier)
        AND (p_min_taste IS NULL OR f.taste >= p_min_taste)
    ), shelf AS MATERIALIZED (
      SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.cabinet
        FROM public.vehicle_card_cohort c
       WHERE p_cabinet IS NOT NULL
       ORDER BY c.vehicle_id, c.as_of DESC
    ), picked AS MATERIALIZED (
      SELECT b.* FROM base b
      LEFT JOIN shelf s ON s.vehicle_id = b.vehicle_id
      WHERE (p_radius_mi IS NULL OR b.distance_mi <= p_radius_mi)
        AND (p_cabinet IS NULL OR coalesce(s.cabinet, 0) = p_cabinet)
        AND (v_regions IS NULL OR upper(b.region_code) = ANY (v_regions))
        AND (p_sources IS NULL OR b.source_platform IN (
          SELECT r.source_platform FROM public.classified_ask_sources r
          WHERE r.source_platform = ANY (p_sources) OR public.resolve_platform_slug(r.source_platform) = ANY (p_sources)))
    ), page AS (
      SELECT p.vehicle_id, row_number() OVER (ORDER BY
        CASE WHEN v_sort = 'merit' THEN p.exit7 END DESC NULLS LAST,
        CASE WHEN v_sort = 'nearest' THEN p.distance_mi END ASC NULLS LAST,
        CASE WHEN v_sort = 'band' THEN p.taste END DESC NULLS LAST,
        CASE WHEN v_sort = 'price' THEN p.current_price END ASC NULLS LAST,
        p.listed_at DESC, p.event_id DESC) AS rn
      FROM picked p
      WHERE p_before_listed_at IS NULL OR (p.listed_at, p.event_id) < (p_before_listed_at, p_before_id)
      ORDER BY rn
      LIMIT v_limit OFFSET v_offset
    )
    SELECT ARRAY(SELECT page.vehicle_id FROM page ORDER BY page.rn),
           (SELECT count(*) FROM picked),
           CASE WHEN p_new_since IS NOT NULL THEN (SELECT count(*) FROM picked WHERE seen_at > p_new_since) END,
           v_newest_at,
           v_newest_seen_at
      INTO v_page, v_matching, v_new, v_newest_at, v_newest_seen_at;
  ELSIF NOT p_low_ask AND NOT p_ebay_private AND p_make IS NULL AND v_sort = 'position' AND v_offset <= 500 THEN
    -- Index-Only Scan fast path for v_sort = 'position' on classified_asks_live_board_scan:
    -- Avoids Seq Scan of the 157 MB heap (20k blocks) solely to check card->'marketplace_parts_only'
    -- on facebook_marketplace rows. Since marketplace_parts_only only demotes position_share to NULL,
    -- verify only the top (v_limit + v_offset + 64) candidates by PK and fall back if needed.
    WITH base AS MATERIALIZED (
      SELECT f.vehicle_id, f.event_id, f.source_platform, f.current_price, f.tier, f.seen_at, f.listed_at,
        f.region_code, f.taste, f.position_share, f.exit7,
        CASE WHEN p_lat IS NOT NULL AND f.latitude IS NOT NULL THEN
          round((3958.8 * 2 * asin(least(1.0, sqrt(
            power(sin(radians(f.latitude - p_lat) / 2), 2)
            + cos(radians(p_lat)) * cos(radians(f.latitude)) * power(sin(radians(f.longitude - p_lng) / 2), 2)))))::numeric)
        END AS distance_mi
      FROM public.classified_asks_live f
      WHERE f.seen_at >= v_since AND f.live_until > now()
        AND (p_radius_mi IS NULL OR f.latitude BETWEEN p_lat - p_radius_mi / 68.0 AND p_lat + p_radius_mi / 68.0)
        AND (p_tier IS NULL OR f.tier = p_tier)
        AND (p_min_taste IS NULL OR f.taste >= p_min_taste)
    ), shelf AS MATERIALIZED (
      SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.cabinet
        FROM public.vehicle_card_cohort c
       WHERE p_cabinet IS NOT NULL
       ORDER BY c.vehicle_id, c.as_of DESC
    ), picked AS MATERIALIZED (
      SELECT b.* FROM base b
      LEFT JOIN shelf s ON s.vehicle_id = b.vehicle_id
      WHERE (p_radius_mi IS NULL OR b.distance_mi <= p_radius_mi)
        AND (p_cabinet IS NULL OR coalesce(s.cabinet, 0) = p_cabinet)
        AND (v_regions IS NULL OR upper(b.region_code) = ANY (v_regions))
        AND (p_sources IS NULL OR b.source_platform IN (
          SELECT r.source_platform FROM public.classified_ask_sources r
          WHERE r.source_platform = ANY (p_sources) OR public.resolve_platform_slug(r.source_platform) = ANY (p_sources)))
    ), cand AS MATERIALIZED (
      SELECT p.vehicle_id, p.source_platform, p.position_share, p.listed_at, p.event_id,
             row_number() OVER (ORDER BY p.position_share ASC NULLS LAST, p.listed_at DESC, p.event_id DESC) AS raw_rn
      FROM picked p
      ORDER BY p.position_share ASC NULLS LAST, p.listed_at DESC, p.event_id DESC
      LIMIT v_limit + v_offset + 64
    ), checked AS MATERIALIZED (
      SELECT c.vehicle_id, c.position_share, c.raw_rn,
             (c.source_platform = 'facebook_marketplace'
              AND c.position_share IS NOT NULL
              AND EXISTS (
                SELECT 1 FROM public.classified_asks_live mp
                WHERE mp.vehicle_id = c.vehicle_id
                  AND mp.card->'marketplace_parts_only' = 'true'::jsonb
              )) AS demoted
      FROM cand c
    ), kept AS (
      SELECT vehicle_id, position_share, row_number() OVER (ORDER BY raw_rn) AS rn
      FROM checked
      WHERE NOT demoted
    ), page AS (
      SELECT vehicle_id, rn
      FROM kept
      WHERE rn > v_offset AND rn <= v_offset + v_limit
    )
    SELECT ARRAY(SELECT page.vehicle_id FROM page ORDER BY page.rn),
           (SELECT count(*) FROM picked),
           CASE WHEN p_new_since IS NOT NULL THEN (SELECT count(*) FROM picked WHERE seen_at > p_new_since) END,
           ((SELECT count(*) FROM checked WHERE demoted) >= 64
            OR ((SELECT count(*) FROM checked WHERE demoted) > 0
                AND EXISTS (SELECT 1 FROM checked WHERE position_share IS NULL)))
      INTO v_page, v_matching, v_new, v_pos_fallback;
  ELSE
    v_pos_fallback := true;
  END IF;

  IF v_pos_fallback THEN
$now$)
    ) x(was, becomes) LOOP
      IF array_length(string_to_array(v_def, r.was), 1) <> 2 THEN
        RAISE EXCEPTION 'classified_ask_finds: a passage to change is not there once';
      END IF;
      v_def := replace(v_def, r.was, r.becomes);
    END LOOP;
    EXECUTE v_def;
    SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
    IF v_md5 <> 'f2c0b7d17556fecb926574048b4f5f75' THEN
      RAISE EXCEPTION 'classified_ask_finds did not become the reviewed body (md5 %)', v_md5;
    END IF;
  END IF;
END
$fast_paths$;

COMMIT;
