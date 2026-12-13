-- A newer sale can supply the venue override while the family fold still
-- carries the earlier sale's date and USD. Keep every row and all its terms.
-- The undated outcomes view cannot identify that earlier day and is unchanged.
SET lock_timeout = '2s';
SET statement_timeout = '10s';

-- Same base definition fingerprint as the 20261210203300 market rebuild.
DO $guard$
BEGIN
  IF md5(pg_get_viewdef('public.v_family_sales_by_venue'::regclass))
     NOT IN ('881ff9631b5f9f267dd3ee96f57037d5', '489d563250e9c902cda40c327d5a6cf4') THEN
    RAISE EXCEPTION 'v_family_sales_by_venue changed; review its sale attribution before replacing';
  END IF;
END
$guard$;

-- Keep the global pace aggregation parallel-capable. The guarded call below
-- reads only one vehicle's indexed episodes, with the caller's permissions.
CREATE OR REPLACE FUNCTION public.family_sale_has_distinct_resale(
  p_vehicle_id uuid, p_day date, p_usd bigint, p_source text,
  p_event_id uuid, p_platform text, p_venue text, p_sold_at timestamptz
) RETURNS boolean
LANGUAGE sql STABLE STRICT PARALLEL SAFE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $fn$
  SELECT count(*) = 2
     AND count(*) FILTER (
           WHERE e.id = p_event_id AND e.sold_at = p_sold_at
             AND e.source_platform = p_platform
             AND public.market_venue_label(e.source_platform) = p_venue
             AND e.final_price > 0 AND e.final_price <> p_usd) = 1
     AND count(*) FILTER (
           WHERE e.id <> p_event_id AND (e.sold_at AT TIME ZONE 'UTC')::date = p_day AND e.final_price = p_usd
             AND public.market_venue_label(e.source_platform) = p_source) = 1
     AND bool_and(e.currency_code IS NOT DISTINCT FROM 'USD'
             AND (e.sale_outcome IS NULL OR e.sale_outcome = 'sold')
             AND e.sale_truth_role IS DISTINCT FROM 'duplicate'
             AND e.identity_check IS DISTINCT FROM 'mismatch'
             AND coalesce(cardinality(e.source_suspect), 0) = 0)
     AND count(DISTINCT nullif(rtrim(split_part(split_part(btrim(e.source_url), '?', 1), '#', 1), '/'), '')) = 2
  FROM public.vehicle_events e
  WHERE e.vehicle_id = p_vehicle_id
    AND e.event_status = 'sold'
    AND e.duplicate_of_event_id IS NULL
    AND (e.sold_at AT TIME ZONE 'UTC')::date IN (p_day, (p_sold_at AT TIME ZONE 'UTC')::date)
$fn$;

REVOKE ALL ON FUNCTION public.family_sale_has_distinct_resale(uuid,date,bigint,text,uuid,text,text,timestamptz)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.family_sale_has_distinct_resale(uuid,date,bigint,text,uuid,text,text,timestamptz)
  TO service_role;

CREATE OR REPLACE VIEW public.v_family_sales_by_venue AS
SELECT s.vehicle_id, s.brand, s.family_key, s.model, s.year,
       coalesce(sv.venue, s.source) AS source, s.usd, s.sale_date
FROM public.mv_family_sales s
LEFT JOIN public.vehicle_sale_venue sv
  ON sv.vehicle_id = s.vehicle_id
 -- Allow a day of clock skew. Suppress only an independently contradicted
 -- overlay. Missing evidence, including null function inputs, keeps it.
 AND CASE WHEN sv.venue <> s.source AND sv.vehicle_venue = s.source
               AND sv.event_id IS NOT NULL AND s.usd > 0
               AND (sv.sold_at AT TIME ZONE 'UTC')::date > s.sale_date + 1
     THEN public.family_sale_has_distinct_resale(
            s.vehicle_id, s.sale_date, s.usd, s.source,
            sv.event_id, sv.platform, sv.venue, sv.sold_at) IS NOT TRUE
     ELSE true
 END;
