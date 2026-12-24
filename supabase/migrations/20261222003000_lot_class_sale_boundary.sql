-- A rebuild is an episode in a car's life: the sales before it are not sales of the rebuild.
--
-- vehicle_lot_class holds one class per vehicle, so a donor car's sale as a plain car lands in its rebuild's comps.
-- Measured 2026-12-21: vehicle b5289af9 sold on BaT 2019-08-26 as a plain 1991 Carrera 4 (listing ...-carrera-4-11,
-- hammer $38,964, the factory 3.6 engine) and on 2025-08-11 as "1991 Porsche 911 Carrera 4 Targa by Singer" ($1.1M);
-- get_comps_scored_ungated('hammer','Porsche','911',1991,3,...) for the Singer DLS subject 1aa8abfc returned the
-- $38,964 sale as its cheapest Singer comp.
--
-- Fix, three parts:
--   1. vehicle_lot_class.class_from: the class holds from this clock on (null = for every sale, as before), with the
--      witness that set it (class_from_source_url, class_from_basis).
--   2. stage_lot_class_boundary(run_id): for builder_rebuild vehicles, the clock is the day of the earliest sale whose own
--      listing witnesses the build (its URL matches the rule's url_pattern, or its saved page's og:title in
--      listing_page_snapshots matches the rule's title_pattern). It is set only where a dated sale falls before it,
--      by retiring the active row and inserting its successor under the new run (the table's own supersession).
--      Measured on production 2026-12-21 over the 75 builder_rebuild vehicles: one sale falls before its clock
--      (the 2019 sale above); every other sale is on or after its own car's first witnessed sale.
--   3. Both get_comps_scored_ungated overloads, rebuilt from their live definitions, drop a candidate sale dated before
--      its vehicle's class_from. A sale with no date stays. Car subjects are unchanged: a classed vehicle never enters
--      their candidates, and the pre-rebuild sale is not added there (the reader scores from the vehicles row, which
--      now describes the rebuild).
--
-- Tables written: vehicle_lot_class (2 columns, one row retired, one successor). Tables read: lot_class_builder_rule,
-- auction_events, vehicle_events, listing_page_snapshots, vehicles. Functions: stage_lot_class_boundary (new),
-- get_comps_scored_ungated (both overloads).
SET lock_timeout = '5s';
SET statement_timeout = '60s';

ALTER TABLE public.vehicle_lot_class
  ADD COLUMN IF NOT EXISTS class_from timestamptz,
  ADD COLUMN IF NOT EXISTS class_from_source_url text,
  ADD COLUMN IF NOT EXISTS class_from_basis text;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'vehicle_lot_class_class_from_basis_check') THEN
    ALTER TABLE public.vehicle_lot_class ADD CONSTRAINT vehicle_lot_class_class_from_basis_check
      CHECK (class_from_basis IN ('listing_url', 'page_title')
             AND class_from IS NOT NULL AND class_from_source_url IS NOT NULL
             OR class_from IS NULL AND class_from_basis IS NULL AND class_from_source_url IS NULL);
  END IF;
END $$;
COMMENT ON COLUMN public.vehicle_lot_class.class_from IS
  'The class holds for sales from this clock on; null = every sale. Set by stage_lot_class_boundary from the earliest sale whose own listing witnesses the class.';

CREATE OR REPLACE FUNCTION public.stage_lot_class_boundary(p_run_id text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public SET statement_timeout = '50s' AS $$
DECLARE
  r record;
  v_n integer := 0;
BEGIN
  FOR r IN
    WITH c AS MATERIALIZED (
      SELECT lc.vehicle_id, lc.run_id, ru.url_pattern, ru.title_pattern
      FROM public.vehicle_lot_class lc
      JOIN public.vehicles v ON v.id = lc.vehicle_id
      JOIN public.lot_class_builder_rule ru ON ru.make = lower(v.make)
      WHERE lc.retired_at IS NULL AND lc.lot_class = 'builder_rebuild' AND lc.class_from IS NULL
    ),
    s AS MATERIALIZED (
      SELECT c.vehicle_id, ae.source_url AS u, ae.auction_end_date AS d FROM c
      JOIN public.auction_events ae ON ae.vehicle_id = c.vehicle_id AND ae.outcome = 'sold'
      UNION
      SELECT c.vehicle_id, ve.source_url, COALESCE(ve.sold_at, ve.ended_at) FROM c
      JOIN public.vehicle_events ve ON ve.vehicle_id = c.vehicle_id AND ve.event_status = 'sold'
    ),
    n AS MATERIALIZED (
      SELECT s.*, regexp_replace(regexp_replace(lower(s.u), '^https?://(www\.)?', ''), '/+$', '') AS nu FROM s WHERE s.u IS NOT NULL
    ),
    vars AS MATERIALIZED (
      SELECT DISTINCT n.nu, x FROM n CROSS JOIN LATERAL unnest(ARRAY['https://'||n.nu, 'https://'||n.nu||'/', 'https://www.'||n.nu,
        'https://www.'||n.nu||'/', 'http://'||n.nu, 'http://'||n.nu||'/']) x
    ),
    pt AS MATERIALIZED (
      SELECT DISTINCT ON (vars.nu) vars.nu, substring(lps.html FROM 'og:title" content="([^"]*)') AS t
      FROM vars JOIN public.listing_page_snapshots lps ON lps.listing_url = vars.x AND lps.html IS NOT NULL
      ORDER BY vars.nu, lps.fetched_at DESC
    ),
    w AS (
      SELECT n.vehicle_id, n.u, n.d,
        CASE WHEN c.url_pattern IS NOT NULL AND n.u ~* c.url_pattern THEN 'listing_url'
             WHEN lower(pt.t) ~* c.title_pattern THEN 'page_title' END AS basis
      FROM n JOIN c USING (vehicle_id) LEFT JOIN pt USING (nu)
    ),
    b AS (
      SELECT DISTINCT ON (w.vehicle_id) w.vehicle_id, (date_trunc('day', w.d AT TIME ZONE 'UTC') AT TIME ZONE 'UTC') AS class_from, w.u, w.basis
      FROM w WHERE w.basis IS NOT NULL AND w.d IS NOT NULL
      ORDER BY w.vehicle_id, w.d, w.basis
    )
    SELECT b.*, c.run_id FROM b JOIN c USING (vehicle_id)
    WHERE EXISTS (SELECT 1 FROM s WHERE s.vehicle_id = b.vehicle_id AND s.d < b.class_from)
  LOOP
    UPDATE public.vehicle_lot_class SET retired_at = now()
      WHERE vehicle_id = r.vehicle_id AND run_id = r.run_id AND retired_at IS NULL;
    INSERT INTO public.vehicle_lot_class (vehicle_id, run_id, lot_class, basis, cited_phrase, source_event_id, source_field,
        source_url, class_from, class_from_source_url, class_from_basis)
      SELECT vehicle_id, p_run_id, lot_class, basis, cited_phrase, source_event_id, source_field, source_url,
        r.class_from, r.u, r.basis
      FROM public.vehicle_lot_class WHERE vehicle_id = r.vehicle_id AND run_id = r.run_id;
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END $$;
REVOKE ALL ON FUNCTION public.stage_lot_class_boundary(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stage_lot_class_boundary(text) TO service_role;

CREATE OR REPLACE FUNCTION public.get_comps_scored_ungated(p_basis price_basis_t, p_make text, p_model text DEFAULT NULL::text, p_year integer DEFAULT NULL::integer, p_year_range integer DEFAULT 5, p_engine_type text DEFAULT NULL::text, p_transmission text DEFAULT NULL::text, p_drivetrain text DEFAULT NULL::text, p_mileage integer DEFAULT NULL::integer, p_trim text DEFAULT NULL::text, p_body_style text DEFAULT NULL::text, p_min_price numeric DEFAULT NULL::numeric, p_max_price numeric DEFAULT NULL::numeric, p_exclude_vehicle_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 20)
 RETURNS TABLE(vehicle_id uuid, yr integer, mk text, mdl text, tr text, vi text, sale_price numeric, miles integer, clr text, image_url text, loc text, listing_url text, platform text, sold_date timestamp with time zone, source_type text, similarity_score numeric, score_breakdown jsonb, sale_price_native numeric, currency_code text, fx_rate numeric, fx_rate_date date, fx_source text, price_basis text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET statement_timeout TO '10s'
AS $function$
DECLARE
  w_year        constant numeric := 15;
  w_model       constant numeric := 25;
  w_engine_cyl  constant numeric := 12;
  w_engine_cfg  constant numeric := 5;
  w_trans       constant numeric := 15;
  w_drivetrain  constant numeric := 10;
  w_mileage     constant numeric := 8;
  w_body        constant numeric := 5;
  w_trim_w      constant numeric := 5;

  ref_trans     text;
  ref_cyls      integer;
  ref_eng_cfg   text;
  ref_drive     text;
  v_lot_class   public.lot_class_t;
BEGIN
  IF p_basis IS NULL OR p_basis = 'unknown' THEN
    RAISE EXCEPTION 'price basis required: pass p_basis = hammer | gross_incl_premium | net_to_owner (bases are never mixed)';
  END IF;
  ref_trans    := classify_transmission(p_transmission);
  ref_cyls     := extract_cylinder_count(p_engine_type);
  ref_eng_cfg  := extract_engine_config(p_engine_type);
  ref_drive    := classify_drivetrain(p_drivetrain);
  -- once per call: a STABLE call in the filter ran per candidate row (make=Chevrolet: 95,924 rows, statement timeout)
  v_lot_class  := public.lot_class_of(p_exclude_vehicle_id);

  RETURN QUERY
  WITH comp_ids AS MATERIALIZED (
    -- Bounded pre-filter (20261217150000): public, undeleted vehicles only, index-only on
    -- idx_vehicles_public_cohort_probe; the best-ranked candidates by the same year and model
    -- scores used below are kept, so the per-candidate sale and trust reads stay bounded.
    SELECT vv.id FROM public.vehicles vv
    WHERE vv.is_public AND vv.deleted_at IS NULL
      AND lower(vv.make) = lower(p_make)
      AND (p_year IS NULL OR vv.year BETWEEN p_year - LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50) AND p_year + LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50))
      AND (p_model IS NULL OR lower(vv.model) = lower(p_model) OR lower(vv.model) LIKE '%' || lower(p_model) || '%' OR lower(p_model) LIKE '%' || lower(vv.model) || '%'
           OR (length(public.model_spelling_key(p_model)) >= 2 AND length(public.model_spelling_key(vv.model)) >= 2 AND (public.model_spelling_key(vv.model) LIKE '%' || public.model_spelling_key(p_model) || '%' OR public.model_spelling_key(p_model) LIKE '%' || public.model_spelling_key(vv.model) || '%')))
      AND listing_kind is distinct from 'non_vehicle_item' and ((v_lot_class = 'car' and not exists (select 1 from public.vehicle_lot_class lc where lc.vehicle_id = vv.id and lc.retired_at is null)) or exists (select 1 from public.vehicle_lot_class lc where lc.vehicle_id = vv.id and lc.retired_at is null and lc.lot_class = v_lot_class)) and vv.id <> all (array(select q.row_id from public.record_quarantine q where q.tbl = 'vehicles' and q.released_at is null))
    ORDER BY (CASE WHEN p_year IS NOT NULL AND vv.year IS NOT NULL
                THEN 15 * GREATEST(0, 1.0 - ABS(vv.year - p_year)::numeric / GREATEST(LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50), 1))
                ELSE 15 * 0.5 END)
           + (CASE
                WHEN p_model IS NULL THEN 25 * 0.5
                WHEN lower(vv.model) = lower(p_model) THEN 25
                WHEN length(public.model_spelling_key(p_model)) >= 2 AND public.model_spelling_key(vv.model) = public.model_spelling_key(p_model) THEN 25
                WHEN lower(vv.model) LIKE '%' || lower(p_model) || '%' THEN 25 * 0.7
                WHEN lower(p_model) LIKE '%' || lower(vv.model) || '%' THEN 25 * 0.6
                ELSE 0 END) DESC,
             vv.year DESC NULLS LAST, vv.id
    LIMIT GREATEST(500, 5 * LEAST(GREATEST(COALESCE(p_limit, 20), 1), 200))
  ),
  -- Sales first, then the car: a candidate with no sale never costs a read of its vehicles row.
  auction_sales AS MATERIALIZED (
    SELECT ae.vehicle_id, (CASE p_basis WHEN 'hammer' THEN ae.hammer_price WHEN 'gross_incl_premium' THEN ae.gross_price WHEN 'net_to_owner' THEN ae.net_to_owner END) AS price,
      ae.source_url, ae.source, ae.auction_end_date, ae.currency_code
    FROM comp_ids ci JOIN public.auction_events_canonical ae ON ae.vehicle_id = ci.id
    WHERE (CASE p_basis WHEN 'hammer' THEN ae.hammer_price WHEN 'gross_incl_premium' THEN ae.gross_price WHEN 'net_to_owner' THEN ae.net_to_owner END) > 0
      AND ae.outcome = 'sold' AND NOT public.auction_event_typed_not_sold(ae.vehicle_id, ae.source_url)
      AND NOT (COALESCE(ae.raw_data, '{}'::jsonb) ? 'duplicate_of')
      -- a class with a boundary clock (a rebuild) holds only the sales on or after it (20261222003000)
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_lot_class lb WHERE lb.vehicle_id = ae.vehicle_id AND lb.retired_at IS NULL AND lb.class_from > ae.auction_end_date)
      AND (p_exclude_vehicle_id IS NULL OR ci.id != p_exclude_vehicle_id)
  ),
  auction_cands AS (
    SELECT
      v.id, v.year, v.make, v.model, v.trim, v.vin,
      ae.price, v.mileage, v.color,
      v.primary_image_url, v.location, ae.source_url,
      ae.source, ae.auction_end_date,
      'auction_event'::text AS src_type,
      ae.currency_code AS cur, (ae.auction_end_date AT TIME ZONE 'UTC')::date AS fx_on,
      v.engine_type AS v_engine, v.transmission AS v_trans,
      v.drivetrain AS v_drive, v.body_style AS v_body
    FROM auction_sales ae JOIN public.vehicles v ON v.id = ae.vehicle_id
    WHERE lower(v.make) = lower(p_make)
      AND (p_model IS NULL OR lower(v.model) = lower(p_model) OR lower(v.model) LIKE '%' || lower(p_model) || '%' OR lower(p_model) LIKE '%' || lower(v.model) || '%'
           OR (length(public.model_spelling_key(p_model)) >= 2 AND length(public.model_spelling_key(v.model)) >= 2 AND (public.model_spelling_key(v.model) LIKE '%' || public.model_spelling_key(p_model) || '%' OR public.model_spelling_key(p_model) LIKE '%' || public.model_spelling_key(v.model) || '%')))
      AND (p_year IS NULL OR v.year BETWEEN p_year - LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50) AND p_year + LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50))
  ),
  vehicle_sales AS MATERIALIZED (
    SELECT ve.vehicle_id, ve.id AS event_id, (CASE p_basis WHEN 'hammer' THEN ve.hammer_price WHEN 'gross_incl_premium' THEN ve.gross_price WHEN 'net_to_owner' THEN ve.net_to_owner END) AS price,
      ve.source_url, ve.source_suspect, ve.source_platform, ve.sold_at, ve.ended_at
    FROM comp_ids ci JOIN public.vehicle_events ve ON ve.vehicle_id = ci.id
    WHERE ve.event_status = 'sold'
      AND ve.price_verification IS DISTINCT FROM 'unverified' AND ve.price_verification IS DISTINCT FROM 'contradicted'
      AND (CASE p_basis WHEN 'hammer' THEN ve.hammer_price WHEN 'gross_incl_premium' THEN ve.gross_price WHEN 'net_to_owner' THEN ve.net_to_owner END) > 0
      AND NOT coalesce(ve.sale_outcome is not null and ve.sale_outcome <> 'sold', false)
      AND (ve.source_suspect is null OR NOT public.vehicle_event_comp_excluded(ve.id, ve.source_suspect))
      AND NOT public.vehicle_event_low_trust(ve.id)  -- writer_source_trust: low unless corroborated
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_lot_class lb WHERE lb.vehicle_id = ve.vehicle_id AND lb.retired_at IS NULL AND lb.class_from > COALESCE(ve.sold_at, ve.ended_at))
      -- one index probe per sale kept so far; a scalar subquery, so the whole quarantine list is never loaded
      AND (SELECT q.row_id FROM public.record_quarantine q WHERE q.tbl = 'vehicle_events' AND q.row_id = ve.id AND q.released_at IS NULL LIMIT 1) IS NULL
      AND (p_exclude_vehicle_id IS NULL OR ci.id != p_exclude_vehicle_id)
      AND NOT EXISTS (
        SELECT 1 FROM public.auction_events_canonical ae2
        WHERE ae2.vehicle_id = ci.id AND ae2.outcome = 'sold' AND (CASE p_basis WHEN 'hammer' THEN ae2.hammer_price WHEN 'gross_incl_premium' THEN ae2.gross_price WHEN 'net_to_owner' THEN ae2.net_to_owner END) > 0
      )
  ),
  vehicle_cands AS (
    SELECT
      v.id, v.year, v.make, v.model, v.trim, v.vin,
      ve.price, v.mileage, v.color,
      v.primary_image_url, v.location, ve.source_url,
      COALESCE(public.event_resolved_platform(ve.event_id, ve.source_suspect), ve.source_platform) AS source,
      COALESCE(ve.sold_at, ve.ended_at) AS auction_end_date,
      'vehicle_event'::text AS src_type,
      NULL::text AS cur, COALESCE(ve.sold_at, ve.ended_at)::date AS fx_on,
      v.engine_type AS v_engine, v.transmission AS v_trans,
      v.drivetrain AS v_drive, v.body_style AS v_body
    FROM vehicle_sales ve JOIN public.vehicles v ON v.id = ve.vehicle_id
    WHERE lower(v.make) = lower(p_make)
      AND (p_model IS NULL OR lower(v.model) = lower(p_model) OR lower(v.model) LIKE '%' || lower(p_model) || '%' OR lower(p_model) LIKE '%' || lower(v.model) || '%')
      AND (p_year IS NULL OR v.year BETWEEN p_year - LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50) AND p_year + LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50))
      AND v.deleted_at IS NULL
  ),
  raw_cands AS (
    SELECT * FROM auction_cands
    UNION ALL
    SELECT * FROM vehicle_cands
  ),
  -- native amount x sale-date USD rate (fx_usd_rate). NULL currency = legacy row, read as reported.
  conv_cands AS (
    SELECT r.*, r.price AS price_native, fx.rate AS fx_rate, fx.rate_date AS fx_rate_date,
      CASE WHEN r.cur IS NULL THEN 'unconverted: currency_code unknown, amount read as reported' ELSE fx.source END AS fx_source,
      CASE WHEN r.cur IS NULL THEN r.price::numeric ELSE round(r.price * fx.rate, 2) END AS price_usd
    FROM raw_cands r
    LEFT JOIN LATERAL (SELECT f.rate, f.rate_date, f.source FROM public.fx_usd_rate(r.cur, r.fx_on) f) fx ON r.cur IS NOT NULL
  ),
  all_cands AS (
    SELECT * FROM conv_cands c
    WHERE (c.cur IS NULL OR c.fx_rate IS NOT NULL)   -- foreign amount with no rate: excluded, never read as USD
      AND (p_min_price IS NULL OR c.price_usd >= p_min_price)
      AND (p_max_price IS NULL OR c.price_usd <= p_max_price)
  ),
  scored AS (
    SELECT
      c.id AS vehicle_id,
      c.year AS yr,
      c.make AS mk,
      c.model AS mdl,
      c.trim AS tr,
      c.vin AS vi,
      c.price_usd AS sale_price,
      c.mileage AS miles,
      c.color AS clr,
      c.primary_image_url AS image_url,
      c.location AS loc,
      c.source_url AS listing_url,
      c.source AS platform,
      c.auction_end_date AS sold_date,
      c.src_type AS source_type,
      c.price_native, c.cur, c.fx_rate, c.fx_rate_date, c.fx_source,

      -- Year score
      (CASE WHEN p_year IS NOT NULL AND c.year IS NOT NULL
        THEN w_year * GREATEST(0, 1.0 - ABS(c.year - p_year)::numeric / GREATEST(LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50), 1))
        ELSE w_year * 0.5
      END) AS s_year,

      -- Model score
      (CASE
        WHEN p_model IS NULL THEN w_model * 0.5
        WHEN lower(c.model) = lower(p_model) THEN w_model
        WHEN length(public.model_spelling_key(p_model)) >= 2 AND public.model_spelling_key(c.model) = public.model_spelling_key(p_model) THEN w_model
        WHEN lower(c.model) LIKE '%' || lower(p_model) || '%' THEN w_model * 0.7
        WHEN lower(p_model) LIKE '%' || lower(c.model) || '%' THEN w_model * 0.6
        WHEN lower(c.model) LIKE '%' || lower(split_part(p_model, ' ', 1)) || '%' THEN w_model * 0.4
        ELSE 0
      END) AS s_model,

      -- Engine cylinder score
      (CASE
        WHEN ref_cyls IS NULL OR extract_cylinder_count(c.v_engine) IS NULL THEN w_engine_cyl * 0.3
        WHEN extract_cylinder_count(c.v_engine) = ref_cyls THEN w_engine_cyl
        WHEN ABS(extract_cylinder_count(c.v_engine) - ref_cyls) <= 2 THEN w_engine_cyl * 0.5
        ELSE 0
      END) AS s_engine_cyl,

      -- Engine config score
      (CASE
        WHEN ref_eng_cfg IS NULL OR extract_engine_config(c.v_engine) IS NULL THEN w_engine_cfg * 0.3
        WHEN extract_engine_config(c.v_engine) = ref_eng_cfg THEN w_engine_cfg
        ELSE 0
      END) AS s_engine_cfg,

      -- Transmission score
      (CASE
        WHEN ref_trans IS NULL OR classify_transmission(c.v_trans) IS NULL THEN w_trans * 0.3
        WHEN classify_transmission(c.v_trans) = ref_trans THEN w_trans
        ELSE 0
      END) AS s_trans,

      -- Drivetrain score
      (CASE
        WHEN ref_drive IS NULL OR classify_drivetrain(c.v_drive) IS NULL THEN w_drivetrain * 0.3
        WHEN classify_drivetrain(c.v_drive) = ref_drive THEN w_drivetrain
        WHEN classify_drivetrain(c.v_drive) IN ('4WD','AWD') AND ref_drive IN ('4WD','AWD') THEN w_drivetrain * 0.8
        ELSE 0
      END) AS s_drivetrain,

      -- Mileage score
      (CASE
        WHEN p_mileage IS NULL OR c.mileage IS NULL OR p_mileage = 0 THEN w_mileage * 0.3
        WHEN ABS(c.mileage - p_mileage) <= p_mileage * 0.2 THEN w_mileage
        WHEN ABS(c.mileage - p_mileage) <= p_mileage * 0.5 THEN w_mileage * 0.6
        WHEN ABS(c.mileage - p_mileage) <= p_mileage * 1.0 THEN w_mileage * 0.3
        ELSE 0
      END) AS s_mileage,

      -- Body style score
      (CASE
        WHEN p_body_style IS NULL OR c.v_body IS NULL THEN w_body * 0.3
        WHEN lower(c.v_body) = lower(p_body_style) THEN w_body
        WHEN lower(c.v_body) LIKE '%' || lower(p_body_style) || '%' THEN w_body * 0.6
        ELSE 0
      END) AS s_body,

      -- Trim score
      (CASE
        WHEN p_trim IS NULL OR c.trim IS NULL THEN w_trim_w * 0.3
        WHEN lower(c.trim) = lower(p_trim) THEN w_trim_w
        WHEN lower(c.trim) LIKE '%' || lower(p_trim) || '%' THEN w_trim_w * 0.6
        ELSE 0
      END) AS s_trim

    FROM all_cands c
  )
  SELECT
    s.vehicle_id, s.yr, s.mk, s.mdl, s.tr, s.vi,
    s.sale_price, s.miles, s.clr, s.image_url, s.loc,
    s.listing_url, s.platform, s.sold_date, s.source_type,
    ROUND(s.s_year + s.s_model + s.s_engine_cyl + s.s_engine_cfg + s.s_trans + s.s_drivetrain + s.s_mileage + s.s_body + s.s_trim, 1) AS similarity_score,
    jsonb_build_object(
      'year', ROUND(s.s_year, 1),
      'model', ROUND(s.s_model, 1),
      'engine_cyl', ROUND(s.s_engine_cyl, 1),
      'engine_cfg', ROUND(s.s_engine_cfg, 1),
      'transmission', ROUND(s.s_trans, 1),
      'drivetrain', ROUND(s.s_drivetrain, 1),
      'mileage', ROUND(s.s_mileage, 1),
      'body_style', ROUND(s.s_body, 1),
      'trim', ROUND(s.s_trim, 1)
    ) AS score_breakdown,
    s.price_native::numeric AS sale_price_native, s.cur AS currency_code, s.fx_rate, s.fx_rate_date, s.fx_source, p_basis::text
  FROM scored s
  ORDER BY
    (s.s_year + s.s_model + s.s_engine_cyl + s.s_engine_cfg + s.s_trans + s.s_drivetrain + s.s_mileage + s.s_body + s.s_trim) DESC,
    s.sold_date DESC NULLS LAST
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 20), 1), 200);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_comps_scored_ungated(p_make text, p_model text DEFAULT NULL::text, p_year integer DEFAULT NULL::integer, p_year_range integer DEFAULT 5, p_engine_type text DEFAULT NULL::text, p_transmission text DEFAULT NULL::text, p_drivetrain text DEFAULT NULL::text, p_mileage integer DEFAULT NULL::integer, p_trim text DEFAULT NULL::text, p_body_style text DEFAULT NULL::text, p_min_price numeric DEFAULT NULL::numeric, p_max_price numeric DEFAULT NULL::numeric, p_exclude_vehicle_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 20)
 RETURNS TABLE(vehicle_id uuid, yr integer, mk text, mdl text, tr text, vi text, sale_price numeric, miles integer, clr text, image_url text, loc text, listing_url text, platform text, sold_date timestamp with time zone, source_type text, similarity_score numeric, score_breakdown jsonb, sale_price_native numeric, currency_code text, fx_rate numeric, fx_rate_date date, fx_source text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET statement_timeout TO '10s'
AS $function$
DECLARE
  w_year        constant numeric := 15;
  w_model       constant numeric := 25;
  w_engine_cyl  constant numeric := 12;
  w_engine_cfg  constant numeric := 5;
  w_trans       constant numeric := 15;
  w_drivetrain  constant numeric := 10;
  w_mileage     constant numeric := 8;
  w_body        constant numeric := 5;
  w_trim_w      constant numeric := 5;

  ref_trans     text;
  ref_cyls      integer;
  ref_eng_cfg   text;
  ref_drive     text;
  v_lot_class   public.lot_class_t;
BEGIN
  ref_trans    := classify_transmission(p_transmission);
  ref_cyls     := extract_cylinder_count(p_engine_type);
  ref_eng_cfg  := extract_engine_config(p_engine_type);
  ref_drive    := classify_drivetrain(p_drivetrain);
  -- once per call: a STABLE call in the filter ran per candidate row (make=Chevrolet: 95,924 rows, statement timeout)
  v_lot_class  := public.lot_class_of(p_exclude_vehicle_id);

  RETURN QUERY
  WITH comp_ids AS MATERIALIZED (
    -- Bounded pre-filter (20261217150000): public, undeleted vehicles only, index-only on
    -- idx_vehicles_public_cohort_probe; the best-ranked candidates by the same year and model
    -- scores used below are kept, so the per-candidate sale and trust reads stay bounded.
    SELECT vv.id FROM public.vehicles vv
    WHERE vv.is_public AND vv.deleted_at IS NULL
      AND lower(vv.make) = lower(p_make)
      AND (p_year IS NULL OR vv.year BETWEEN p_year - LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50) AND p_year + LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50))
      AND (p_model IS NULL OR lower(vv.model) = lower(p_model) OR lower(vv.model) LIKE '%' || lower(p_model) || '%' OR lower(p_model) LIKE '%' || lower(vv.model) || '%'
           OR (length(public.model_spelling_key(p_model)) >= 2 AND length(public.model_spelling_key(vv.model)) >= 2 AND (public.model_spelling_key(vv.model) LIKE '%' || public.model_spelling_key(p_model) || '%' OR public.model_spelling_key(p_model) LIKE '%' || public.model_spelling_key(vv.model) || '%')))
      AND listing_kind is distinct from 'non_vehicle_item' and ((v_lot_class = 'car' and not exists (select 1 from public.vehicle_lot_class lc where lc.vehicle_id = vv.id and lc.retired_at is null)) or exists (select 1 from public.vehicle_lot_class lc where lc.vehicle_id = vv.id and lc.retired_at is null and lc.lot_class = v_lot_class))
    ORDER BY (CASE WHEN p_year IS NOT NULL AND vv.year IS NOT NULL
                THEN 15 * GREATEST(0, 1.0 - ABS(vv.year - p_year)::numeric / GREATEST(LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50), 1))
                ELSE 15 * 0.5 END)
           + (CASE
                WHEN p_model IS NULL THEN 25 * 0.5
                WHEN lower(vv.model) = lower(p_model) THEN 25
                WHEN length(public.model_spelling_key(p_model)) >= 2 AND public.model_spelling_key(vv.model) = public.model_spelling_key(p_model) THEN 25
                WHEN lower(vv.model) LIKE '%' || lower(p_model) || '%' THEN 25 * 0.7
                WHEN lower(p_model) LIKE '%' || lower(vv.model) || '%' THEN 25 * 0.6
                ELSE 0 END) DESC,
             vv.year DESC NULLS LAST, vv.id
    LIMIT GREATEST(500, 5 * LEAST(GREATEST(COALESCE(p_limit, 20), 1), 200))
  ),
  auction_cands AS (
    SELECT
      v.id, v.year, v.make, v.model, v.trim, v.vin,
      ae.winning_bid AS price, v.mileage, v.color,
      v.primary_image_url, v.location, ae.source_url,
      ae.source, ae.auction_end_date,
      'auction_event'::text AS src_type,
      ae.currency_code AS cur, (ae.auction_end_date AT TIME ZONE 'UTC')::date AS fx_on,
      v.engine_type AS v_engine, v.transmission AS v_trans,
      v.drivetrain AS v_drive, v.body_style AS v_body
    FROM public.vehicles v JOIN comp_ids ci ON ci.id = v.id
    JOIN public.auction_events_canonical ae ON ae.vehicle_id = v.id
    WHERE lower(v.make) = lower(p_make)
      AND (p_model IS NULL OR lower(v.model) = lower(p_model) OR lower(v.model) LIKE '%' || lower(p_model) || '%' OR lower(p_model) LIKE '%' || lower(v.model) || '%'
           OR (length(public.model_spelling_key(p_model)) >= 2 AND length(public.model_spelling_key(v.model)) >= 2 AND (public.model_spelling_key(v.model) LIKE '%' || public.model_spelling_key(p_model) || '%' OR public.model_spelling_key(p_model) LIKE '%' || public.model_spelling_key(v.model) || '%')))
      AND (p_year IS NULL OR v.year BETWEEN p_year - LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50) AND p_year + LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50))
      AND ae.winning_bid > 0
      AND ae.outcome = 'sold' AND NOT public.auction_event_typed_not_sold(ae.vehicle_id, ae.source_url)
      AND NOT (COALESCE(ae.raw_data, '{}'::jsonb) ? 'duplicate_of')
      -- a class with a boundary clock (a rebuild) holds only the sales on or after it (20261222003000)
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_lot_class lb WHERE lb.vehicle_id = ae.vehicle_id AND lb.retired_at IS NULL AND lb.class_from > ae.auction_end_date)
      AND (p_exclude_vehicle_id IS NULL OR v.id != p_exclude_vehicle_id)
  ),
  vehicle_cands AS (
    SELECT
      v.id, v.year, v.make, v.model, v.trim, v.vin,
      v.sale_price AS price, v.mileage, v.color,
      v.primary_image_url, v.location, v.listing_url AS source_url,
      NULL::text AS source,
      -- the sale's own date (UTC midnight), so a comp from 2010 reads as 2010, not as undated
      (COALESCE(v.sale_date, v.bat_sale_date)::timestamp AT TIME ZONE 'UTC') AS auction_end_date,
      'vehicle_record'::text AS src_type,
      COALESCE(v.sale_price_currency, v.currency_code) AS cur, COALESCE(v.sale_date, v.bat_sale_date) AS fx_on,
      v.engine_type AS v_engine, v.transmission AS v_trans,
      v.drivetrain AS v_drive, v.body_style AS v_body
    FROM public.vehicles v JOIN comp_ids ci ON ci.id = v.id
    WHERE lower(v.make) = lower(p_make)
      AND (p_model IS NULL OR lower(v.model) = lower(p_model) OR lower(v.model) LIKE '%' || lower(p_model) || '%' OR lower(p_model) LIKE '%' || lower(v.model) || '%'
           OR (length(public.model_spelling_key(p_model)) >= 2 AND length(public.model_spelling_key(v.model)) >= 2 AND (public.model_spelling_key(v.model) LIKE '%' || public.model_spelling_key(p_model) || '%' OR public.model_spelling_key(p_model) LIKE '%' || public.model_spelling_key(v.model) || '%')))
      AND (p_year IS NULL OR v.year BETWEEN p_year - LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50) AND p_year + LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50))
      AND v.sale_price IS NOT NULL AND v.sale_price > 0
      -- price_verification: one shared rule (vehicle_sale_price_untrusted)
      AND NOT public.vehicle_sale_price_untrusted(v.id, v.sale_price)
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_lot_class lb WHERE lb.vehicle_id = v.id AND lb.retired_at IS NULL AND lb.class_from > (COALESCE(v.sale_date, v.bat_sale_date)::timestamp AT TIME ZONE 'UTC'))
      AND (p_exclude_vehicle_id IS NULL OR v.id != p_exclude_vehicle_id)
      AND NOT EXISTS (
        SELECT 1 FROM public.auction_events_canonical ae2
        WHERE ae2.vehicle_id = v.id AND ae2.winning_bid > 0 AND ae2.outcome = 'sold'
      )
  ),
  raw_cands AS (
    SELECT * FROM auction_cands
    UNION ALL
    SELECT * FROM vehicle_cands
  ),
  -- native amount x sale-date USD rate (fx_usd_rate). NULL currency = legacy row, read as reported.
  conv_cands AS (
    SELECT r.*, r.price AS price_native, fx.rate AS fx_rate, fx.rate_date AS fx_rate_date,
      CASE WHEN r.cur IS NULL THEN 'unconverted: currency_code unknown, amount read as reported' ELSE fx.source END AS fx_source,
      CASE WHEN r.cur IS NULL THEN r.price::numeric ELSE round(r.price * fx.rate, 2) END AS price_usd
    FROM raw_cands r
    LEFT JOIN LATERAL (SELECT f.rate, f.rate_date, f.source FROM public.fx_usd_rate(r.cur, r.fx_on) f) fx ON r.cur IS NOT NULL
  ),
  all_cands AS (
    SELECT * FROM conv_cands c
    WHERE (c.cur IS NULL OR c.fx_rate IS NOT NULL)   -- foreign amount with no rate: excluded, never read as USD
      AND (p_min_price IS NULL OR c.price_usd >= p_min_price)
      AND (p_max_price IS NULL OR c.price_usd <= p_max_price)
  ),
  scored AS (
    SELECT
      c.id AS vehicle_id,
      c.year AS yr,
      c.make AS mk,
      c.model AS mdl,
      c.trim AS tr,
      c.vin AS vi,
      c.price_usd AS sale_price,
      c.mileage AS miles,
      c.color AS clr,
      c.primary_image_url AS image_url,
      c.location AS loc,
      c.source_url AS listing_url,
      c.source AS platform,
      c.auction_end_date AS sold_date,
      c.src_type AS source_type,
      c.price_native, c.cur, c.fx_rate, c.fx_rate_date, c.fx_source,

      -- Year score
      (CASE WHEN p_year IS NOT NULL AND c.year IS NOT NULL
        THEN w_year * GREATEST(0, 1.0 - ABS(c.year - p_year)::numeric / GREATEST(LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50), 1))
        ELSE w_year * 0.5
      END) AS s_year,

      -- Model score
      (CASE
        WHEN p_model IS NULL THEN w_model * 0.5
        WHEN lower(c.model) = lower(p_model) THEN w_model
        WHEN length(public.model_spelling_key(p_model)) >= 2 AND public.model_spelling_key(c.model) = public.model_spelling_key(p_model) THEN w_model
        WHEN lower(c.model) LIKE '%' || lower(p_model) || '%' THEN w_model * 0.7
        WHEN lower(p_model) LIKE '%' || lower(c.model) || '%' THEN w_model * 0.6
        WHEN lower(c.model) LIKE '%' || lower(split_part(p_model, ' ', 1)) || '%' THEN w_model * 0.4
        ELSE 0
      END) AS s_model,

      -- Engine cylinder score
      (CASE
        WHEN ref_cyls IS NULL OR extract_cylinder_count(c.v_engine) IS NULL THEN w_engine_cyl * 0.3
        WHEN extract_cylinder_count(c.v_engine) = ref_cyls THEN w_engine_cyl
        WHEN ABS(extract_cylinder_count(c.v_engine) - ref_cyls) <= 2 THEN w_engine_cyl * 0.5
        ELSE 0
      END) AS s_engine_cyl,

      -- Engine config score
      (CASE
        WHEN ref_eng_cfg IS NULL OR extract_engine_config(c.v_engine) IS NULL THEN w_engine_cfg * 0.3
        WHEN extract_engine_config(c.v_engine) = ref_eng_cfg THEN w_engine_cfg
        ELSE 0
      END) AS s_engine_cfg,

      -- Transmission score
      (CASE
        WHEN ref_trans IS NULL OR classify_transmission(c.v_trans) IS NULL THEN w_trans * 0.3
        WHEN classify_transmission(c.v_trans) = ref_trans THEN w_trans
        ELSE 0
      END) AS s_trans,

      -- Drivetrain score
      (CASE
        WHEN ref_drive IS NULL OR classify_drivetrain(c.v_drive) IS NULL THEN w_drivetrain * 0.3
        WHEN classify_drivetrain(c.v_drive) = ref_drive THEN w_drivetrain
        WHEN classify_drivetrain(c.v_drive) IN ('4WD','AWD') AND ref_drive IN ('4WD','AWD') THEN w_drivetrain * 0.8
        ELSE 0
      END) AS s_drivetrain,

      -- Mileage score
      (CASE
        WHEN p_mileage IS NULL OR c.mileage IS NULL OR p_mileage = 0 THEN w_mileage * 0.3
        WHEN ABS(c.mileage - p_mileage) <= p_mileage * 0.2 THEN w_mileage
        WHEN ABS(c.mileage - p_mileage) <= p_mileage * 0.5 THEN w_mileage * 0.6
        WHEN ABS(c.mileage - p_mileage) <= p_mileage * 1.0 THEN w_mileage * 0.3
        ELSE 0
      END) AS s_mileage,

      -- Body style score
      (CASE
        WHEN p_body_style IS NULL OR c.v_body IS NULL THEN w_body * 0.3
        WHEN lower(c.v_body) = lower(p_body_style) THEN w_body
        WHEN lower(c.v_body) LIKE '%' || lower(p_body_style) || '%' THEN w_body * 0.6
        ELSE 0
      END) AS s_body,

      -- Trim score
      (CASE
        WHEN p_trim IS NULL OR c.trim IS NULL THEN w_trim_w * 0.3
        WHEN lower(c.trim) = lower(p_trim) THEN w_trim_w
        WHEN lower(c.trim) LIKE '%' || lower(p_trim) || '%' THEN w_trim_w * 0.6
        ELSE 0
      END) AS s_trim

    FROM all_cands c
  )
  SELECT
    s.vehicle_id, s.yr, s.mk, s.mdl, s.tr, s.vi,
    s.sale_price, s.miles, s.clr, s.image_url, s.loc,
    s.listing_url, s.platform, s.sold_date, s.source_type,
    ROUND(s.s_year + s.s_model + s.s_engine_cyl + s.s_engine_cfg + s.s_trans + s.s_drivetrain + s.s_mileage + s.s_body + s.s_trim, 1) AS similarity_score,
    jsonb_build_object(
      'year', ROUND(s.s_year, 1),
      'model', ROUND(s.s_model, 1),
      'engine_cyl', ROUND(s.s_engine_cyl, 1),
      'engine_cfg', ROUND(s.s_engine_cfg, 1),
      'transmission', ROUND(s.s_trans, 1),
      'drivetrain', ROUND(s.s_drivetrain, 1),
      'mileage', ROUND(s.s_mileage, 1),
      'body_style', ROUND(s.s_body, 1),
      'trim', ROUND(s.s_trim, 1)
    ) AS score_breakdown,
    s.price_native::numeric AS sale_price_native, s.cur AS currency_code, s.fx_rate, s.fx_rate_date, s.fx_source
  FROM scored s
  ORDER BY
    (s.s_year + s.s_model + s.s_engine_cyl + s.s_engine_cfg + s.s_trans + s.s_drivetrain + s.s_mileage + s.s_body + s.s_trim) DESC,
    s.sold_date DESC NULLS LAST
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 20), 1), 200);
END;
$function$;

SELECT public.stage_lot_class_boundary('lot_class_boundary_v1_20261222');
