-- load_bat_listing_currency: the way into bat_listing_currency_v1, the currency BaT's own page or catalog states per lot.
--
-- WHY. The register holds 52,967 lots, all loaded by hand on 2026-11-08 (run bat_listing_currency_v1_20261107ap); no loader
-- was kept, so a lot closed since is not in it and an older gap cannot be filled. Read 2026-12-31.
-- WHAT. Adds lots that are absent. A lot already there is never changed: the same currency counts as present, another one
-- is returned in `differs`. A row is refused unless its quote is BaT's result line with the currency written as a word next
-- to the amount ("Sold for USD $20,000"); a bare "$" is not enough. Nothing in vehicle_events is written.
-- unload_bat_listing_currency takes one run out again; the November load is not a run of this function and stays.
-- Contract: supabase/sql/test_load_bat_listing_currency.sql.
-- Undo: supabase/rollbacks/20261231124500_load_bat_listing_currency_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.load_bat_listing_currency(p_rows jsonb, p_run_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE r record; v_have text; v_added int := 0; v_present int := 0; v_differs jsonb := '[]'; v_refused jsonb := '[]';
BEGIN
  IF p_run_id !~ '^load:[a-z0-9_.:-]{3,80}$' OR p_run_id IS NULL THEN
    RAISE EXCEPTION 'load_bat_listing_currency: run id must look like load:<name>' USING ERRCODE = '22023'; END IF;
  IF jsonb_typeof(p_rows) IS DISTINCT FROM 'array' OR jsonb_array_length(p_rows) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'load_bat_listing_currency: 1 to 500 rows' USING ERRCODE = '22023'; END IF;
  FOR r IN
    SELECT bat_listing_url_key(x ->> 'listing_url') AS url, x ->> 'currency_code' AS cur, x ->> 'source_url' AS src,
           btrim(regexp_replace(x ->> 'source_quote', '\s+', ' ', 'g')) AS quote, x ->> 'country_code' AS country, x ->> 'observed_at' AS seen
      FROM jsonb_array_elements(p_rows) x
  LOOP
    IF (r.url ~ '^https://bringatrailer\.com/listing/[^/]+$' AND r.cur IN ('USD', 'EUR', 'GBP') AND nullif(btrim(r.src), '') IS NOT NULL
        AND r.seen ~ '^\d{4}-\d{2}-\d{2}' AND length(r.quote) <= 300
        AND r.quote ~ ('^(Sold for|Bid to) ' || r.cur || ' [$€£]?[0-9][0-9,]*( |$)')) IS NOT TRUE THEN
      v_refused := v_refused || jsonb_build_object('listing_url', r.url, 'currency_code', r.cur, 'source_quote', left(r.quote, 120));
      CONTINUE;
    END IF;
    INSERT INTO bat_listing_currency_v1 (listing_url, currency_code, country_code, source_url, source_quote, observed_at, run_id)
      VALUES (r.url, r.cur, r.country, r.src, r.quote, r.seen::timestamptz, p_run_id) ON CONFLICT (listing_url) DO NOTHING;
    IF FOUND THEN v_added := v_added + 1; CONTINUE; END IF;
    SELECT c.currency_code INTO v_have FROM bat_listing_currency_v1 c WHERE c.listing_url = r.url;
    IF v_have = r.cur THEN v_present := v_present + 1;
    ELSE v_differs := v_differs || jsonb_build_object('listing_url', r.url, 'has', v_have, 'read', r.cur, 'source_quote', r.quote); END IF;
  END LOOP;
  RETURN jsonb_build_object('run_id', p_run_id, 'added', v_added, 'present', v_present, 'differs', v_differs, 'refused', v_refused);
END $function$;

CREATE OR REPLACE FUNCTION public.unload_bat_listing_currency(p_run_id text)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE n int;
BEGIN
  IF p_run_id !~ '^load:' OR p_run_id IS NULL THEN
    RAISE EXCEPTION 'unload_bat_listing_currency: only a run of load_bat_listing_currency can be taken out' USING ERRCODE = '22023'; END IF;
  DELETE FROM bat_listing_currency_v1 WHERE run_id = p_run_id;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $function$;

REVOKE ALL ON FUNCTION public.load_bat_listing_currency(jsonb, text), public.unload_bat_listing_currency(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.load_bat_listing_currency(jsonb, text), public.unload_bat_listing_currency(text) TO service_role;
COMMENT ON FUNCTION public.load_bat_listing_currency(jsonb, text) IS
  'Adds absent lots to bat_listing_currency_v1 from BaT''s own result line, which must name USD, EUR or GBP in words. Never changes a row; a lot with another currency comes back in differs.';
COMMENT ON FUNCTION public.unload_bat_listing_currency(text) IS
  'Takes one load_bat_listing_currency run out of the register. A currency the fill already copied to a vehicle_events row stays there.';
COMMIT;
