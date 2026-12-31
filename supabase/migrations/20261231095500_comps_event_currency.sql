-- get_comps_scored(p_basis, ...) reads every sale in the currency it was made in.
-- The vehicle_events half passed NULL as the currency, so a car sold at GBP 57,500 came back as sale_price 57,500 (2026-12-31).
-- The auction_events half read 15 sold euro and sterling BaT lots as dollars: 8 rows without a code, 7 stamped USD by mistake.
--   * Both halves ask event_sale_currency() (20261231095400) and convert with fx_usd_rate() at the sale day.
--   * The answer already carries the rate, its day and its source (fx_rate, fx_rate_date, fx_source) and the native amount.
--   * The rate is the sale day's (UTC), else the nearest earlier day's, at most seven days back (weekends, holidays); never a later one.
--   * An event with no such rate, no sale day for a foreign sale, or a currency stated nowhere: left out, never read as dollars.
--     An auction row whose currency nothing states stays "as reported", as before.
--   * An event whose price_basis is the asked basis and whose basis column is empty is read from final_price.
--   * A price marked suspect is left out unless the lot's own page states that amount (Bonhams hammer and premium twins mark each other); vehicle_event_comp_excluded() does not look at that mark.
--   * One comp per sale, in both halves: rows filed as duplicates, or with one lot address, are one sale.
-- Only this overload changes. No row changes. A view that later replaces the vehicle_events half takes over its filters and these
-- rules with it: then the half here goes, so that the rule is kept in one place.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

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
    SELECT ae.vehicle_id, ae.id AS rid, (CASE p_basis WHEN 'hammer' THEN ae.hammer_price WHEN 'gross_incl_premium' THEN ae.gross_price WHEN 'net_to_owner' THEN ae.net_to_owner END) AS price,
      ae.source_url, ae.source, ae.auction_end_date,
      public.event_sale_currency(ae.currency_code, NULL, ae.source, ae.source_url) AS currency_code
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
      v.drivetrain AS v_drive, v.body_style AS v_body, ae.rid, NULL::uuid AS dup_of
    FROM auction_sales ae JOIN public.vehicles v ON v.id = ae.vehicle_id
    WHERE lower(v.make) = lower(p_make)
      AND (p_model IS NULL OR lower(v.model) = lower(p_model) OR lower(v.model) LIKE '%' || lower(p_model) || '%' OR lower(p_model) LIKE '%' || lower(v.model) || '%'
           OR (length(public.model_spelling_key(p_model)) >= 2 AND length(public.model_spelling_key(v.model)) >= 2 AND (public.model_spelling_key(v.model) LIKE '%' || public.model_spelling_key(p_model) || '%' OR public.model_spelling_key(p_model) LIKE '%' || public.model_spelling_key(v.model) || '%')))
      AND (p_year IS NULL OR v.year BETWEEN p_year - LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50) AND p_year + LEAST(GREATEST(COALESCE(p_year_range, 5), 0), 50))
  ),
  vehicle_sales AS MATERIALIZED (
    SELECT ve.vehicle_id, ve.id AS event_id, ve.duplicate_of_event_id AS dup_of, amt.price,
      ve.source_url, ve.source_suspect, ve.source_platform, ve.sold_at, ve.ended_at,
      public.event_sale_currency(ve.currency_code, ve.metadata, ve.source_platform, ve.source_url) AS currency_code
    FROM comp_ids ci JOIN public.vehicle_events ve ON ve.vehicle_id = ci.id
      -- the amount on the asked basis; an event that says its final_price is on that basis has it there
      CROSS JOIN LATERAL (SELECT coalesce(CASE p_basis WHEN 'hammer' THEN ve.hammer_price WHEN 'gross_incl_premium' THEN ve.gross_price WHEN 'net_to_owner' THEN ve.net_to_owner END,
                                          CASE WHEN ve.price_basis = p_basis THEN ve.final_price END) AS price) amt
    WHERE ve.event_status = 'sold'
      AND ve.price_verification IS DISTINCT FROM 'unverified' AND ve.price_verification IS DISTINCT FROM 'contradicted'
      AND amt.price > 0
      -- A price marked suspect (an estimate stored as the price, or a price the page contradicts) counts only when the lot's own page states that amount.
      AND (NOT ('final_price' = ANY (coalesce(ve.source_suspect, '{}'::text[])))
           OR EXISTS (SELECT 1 FROM public.price_basis_observation o
                       WHERE o.event_id = ve.id AND o.superseded_at IS NULL AND o.kind = 'observed_page'
                         AND ve.final_price IN (o.observed_hammer, o.observed_gross)))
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
      ve.currency_code AS cur, (COALESCE(ve.sold_at, ve.ended_at) AT TIME ZONE 'UTC')::date AS fx_on,
      v.engine_type AS v_engine, v.transmission AS v_trans,
      v.drivetrain AS v_drive, v.body_style AS v_body, ve.event_id AS rid, ve.dup_of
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
  -- One comp per sale. Two rows of one car are one sale when one is filed as the other's duplicate, or when both carry the same lot address
  -- and lie at most 30 days apart. The kept row is not a filed duplicate, states its currency, and is the latest.
  ranked AS MATERIALIZED (
    SELECT r.*,
      CASE WHEN count(*) OVER (PARTITION BY r.id) > 1 THEN public.sale_read_sale_key(r.source_url) END AS sale_key,
      row_number() OVER (PARTITION BY r.id ORDER BY (r.dup_of IS NOT NULL), (r.cur IS NULL), r.auction_end_date DESC NULLS LAST, r.rid) AS rk
    FROM raw_cands r
  ),
  one_sale AS (
    SELECT k.* FROM ranked k
    WHERE NOT EXISTS (
      SELECT 1 FROM ranked b
      WHERE b.id = k.id AND b.rk < k.rk
        AND (b.rid = k.dup_of
             OR (b.sale_key = k.sale_key AND coalesce(abs(extract(epoch FROM b.auction_end_date - k.auction_end_date)) <= 30 * 86400, true)))
    )
  ),
  -- native amount x sale-date USD rate (fx_usd_rate). NULL currency: an auction row is read as reported, a vehicle event is left out below.
  conv_cands AS (
    SELECT r.*, r.price AS price_native, fx.rate AS fx_rate, fx.rate_date AS fx_rate_date,
      CASE WHEN r.cur IS NULL THEN 'unconverted: currency_code unknown, amount read as reported' ELSE fx.source END AS fx_source,
      CASE WHEN r.cur IS NULL THEN r.price::numeric ELSE round(r.price * fx.rate, 2) END AS price_usd
    FROM one_sale r
    LEFT JOIN LATERAL (SELECT f.rate, f.rate_date, f.source FROM public.fx_usd_rate(r.cur, r.fx_on) f) fx ON r.cur IS NOT NULL
  ),
  all_cands AS (
    SELECT * FROM conv_cands c
    WHERE (c.fx_rate IS NOT NULL OR (c.cur IS NULL AND c.src_type = 'auction_event'))   -- no rate, or an event with no currency: excluded, never read as USD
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
