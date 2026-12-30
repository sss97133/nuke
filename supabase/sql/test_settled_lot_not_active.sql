-- Isolated PostgreSQL 17 contract for 20261230235400_settled_lot_not_active.sql and 20261230235900_auction_status_correctable.sql.
-- Synthetic rows only; never production. Run in an empty disposable dm_refinement_* database:
--   createdb dm_refinement_settled_lot_ci
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_settled_lot_ci -f supabase/sql/test_settled_lot_not_active.sql
-- The function below is the live body (pg_get_functiondef, read 2026-12-30 17:10Z). Each migration is applied as shipped, twice.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable dm_refinement_* database';
  END IF;
END $$;
SET statement_timeout = '30s';
SET TimeZone = 'UTC';
SET DateStyle = 'ISO, MDY';

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, auction_status text, sale_status text, auction_end_date text, auction_outcome text, reserve_status text,
  sale_price integer, high_bid integer, winning_bid integer, bat_sold_price numeric, sold_price integer, sale_date date,
  bat_sale_date date, bat_buyer text, bat_seller text, seller_name text, canonical_platform text, platform_source text,
  msrp numeric, msrp_source text, listing_kind text, asking_price numeric, interior_color text, color text,
  sale_price_currency text, sale_price_usd numeric, sale_price_fx_rate numeric, sale_price_fx_date date,
  sale_price_fx_source text, sale_price_fx_provider text, provenance_metadata jsonb, year integer, make text, model text,
  bat_auction_url text, discovery_url text, auction_source text, normalized_model text, normalized_series text
);
CREATE TABLE public.sale_correction_context (txid bigint, vehicle_id uuid REFERENCES public.vehicles(id), run_id text, source_ref text);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), is_superseded boolean);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), sold_at timestamptz, ended_at timestamptz, final_price numeric,
  hammer_price numeric, currency_code text, price_verification text, event_status text, sale_truth_role text);
CREATE FUNCTION public.vehicle_sale_price_fx_usd_preferred(numeric, text, date, text)
RETURNS TABLE (amount_usd numeric, fx_rate numeric, fx_date date, fx_source text, fx_provider text) LANGUAGE sql AS
$$ SELECT $1, NULL::numeric, NULL::date, NULL::text, NULL::text $$;

