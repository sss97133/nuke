-- Mecum lots stored twice: once under the sale-coded URL (mecum.com/lots/LV23-535735/...) and once under the
-- bare lot URL (mecum.com/lots/535735/...). The numeric id is Mecum's global lot id; both URLs open the same lot.
-- normalize_listing_url_key keeps the code, so run_vehicle_dedup_batch never paired them.
-- Measured 2026-12-10 (live, non-merged vehicles): 19,641 Mecum lot ids held by 2+ vehicles, 19,602 inside the
-- existing guards (2-3 members, one make, years within 1, at most one sale price). Counted twice in the market
-- fold: 2022 +1,242 sold, 2023 +3,593 sold (Jan 2023 Mecum read 8,211 sold; the 5Y market line spiked to 336/day).
-- Fix: the batch keys Mecum lot URLs on the numeric lot id; every other URL keeps normalize_listing_url_key.
-- normalize_listing_url_key itself is unchanged (a trigger stores it on external_listings).
-- Cadence 60 pairs every 10 minutes (was every 20): ~20.6k eligible pairs drain in about 2.5 days.
-- Measure: Mecum lot ids with 2+ live vehicles fall from 19,641 toward the refused remainder (~39).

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
           coalesce(
             'mecum.com/lots/' || substring(lower(listing_url) from 'mecum\.com/lots/(?:[a-z]{1,4}[0-9]{2,4}-)?([0-9]+)(?:[/?#]|$)'),
             normalize_listing_url_key(listing_url)
           ) AS k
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
  'Merges live vehicles that are one listing under two URL spellings (same key, 2-3 members, one make, years within 1, '
  'at most one sale price) through merge_into_primary_batch. Key: Mecum lot URLs on the numeric lot id '
  '(LV23-535735 and 535735 are one lot); every other URL on normalize_listing_url_key. Survivor: holds the sale price, '
  'then a VIN, then oldest.';

DO $$
BEGIN
  PERFORM cron.alter_job(
    (SELECT jobid FROM cron.job WHERE jobname = 'dedup-vehicles-batch'),
    schedule := '1-59/10 * * * *');
END
$$;
