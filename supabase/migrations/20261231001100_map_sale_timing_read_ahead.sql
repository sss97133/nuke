-- map_sale_timing: read each table once by its list of cars, and check only the rows that state an outcome.
--
-- WHY (prod, 2026-12-30, logged out). The first call for a place passes the function's own 5 s limit: 500 for Wyoming (808
--   listings), Delaware (1,764), Nevada Porsche, and Oklahoma Chevrolet (1,740, at 5.4 s). A repeat takes 0.3 to 1.1 s.
--   EXPLAIN (ANALYZE, BUFFERS): the row counts are right and every lookup has its index; the time is disk reads, one block at a
--   time inside nested loops, about 0.6 ms each. Hawaii, 1,451 listings, 8,700 blocks:
--     vehicles 1.36 s, vehicle_events 1.53 s, auction_events 0.79 s, vehicle_event_comp_excluded 1.18 s (it finds each event
--     again by its id), metadata 0.24 s, vehicle_event_low_trust 0.19 s.
-- WHAT.
--   1. The matching listings come from the catalog first. Past 2,000 the answer is narrow_search, before any other read.
--   2. vehicles, auction_events and vehicle_events are each read once for that list, as bitmap scans, which ask the disk for
--      blocks ahead (0.2 to 0.4 ms a block). The setting is the function's own and is put back on return.
--   3. Quarantine, exclusion and trust are asked only of a row that states an outcome. A row without one is ignored by every
--      count below it, so the answer cannot change; in Hawaii that is 272 of 1,536 events at most.
--   Louisiana Ford (1,761 listings), first read: 2.2 s. West Virginia: 2.6 s before the catalog was read once.
-- THE ANSWER is the same, except that narrow_search now counts matching listings before the live visibility check on vehicles
--   instead of after it. That check stays, on every call.
-- Reversal: supabase/rollbacks/20261231001100_map_sale_timing_read_ahead_down.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.map_sale_timing(p_query jsonb DEFAULT '{}'::jsonb, p_grain text DEFAULT 'weekday'::text, p_source text DEFAULT NULL::text, p_metric text DEFAULT 'listings'::text, p_bucket integer DEFAULT NULL::integer, p_offset integer DEFAULT 0, p_snapshot text DEFAULT NULL::text, p_clock text DEFAULT 'posted'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog'
 SET plan_cache_mode TO 'force_custom_plan'
 SET "TimeZone" TO 'UTC'
 SET statement_timeout TO '5s'
 SET enable_indexscan TO on
AS $function$
DECLARE
  result jsonb;
  v_timing_input_state text := nullif(p_query->>'p_state','');
  v_timing_input_county text := nullif(p_query->>'p_county','');
  v_timing_input_zip text := nullif(p_query->>'p_zip','');
  v_timing_input_coarse boolean := coalesce((p_query->>'p_coarse_only')::boolean,false);
  v_ids uuid[]; v_scoped uuid[];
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

  -- The matching listings, from the catalog alone. Past 2,000 there is nothing more to read.
  SELECT array_agg(c.id),array_agg(c.id) FILTER (WHERE p_source IS NULL OR coalesce(nullif(c.source,''),'Source unrecorded')=p_source)
    INTO v_ids,v_scoped
  FROM (SELECT m.id,m.source FROM public.map_listing_members(v_timing_input_state,v_timing_input_county,v_timing_input_zip,p_query->>'p_city',
      p_query->>'p_make',p_query->>'p_body',(p_query->>'p_year_min')::int,(p_query->>'p_year_max')::int,
      (p_query->>'p_posted_from')::timestamptz,(p_query->>'p_posted_before')::timestamptz) m
    WHERE NOT v_timing_input_coarse OR CASE WHEN v_timing_input_zip IS NOT NULL OR p_query->>'p_city' IS NOT NULL THEN false
                                  WHEN v_timing_input_county IS NOT NULL THEN m.zip IS NULL
                                  WHEN v_timing_input_state IS NOT NULL THEN m.county_fips IS NULL ELSE m.state IS NULL END
    LIMIT 2001) c;
  IF cardinality(v_ids)>2000 THEN RETURN jsonb_build_object('status','narrow_search'); END IF;

  -- Each table is read once by its list of cars, as a bitmap scan, which asks the disk for its blocks ahead. The SET
  -- clause above puts the setting back on return.
  PERFORM set_config('enable_indexscan','off',true);
  WITH cars AS MATERIALIZED (
    SELECT v.id,v.year,v.make,v.model FROM public.vehicles v
    WHERE v.id=ANY(v_ids) AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND coalesce(v.status,'') NOT IN ('deleted','merged','rejected','duplicate') AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), matches AS MATERIALIZED (
    SELECT m.id,m.source,m.listing_url,m.posted_at FROM public.map_listing_members(v_timing_input_state,v_timing_input_county,v_timing_input_zip,p_query->>'p_city',
      p_query->>'p_make',p_query->>'p_body',(p_query->>'p_year_min')::int,(p_query->>'p_year_max')::int,
      (p_query->>'p_posted_from')::timestamptz,(p_query->>'p_posted_before')::timestamptz) m
    -- the same place rule as the first read, so this one is no wider
    WHERE NOT v_timing_input_coarse OR CASE WHEN v_timing_input_zip IS NOT NULL OR p_query->>'p_city' IS NOT NULL THEN false
                                  WHEN v_timing_input_county IS NOT NULL THEN m.zip IS NULL
                                  WHEN v_timing_input_state IS NOT NULL THEN m.county_fips IS NULL ELSE m.state IS NULL END
  ), members AS MATERIALIZED (
    SELECT m.id,coalesce(nullif(m.source,''),'Source unrecorded') AS source,m.listing_url,m.posted_at,v.year,v.make,v.model
    FROM matches m JOIN cars v ON v.id=m.id
  ), scoped AS MATERIALIZED (
    SELECT m.* FROM members m WHERE p_source IS NULL OR m.source=p_source
  ), lots AS MATERIALIZED (
    -- house-ok: this half reads Bring a Trailer lots by their own outcome rule; events below reads every house's results
    SELECT * FROM public.auction_events_canonical a
    WHERE a.vehicle_id=ANY(v_scoped) AND a.source IN ('bat','bringatrailer') AND a.auction_end_date<=statement_timestamp()
  ), events AS MATERIALIZED (
    SELECT * FROM public.vehicle_events e
    WHERE e.vehicle_id=ANY(v_scoped) AND e.duplicate_of_event_id IS NULL AND e.identity_check IS DISTINCT FROM 'mismatch'
      AND NOT (coalesce(e.source_suspect,'{}'::text[]) && ARRAY['vehicle_id','source_url'])
      AND coalesce(e.sale_truth_role,'') NOT IN ('duplicate','ask')
  ), found AS MATERIALIZED (
    -- Canonical BaT lot reader outcome rule. A blank/no_sale extraction is unresolved.
    SELECT m.id,'auction_events' AS tbl,a.id AS event_id,NULL::text[] AS suspect,
      CASE WHEN a.outcome='sold' AND a.winning_bid>0 AND a.winning_bid<'Infinity'::numeric THEN 'sold'
           WHEN a.outcome='reserve_not_met' THEN 'unsold' WHEN a.outcome='cancelled' THEN 'withdrawn' END AS outcome,
      CASE WHEN a.outcome IN ('sold','reserve_not_met') THEN a.auction_end_date::date END AS result_day,
      CASE WHEN a.outcome='sold' AND a.currency_code='USD' AND a.price_basis_conflict IS NOT TRUE
                AND a.hammer_price>0 AND a.hammer_price<'Infinity'::numeric THEN a.hammer_price END AS hammer
    FROM scoped m JOIN lots a ON a.vehicle_id=m.id
      AND public.map_listing_url_key(a.source_url)=public.map_listing_url_key(m.listing_url)
    UNION ALL
    SELECT m.id,'vehicle_events',e.id,e.source_suspect,proof.outcome,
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
    FROM scoped m JOIN events e ON e.vehicle_id=m.id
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
  ), witnesses AS (
    -- Only a row that states an outcome can change an answer, so only those are checked for quarantine and trust.
    SELECT id,event_id,outcome,result_day,hammer FROM found
    WHERE outcome IS NOT NULL AND CASE WHEN tbl='auction_events' THEN NOT public.record_is_quarantined('auction_events',event_id)
      ELSE NOT public.vehicle_event_comp_excluded(event_id,suspect) AND NOT public.vehicle_event_low_trust(event_id) END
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
  SELECT CASE WHEN p_snapshot IS NOT NULL AND p_snapshot<>(SELECT key FROM stamp) THEN jsonb_build_object('status','changed')
    ELSE jsonb_build_object('status','ready','as_of',statement_timestamp(),'snapshot',(SELECT key FROM stamp),'total',(SELECT count(*) FROM facts),
      'sources',coalesce((SELECT jsonb_agg(source ORDER BY source) FROM (SELECT DISTINCT source FROM members WHERE source IS NOT NULL) s),'[]'),
      'buckets',coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY bucket) FROM summary s),'[]'),
      'records',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY posted_at DESC NULLS LAST,id) FROM page p),'[]'),
      'next_offset',CASE WHEN (SELECT count(*) FROM evidence)>20 THEN p_offset+20 END) END INTO result;
  RETURN result;
END $function$;

COMMIT;
