-- Reuse the public cohort probe and read the cohort's events once. No new
-- API, grants, index, state or scheduled work. CREATE OR REPLACE keeps ACLs.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF md5(pg_get_functiondef('public.get_make_model_terminal(text,text,integer,text)'::regprocedure))
       NOT IN ('c7f7d1756de1eca5e299453e3a492c34', '4ca795a5b2949cab7210544e9cb94265') THEN
    RAISE EXCEPTION 'get_make_model_terminal changed since 20261025235000, review before replacing';
  END IF;
  IF md5(pg_get_functiondef('public.cohort_members(uuid)'::regprocedure)) <> 'a2550afffab3f758943cbea0c188235f'
     OR md5(pg_get_functiondef('public.cohort_scope_rule(uuid)'::regprocedure)) <> '3aabd9d3ca7fceea516938d50f70b700'
     OR md5(pg_get_functiondef('public.cohort_members_public(uuid)'::regprocedure)) <> '8fbcb1facb2edeba023faca464cb2a70' THEN
    RAISE EXCEPTION 'cohort membership or public visibility changed, recheck parity';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.get_make_model_terminal(p_make text, p_model text, p_year integer DEFAULT NULL::integer, p_grain text DEFAULT 'year'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_subject uuid; v_ids uuid[]; v_count int; v_canon_model text;
  v_price jsonb; v_flow jsonb; v_sentiment jsonb; v_production jsonb;
  v_survival jsonb; v_comps jsonb; v_dealers jsonb; v_cited jsonb; v_points jsonb;
BEGIN
  -- Alias resolution can change the model, never the make or year. Skip
  -- the alias scan if the make and year cannot resolve to a subject.
  IF p_grain <> 'year' OR EXISTS (
    SELECT FROM public.make_model_profiles
    WHERE lower(canonical_make) = lower(p_make) AND year = p_year AND grain = 'year'
  ) THEN
    SELECT cm.canonical_model INTO v_canon_model FROM public.canonical_models cm
    WHERE lower(cm.make) = lower(p_make)
      AND (lower(cm.canonical_model) = lower(p_model) OR lower(p_model) = ANY (SELECT lower(a) FROM unnest(cm.aliases) a))
    LIMIT 1;
    v_canon_model := COALESCE(v_canon_model, p_model);

    SELECT subject_id INTO v_subject FROM public.make_model_profiles
     WHERE lower(canonical_make) = lower(p_make) AND lower(canonical_model) = lower(v_canon_model)
       AND grain = p_grain AND (p_grain <> 'year' OR year = p_year) LIMIT 1;
  END IF;
  IF v_subject IS NULL THEN
    RETURN jsonb_build_object('resolved', false,
      'note', 'No make_model subject registered yet — call register_make_model_subject(). Absence is an intake gap, not a market verdict.');
  END IF;

  -- The existing public resolver applies the same word/alias and year rule
  -- with public, undeleted, non-part visibility inside the covering probe.
  SELECT array_agg(cm.vehicle_id) INTO v_ids
  FROM public.cohort_members_public(v_subject) cm;
  v_count := COALESCE(array_length(v_ids, 1), 0);

  -- One cohort event read. Sellers count all their events and take a median
  -- over sold events. Only the four sale blocks use the verified USD filter.
  WITH events AS MATERIALIZED (
    SELECT ve.vehicle_id, ve.seller_identifier, ve.event_status, ve.final_price,
           ve.price_verification, ve.sale_truth_role, ve.currency_code, ve.fx_to_usd,
           ve.sold_at, ve.ended_at, ve.created_at, ve.source_platform, ve.source_url
    FROM public.vehicle_events ve WHERE ve.vehicle_id = ANY (v_ids)
  ), sales AS MATERIALIZED (
    SELECT ve.vehicle_id, ve.source_platform, ve.source_url, ve.created_at,
           COALESCE(ve.sold_at, ve.ended_at) AS sold_date,
           CASE WHEN coalesce(upper(ve.currency_code), 'USD') = 'USD' THEN ve.final_price
                ELSE round(ve.final_price * ve.fx_to_usd) END AS price
    FROM events ve
    WHERE ve.final_price IS NOT NULL AND ve.final_price > 0
      AND ve.price_verification IS DISTINCT FROM 'unverified' AND ve.price_verification IS DISTINCT FROM 'contradicted'
      AND ve.sale_truth_role IS DISTINCT FROM 'duplicate' AND ve.event_status = 'sold'
      AND (coalesce(upper(ve.currency_code), 'USD') = 'USD' OR ve.fx_to_usd IS NOT NULL)
  ), details AS MATERIALIZED (
    SELECT s.*, v.mileage, v.year, v.make, v.model, v.trim, v.primary_image_url
    FROM sales s JOIN public.vehicles v ON v.id = s.vehicle_id
    WHERE v.is_public AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  )
  SELECT
    (SELECT jsonb_build_object('populated', count(*) > 0, 'source', 'vehicle_events.final_price (sold, USD via fx_to_usd)',
           'method', 'cohort_aggregate', 'n', count(*),
           'median', percentile_cont(0.5) WITHIN GROUP (ORDER BY price),
           'p25', percentile_cont(0.25) WITHIN GROUP (ORDER BY price),
           'p75', percentile_cont(0.75) WITHIN GROUP (ORDER BY price),
           'min', min(price), 'max', max(price), 'currency', 'USD', 'observed_at', now())
     FROM sales),
    (SELECT jsonb_build_object('populated', count(*) > 0, 'source', 'vehicle_events', 'method', 'quarterly_flow',
           'series', COALESCE(jsonb_agg(jsonb_build_object('quarter', q, 'sales', n, 'median_price', med) ORDER BY q), '[]'::jsonb))
     FROM (
       SELECT date_trunc('quarter', sold_date) AS q, count(*) AS n,
              percentile_cont(0.5) WITHIN GROUP (ORDER BY price) AS med
       FROM sales WHERE sold_date IS NOT NULL GROUP BY 1
     ) quarters),
    -- Price points include undated sales, with the original created_at fallback.
    (SELECT jsonb_build_object('populated', count(*) > 0, 'source', 'vehicle_events.final_price (uncapped per-sale)',
           'n', count(*), 'n_dated', count(sold_date),
           'points', COALESCE(jsonb_agg(jsonb_build_object('vehicle_id', vehicle_id, 'price', price,
             'date', COALESCE(sold_date, created_at)::date, 'date_exact', sold_date IS NOT NULL,
             'source', source_platform, 'miles', mileage, 'url', source_url) ORDER BY price), '[]'::jsonb))
     FROM details),
    -- Comps remain uncapped and require a sale or end clock.
    (SELECT jsonb_build_object('populated', count(*) > 0, 'source', 'vehicle_events (cohort sold)', 'n', count(*),
           'rows', COALESCE(jsonb_agg(jsonb_build_object('vehicle_id', vehicle_id, 'year', year, 'make', make,
             'model', model, 'trim', trim, 'sale_price', price, 'miles', mileage, 'platform', source_platform,
             'sold_date', sold_date, 'listing_url', source_url, 'image_url', primary_image_url)
             ORDER BY price DESC NULLS LAST), '[]'::jsonb))
     FROM details WHERE sold_date IS NOT NULL),
    (SELECT jsonb_build_object('populated', count(*) > 0, 'source', 'vehicle_events.seller_identifier', 'method', 'top_sellers_in_cohort',
           'top', COALESCE(jsonb_agg(jsonb_build_object('seller', seller_identifier, 'events', n, 'median_price', med) ORDER BY n DESC), '[]'::jsonb))
     FROM (
       SELECT ve.seller_identifier, count(*) AS n,
              percentile_cont(0.5) WITHIN GROUP (ORDER BY CASE WHEN coalesce(upper(ve.currency_code), 'USD') = 'USD'
                THEN ve.final_price ELSE round(ve.final_price * ve.fx_to_usd) END) FILTER (WHERE ve.event_status = 'sold') AS med
       FROM events ve WHERE ve.seller_identifier IS NOT NULL AND ve.seller_identifier <> ''
       GROUP BY ve.seller_identifier ORDER BY count(*) DESC LIMIT 10
     ) dealers)
  INTO v_price, v_flow, v_points, v_comps, v_dealers;

  SELECT jsonb_build_object('populated', count(cd.sentiment_score) > 0, 'source', 'comment_discoveries',
           'method', 'cohort_avg', 'avg_sentiment_score', avg(cd.sentiment_score), 'n', count(cd.sentiment_score), 'observed_at', now())
    INTO v_sentiment FROM public.comment_discoveries cd WHERE cd.vehicle_id = ANY (v_ids);

  SELECT jsonb_build_object(
           'populated', count(*) FILTER (WHERE cited) > 0,
           'source', 'vehicle_production_data',
           'total_produced', max(total_produced) FILTER (WHERE cited),
           'min_produced', min(total_produced) FILTER (WHERE cited),
           'max_produced', max(total_produced) FILTER (WHERE cited),
           'rarity_level', (array_agg(rarity_level ORDER BY total_produced DESC) FILTER (WHERE cited))[1],
           'verified', bool_or(cited),
           'source_url', (array_agg(source_url ORDER BY total_produced DESC) FILTER (WHERE cited))[1],
           'n_cited', count(*) FILTER (WHERE cited),
           'has_uncited_claims', COALESCE(bool_or(NOT cited), false))
    INTO v_production FROM (
      SELECT vp.total_produced, vp.rarity_level, vp.source_url,
             (vp.source_url IS NOT NULL AND COALESCE(vp.quarantined, false) = false) AS cited
      FROM public.vehicle_production_data vp
      WHERE lower(vp.make) = lower(p_make)
        AND (lower(vp.model) = lower(v_canon_model) OR lower(vp.model) = lower(p_model))
        AND vp.year = p_year
    ) q;

  SELECT jsonb_build_object('populated', sre.survival_rate IS NOT NULL, 'source', 'survival_rate_estimates',
           'survival_rate', sre.survival_rate, 'estimated_surviving', sre.estimated_surviving,
           'confidence', sre.confidence_score, 'floor_known_members', v_count,
           'note', 'survival_rate_estimates is sparse; member count is a lower-bound floor, not the estimate.')
    INTO v_survival FROM public.survival_rate_estimates sre
  WHERE lower(sre.make) = lower(p_make) AND lower(sre.model) = lower(p_model)
    AND COALESCE(p_year, sre.year_start) BETWEEN sre.year_start AND sre.year_end LIMIT 1;

  -- projection_event has no read policy: only the service role (and direct database sessions) ever saw these
  -- rows. Running as definer must not widen that, so cited fields stay empty for everyone else.
  IF coalesce(auth.role(), 'service_role') = 'service_role' THEN
    SELECT jsonb_agg(public.project_attribute(v_subject, attr) ORDER BY attr) INTO v_cited FROM (
      SELECT DISTINCT request_envelope->>'attribute' AS attr FROM public.projection_event
      WHERE request_envelope->>'subject_id' = v_subject::text AND request_envelope->>'subject_kind' = 'make_model' AND retracted_at IS NULL) a;
  END IF;

  RETURN jsonb_build_object('resolved', true, 'subject_id', v_subject,
    'cohort', jsonb_build_object('make', p_make, 'model', COALESCE(v_canon_model, p_model), 'year', p_year, 'grain', p_grain),
    'cohort_count', jsonb_build_object('populated', v_count > 0, 'value', v_count, 'source', 'cohort_members'),
    'price_distribution', COALESCE(v_price, jsonb_build_object('populated', false)),
    'price_points', COALESCE(v_points, jsonb_build_object('populated', false)),
    'market_flow', COALESCE(v_flow, jsonb_build_object('populated', false)),
    'sentiment', COALESCE(v_sentiment, jsonb_build_object('populated', false)),
    'dealer_flow', COALESCE(v_dealers, jsonb_build_object('populated', false)),
    'production', COALESCE(v_production, jsonb_build_object('populated', false)),
    'survival', COALESCE(v_survival, jsonb_build_object('populated', false, 'floor_known_members', v_count)),
    'comps', COALESCE(v_comps, jsonb_build_object('populated', false)),
    'cited_fields', COALESCE(v_cited, '[]'::jsonb),
    'note', 'Cohort terminal: live aggregates ASSEMBLED from substrate + curated fields PROJECTED. populated=false is an intake gap.');
END;
$function$;
COMMIT;
