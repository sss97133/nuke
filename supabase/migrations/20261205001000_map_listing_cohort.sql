-- Public map of vehicles represented by a US listing. The private index retains
-- one source URL and one place per vehicle. County/ZIP keys are optional. A
-- displayed listing city never becomes an address. The map and timing readers
-- share exactly the same members. No photo coordinates enter the fold.
BEGIN;
SET LOCAL lock_timeout = '3s';

CREATE TABLE public.map_listing_catalog (
  id uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  state text NOT NULL REFERENCES public.us_states(usps),
  county_fips text, zip text, city text, place_precision text NOT NULL, place_basis text NOT NULL,
  source text, listing_url text NOT NULL, posted_at timestamptz, observed_at timestamptz,
  make_key text, year integer, truck boolean NOT NULL,
  place_observation_id uuid REFERENCES public.vehicle_location_observations(id) ON DELETE CASCADE
);
CREATE INDEX map_listing_state_members ON public.map_listing_catalog(state, county_fips, zip);
CREATE INDEX map_listing_make_year ON public.map_listing_catalog(make_key, year, state);
CREATE INDEX map_listing_posted ON public.map_listing_catalog(posted_at DESC NULLS LAST, id);
CREATE INDEX map_listing_truck_state ON public.map_listing_catalog(state, county_fips, zip) WHERE truck;
CREATE INDEX map_listing_truck_posted ON public.map_listing_catalog(posted_at DESC NULLS LAST, id) WHERE truck;
CREATE TABLE public.map_listing_dirty (id uuid PRIMARY KEY);
-- A service operator may prioritize any make/year while the national sweep is in
-- progress. This ledger records a completed source snapshot, including empty cohorts.
CREATE TABLE public.map_listing_priority (
  make_key text NOT NULL, year integer NOT NULL, remaining uuid[] NOT NULL, ready_at timestamptz,
  PRIMARY KEY(make_key,year)
);
ALTER TABLE public.map_listing_priority ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.map_listing_priority FROM PUBLIC,anon,authenticated;
CREATE TABLE public.map_listing_walk (
  singleton boolean PRIMARY KEY CHECK (singleton), next_block bigint NOT NULL DEFAULT 0, heap_filenode oid, ready_at timestamptz, updated_at timestamptz, last_sweep_at timestamptz
);
INSERT INTO public.map_listing_walk(singleton) VALUES (true);
ALTER TABLE public.map_listing_catalog ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.map_listing_dirty ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.map_listing_walk ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.map_listing_catalog, public.map_listing_dirty, public.map_listing_walk FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.map_listing_catalog IS 'Read projection of one selected US listing location per public vehicle. walk_map_listing_catalog reads vehicle_place_search plus its listing observation or an explicitly named US place in vehicles.listing_location tied to its current listing URL. Changed vehicles are withheld until refolded. County and ZIP never inferred from a city label.';

-- Enqueue in the same transaction as a change; an unprocessed row cannot appear
-- in any public count or page. A conflicting worker must release its queue lock
-- before this enqueue commits, so processing an older version cannot lose it.
CREATE FUNCTION public.mark_map_listing_dirty() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE changed_id uuid; previous_id uuid;
BEGIN
  IF TG_NAME='map_listing_bootstrap_page_move' AND NOT EXISTS(
    SELECT FROM public.map_listing_walk WHERE singleton AND (ready_at IS NULL OR next_block>0)
  ) THEN RETURN NULL; END IF;
  IF TG_TABLE_NAME = 'vehicles' THEN changed_id := NEW.id;
  ELSIF TG_OP = 'DELETE' THEN changed_id := OLD.vehicle_id;
  ELSE changed_id := NEW.vehicle_id;
    IF TG_OP='UPDATE' THEN previous_id:=OLD.vehicle_id; END IF;
  END IF;
  IF changed_id IS NOT NULL OR previous_id IS NOT NULL THEN
    INSERT INTO public.map_listing_dirty(id) SELECT DISTINCT i FROM unnest(ARRAY[changed_id,previous_id]) i WHERE i IS NOT NULL ORDER BY i
    ON CONFLICT(id) DO UPDATE SET id=EXCLUDED.id;
  END IF;
  RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION public.mark_map_listing_dirty() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER map_listing_vehicle_insert AFTER INSERT ON public.vehicles
