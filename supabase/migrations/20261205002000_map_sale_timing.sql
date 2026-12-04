-- Compare outcomes of the same public listing episodes shown on the geographic map.
-- Posting weekday/month is UTC. Only same-episode evidence contributes to outcomes.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '8s';

DO $guard$ BEGIN
  IF to_regprocedure('public.map_listing_members(text,text,text,text,text,text,integer,integer,timestamptz,timestamptz)') IS NULL
     OR to_regprocedure('public.map_listing_coverage_ready(text,integer,integer)') IS NULL OR to_regprocedure('public.map_listing_url_key(text)') IS NULL THEN
    RAISE EXCEPTION 'Deploy the shared map listing cohort before sale timing';
  END IF;
END $guard$;

CREATE FUNCTION public.map_sale_timing(
  p_query jsonb DEFAULT '{}'::jsonb, p_grain text DEFAULT 'weekday', p_source text DEFAULT NULL,
  p_metric text DEFAULT 'listings', p_bucket integer DEFAULT NULL, p_offset integer DEFAULT 0,
  p_snapshot text DEFAULT NULL, p_clock text DEFAULT 'posted'
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog SET plan_cache_mode = force_custom_plan SET timezone = 'UTC' SET statement_timeout = '5s'
AS $function$
DECLARE
  result jsonb;
  area_state text := nullif(p_query->>'p_state','');
  county text := nullif(p_query->>'p_county','');
  zip_code text := nullif(p_query->>'p_zip','');
  coarse_only boolean := coalesce((p_query->>'p_coarse_only')::boolean,false);
BEGIN
  IF jsonb_typeof(p_query) IS DISTINCT FROM 'object' OR length(p_query::text)>2048
     OR EXISTS (SELECT FROM jsonb_object_keys(p_query) k WHERE k NOT IN (
       'p_state','p_county','p_zip','p_city','p_make','p_body','p_year_min','p_year_max',
       'p_posted_from','p_posted_before','p_coarse_only'))
     OR p_grain IS NULL OR p_grain NOT IN ('weekday','month')
     OR p_clock IS NULL OR p_clock NOT IN ('posted','result')
     OR p_metric IS NULL OR p_metric NOT IN ('listings','sold_share','hammer','days')
     OR p_bucket<0 OR p_bucket>(CASE WHEN p_grain='weekday' THEN 7 ELSE 12 END)
     OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 2000 OR length(p_source)>100
     OR (p_offset>0 AND (p_snapshot IS NULL OR p_bucket IS NULL)) THEN
    RAISE EXCEPTION 'Invalid map timing filters' USING ERRCODE='22023';
  END IF;

  IF NOT public.map_listing_coverage_ready(p_query->>'p_make',(p_query->>'p_year_min')::int,(p_query->>'p_year_max')::int) THEN
    RETURN jsonb_build_object('status','indexing');
  END IF;

  WITH members AS MATERIALIZED (
    SELECT m.id,coalesce(nullif(m.source,''),'Source unrecorded') AS source,m.listing_url,m.posted_at,v.year,v.make,v.model
    FROM public.map_listing_members(area_state,county,zip_code,p_query->>'p_city',
      p_query->>'p_make',p_query->>'p_body',(p_query->>'p_year_min')::int,(p_query->>'p_year_max')::int,
      (p_query->>'p_posted_from')::timestamptz,(p_query->>'p_posted_before')::timestamptz) m
    JOIN public.vehicles v ON v.id=m.id
    WHERE v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND coalesce(v.status,'') NOT IN ('deleted','merged','rejected','duplicate') AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND (NOT coarse_only OR CASE WHEN zip_code IS NOT NULL OR p_query->>'p_city' IS NOT NULL THEN false
                                  WHEN county IS NOT NULL THEN m.zip IS NULL
                                  WHEN area_state IS NOT NULL THEN m.county_fips IS NULL ELSE m.state IS NULL END)
    LIMIT 2001
  ), size AS (SELECT count(*) AS n FROM members),
  scoped AS MATERIALIZED (
    SELECT m.* FROM members m WHERE (SELECT n FROM size)<=2000 AND (p_source IS NULL OR m.source=p_source)
  ), witnesses AS (
    -- Canonical BaT lot reader outcome rule. A blank/no_sale extraction is unresolved.
    SELECT m.id,a.id AS event_id,
      CASE WHEN a.outcome='sold' AND a.winning_bid>0 AND a.winning_bid<'Infinity'::numeric THEN 'sold'
           WHEN a.outcome='reserve_not_met' THEN 'unsold' WHEN a.outcome='cancelled' THEN 'withdrawn' END AS outcome,
      CASE WHEN a.outcome IN ('sold','reserve_not_met') THEN a.auction_end_date::date END AS result_day,
      CASE WHEN a.outcome='sold' AND a.currency_code='USD' AND a.price_basis_conflict IS NOT TRUE
                AND a.hammer_price>0 AND a.hammer_price<'Infinity'::numeric THEN a.hammer_price END AS hammer
    FROM scoped m JOIN public.auction_events_canonical a ON a.vehicle_id=m.id
      AND public.map_listing_url_key(a.source_url)=public.map_listing_url_key(m.listing_url)
    WHERE a.source IN ('bat','bringatrailer') AND a.auction_end_date<=statement_timestamp()
      AND NOT public.record_is_quarantined('auction_events',a.id)
    UNION ALL
    SELECT m.id,e.id,proof.outcome,
      CASE WHEN proof.outcome='sold' AND e.sold_at<=statement_timestamp()
             AND NOT ('sold_at'=ANY(coalesce(e.source_suspect,'{}'::text[])))
             AND clocks.sold_precision IN ('day','date','timestamp','exact') THEN e.sold_at::date
           WHEN proof.outcome='unsold' AND e.ended_at<=statement_timestamp()
             AND NOT ('sold_at'=ANY(coalesce(e.source_suspect,'{}'::text[])))
             AND clocks.end_precision IN ('day','date','timestamp','exact') THEN e.ended_at::date END,
      CASE WHEN proof.outcome='sold' AND e.price_verification='verified' AND e.currency_code='USD'
             AND NOT ('final_price'=ANY(coalesce(e.source_suspect,'{}'::text[])))
             AND e.price_basis_conflict IS NOT TRUE AND e.hammer_price>0 AND e.hammer_price<'Infinity'::numeric
           THEN e.hammer_price END
    FROM scoped m JOIN public.vehicle_events e ON e.vehicle_id=m.id
      AND public.map_listing_url_key(e.source_url)=public.map_listing_url_key(m.listing_url)
    CROSS JOIN LATERAL (SELECT CASE
      WHEN e.sale_outcome='withdrawn' THEN 'withdrawn'
      WHEN e.sale_outcome IN ('bid_to','no_sale') AND e.sale_outcome_source_url=e.source_url THEN 'unsold'
      WHEN e.event_status='unsold' AND coalesce(e.sale_outcome,'unknown')='unknown'
        AND e.price_kind='high_bid_unsold' AND e.price_verification='verified'
        AND e.metadata#>>'{no_sale_corrections,-1,house_citation}' ~* 'https?://' THEN 'unsold'
      WHEN e.sale_outcome='sold' AND e.sale_outcome_source_url=e.source_url THEN 'sold'
      WHEN e.event_status='sold' AND (e.sale_outcome='sold' OR e.sale_outcome IS NULL)
        AND e.price_verification='verified' AND NOT ('final_price'=ANY(coalesce(e.source_suspect,'{}'::text[])))
        AND e.final_price>0 AND e.final_price<'Infinity'::numeric THEN 'sold' END AS outcome) proof
    -- A superseded date carries its own precision. A corrected clock with no precision stays unknown.
    CROSS JOIN LATERAL (SELECT
      CASE WHEN e.metadata ?| ARRAY['sold_at_precision','sold_at_method'] THEN e.metadata->>'sold_at_precision'
           ELSE e.sold_at_precision END AS sold_precision,
      CASE WHEN e.metadata ?| ARRAY['ended_at_precision','ended_at_method'] THEN e.metadata->>'ended_at_precision'
           ELSE 'day' END AS end_precision) clocks
    WHERE e.duplicate_of_event_id IS NULL AND e.identity_check IS DISTINCT FROM 'mismatch'
      AND NOT (coalesce(e.source_suspect,'{}'::text[]) && ARRAY['vehicle_id','source_url'])
      AND coalesce(e.sale_truth_role,'') NOT IN ('duplicate','ask')
      AND NOT public.vehicle_event_comp_excluded(e.id,e.source_suspect)
      AND NOT public.vehicle_event_low_trust(e.id)
  ), agreed AS (
    SELECT id,
      CASE WHEN count(DISTINCT outcome)=1 THEN min(outcome) END AS outcome,
      CASE WHEN count(DISTINCT result_day) FILTER (WHERE outcome IN ('sold','unsold'))=1
           THEN min(result_day) FILTER (WHERE outcome IN ('sold','unsold')) END AS result_day,
      CASE WHEN count(DISTINCT hammer) FILTER (WHERE outcome='sold')=1
           THEN min(hammer) FILTER (WHERE outcome='sold') END AS hammer,
      array_agg(event_id ORDER BY event_id) FILTER (WHERE outcome IS NOT NULL) AS event_ids
    FROM witnesses GROUP BY id
  ), facts AS MATERIALIZED (
    SELECT m.id,m.source,m.listing_url,m.posted_at,concat_ws(' ',m.year,m.make,m.model) AS title,
      coalesce(CASE WHEN p_grain='weekday' THEN extract(isodow FROM t.group_day)
                    ELSE extract(month FROM t.group_day) END,0)::int AS bucket,
      t.group_day,a.outcome,a.event_ids,
      CASE WHEN a.outcome='sold' THEN a.hammer END AS hammer_usd,
      CASE WHEN a.outcome='sold' AND a.result_day>=m.posted_at::date THEN a.result_day-m.posted_at::date END AS days_to_sale
    FROM scoped m LEFT JOIN agreed a USING (id)
    CROSS JOIN LATERAL (SELECT CASE WHEN p_clock='posted' THEN m.posted_at::date
      WHEN a.outcome IN ('sold','unsold') THEN a.result_day END AS group_day) t
  ), summary AS (
    SELECT bucket,count(*) AS listings,count(*) FILTER (WHERE outcome='sold') AS sold,
      count(*) FILTER (WHERE outcome IN ('sold','unsold')) AS known,
      round(100.0*count(*) FILTER (WHERE outcome='sold')/
        nullif(count(*) FILTER (WHERE outcome IN ('sold','unsold')),0),1) AS sold_share,
      count(hammer_usd) AS priced,percentile_cont(.5) WITHIN GROUP (ORDER BY hammer_usd) AS hammer,
      count(days_to_sale) AS timed,percentile_cont(.5) WITHIN GROUP (ORDER BY days_to_sale) AS days
    FROM facts GROUP BY bucket
  ), evidence AS (
    SELECT id,title,source,listing_url,posted_at,group_day,outcome,hammer_usd,days_to_sale,event_ids
    FROM facts WHERE bucket=p_bucket AND CASE p_metric WHEN 'sold_share' THEN outcome IN ('sold','unsold')
      WHEN 'hammer' THEN hammer_usd IS NOT NULL WHEN 'days' THEN days_to_sale IS NOT NULL ELSE true END
    ORDER BY posted_at DESC NULLS LAST,id LIMIT 21 OFFSET p_offset
  ), page AS (SELECT * FROM evidence ORDER BY posted_at DESC NULLS LAST,id LIMIT 20),
  stamp AS (SELECT md5(coalesce(string_agg(md5(to_jsonb(f)::text),'' ORDER BY id),'')) AS key FROM facts f)
  SELECT CASE WHEN (SELECT n FROM size)>2000 THEN jsonb_build_object('status','narrow_search')
    WHEN p_snapshot IS NOT NULL AND p_snapshot<>(SELECT key FROM stamp) THEN jsonb_build_object('status','changed')
    ELSE jsonb_build_object('status','ready','as_of',statement_timestamp(),'snapshot',(SELECT key FROM stamp),'total',(SELECT count(*) FROM facts),
      'sources',coalesce((SELECT jsonb_agg(source ORDER BY source) FROM (SELECT DISTINCT source FROM members WHERE source IS NOT NULL) s),'[]'),
      'buckets',coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY bucket) FROM summary s),'[]'),
      'records',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY posted_at DESC NULLS LAST,id) FROM page p),'[]'),
      'next_offset',CASE WHEN (SELECT count(*) FROM evidence)>20 THEN p_offset+20 END) END INTO result;
  RETURN result;
END $function$;
REVOKE ALL ON FUNCTION public.map_sale_timing(jsonb,text,text,text,integer,integer,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.map_sale_timing(jsonb,text,text,text,integer,integer,text,text) TO anon,authenticated,service_role;
COMMENT ON FUNCTION public.map_sale_timing(jsonb,text,text,text,integer,integer,text,text) IS
 'Posting or reported result weekday/month of the selected public map listings (UTC). Explicit same-listing known outcomes, USD hammer and elapsed UTC days with per-metric denominators and source drill. Over 2000 members requires narrowing.';
NOTIFY pgrst,'reload schema';
COMMIT;