-- ===== Frozen live body (verbatim) =====
CREATE OR REPLACE FUNCTION public.correct_vehicle_sale_provenance_batch(p_rows jsonb, p_asserted_by text DEFAULT 'agent'::text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_allowed CONSTANT text[] := ARRAY[
    'sale_price','sale_status','auction_outcome','reserve_status','high_bid','winning_bid',
    'bat_sold_price','sold_price','sale_date','bat_sale_date','auction_end_date','bat_buyer',
    'canonical_platform','msrp','msrp_source','listing_kind','year','make','model','bat_auction_url',
    'asking_price','interior_color','color','bat_seller','seller_name',
    'discovery_url','auction_source','normalized_model','normalized_series','sale_price_currency'];
  c_numeric CONSTANT text[] := ARRAY['sale_price','high_bid','winning_bid','bat_sold_price','sold_price','msrp','year','asking_price'];
  c_date    CONSTANT text[] := ARRAY['sale_date','bat_sale_date'];
  v_row      jsonb;
  v_source   jsonb;
  v_id       uuid;
  v_veh      vehicles%ROWTYPE;
  v_field    text;
  v_spec     jsonb;
  v_orig     text;
  v_new      text;
  v_same     boolean;
  v_set      jsonb;
  v_audit    jsonb;
  v_vehicles int := 0;
  v_fields   int := 0;
  v_noop     int := 0;
  v_skipped  int := 0;
  v_stale    jsonb := '[]'::jsonb;
  v_missing  jsonb := '[]'::jsonb;
  v_fx       record;
  v_fx_hit   boolean;
  v_fx_usd   numeric;
  v_fx_rate  numeric;
  v_fx_fdate date;
  v_fx_src   text;
  v_fx_prov  text;
  v_fx_keep  text;
  v_fx_amt   numeric;
  v_fx_date  date;
  v_fx_cur   text;
  v_evd      date;
  v_superseded jsonb := '[]'::jsonb;
BEGIN
  IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN
    RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch: p_rows must be a JSON array';
  END IF;


  FOR v_row IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
    v_id := (v_row ->> 'vehicle_id')::uuid;
    v_source := v_row -> 'source';
    -- owner testimony: a live observation of this vehicle, cited by id (who said it lives on that row)
    IF v_source ->> 'type' = 'owner_observation' THEN
      IF (v_source ->> 'observation_id') IS NULL OR NOT EXISTS (
           SELECT 1 FROM vehicle_observations o
           WHERE o.id = (v_source ->> 'observation_id')::uuid
             AND o.vehicle_id = v_id
             AND coalesce(o.is_superseded, false) = false) THEN
        RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch: owner_observation % is not a live observation of vehicle %',
          v_source ->> 'observation_id', v_id;
      END IF;
      v_source := v_source || jsonb_build_object('ref', 'vehicle_observations/' || (v_source ->> 'observation_id'));
    END IF;
    IF v_source IS NULL OR v_source = '{}'::jsonb OR (v_source ->> 'ref') IS NULL THEN
      RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch: vehicle % has no source document with a ref -- corrections must be cited, never guessed', v_id;
    END IF;
    IF v_row -> 'corrections' IS NULL OR jsonb_typeof(v_row -> 'corrections') <> 'object' THEN
      RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch: vehicle % has no corrections object', v_id;
    END IF;

    -- the guard's bypass: a cited correction registers (txid, vehicle, run id, source ref) before it writes;
    -- vehicles_guard_sale_fields lets a sale-field clear through only for a registered row
    INSERT INTO sale_correction_context (txid, vehicle_id, run_id, source_ref)
    VALUES (txid_current(), v_id, NULLIF(COALESCE(NULLIF(v_source ->> 'run_id', ''), NULLIF(v_row ->> 'run_id', ''), NULLIF(p_reason, ''), v_row ->> 'reason'), ''), v_source ->> 'ref');
    SELECT * INTO v_veh FROM vehicles WHERE id = v_id FOR UPDATE;
    -- keep the provider already recorded on the vehicle; only an explicit per-row "fx_rerate": true lets the
    -- preference table choose again (so a re-correction never silently swaps an ECB rate for a BoE one)
    v_fx_keep := CASE WHEN COALESCE((v_row ->> 'fx_rerate')::boolean, false) THEN NULL ELSE v_veh.sale_price_fx_provider END;
    IF NOT FOUND THEN
      v_missing := v_missing || jsonb_build_array(v_id);
      CONTINUE;
    END IF;

    -- a verified event only moves the vehicle's sale when it is the vehicle's latest sale by sale date
    -- (2026-10-24: an older verified event overwrote a newer BaT sale). Superseded rows are reported, not written.
    IF v_source ->> 'type' = 'verified_vehicle_event'
       AND (v_row -> 'corrections') ?| ARRAY['sale_price', 'sale_date', 'sale_status'] THEN
      SELECT (coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date INTO v_evd
      FROM vehicle_events e
      WHERE e.id = (v_source ->> 'event_id')::uuid AND e.vehicle_id = v_id;
      IF v_evd IS NULL
         OR v_veh.sale_date > v_evd
         OR EXISTS (SELECT 1 FROM vehicle_events e
                    WHERE e.vehicle_id = v_id AND e.id <> (v_source ->> 'event_id')::uuid
                      AND e.price_verification = 'verified' AND e.event_status = 'sold' AND e.final_price > 0
                      AND coalesce(e.sale_truth_role, '') <> 'duplicate'
                      AND (coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date > v_evd) THEN
        v_superseded := v_superseded || jsonb_build_array(jsonb_build_object(
          'vehicle_id', v_id, 'event_id', v_source ->> 'event_id', 'event_date', v_evd, 'vehicle_sale_date', v_veh.sale_date));
        CONTINUE;
      END IF;
    END IF;

    v_set := '{}'::jsonb;
    v_audit := '[]'::jsonb;

    FOR v_field, v_spec IN SELECT key, value FROM jsonb_each(v_row -> 'corrections') LOOP
      -- a JSON null spec is "no proposal for this field" (2026-09-27 incident); clearing a column is
      -- said explicitly as {"value": null}. Anything else that is not an object is a caller bug.
      IF v_spec IS NULL OR jsonb_typeof(v_spec) = 'null' THEN
        v_skipped := v_skipped + 1;
        CONTINUE;
      END IF;
      IF jsonb_typeof(v_spec) <> 'object' THEN
        RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch: vehicle % field % spec must be an object {value, expected?}, got %', v_id, v_field, jsonb_typeof(v_spec);
      END IF;
      IF NOT (v_field = ANY (c_allowed)) THEN
        RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch: unsupported field % (supported: %)', v_field, array_to_string(c_allowed, ', ');
      END IF;

      v_orig := CASE v_field
        WHEN 'sale_price'         THEN v_veh.sale_price::text
        WHEN 'sale_status'        THEN v_veh.sale_status
        WHEN 'auction_outcome'    THEN v_veh.auction_outcome
        WHEN 'reserve_status'     THEN v_veh.reserve_status
        WHEN 'high_bid'           THEN v_veh.high_bid::text
        WHEN 'winning_bid'        THEN v_veh.winning_bid::text
        WHEN 'bat_sold_price'     THEN v_veh.bat_sold_price::text
        WHEN 'sold_price'         THEN v_veh.sold_price::text
        WHEN 'sale_date'          THEN v_veh.sale_date::text
        WHEN 'bat_sale_date'      THEN v_veh.bat_sale_date::text
        WHEN 'auction_end_date'   THEN v_veh.auction_end_date
        WHEN 'bat_buyer'          THEN v_veh.bat_buyer
        WHEN 'canonical_platform' THEN v_veh.canonical_platform
        WHEN 'msrp'               THEN v_veh.msrp::text
        WHEN 'msrp_source'        THEN v_veh.msrp_source
        WHEN 'listing_kind'       THEN v_veh.listing_kind
        WHEN 'year'               THEN v_veh.year::text
        WHEN 'make'               THEN v_veh.make
        WHEN 'model'              THEN v_veh.model
        WHEN 'bat_auction_url'    THEN v_veh.bat_auction_url
        WHEN 'asking_price'       THEN v_veh.asking_price::text
        WHEN 'interior_color'     THEN v_veh.interior_color
        WHEN 'color'              THEN v_veh.color
        WHEN 'bat_seller'         THEN v_veh.bat_seller
        WHEN 'seller_name'        THEN v_veh.seller_name
        WHEN 'discovery_url'      THEN v_veh.discovery_url
        WHEN 'auction_source'     THEN v_veh.auction_source
        WHEN 'normalized_model'   THEN v_veh.normalized_model
        WHEN 'normalized_series'  THEN v_veh.normalized_series
        WHEN 'sale_price_currency' THEN v_veh.sale_price_currency
      END;
      v_new := v_spec ->> 'value';

      -- typed no-op / expectation checks (25000 = 25000.00; 2024-03-01 = 2024-03-01)
      v_same := CASE
        WHEN v_field = ANY (c_numeric) THEN v_orig::numeric IS NOT DISTINCT FROM v_new::numeric
        WHEN v_field = ANY (c_date)    THEN v_orig::date    IS NOT DISTINCT FROM v_new::date
        ELSE v_orig IS NOT DISTINCT FROM v_new END;
      IF v_same THEN
        v_noop := v_noop + 1;
        CONTINUE;
      END IF;

      IF v_spec ? 'expected' THEN
        IF NOT (CASE
          WHEN v_field = ANY (c_numeric) THEN v_orig::numeric IS NOT DISTINCT FROM (v_spec ->> 'expected')::numeric
          WHEN v_field = ANY (c_date)    THEN v_orig::date    IS NOT DISTINCT FROM (v_spec ->> 'expected')::date
          ELSE v_orig IS NOT DISTINCT FROM (v_spec ->> 'expected') END) THEN
          v_stale := v_stale || jsonb_build_array(jsonb_build_object(
            'vehicle_id', v_id, 'field', v_field, 'live', v_orig, 'expected', v_spec ->> 'expected', 'proposed', v_new));
          CONTINUE;
        END IF;
      END IF;

      v_set := v_set || jsonb_build_object(v_field, v_new);
      v_audit := v_audit || jsonb_build_array(jsonb_build_object(
        'field', v_field,
        'original', v_orig,
        'corrected', v_new,
        'source', v_source,
        'reason', COALESCE(v_row ->> 'reason', p_reason),
        'asserted_by', p_asserted_by,
        'asserted_at', now()));
    END LOOP;

    IF v_set = '{}'::jsonb THEN
      CONTINUE;
    END IF;

    -- sale currency + USD resolved BEFORE the write and set in the same UPDATE as the amount, so the NOT VALID
    -- check vehicles_sale_price_usd_required holds even when trg_vehicles_sale_currency_guard labels the row
    -- non-USD (it labels a NULL currency from the vehicle_events price the new amount matches; mirrored here).
    v_fx_hit := v_set ?| ARRAY['sale_price', 'sale_date', 'sale_price_currency'];
    v_fx_usd := NULL; v_fx_rate := NULL; v_fx_fdate := NULL; v_fx_src := NULL; v_fx_prov := NULL;
    IF v_fx_hit THEN
      v_fx_amt  := CASE WHEN v_set ? 'sale_price' THEN (v_set ->> 'sale_price')::integer ELSE v_veh.sale_price END;
      v_fx_date := CASE WHEN v_set ? 'sale_date'  THEN (v_set ->> 'sale_date')::date     ELSE v_veh.sale_date END;
      v_fx_cur  := CASE WHEN v_set ? 'sale_price_currency' THEN upper(v_set ->> 'sale_price_currency') ELSE v_veh.sale_price_currency END;
      IF v_fx_cur IS NULL AND v_fx_amt > 0 THEN
        SELECT CASE WHEN count(DISTINCT upper(coalesce(e.currency_code, '?'))) = 1
                     AND min(upper(e.currency_code)) IS NOT NULL AND min(upper(e.currency_code)) <> 'USD'
                    THEN min(upper(e.currency_code)) END
          INTO v_fx_cur
          FROM vehicle_events e
         WHERE e.vehicle_id = v_id AND (e.final_price = v_fx_amt OR e.hammer_price = v_fx_amt);
      END IF;
      -- the vehicle's recorded provider when it has one (v_fx_keep), else the preferred provider for the currency
      SELECT x.amount_usd, x.fx_rate, x.fx_date, x.fx_source, x.fx_provider INTO v_fx_usd, v_fx_rate, v_fx_fdate, v_fx_src, v_fx_prov
        FROM vehicle_sale_price_fx_usd_preferred(v_fx_amt, v_fx_cur, v_fx_date, v_fx_keep) x;
    END IF;

    -- one UPDATE per vehicle: every trigger on vehicles fires once, not once per field
    UPDATE vehicles SET
      sale_price         = CASE WHEN v_set ? 'sale_price'         THEN (v_set ->> 'sale_price')::integer      ELSE sale_price END,
      sale_status        = CASE WHEN v_set ? 'sale_status'        THEN  v_set ->> 'sale_status'                ELSE sale_status END,
      auction_outcome    = CASE WHEN v_set ? 'auction_outcome'    THEN  v_set ->> 'auction_outcome'            ELSE auction_outcome END,
      reserve_status     = CASE WHEN v_set ? 'reserve_status'     THEN  v_set ->> 'reserve_status'             ELSE reserve_status END,
      high_bid           = CASE WHEN v_set ? 'high_bid'           THEN (v_set ->> 'high_bid')::integer        ELSE high_bid END,
      winning_bid        = CASE WHEN v_set ? 'winning_bid'        THEN (v_set ->> 'winning_bid')::integer     ELSE winning_bid END,
      bat_sold_price     = CASE WHEN v_set ? 'bat_sold_price'     THEN (v_set ->> 'bat_sold_price')::numeric  ELSE bat_sold_price END,
      sold_price         = CASE WHEN v_set ? 'sold_price'         THEN (v_set ->> 'sold_price')::integer      ELSE sold_price END,
      sale_date          = CASE WHEN v_set ? 'sale_date'          THEN (v_set ->> 'sale_date')::date          ELSE sale_date END,
      bat_sale_date      = CASE WHEN v_set ? 'bat_sale_date'      THEN (v_set ->> 'bat_sale_date')::date      ELSE bat_sale_date END,
      auction_end_date   = CASE WHEN v_set ? 'auction_end_date'   THEN  v_set ->> 'auction_end_date'           ELSE auction_end_date END,
      bat_buyer          = CASE WHEN v_set ? 'bat_buyer'          THEN  v_set ->> 'bat_buyer'                  ELSE bat_buyer END,
      bat_seller         = CASE WHEN v_set ? 'bat_seller'         THEN  v_set ->> 'bat_seller'                 ELSE bat_seller END,
      seller_name        = CASE WHEN v_set ? 'seller_name'        THEN  v_set ->> 'seller_name'                ELSE seller_name END,
      canonical_platform = CASE WHEN v_set ? 'canonical_platform' THEN  v_set ->> 'canonical_platform'         ELSE canonical_platform END,
      platform_source    = CASE WHEN v_set ? 'canonical_platform' THEN COALESCE(v_source ->> 'ref', 'correct_vehicle_sale_provenance') ELSE platform_source END,
      msrp               = CASE WHEN v_set ? 'msrp'               THEN (v_set ->> 'msrp')::numeric            ELSE msrp END,
      msrp_source        = CASE WHEN v_set ? 'msrp_source'        THEN  v_set ->> 'msrp_source'                ELSE msrp_source END,
      listing_kind       = CASE WHEN v_set ? 'listing_kind'       THEN  v_set ->> 'listing_kind'               ELSE listing_kind END,
      asking_price       = CASE WHEN v_set ? 'asking_price'       THEN (v_set ->> 'asking_price')::numeric    ELSE asking_price END,
      interior_color     = CASE WHEN v_set ? 'interior_color'     THEN  v_set ->> 'interior_color'             ELSE interior_color END,
      color              = CASE WHEN v_set ? 'color'              THEN  v_set ->> 'color'                      ELSE color END,
      sale_price_currency  = CASE WHEN v_fx_hit THEN v_fx_cur ELSE sale_price_currency END,
      sale_price_usd       = CASE WHEN v_fx_hit THEN v_fx_usd ELSE sale_price_usd END,
      sale_price_fx_rate   = CASE WHEN v_fx_hit THEN v_fx_rate ELSE sale_price_fx_rate END,
      sale_price_fx_date   = CASE WHEN v_fx_hit THEN v_fx_fdate ELSE sale_price_fx_date END,
      sale_price_fx_source = CASE WHEN v_fx_hit THEN v_fx_src ELSE sale_price_fx_source END,
      sale_price_fx_provider = CASE WHEN v_fx_hit THEN v_fx_prov ELSE sale_price_fx_provider END,
      provenance_metadata = COALESCE(provenance_metadata, '{}'::jsonb) || jsonb_build_object(
        'sale_provenance_corrections',
          COALESCE(provenance_metadata -> 'sale_provenance_corrections', '[]'::jsonb) || v_audit)
    WHERE id = v_id;

    -- sale currency: sale_price is the native amount in sale_price_currency (NULL = legacy USD). Whenever the
    -- amount, date or currency moves, sale_price_usd and its fx citation are re-derived from fx_rates at the
    -- sale-date rate, in the same statement as the currency so vehicles_sale_price_usd_required always holds.
    IF v_set ?| ARRAY['sale_price', 'sale_date', 'sale_price_currency'] THEN
      SELECT vv.sale_price, vv.sale_date,
             CASE WHEN v_set ? 'sale_price_currency' THEN upper(v_set ->> 'sale_price_currency') ELSE vv.sale_price_currency END
        INTO v_fx_amt, v_fx_date, v_fx_cur
      FROM vehicles vv WHERE vv.id = v_id;
      SELECT * INTO v_fx FROM vehicle_sale_price_fx_usd_preferred(v_fx_amt, v_fx_cur, v_fx_date, v_fx_keep);
      UPDATE vehicles SET
        sale_price_currency  = v_fx_cur,
        sale_price_usd       = v_fx.amount_usd,
        sale_price_fx_rate   = v_fx.fx_rate,
        sale_price_fx_date   = v_fx.fx_date,
        sale_price_fx_source = v_fx.fx_source,
        sale_price_fx_provider = v_fx.fx_provider
      WHERE id = v_id
        AND (sale_price_currency, sale_price_usd, sale_price_fx_rate, sale_price_fx_date, sale_price_fx_source, sale_price_fx_provider)
            IS DISTINCT FROM (v_fx_cur, v_fx.amount_usd, v_fx.fx_rate, v_fx.fx_date, v_fx.fx_source, v_fx.fx_provider);
    END IF;

    -- identity / link columns in their own statement, only when one of them is corrected: triggers declared
    -- UPDATE OF year/make/model (duplicate detection, auto services, VIN checks) then fire for identity moves
    -- only, never for an ordinary sale correction (which lists none of these columns)
    IF v_set ?| ARRAY['year', 'make', 'model'] THEN
      UPDATE vehicles SET
        year  = CASE WHEN v_set ? 'year'  THEN (v_set ->> 'year')::integer ELSE year END,
        make  = CASE WHEN v_set ? 'make'  THEN  v_set ->> 'make'  ELSE make END,
        model = CASE WHEN v_set ? 'model' THEN  v_set ->> 'model' ELSE model END
      WHERE id = v_id;
    END IF;
    IF v_set ? 'bat_auction_url' THEN
      UPDATE vehicles SET bat_auction_url = v_set ->> 'bat_auction_url' WHERE id = v_id;
    END IF;
    -- the other car's link and venue, laid over a lot row (2026-10-15 hybrid rows), corrected like bat_auction_url
    IF v_set ?| ARRAY['discovery_url', 'auction_source'] THEN
      UPDATE vehicles SET
        discovery_url  = CASE WHEN v_set ? 'discovery_url'  THEN v_set ->> 'discovery_url'  ELSE discovery_url END,
        auction_source = CASE WHEN v_set ? 'auction_source' THEN v_set ->> 'auction_source' ELSE auction_source END
      WHERE id = v_id;
    END IF;
    -- after the identity statement: auto_normalize_vehicle_model (BEFORE UPDATE OF model, make, year) keeps the old
    -- normalized model when the corrected model has no canonical match, so a cited value is written here, where that
    -- trigger does not fire
    IF v_set ?| ARRAY['normalized_model', 'normalized_series'] THEN
      UPDATE vehicles SET
        normalized_model  = CASE WHEN v_set ? 'normalized_model'  THEN v_set ->> 'normalized_model'  ELSE normalized_model END,
        normalized_series = CASE WHEN v_set ? 'normalized_series' THEN v_set ->> 'normalized_series' ELSE normalized_series END
      WHERE id = v_id;
    END IF;

    v_vehicles := v_vehicles + 1;
    v_fields := v_fields + jsonb_array_length(v_audit);
  END LOOP;

  RETURN jsonb_build_object(
    'ok', true,
    'vehicles_corrected', v_vehicles,
    'fields_corrected', v_fields,
    'fields_noop', v_noop,
    'fields_skipped_null_spec', v_skipped,
    'stale', v_stale,
    'missing', v_missing,
    'superseded', v_superseded,
    'asserted_by', p_asserted_by);
END;
$function$
;

-- ===== Rows =====
-- 1 closed an hour ago, 2 still open in a later auction, 3 no readable close, 4 closed but nothing settled, 5 never in an auction
INSERT INTO public.vehicles (id, auction_status, sale_status, auction_end_date, high_bid)
SELECT ('00000000-0000-4000-8000-00000000000' || n)::uuid, s, l, e, 9000 FROM (VALUES
  (1, 'active', 'auction_live', to_char(now() - interval '1 hour', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')),
  (2, 'active', 'auction_live', to_char(now() + interval '1 day', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')),
  (3, 'active', 'auction_live', 'Tuesday'),
  (4, 'active', 'auction_live', to_char(now() - interval '1 hour', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')),
  (5, NULL, 'available', NULL)) v(n, s, l, e);
CREATE TABLE public.start_rows AS SELECT * FROM public.vehicles;

CREATE FUNCTION pg_temp.settle() RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.correct_vehicle_sale_provenance_batch(jsonb_agg(jsonb_build_object('vehicle_id', id,
    'source', '{"ref": "https://example.invalid/lot"}'::jsonb,
    'corrections', CASE WHEN right(id::text, 1) = '4' THEN '{"high_bid": {"value": 9500}}'::jsonb
                        ELSE '{"sale_status": {"value": "sold"}, "sale_price": {"value": 9500}}'::jsonb END)), 'test')
  FROM public.vehicles $$;
CREATE FUNCTION pg_temp.marks() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(coalesce(auction_status, '-') || '/' || sale_status, ' ' ORDER BY id) FROM public.vehicles $$;

SELECT pg_temp.settle();
SELECT pg_temp.ok('before: a settled lot keeps its open mark', pg_temp.marks() = 'active/sold active/sold active/sold active/auction_live -/sold');
TRUNCATE public.vehicles CASCADE;
INSERT INTO public.vehicles SELECT * FROM public.start_rows;

\ir ../migrations/20261230235400_settled_lot_not_active.sql
\ir ../migrations/20261230235400_settled_lot_not_active.sql

SELECT pg_temp.ok('every row is corrected', (pg_temp.settle() ->> 'vehicles_corrected')::int = 5);
SELECT pg_temp.ok('only the lot settled past its close is ended', pg_temp.marks() = 'ended/sold active/sold active/sold active/auction_live -/sold');
SELECT pg_temp.ok('the audit still lists only the cited fields', count(*) = 0) FROM public.vehicles v,
  jsonb_array_elements(v.provenance_metadata -> 'sale_provenance_corrections') c WHERE c ->> 'field' = 'auction_status';

-- a page that also corrects the close: the corrected close decides
UPDATE public.vehicles SET auction_status = 'active', sale_status = 'auction_live' WHERE id::text LIKE '%2';
SELECT public.correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', '00000000-0000-4000-8000-000000000002',
  'source', '{"ref": "https://example.invalid/lot"}'::jsonb, 'corrections', jsonb_build_object('sale_status', '{"value": "sold"}'::jsonb,
  'auction_end_date', jsonb_build_object('value', to_char(now() - interval '5 minutes', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))))), 'test');
SELECT pg_temp.ok('a corrected close that has passed ends the mark', auction_status = 'ended') FROM public.vehicles WHERE id::text LIKE '%2';

-- ===== 20261230235900_auction_status_correctable.sql: the mark itself, corrected with its source =====
CREATE FUNCTION pg_temp.mark(p_value text, p_expected text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', '00000000-0000-4000-8000-000000000001',
    'source', '{"ref": "auction_events/x"}'::jsonb,
    'corrections', jsonb_build_object('auction_status', jsonb_build_object('value', p_value, 'expected', p_expected)))), 'test', 'the lot is settled') $$;
UPDATE public.vehicles SET auction_status = 'active', provenance_metadata = NULL WHERE id::text LIKE '%1';
DO $$ BEGIN
  PERFORM pg_temp.mark('ended', 'active');
  RAISE EXCEPTION 'Contract failed: auction_status was already correctable';
EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT LIKE '%unsupported field auction_status%' THEN RAISE; END IF;
END $$;

\ir ../migrations/20261230235900_auction_status_correctable.sql
\ir ../migrations/20261230235900_auction_status_correctable.sql

SELECT pg_temp.ok('a stale expectation is reported, not written', jsonb_array_length(pg_temp.mark('ended', 'sold') -> 'stale') = 1);
SELECT pg_temp.ok('a cited mark is corrected', (pg_temp.mark('ended', 'active') ->> 'fields_corrected')::int = 1);
SELECT pg_temp.ok('nothing else moved, and the original and its source are kept', auction_status = 'ended' AND sale_status = 'sold' AND sale_price = 9500
    AND provenance_metadata #>> '{sale_provenance_corrections,0,original}' = 'active'
    AND provenance_metadata #>> '{sale_provenance_corrections,0,source,ref}' = 'auction_events/x')
  FROM public.vehicles WHERE id::text LIKE '%1';
SELECT pg_temp.ok('a second run changes nothing', (pg_temp.mark('ended', 'active') ->> 'vehicles_corrected')::int = 0);

UPDATE public.vehicles SET auction_status = 'active', sale_status = 'auction_live' WHERE id::text LIKE '%1';
SELECT pg_temp.settle();
SELECT pg_temp.ok('settling past the close still ends the mark', auction_status = 'ended') FROM public.vehicles WHERE id::text LIKE '%1';