FOR EACH ROW EXECUTE FUNCTION public.mark_map_listing_dirty();
-- An otherwise unrelated heap update can move a row behind the initialization
-- cursor. Revisit every backward move while a physical sweep is in progress.
CREATE TRIGGER map_listing_bootstrap_page_move AFTER UPDATE ON public.vehicles
FOR EACH ROW WHEN (OLD.ctid>NEW.ctid) EXECUTE FUNCTION public.mark_map_listing_dirty();
CREATE TRIGGER map_listing_vehicle_change AFTER UPDATE OF is_public,deleted_at,merged_into_vehicle_id,status,listing_kind,
  listing_url,listing_source,listing_location,listing_location_confidence,listing_location_observed_at,listing_posted_at,
  country,year,make,model,body_style,canonical_body_style,vehicle_category,listing_location_source ON public.vehicles
FOR EACH ROW WHEN (
  (OLD.is_public,OLD.deleted_at,OLD.merged_into_vehicle_id,OLD.status,OLD.listing_kind,OLD.listing_url,OLD.listing_source,
   OLD.listing_location,OLD.listing_location_confidence,OLD.listing_location_observed_at,OLD.listing_posted_at,
   OLD.country,OLD.year,OLD.make,OLD.model,OLD.body_style,OLD.canonical_body_style,OLD.vehicle_category,OLD.listing_location_source)
  IS DISTINCT FROM
  (NEW.is_public,NEW.deleted_at,NEW.merged_into_vehicle_id,NEW.status,NEW.listing_kind,NEW.listing_url,NEW.listing_source,
   NEW.listing_location,NEW.listing_location_confidence,NEW.listing_location_observed_at,NEW.listing_posted_at,
   NEW.country,NEW.year,NEW.make,NEW.model,NEW.body_style,NEW.canonical_body_style,NEW.vehicle_category,NEW.listing_location_source))
EXECUTE FUNCTION public.mark_map_listing_dirty();
-- A confidence withdrawal/reattribution or location correction may leave an older
-- vehicle_place_search snapshot until its own walker runs. Read the source row's
-- current keys and apply its eligibility test, and invalidate immediately.
CREATE TRIGGER map_listing_location_change AFTER UPDATE OF vehicle_id,confidence,country_code,region_code,source_type,
  source_platform,source_url,observed_at,city,county_fips,zcta,precision ON public.vehicle_location_observations
FOR EACH ROW WHEN ((OLD.vehicle_id,OLD.confidence,OLD.country_code,OLD.region_code,OLD.source_type,OLD.source_platform,OLD.source_url,
  OLD.observed_at,OLD.city,OLD.county_fips,OLD.zcta,OLD.precision) IS DISTINCT FROM
  (NEW.vehicle_id,NEW.confidence,NEW.country_code,NEW.region_code,NEW.source_type,NEW.source_platform,NEW.source_url,
   NEW.observed_at,NEW.city,NEW.county_fips,NEW.zcta,NEW.precision))
EXECUTE FUNCTION public.mark_map_listing_dirty();
-- Only an explicit posting timestamp from the same listing event can add a
-- missing clock. A new ingest/sighting or sale never marks a listing as posted.
CREATE TRIGGER map_listing_event_clock_insert AFTER INSERT ON public.vehicle_events
FOR EACH ROW WHEN (NEW.metadata ? 'listing_posted_at') EXECUTE FUNCTION public.mark_map_listing_dirty();
CREATE TRIGGER map_listing_event_clock_update AFTER UPDATE OF vehicle_id,source_url,metadata,source_suspect,duplicate_of_event_id ON public.vehicle_events
FOR EACH ROW WHEN ((OLD.metadata ? 'listing_posted_at' OR NEW.metadata ? 'listing_posted_at') AND
  (OLD.vehicle_id,OLD.source_url,OLD.metadata->>'listing_posted_at',OLD.source_suspect,OLD.duplicate_of_event_id) IS DISTINCT FROM
  (NEW.vehicle_id,NEW.source_url,NEW.metadata->>'listing_posted_at',NEW.source_suspect,NEW.duplicate_of_event_id))
