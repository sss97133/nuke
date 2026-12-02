-- Keep recorded set price claims in explicit units. Unknown currency is never USD.
-- Existing membership/visibility/listing-deduplication rules are preserved. This
-- reader does not establish at-sale configuration, source-qualified price or profit.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '5s';

DO $guard$
BEGIN
  IF md5(pg_get_functiondef('public.data_set_comps_one(uuid,uuid,public.price_basis_t)'::regprocedure))
       <> '27780eec4bcf61c5d62a9508025f2391' THEN
    RAISE EXCEPTION 'data_set_comps_one changed; review the live definition before replacing it';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.data_set_comps_one(p_set_id uuid, p_exclude_vehicle uuid, p_basis public.price_basis_t)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
SET plan_cache_mode TO 'force_custom_plan'
AS $function$
BEGIN
  IF p_basis IS NULL OR p_basis = 'unknown' THEN
    RAISE EXCEPTION 'data_set_comps: price basis required (hammer | gross_incl_premium | net_to_owner; bases are never mixed)';
  END IF;
  RETURN (
WITH s AS (SELECT * FROM public.data_sets WHERE id = p_set_id),
  ex AS (SELECT upper(btrim(x.vin)) AS vin FROM public.vehicles x WHERE x.id = p_exclude_vehicle AND nullif(btrim(x.vin), '') IS NOT NULL),
  mv AS (
    SELECT DISTINCT m.vehicle_id FROM public.data_set_members m
      JOIN s ON s.id = m.set_id
      JOIN public.vehicles pv ON pv.id = m.vehicle_id AND pv.is_public IS TRUE AND pv.deleted_at IS NULL
     WHERE m.state = 'active' AND m.member_type = 'vehicle' AND s.set_kind <> 'comment_theme'
       AND m.vehicle_id IS DISTINCT FROM p_exclude_vehicle),
  ev_ids AS (
    SELECT ae.id FROM mv JOIN public.auction_events_canonical ae ON ae.vehicle_id = mv.vehicle_id
    UNION
    SELECT DISTINCT (m.basis_detail->>'auction_event_id')::uuid FROM public.data_set_members m JOIN s ON s.id = m.set_id
     WHERE s.set_kind = 'comment_theme' AND m.state = 'active' AND m.member_type = 'auction_comment'
       AND nullif(m.basis_detail->>'auction_event_id', '') IS NOT NULL AND m.vehicle_id IS DISTINCT FROM p_exclude_vehicle),
  ev AS (
    SELECT DISTINCT ON (coalesce(ae.canonical_listing_url, rtrim(ae.source_url, '/'), ae.id::text))
           ae.id, ae.vehicle_id, ae.source_url, ae.outcome, ae.auction_end_date, ae.currency_code, ae.high_bid,
           (CASE p_basis WHEN 'hammer' THEN ae.hammer_price WHEN 'gross_incl_premium' THEN ae.gross_price
                         WHEN 'net_to_owner' THEN ae.net_to_owner END) AS amt,
           ae.outcome = 'sold' AND NOT public.auction_event_typed_not_sold(ae.vehicle_id, ae.source_url)
             AND NOT (coalesce(ae.raw_data, '{}'::jsonb) ? 'duplicate_of') AS is_sold
      FROM ev_ids JOIN public.auction_events_canonical ae ON ae.id = ev_ids.id
      JOIN public.vehicles x ON x.id = ae.vehicle_id AND x.is_public IS TRUE AND x.deleted_at IS NULL
     WHERE ae.vehicle_id IS DISTINCT FROM p_exclude_vehicle
       AND NOT EXISTS (SELECT 1 FROM ex WHERE ex.vin = upper(btrim(x.vin)))
     ORDER BY coalesce(ae.canonical_listing_url, rtrim(ae.source_url, '/'), ae.id::text),
              (ae.outcome = 'sold') DESC, ae.auction_end_date DESC NULLS LAST, ae.id),
  priced AS MATERIALIZED (
    SELECT ev.*, fx.rate AS fx_rate, fx.rate_date AS fx_rate_date,
           extract(year FROM ev.auction_end_date AT TIME ZONE 'UTC')::int AS yr,
           CASE WHEN ev.amt IS NULL THEN 'amount_missing'
                WHEN ev.amt <= 0 OR ev.amt > '1.7976931348623157e308'::numeric
                  OR ev.amt IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric) THEN 'amount_invalid'
                WHEN nullif(btrim(ev.currency_code), '') IS NULL THEN 'currency_unknown'
                WHEN ev.currency_code !~ '^[A-Z]{3}$' THEN 'currency_invalid'
                WHEN ev.currency_code <> 'USD' AND ev.auction_end_date IS NULL THEN 'fx_date_unknown'
                WHEN ev.currency_code <> 'USD' AND (fx.rate IS NULL OR fx.rate <= 0
                  OR fx.rate > '1.7976931348623157e308'::numeric OR fx.rate_date IS NULL
                  OR fx.rate_date > (ev.auction_end_date AT TIME ZONE 'UTC')::date
                  OR fx.rate IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)) THEN 'fx_unavailable'
           END AS input_exclusion
      FROM ev LEFT JOIN LATERAL (
        SELECT f.rate, f.rate_date FROM public.fx_usd_rate(ev.currency_code,
          (ev.auction_end_date AT TIME ZONE 'UTC')::date) f LIMIT 1
      ) fx ON ev.currency_code ~ '^[A-Z]{3}$' AND ev.currency_code <> 'USD'
        AND ev.auction_end_date IS NOT NULL
     WHERE ev.is_sold),
  converted AS (
    SELECT priced.*, CASE WHEN input_exclusion IS NULL THEN
      CASE WHEN currency_code = 'USD' THEN amt ELSE round(amt * fx_rate, 2) END END AS converted_usd
    FROM priced),
  evaluated AS MATERIALIZED (
    -- percentile_cont uses double precision. Finite numeric inputs can still
    -- exceed that representation; reject them before any percentile cast.
    SELECT converted.*,
      CASE WHEN input_exclusion IS NOT NULL THEN input_exclusion
        WHEN converted_usd > '1.7976931348623157e308'::numeric THEN 'usd_out_of_range' END AS exclusion,
      CASE WHEN converted_usd <= '1.7976931348623157e308'::numeric THEN converted_usd END AS usd
    FROM converted),
  sold AS (SELECT * FROM evaluated WHERE exclusion IS NULL),
  evidence AS (
    SELECT * FROM evaluated ORDER BY exclusion IS NOT NULL, auction_end_date DESC NULLS LAST, id LIMIT 20)
  SELECT jsonb_build_object(
    'set_id', s.id, 'set_kind', s.set_kind, 'set_key', s.set_key, 'label', s.label,
    'member_vehicles', (SELECT count(*) FROM mv),
    'listings', (SELECT count(*) FROM ev),
    'price_basis', p_basis::text,
    'price_measurement', jsonb_build_object(
      'contract_version', 1, 'method_id', 'recorded_set_price_claims_usd_v2', 'unit', 'USD',
      'conversion', 'stored USD amount or dated FX rounded to USD cents',
      'basis', 'current stored selected-basis and currency claims; one retained canonical listing',
      'source_qualified', false, 'at_sale_configuration_qualified', false,
      'settlement_qualified', false, 'profit_supported', false,
      'retained_sold_listings', (SELECT count(*) FROM evaluated),
      'eligible_usd_price_claims', (SELECT count(*) FROM sold),
      'excluded_price_claims', (SELECT count(*) FROM evaluated WHERE exclusion IS NOT NULL),
      'exclusions', (SELECT coalesce(jsonb_object_agg(q.exclusion, q.n ORDER BY q.exclusion), '{}'::jsonb)
        FROM (SELECT exclusion, count(*) AS n FROM evaluated WHERE exclusion IS NOT NULL GROUP BY exclusion) q),
      'evidence_selection', 'eligible_first_then_newest_close',
      'evidence_limit', 20, 'evidence_returned', (SELECT count(*) FROM evidence),
      'evidence_eligible_returned', (SELECT count(*) FROM evidence WHERE exclusion IS NULL),
      'evidence_eligible_omitted', (SELECT count(*) FROM sold) - (SELECT count(*) FROM evidence WHERE exclusion IS NULL),
      'evidence_excluded_returned', (SELECT count(*) FROM evidence WHERE exclusion IS NOT NULL),
      'evidence_excluded_omitted', (SELECT count(*) FROM evaluated WHERE exclusion IS NOT NULL)
        - (SELECT count(*) FROM evidence WHERE exclusion IS NOT NULL),
      'evidence_omitted', greatest((SELECT count(*) FROM evaluated) - 20, 0)),
    'sold', (SELECT jsonb_build_object('n', count(*), 'median', percentile_cont(0.5) WITHIN GROUP (ORDER BY usd),
                                       'p25', percentile_cont(0.25) WITHIN GROUP (ORDER BY usd),
                                       'p75', percentile_cont(0.75) WITHIN GROUP (ORDER BY usd),
                                       'min', min(usd), 'max', max(usd),
                                       'n_currency_unknown', (SELECT count(*) FROM evaluated WHERE exclusion = 'currency_unknown')) FROM sold),
    'native_currency_claims', (SELECT coalesce(jsonb_agg(jsonb_build_object('currency_code', n.currency_code,
        'n', n.n, 'median', n.med) ORDER BY n.currency_code), '[]'::jsonb)
      FROM (SELECT currency_code, count(*) AS n, percentile_cont(0.5) WITHIN GROUP (ORDER BY amt) AS med
        FROM evaluated WHERE currency_code ~ '^[A-Z]{3}$' AND amt > 0 AND amt <= '1.7976931348623157e308'::numeric
          AND amt NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
        GROUP BY currency_code) n),
    'price_evidence', (SELECT coalesce(jsonb_agg(jsonb_build_object(
        'auction_event_id', id, 'vehicle_id', vehicle_id, 'source_url', source_url, 'event_at', auction_end_date,
        'price_basis', p_basis::text, 'currency_code', currency_code,
        'amount', CASE WHEN abs(amt) <= '1.7976931348623157e308'::numeric THEN amt END,
        'usd_amount', usd,
        'usd_eligible', exclusion IS NULL, 'exclusion', exclusion,
        'fx_rate', CASE WHEN exclusion IS NULL AND currency_code <> 'USD' THEN fx_rate END,
        'fx_rate_date', CASE WHEN exclusion IS NULL AND currency_code <> 'USD' THEN fx_rate_date END)
      ORDER BY exclusion IS NOT NULL, auction_end_date DESC NULLS LAST, id), '[]'::jsonb) FROM evidence),
    'sold_by_period', (SELECT coalesce(jsonb_agg(jsonb_build_object('period', p.period, 'n', p.n, 'median', p.med) ORDER BY p.period), '[]'::jsonb)
      FROM (SELECT CASE WHEN yr IS NULL THEN 'unknown' WHEN yr < 2015 THEN 'before_2015'
                        WHEN yr < 2020 THEN '2015_2019' ELSE yr::text END AS period,
        count(*) AS n, percentile_cont(0.5) WITHIN GROUP (ORDER BY usd) AS med FROM sold GROUP BY 1) p),
    'by_outcome', (SELECT coalesce(jsonb_agg(jsonb_build_object('outcome', o.outcome, 'n', o.n, 'median_high_bid_not_a_sale', o.hb) ORDER BY o.n DESC, o.outcome), '[]'::jsonb)
      FROM (SELECT e2.outcome, count(*) AS n,
        CASE WHEN e2.outcome <> 'sold' THEN percentile_cont(0.5) WITHIN GROUP (ORDER BY e2.high_bid)
          FILTER (WHERE e2.high_bid > 0 AND e2.high_bid <= '1.7976931348623157e308'::numeric
            AND e2.high_bid NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
            AND e2.currency_code IS NOT DISTINCT FROM 'USD') END AS hb
        FROM (SELECT coalesce(ev.outcome, 'unknown') AS outcome, ev.high_bid, ev.currency_code FROM ev) e2
        GROUP BY e2.outcome) o))
  FROM s);
END
$function$;

-- Restate the helper's existing private ACL so static readers see it too.
REVOKE ALL ON FUNCTION public.data_set_comps_one(uuid,uuid,public.price_basis_t) FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION public.data_set_comps_one(uuid,uuid,public.price_basis_t) IS
'Current recorded set price claims on one requested stored basis. USD statistics exclude missing/invalid amounts, unknown/invalid currencies and unavailable dated FX; native currency groups remain separate. Bounded keyed lot evidence and partitioned exclusions accompany all-price and UTC-period statistics. This establishes neither source-qualified price, at-sale configuration, settlement nor profit. Existing visibility, listing deduplication, own-VIN exclusion, ownership/ACL and caller budget are preserved.';

NOTIFY pgrst, 'reload schema';
COMMIT;
