-- run_vehicle_dedup_batch: merge vehicles that are one listing under two URL spellings.
--
-- Defect (measured 2026-12-09, read-only):
--   2,363 groups of live vehicles share normalize_listing_url_key(listing_url) (scheme, www, query, trailing slash
--   stripped) while their raw listing_url differs. 1,135 of them are Bring a Trailer sales counted twice on the homepage
--   (mv_treemap_outcomes -> mv_family_market -> treemap_brand_family_map): +$61.4M of sold dollars, 864 inside the
--   last-12-month window. They were minted in a 2026-03 import (1,065 second rows, 1,011 of them the trailing-slash
--   spelling). The old run_vehicle_dedup_batch grouped on the raw listing_url, so it could never see them, and its cron
--   (dedup-vehicles-batch, every 10 min, full scan) was inactive.
--
-- Fix: the same job, grouped on normalize_listing_url_key (the existing immutable key), merging through
-- merge_into_primary_batch (Gate 2 owned-vehicle refusal, two-VIN refusal, year guard, journal, unmerge_vehicle
-- reverses). A group merges only when it looks like one lot, not a shared index page:
--   * 2 or 3 members (vicariauction.com/auction-house holds 10,200 vehicles and classic-carauction.com/auction-cars
--     9,031: those are index-page URLs, a separate defect, never merged here);
--   * one make, model years at most 1 apart;
--   * at most one distinct non-null sale_price (95 pairs disagree on price: one of each is wrong, which needs evidence,
--     not a merge).
-- The survivor is the member holding the sale price, then a VIN, then the oldest: merge_into_primary_batch does not
-- carry sale_price (sale guard), so a priceless survivor would drop the sale (126 pairs had the price only on the
-- younger row).
-- Bounded: max_ops pairs a run, in chunks of 100, each chunk in its own subtransaction; pairs picked in random order so a
-- refused pair (owned, VIN conflict) cannot starve the rest.
--
-- Measure: after the first runs, the 2,306 eligible pairs (2026-12-09) fall toward the refused remainder, and
-- treemap_brand_family_map's Bring a Trailer sold counts fall by the duplicates (1,137 extra rows before).

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.run_vehicle_dedup_batch(max_ops integer DEFAULT 300)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
DECLARE
  v_p uuid[];
  v_d uuid[];
  v_n integer;
  v_i integer := 1;
  v_res jsonb;
  v_merged integer := 0;
  v_vin integer := 0;
  v_errors integer := 0;
  v_last_error text;
BEGIN
  WITH t AS (
    SELECT id, created_at, year, lower(btrim(make)) AS mk, sale_price, vin,
           normalize_listing_url_key(listing_url) AS k
    FROM vehicles
    WHERE listing_url IS NOT NULL AND btrim(listing_url) <> ''
      AND status IS DISTINCT FROM 'merged' AND merged_into_vehicle_id IS NULL AND deleted_at IS NULL
  ), g AS (
    SELECT k,
           array_agg(id ORDER BY (NULLIF(sale_price, 0) IS NOT NULL) DESC,
                                 (length(btrim(coalesce(vin, ''))) >= 11) DESC,
                                 created_at, id) AS ids
    FROM t
    WHERE k IS NOT NULL
    GROUP BY k
    HAVING count(*) BETWEEN 2 AND 3
       AND count(DISTINCT mk) <= 1
       AND coalesce(max(year) - min(year), 0) <= 1
       AND count(DISTINCT NULLIF(sale_price, 0)) <= 1
  ), pairs AS (
    SELECT g.ids[1] AS p, d.id AS dd
    FROM g, unnest(g.ids[2:]) AS d(id)
    ORDER BY random()
    LIMIT greatest(coalesce(max_ops, 0), 0)
  )
  SELECT array_agg(p), array_agg(dd) INTO v_p, v_d FROM pairs;

  v_n := coalesce(array_length(v_p, 1), 0);
  WHILE v_i <= v_n LOOP
    BEGIN
      v_res := merge_into_primary_batch(v_p[v_i:v_i + 99], v_d[v_i:v_i + 99]);
      v_merged := v_merged + coalesce((v_res->>'merged_count')::integer, 0);
      v_vin := v_vin + coalesce((v_res->>'vin_conflicts_skipped')::integer, 0);
    EXCEPTION WHEN OTHERS THEN
      v_errors := v_errors + 1;
      v_last_error := left(SQLERRM, 200);
    END;
    v_i := v_i + 100;
  END LOOP;

  RETURN jsonb_build_object('pairs', v_n, 'merged', v_merged, 'vin_conflicts_skipped', v_vin,
                            'refused', v_n - v_merged - v_vin, 'chunk_errors', v_errors, 'last_error', v_last_error);
END;
$$;

REVOKE ALL ON FUNCTION public.run_vehicle_dedup_batch(integer) FROM public, anon, authenticated;

COMMENT ON FUNCTION public.run_vehicle_dedup_batch(integer) IS
  'Merges live vehicles that are one listing under two URL spellings (same normalize_listing_url_key, 2-3 members, one '
  'make, years within 1, at most one sale price) through merge_into_primary_batch. Survivor: holds the sale price, then '
  'a VIN, then oldest. Bounded by max_ops pairs. Cron dedup-vehicles-batch. Reversible with unmerge_vehicle.';

-- The key the job groups on treats the two spellings as one listing.
DO $$
BEGIN
  IF normalize_listing_url_key('https://bringatrailer.com/listing/2011-ferrari-599-gto-10/')
     IS DISTINCT FROM normalize_listing_url_key('https://www.bringatrailer.com/listing/2011-ferrari-599-gto-10') THEN
    RAISE EXCEPTION 'normalize_listing_url_key does not join trailing-slash and www spellings';
  END IF;
END $$;

-- Every 3 hours, 300 pairs, 5 minute budget (scan measured ~40 s over 1.09M vehicles with a listing URL).
SELECT cron.alter_job(
  job_id := j.jobid,
  schedule := '35 */3 * * *',
  command := $c$SET client_min_messages = error; SET statement_timeout = '5min'; SET lock_timeout = '5s'; SELECT public.run_vehicle_dedup_batch(300)$c$,
  active := true
)
FROM cron.job j
WHERE j.jobname = 'dedup-vehicles-batch';