EXECUTE FUNCTION public.mark_map_listing_dirty();
CREATE TRIGGER map_listing_event_clock_delete AFTER DELETE ON public.vehicle_events
FOR EACH ROW WHEN (OLD.metadata ? 'listing_posted_at') EXECUTE FUNCTION public.mark_map_listing_dirty();
CREATE TRIGGER map_listing_place_change AFTER INSERT OR UPDATE OR DELETE ON public.vehicle_place_search
FOR EACH ROW EXECUTE FUNCTION public.mark_map_listing_dirty();

-- A URL's path, query, case and listing token may discriminate two episodes.
-- Only www / protocol / trailing slash layout may differ, e.g. Craigslist shares.
CREATE FUNCTION public.map_listing_url_key(p_url text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
  SELECT regexp_replace(regexp_replace(btrim(p_url),'^https?://(www\.)?','','i'), '/+$','')
$$;
REVOKE ALL ON FUNCTION public.map_listing_url_key(text) FROM PUBLIC, anon, authenticated;

-- The same source selection drives both the ordinary sweep and prioritized
-- cohorts. p_first/p_last are an internal disk
-- page range for the initial loader only; public APIs accept typed vehicle filters.
CREATE FUNCTION public.map_listing_public_city(p_text text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
 SELECT CASE WHEN btrim(p_text) ~ '^[[:alpha:]][[:alpha:] .’''-]{0,79}$'
   AND btrim(p_text) !~* '\m(street|road|avenue|boulevard|drive|highway|lane|apartment|suite|pkwy|blvd|ave|rd)\M'
   THEN btrim(p_text) END
$$;
REVOKE ALL ON FUNCTION public.map_listing_public_city(text) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.project_map_listing_catalog(p_ids uuid[],p_first bigint DEFAULT NULL,p_last bigint DEFAULT NULL)
RETURNS SETOF public.map_listing_catalog LANGUAGE sql STABLE AS $project$
  WITH input AS NOT MATERIALIZED (
    SELECT v.* FROM unnest(p_ids) k(id) JOIN public.vehicles v USING(id)
    UNION ALL
    SELECT v.* FROM public.vehicles v WHERE p_first IS NOT NULL AND p_last IS NOT NULL
      AND v.ctid >= format('(%s,0)',p_first)::tid AND v.ctid < format('(%s,0)',p_last)::tid
      AND NOT (v.id=ANY(coalesce(p_ids,'{}'::uuid[])))
  ), current_vehicle AS MATERIALIZED (
    SELECT v.id,v.year,v.make,v.model,v.canonical_body_style,v.body_style,v.vehicle_category,
      v.listing_url,v.listing_source,v.listing_location,v.listing_posted_at,v.listing_location_observed_at,
      CASE WHEN coalesce(upper(btrim(v.country)),'US') IN ('US','USA','UNITED STATES','UNITED STATES OF AMERICA')
        AND (coalesce(v.listing_location_source,'') !~* '^https?://' OR public.map_listing_url_key(v.listing_location_source)=public.map_listing_url_key(v.listing_url))
        AND coalesce(v.listing_location_confidence,1)>=0.5 AND v.listing_url ~* '^https?://[^/[:space:]@]+/[^[:space:]]+'
        THEN coalesce(regexp_match(btrim(v.listing_location),
          '^([^,;|/]{1,80}),[[:space:]]*([A-Za-z][A-Za-z ]{1,25}?)(?:[[:space:]]+([0-9]{5})(?:-[0-9]{4})?)?$'), ARRAY[NULL::text, btrim(v.listing_location), NULL::text]) END AS stated
    FROM input v
    WHERE v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND coalesce(v.status,'') NOT IN ('deleted','merged','rejected','duplicate')
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), locations AS (
    SELECT v.*, f.observation_id,f.state_code,f.county_fips,f.zcta,f.city AS place_city,f.place_precision,
      f.listing_url AS observed_url,f.source_platform,f.observed_at,
      st.usps AS text_state,
      public.map_listing_url_key(v.listing_url) = public.map_listing_url_key(f.listing_url) AS same_url
    FROM current_vehicle v
    LEFT JOIN (
      SELECT p.vehicle_id,o.id AS observation_id,coalesce(rs.usps,cs.usps) AS state_code,
        o.county_fips,o.zcta,o.city,o.precision AS place_precision,o.source_url AS listing_url,
        o.source_platform,o.observed_at
      FROM public.vehicle_place_search p
      JOIN public.vehicle_location_observations o ON o.id=p.observation_id AND o.vehicle_id=p.vehicle_id
        AND o.source_type='listing' AND o.confidence>=0.5
        AND coalesce(upper(o.country_code),'US') IN ('US','USA')
      LEFT JOIN public.us_states rs ON rs.usps=upper(btrim(o.region_code))
      LEFT JOIN public.us_states cs ON cs.fips=left(o.county_fips,2)
      WHERE coalesce(rs.usps,cs.usps) IS NOT NULL AND o.source_url ~* '^https?://[^/[:space:]@]+/[^[:space:]]+'
    ) f ON f.vehicle_id=v.id
    LEFT JOIN public.us_states st ON st.usps=upper(btrim(v.stated[2])) OR lower(st.name)=lower(btrim(v.stated[2]))
  ), selected AS (
    SELECT l.*,
      (observation_id IS NOT NULL AND (text_state IS NULL OR same_url IS TRUE
        OR observed_at >= coalesce(listing_location_observed_at,listing_posted_at,'-infinity'::timestamptz))) AS use_obs
    FROM locations l WHERE observation_id IS NOT NULL OR text_state IS NOT NULL
  ), computed AS MATERIALIZED (
    SELECT s.id,
      CASE WHEN use_obs THEN s.state_code ELSE s.text_state END AS state,
      CASE WHEN use_obs AND left(s.county_fips,2)=region.fips THEN s.county_fips END AS county_fips,
      CASE WHEN use_obs THEN s.zcta ELSE s.stated[3] END AS zip,
      public.map_listing_public_city(CASE WHEN use_obs THEN s.place_city ELSE s.stated[1] END) AS city,
      CASE WHEN use_obs THEN coalesce(s.place_precision,'region') WHEN s.stated[3] IS NOT NULL THEN 'zip' WHEN public.map_listing_public_city(s.stated[1]) IS NULL THEN 'region' ELSE 'city' END AS place_precision,
      CASE WHEN use_obs THEN 'listing_observation' ELSE 'listing_location_text' END AS place_basis,
      CASE WHEN use_obs THEN s.source_platform ELSE s.listing_source END AS source,
      CASE WHEN use_obs THEN s.observed_url ELSE s.listing_url END AS listing_url,
      coalesce(CASE WHEN NOT use_obs OR same_url THEN s.listing_posted_at END, clocks.posted_at) AS posted_at,
      CASE WHEN use_obs THEN s.observed_at ELSE s.listing_location_observed_at END AS observed_at,
      lower(btrim(s.make)) AS make_key, s.year,
      (coalesce(upper(s.canonical_body_style) IN ('PICKUP','TRUCK'),false)
        OR coalesce(lower(s.body_style) ~ '\m(pickup|truck)\M',false)
        OR coalesce(lower(s.vehicle_category)='truck',false) OR coalesce(fn.family IN ('Pickup','Truck'),false)
        OR coalesce(cm.body_styles @> ARRAY['pickup']::text[] AND cm.body_styles <@ ARRAY[
          'pickup','truck','short bed','long bed','stepside','fleetside','regular cab','extended cab','crew cab']::text[],false)
        OR coalesce(lower(s.model) ~ '\m(pickup|truck)\M',false)) AS truck,
      CASE WHEN use_obs THEN s.observation_id END AS place_observation_id
    FROM selected s
    JOIN public.us_states region ON region.usps=CASE WHEN use_obs THEN s.state_code ELSE s.text_state END
    LEFT JOIN LATERAL (
      SELECT CASE WHEN min(t)=max(t) THEN min(t) END AS posted_at
      FROM (
        SELECT CASE WHEN e.metadata->>'listing_posted_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}'
                         AND pg_input_is_valid(e.metadata->>'listing_posted_at','timestamp with time zone')
                    THEN (e.metadata->>'listing_posted_at')::timestamptz END AS t
        FROM public.vehicle_events e WHERE e.vehicle_id=s.id AND e.duplicate_of_event_id IS NULL
          AND coalesce(cardinality(e.source_suspect),0)=0 AND e.metadata ? 'listing_posted_at'
          AND public.map_listing_url_key(e.source_url)=public.map_listing_url_key(CASE WHEN use_obs THEN s.observed_url ELSE s.listing_url END)
          AND (CASE WHEN NOT use_obs OR same_url THEN s.listing_posted_at END) IS NULL
      ) source_clocks
    ) clocks ON true
    LEFT JOIN public.mv_model_family_names fn ON fn.make_l=lower(btrim(s.make)) AND fn.model_l=lower(btrim(s.model))
    LEFT JOIN public.canonical_models cm ON cm.id=fn.family_id
      AND (cm.year_start IS NULL OR s.year>=cm.year_start) AND (cm.year_end IS NULL OR s.year<=cm.year_end)
  ) SELECT * FROM computed
$project$;
REVOKE ALL ON FUNCTION public.project_map_listing_catalog(uuid[],bigint,bigint) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.apply_map_listing_batch(p_ids uuid[],p_first bigint,p_last bigint)
RETURNS integer LANGUAGE sql VOLATILE AS $batch$
  WITH computed AS MATERIALIZED (SELECT * FROM public.project_map_listing_catalog(p_ids, p_first, p_last)), upsert AS (
    INSERT INTO public.map_listing_catalog AS old SELECT * FROM computed
    ON CONFLICT(id) DO UPDATE SET
      (state,county_fips,zip,city,place_precision,place_basis,source,listing_url,posted_at,observed_at,make_key,year,truck,place_observation_id)
      =(excluded.state,excluded.county_fips,excluded.zip,excluded.city,excluded.place_precision,excluded.place_basis,
        excluded.source,excluded.listing_url,excluded.posted_at,excluded.observed_at,excluded.make_key,excluded.year,
        excluded.truck,excluded.place_observation_id)
    WHERE old IS DISTINCT FROM excluded
    RETURNING id
  ), departed AS (
    DELETE FROM public.map_listing_catalog x WHERE x.id=ANY(p_ids) AND NOT EXISTS(SELECT FROM computed c WHERE c.id=x.id)
    RETURNING id
  ) SELECT (SELECT count(*) FROM upsert)+(SELECT count(*) FROM departed);
$batch$;
REVOKE ALL ON FUNCTION public.apply_map_listing_batch(uuid[],bigint,bigint) FROM PUBLIC,anon,authenticated;

-- Prioritization is private and optional. Public reads never scan raw testimony,
-- write work requests or expose the user's search or viewing activity.
CREATE FUNCTION public.prime_map_listing_year(p_make text,p_year integer,p_limit integer DEFAULT 100)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public SET plan_cache_mode=force_custom_plan AS $prime$
DECLARE k text:=lower(btrim(p_make)); lim integer:=least(greatest(coalesce(p_limit,100),1),400);
  work uuid[]; n integer; done timestamptz;
BEGIN
  IF k IS NULL OR k='' OR p_year IS NULL THEN RAISE EXCEPTION 'make and year required' USING ERRCODE='22023'; END IF;
  PERFORM 1 FROM public.map_listing_walk WHERE singleton FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('busy',true); END IF;
  SELECT remaining,ready_at INTO work,done FROM public.map_listing_priority WHERE make_key=k AND year=p_year;
  IF done IS NOT NULL THEN RETURN jsonb_build_object('ready',true,'remaining',0); END IF;
  IF NOT FOUND THEN
    -- The index-only (year,make,model) pass also finds irregular source spelling.
    -- Reuse the covering (lower(make),year) public index for the resulting keys.
    SELECT coalesce(array_agg(candidate.id),'{}'::uuid[]) INTO work
    FROM (SELECT DISTINCT lower(v.make) AS raw_key FROM public.vehicles v
          WHERE v.year=p_year AND lower(btrim(v.make))=k) spellings
    CROSS JOIN LATERAL (SELECT v.id FROM public.vehicles v WHERE v.is_public AND v.deleted_at IS NULL
      AND v.year=p_year AND lower(v.make)=spellings.raw_key OFFSET 0) candidate;
  END IF;
  n:=public.apply_map_listing_batch(work[1:lim],NULL,NULL);
  work:=work[lim+1:cardinality(work)];
  INSERT INTO public.map_listing_priority AS old(make_key,year,remaining,ready_at)
    VALUES(k,p_year,work,CASE WHEN cardinality(work)=0 THEN now() END)
    ON CONFLICT (make_key,year) DO UPDATE SET remaining=excluded.remaining,ready_at=excluded.ready_at;
  RETURN jsonb_build_object('ready',cardinality(work)=0,'remaining',cardinality(work),'changed',n);
END $prime$;
REVOKE ALL ON FUNCTION public.prime_map_listing_year(text,integer,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.prime_map_listing_year(text,integer,integer) TO service_role;

CREATE FUNCTION public.walk_map_listing_catalog(p_limit integer DEFAULT 1500,p_blocks integer DEFAULT 300)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public SET plan_cache_mode=force_custom_plan AS $$
DECLARE w public.map_listing_walk; node oid:=pg_relation_filenode('public.vehicles'); dirty_ids uuid[]; first_block bigint; last_block bigint; heap_blocks bigint;
  lim integer := least(greatest(coalesce(p_limit,1500),1),5000); n integer;
BEGIN
  SELECT * INTO w FROM public.map_listing_walk WHERE singleton FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('busy',true); END IF;
  IF w.heap_filenode IS DISTINCT FROM node THEN
    UPDATE public.map_listing_walk SET heap_filenode=node,next_block=0,ready_at=NULL WHERE singleton RETURNING * INTO w;
  END IF;
  SELECT coalesce(array_agg(d.id),'{}'::uuid[]) INTO dirty_ids
    FROM (SELECT id FROM public.map_listing_dirty ORDER BY id LIMIT lim FOR UPDATE SKIP LOCKED) d;
  -- Bootstrap by contiguous physical pages, independent of UUID ordering and of
  -- how often a source supplies an observation. Concurrent writes re-enqueue by
  -- stable vehicle ID. After startup only changed vehicles are read until the
  -- weekly dictionary reconciliation; during that pass each read is bounded.
  IF cardinality(dirty_ids)<lim AND (w.ready_at IS NULL OR w.next_block>0 OR w.last_sweep_at < now()-interval '7 days') THEN
    heap_blocks := pg_relation_size('public.vehicles')/current_setting('block_size')::integer;
    first_block := w.next_block;
    last_block := least(heap_blocks, first_block+least(greatest(coalesce(p_blocks,300),1),10000));
  END IF;
  n:=public.apply_map_listing_batch(dirty_ids,first_block,last_block);
  DELETE FROM public.map_listing_dirty WHERE id=ANY(dirty_ids);
  UPDATE public.map_listing_walk SET updated_at=now(),
    next_block=CASE WHEN last_block IS NULL THEN next_block WHEN last_block>=heap_blocks THEN 0 ELSE last_block END,
    last_sweep_at=CASE WHEN last_block>=heap_blocks THEN now() ELSE last_sweep_at END,
    ready_at=CASE WHEN last_block>=heap_blocks THEN coalesce(ready_at,now()) ELSE ready_at END WHERE singleton;
  RETURN jsonb_build_object('first_block',first_block,'through_block',last_block,'total_blocks',heap_blocks,
    'dirty',cardinality(dirty_ids),'changed',n,'ready',(SELECT ready_at IS NOT NULL FROM public.map_listing_walk WHERE singleton));
END $$;
REVOKE ALL ON FUNCTION public.walk_map_listing_catalog(integer,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.walk_map_listing_catalog(integer,integer) TO service_role;

CREATE FUNCTION public.map_listing_coverage_ready(p_make text,p_year_min integer,p_year_max integer)
RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT w.ready_at IS NOT NULL OR (p_make IS NOT NULL AND p_year_min IS NOT NULL AND p_year_max IS NOT NULL
   AND p_year_max BETWEEN p_year_min AND p_year_min::bigint+2 AND
   (SELECT count(*) FROM public.map_listing_priority pr WHERE pr.ready_at IS NOT NULL
     AND pr.year BETWEEN p_year_min AND p_year_max AND pr.make_key=ANY(
       CASE WHEN lower(btrim(p_make))='gm' THEN ARRAY['chevrolet','gmc'] ELSE ARRAY[lower(btrim(p_make))] END))
    = (p_year_max::bigint-p_year_min+1)*CASE WHEN lower(btrim(p_make))='gm' THEN 2 ELSE 1 END)
 FROM public.map_listing_walk w WHERE singleton
$$;
REVOKE ALL ON FUNCTION public.map_listing_coverage_ready(text,integer,integer) FROM PUBLIC,anon,authenticated;

CREATE FUNCTION public.map_listing_members(
 p_state text DEFAULT NULL,p_county text DEFAULT NULL,p_zip text DEFAULT NULL,p_city text DEFAULT NULL,
 p_make text DEFAULT NULL,p_body text DEFAULT NULL,p_year_min integer DEFAULT NULL,p_year_max integer DEFAULT NULL,
 p_posted_from timestamptz DEFAULT NULL,p_posted_before timestamptz DEFAULT NULL)
RETURNS TABLE(id uuid,state text,county_fips text,zip text,city text,place_precision text,place_basis text,
  source text,listing_url text,posted_at timestamptz,observed_at timestamptz)
LANGUAGE sql STABLE AS $$
 SELECT m.id,m.state,m.county_fips,m.zip,m.city,m.place_precision,m.place_basis,m.source,m.listing_url,m.posted_at,m.observed_at
 FROM public.map_listing_catalog m
 WHERE NOT EXISTS(SELECT FROM public.map_listing_dirty d WHERE d.id=m.id)
   AND (p_state IS NULL OR m.state=upper(btrim(p_state)) OR m.state=(SELECT s.usps FROM public.us_states s WHERE lower(s.name)=lower(btrim(p_state))))
   AND (p_county IS NULL OR m.county_fips=p_county) AND (p_zip IS NULL OR m.zip=p_zip)
   AND (p_city IS NULL OR (p_state IS NOT NULL AND lower(m.city)=lower(btrim(p_city))))
   AND (p_make IS NULL OR CASE WHEN lower(btrim(p_make))='gm' THEN m.make_key IN ('chevrolet','gmc')
                              ELSE m.make_key=lower(btrim(p_make)) END)
   AND (p_body IS NULL OR (lower(btrim(p_body))='truck' AND m.truck))
   AND (p_year_min IS NULL OR m.year>=p_year_min) AND (p_year_max IS NULL OR m.year<=p_year_max)
   AND (p_posted_from IS NULL OR m.posted_at>=p_posted_from) AND (p_posted_before IS NULL OR m.posted_at<p_posted_before)
$$;
REVOKE ALL ON FUNCTION public.map_listing_members(text,text,text,text,text,text,integer,integer,timestamptz,timestamptz) FROM PUBLIC,anon,authenticated;

CREATE FUNCTION public.map_listing_cohort(
 p_state text DEFAULT NULL,p_county text DEFAULT NULL,p_zip text DEFAULT NULL,p_city text DEFAULT NULL,
 p_make text DEFAULT NULL,p_body text DEFAULT NULL,p_year_min integer DEFAULT NULL,p_year_max integer DEFAULT NULL,
 p_posted_from timestamptz DEFAULT NULL,p_posted_before timestamptz DEFAULT NULL,
 p_limit integer DEFAULT 24,p_offset integer DEFAULT 0,p_coarse_only boolean DEFAULT false,p_vehicle_ids uuid[] DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public SET plan_cache_mode=force_custom_plan AS $$
DECLARE answer jsonb; lim integer:=least(greatest(coalesce(p_limit,24),0),60); off_n integer:=greatest(coalesce(p_offset,0),0);
  lvl text:=CASE WHEN p_city IS NOT NULL OR p_zip IS NOT NULL THEN NULL WHEN p_county IS NOT NULL THEN 'zip'
                WHEN p_state IS NOT NULL THEN 'county' ELSE 'state' END;
BEGIN
  IF cardinality(p_vehicle_ids)>500 OR p_state IS NOT NULL AND NOT EXISTS(SELECT FROM public.us_states s WHERE s.usps=upper(btrim(p_state)) OR lower(s.name)=lower(btrim(p_state)))
    OR p_county IS NOT NULL AND p_county !~ '^[0-9]{5}$' OR p_zip IS NOT NULL AND p_zip !~ '^[0-9]{5}$'
    OR p_city IS NOT NULL AND p_state IS NULL OR p_body IS NOT NULL AND lower(btrim(p_body))<>'truck'
    OR p_year_min>p_year_max OR p_posted_before<=p_posted_from THEN
    RAISE EXCEPTION 'invalid map geography, body, year range or posting window' USING ERRCODE='22023';
  END IF;
  WITH members AS NOT MATERIALIZED (
    SELECT m.*,CASE lvl WHEN 'state' THEN m.state WHEN 'county' THEN m.county_fips WHEN 'zip' THEN m.zip END AS area
    FROM public.map_listing_members(p_state,p_county,p_zip,p_city,p_make,p_body,p_year_min,p_year_max,p_posted_from,p_posted_before) m
  ), requested AS NOT MATERIALIZED (
    SELECT * FROM members WHERE (p_coarse_only IS NOT TRUE OR (lvl IS NOT NULL AND area IS NULL)) AND (p_vehicle_ids IS NULL OR id=ANY(p_vehicle_ids))
  ), bins AS MATERIALIZED (
    SELECT area,count(*) AS n FROM requested GROUP BY area
  ), totals AS (
    SELECT coalesce(sum(n),0)::bigint AS n,coalesce(sum(n) FILTER(WHERE area IS NULL),0)::bigint AS coarse FROM bins
  ), page AS MATERIALIZED (
    SELECT * FROM requested ORDER BY posted_at DESC NULLS LAST,id LIMIT lim OFFSET off_n
  ), cards AS (
    SELECT p.*,v.year,v.make,v.model,CASE WHEN public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(p.listing_url)
      THEN v.asking_price END AS asking_price,photo.url AS primary_image_url
    FROM page p JOIN public.vehicles v ON v.id=p.id AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND coalesce(v.status,'') NOT IN ('deleted','merged','rejected','duplicate') AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    LEFT JOIN LATERAL (
      SELECT coalesce(nullif(i.thumbnail_url,''),nullif(i.medium_url,''),i.image_url) AS url
      FROM public.vehicle_images_public i WHERE i.vehicle_id=p.id AND i.is_external IS TRUE
        AND i.user_id IS NULL AND i.is_sensitive IS NOT TRUE AND i.image_url ~* '^https://'
        AND (public.map_listing_url_key(i.source_url)=public.map_listing_url_key(p.listing_url)
          OR (i.source_url IS NULL AND i.image_url=v.primary_image_url AND public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(p.listing_url)))
        AND public.vehicle_image_gallery_eligible(i) IS TRUE
      ORDER BY (i.image_url=v.primary_image_url) DESC NULLS LAST,i.id LIMIT 1
    ) photo ON true
  )
  SELECT jsonb_build_object('total',t.n,'coarse_count',CASE WHEN lvl IS NULL AND p_coarse_only IS NOT TRUE THEN 0 ELSE t.coarse END,
    'area_level',CASE WHEN p_coarse_only IS NOT TRUE THEN lvl END,
    'areas',coalesce((SELECT jsonb_agg(jsonb_build_object('key',b.area,'label',coalesce(st.name,ct.name,b.area),'count',b.n) ORDER BY b.area)
      FROM bins b LEFT JOIN public.us_states st ON lvl='state' AND st.usps=b.area
      LEFT JOIN public.us_county_boundaries ct ON lvl='county' AND ct.fips=b.area WHERE b.area IS NOT NULL),'[]'::jsonb),
    'vehicles',coalesce((SELECT jsonb_agg(to_jsonb(c)-'area' ORDER BY c.posted_at DESC NULLS LAST,c.id) FROM cards c),'[]'::jsonb),
    'next_offset',CASE WHEN lim>0 AND off_n::bigint+lim<t.n THEN off_n::bigint+lim END,
    'coverage_ready',public.map_listing_coverage_ready(p_make,p_year_min,p_year_max),'as_of',w.updated_at)
  INTO answer FROM totals t CROSS JOIN public.map_listing_walk w WHERE w.singleton;
  RETURN answer;
END $$;
REVOKE ALL ON FUNCTION public.map_listing_cohort(text,text,text,text,text,text,integer,integer,timestamptz,timestamptz,integer,integer,boolean,uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.map_listing_cohort(text,text,text,text,text,text,integer,integer,timestamptz,timestamptz,integer,integer,boolean,uuid[]) TO anon,authenticated,service_role;

DO $$ BEGIN
 IF to_regnamespace('cron') IS NOT NULL THEN
   PERFORM cron.schedule('map-listing-catalog','10 seconds',
     'SELECT public.walk_map_listing_catalog(1000, CASE WHEN EXISTS(SELECT FROM public.map_listing_walk WHERE ready_at IS NULL) THEN 500 ELSE 120 END);');
 END IF;
END $$;
COMMIT;
