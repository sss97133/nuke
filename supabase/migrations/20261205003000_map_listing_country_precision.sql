-- A US listing can name the country without a state, or state a city with a country suffix.
-- The public state bucket includes those vehicles as unassigned. A centroid derived
-- from a city/region never places a vehicle inside a county. Actual source ZIPs can.
BEGIN;
SET LOCAL lock_timeout = '3s';
DO $guard$ BEGIN
  IF md5((SELECT prosrc FROM pg_proc WHERE oid='public.project_map_listing_catalog(uuid[],bigint,bigint)'::regprocedure))
    IS DISTINCT FROM 'd767b9729d95e98fb187342342a79079' THEN
    RAISE EXCEPTION 'review the changed map listing projection before applying its precision refinement';
  END IF;
END $guard$;
ALTER TABLE public.map_listing_catalog ALTER COLUMN state DROP NOT NULL;
COMMENT ON COLUMN public.map_listing_catalog.state IS 'USPS state when the listing establishes it. NULL is an explicitly US listing whose state is unrecorded; count it nationally.';

-- [city, candidate state or single token, postal, explicit country]. Only an actual
-- trailing US statement enables a country-only result. Normalization never geocodes.
CREATE FUNCTION public.map_listing_stated_place(p_text text) RETURNS text[]
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
  WITH strip AS (SELECT regexp_replace(btrim(p_text),
    '(^|,[[:space:]]*)(united states( of america)?|u[.]?s[.]?(a[.]?)?)$','','i') AS rest)
  SELECT coalesce(regexp_match(btrim(rest),
    '^([^,;|/]{1,80}),[[:space:]]*([A-Za-z][A-Za-z ]{1,25}?)(?:[[:space:]]+([0-9]{5})(?:-[0-9]{4})?)?$'),
    ARRAY[NULL::text,nullif(btrim(rest),''),NULL::text])
    || ARRAY[CASE WHEN rest<>btrim(p_text) THEN 'US' END] FROM strip
$$;
REVOKE ALL ON FUNCTION public.map_listing_stated_place(text) FROM PUBLIC,anon,authenticated;

CREATE TRIGGER map_listing_stated_country_insert AFTER INSERT ON public.vehicle_location_observations FOR EACH ROW
WHEN (NEW.source_type='listing' AND NEW.region_code IS NULL AND NEW.county_fips IS NULL AND NEW.confidence>=0.5
  AND (public.map_listing_stated_place(NEW.location_text_raw))[4]='US')
EXECUTE FUNCTION public.mark_map_listing_dirty();
-- Country-only observations can be eligible without a vehicle_place_search row
-- whose cascading deletion would ordinarily enqueue the next eligible listing.
CREATE TRIGGER map_listing_stated_country_delete AFTER DELETE ON public.vehicle_location_observations FOR EACH ROW
WHEN (OLD.source_type='listing' AND OLD.region_code IS NULL AND OLD.county_fips IS NULL AND OLD.confidence>=0.5)
EXECUTE FUNCTION public.mark_map_listing_dirty();
CREATE TRIGGER map_listing_stated_place_update AFTER UPDATE OF location_text_raw,postal_code,metadata
ON public.vehicle_location_observations FOR EACH ROW WHEN ((OLD.source_type='listing' OR NEW.source_type='listing') AND
 (OLD.location_text_raw,OLD.postal_code,OLD.metadata->'county_key',OLD.metadata#>'{place,dispute}') IS DISTINCT FROM
 (NEW.location_text_raw,NEW.postal_code,NEW.metadata->'county_key',NEW.metadata#>'{place,dispute}'))
EXECUTE FUNCTION public.mark_map_listing_dirty();

CREATE OR REPLACE FUNCTION public.project_map_listing_catalog(p_ids uuid[],p_first bigint DEFAULT NULL,p_last bigint DEFAULT NULL)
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
        THEN public.map_listing_stated_place(v.listing_location) END AS stated
    FROM input v
    WHERE v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND coalesce(v.status,'') NOT IN ('deleted','merged','rejected','duplicate')
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), locations AS (
    SELECT v.*, coalesce(f.observation_id,u.id) AS observation_id,
      coalesce(f.state_code,u.state_code) AS state_code,f.county_fips,coalesce(f.zcta,u.zip) AS zcta,coalesce(f.city,u.city) AS place_city,
      coalesce(f.place_precision, CASE WHEN u.city IS NOT NULL THEN 'city' WHEN u.state_code IS NOT NULL THEN 'region' ELSE 'country' END) AS place_precision,
      coalesce(f.listing_url,u.source_url) AS observed_url,coalesce(f.source_platform,u.source_platform) AS source_platform,
      coalesce(f.observed_at,u.observed_at) AS observed_at,st.usps AS text_state,
      coalesce(v.stated[1],CASE WHEN v.stated[4]='US' AND st.usps IS NULL THEN v.stated[2] END) AS text_city,
      public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(coalesce(f.listing_url,u.source_url)) AS same_url
    FROM current_vehicle v
    LEFT JOIN (
      SELECT p.vehicle_id,o.id AS observation_id,st.usps AS state_code,
        CASE WHEN left(o.county_fips,2)=st.fips AND (
          -- The source ZIP and crosswalk must agree, or the county or finer point must actually be witnessed.
          (z.state_fips=st.fips AND ((o.metadata#>>'{county_key,method}'='zip_to_fips' AND o.metadata#>>'{county_key,zip}'=postal.zip)
             OR z.county_fips=o.county_fips)) OR o.precision IN ('county','address','street','exact','gps','point')
        ) THEN o.county_fips END AS county_fips,
        CASE WHEN z.state_fips=st.fips THEN z.zcta END AS zcta,o.city,o.precision AS place_precision,
        o.source_url AS listing_url,o.source_platform,o.observed_at
      FROM public.vehicle_place_search p
      JOIN public.vehicle_location_observations o ON o.id=p.observation_id AND o.vehicle_id=p.vehicle_id
        AND o.source_type='listing' AND o.confidence>=0.5 AND coalesce(upper(o.country_code),'US') IN ('US','USA')
      CROSS JOIN LATERAL (SELECT public.map_listing_stated_place(o.location_text_raw) AS parsed) raw
      CROSS JOIN LATERAL (
        SELECT CASE WHEN o.postal_code ~ '^[0-9]{5}(-[0-9]{4})?$' THEN left(o.postal_code,5)
                    ELSE raw.parsed[3] END AS zip
      ) postal
      LEFT JOIN public.us_zctas z ON z.zcta=postal.zip AND (o.zcta IS NULL OR o.zcta=z.zcta)
        AND (raw.parsed[3] IS NULL OR raw.parsed[3]=postal.zip)
        AND jsonb_typeof(o.metadata#>'{place,dispute}') IS DISTINCT FROM 'object'
      LEFT JOIN public.us_states rs ON rs.usps=upper(btrim(o.region_code))
      LEFT JOIN public.us_states cs ON cs.fips=CASE WHEN o.precision IN ('county','address','street','exact','gps','point')
                                                      THEN left(o.county_fips,2) ELSE z.state_fips END
      CROSS JOIN LATERAL (SELECT coalesce(rs.usps,cs.usps) AS usps,coalesce(rs.fips,cs.fips) AS fips) st
      WHERE st.usps IS NOT NULL AND o.source_url ~* '^https?://[^/[:space:]@]+/[^[:space:]]+'
    ) f ON f.vehicle_id=v.id
    LEFT JOIN public.us_states st ON st.usps=upper(btrim(v.stated[2])) OR lower(st.name)=lower(btrim(v.stated[2]))
    LEFT JOIN LATERAL (
      -- A country claim without a point/region need not have a vehicle_place_search
      -- row. Never treat an extractor's default country_code as the statement.
      SELECT o.id,o.source_url,o.source_platform,o.observed_at,us.usps AS state_code,
        CASE WHEN us.usps IS NOT NULL AND (o.postal_code IS NULL OR left(o.postal_code,5)=parsed.fields[3])
          AND (o.zcta IS NULL OR o.zcta=parsed.fields[3])
          AND jsonb_typeof(o.metadata#>'{place,dispute}') IS DISTINCT FROM 'object' THEN parsed.fields[3] END AS zip,
        public.map_listing_public_city(coalesce(o.city,parsed.fields[1],CASE WHEN us.usps IS NULL THEN parsed.fields[2] END)) AS city
      FROM public.vehicle_location_observations o
      CROSS JOIN LATERAL (SELECT public.map_listing_stated_place(o.location_text_raw) AS fields) parsed
      LEFT JOIN public.us_states us ON us.usps=upper(btrim(parsed.fields[2])) OR lower(us.name)=lower(btrim(parsed.fields[2]))
      WHERE f.observation_id IS NULL AND st.usps IS NULL AND v.stated[4] IS DISTINCT FROM 'US'
        AND o.vehicle_id=v.id AND o.source_type='listing' AND o.confidence>=0.5
        AND coalesce(upper(o.country_code),'US') IN ('US','USA') AND parsed.fields[4]='US'
        AND o.region_code IS NULL AND o.county_fips IS NULL AND o.source_url ~* '^https?://[^/[:space:]@]+/[^[:space:]]+'
        AND (v.listing_url IS NULL OR public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(o.source_url))
      ORDER BY o.observed_at DESC NULLS LAST,o.id LIMIT 1
    ) u ON true
  ), selected AS (
    SELECT l.*,
      (observation_id IS NOT NULL AND ((text_state IS NULL AND stated[4] IS DISTINCT FROM 'US') OR same_url IS TRUE
        OR observed_at >= coalesce(listing_location_observed_at,listing_posted_at,'-infinity'::timestamptz))) AS use_obs
    FROM locations l WHERE observation_id IS NOT NULL OR text_state IS NOT NULL OR stated[4]='US'
  ), computed AS MATERIALIZED (
    SELECT s.id,
      CASE WHEN use_obs THEN s.state_code ELSE s.text_state END AS state,
      coalesce(CASE WHEN use_obs AND left(s.county_fips,2)=region.fips THEN s.county_fips END,
               CASE WHEN crosswalk.state_fips=region.fips AND left(crosswalk.county_fips,2)=region.fips THEN crosswalk.county_fips END) AS county_fips,
      CASE WHEN crosswalk.zcta IS NULL OR crosswalk.state_fips=region.fips THEN postal.zip END AS zip,
      public.map_listing_public_city(CASE WHEN use_obs THEN s.place_city ELSE s.text_city END) AS city,
      CASE WHEN use_obs THEN coalesce(s.place_precision,'region') WHEN postal.zip IS NOT NULL AND (crosswalk.zcta IS NULL OR crosswalk.state_fips=region.fips) THEN 'zip' WHEN public.map_listing_public_city(s.text_city) IS NULL THEN CASE WHEN s.text_state IS NULL THEN 'country' ELSE 'region' END ELSE 'city' END AS place_precision,
      CASE WHEN use_obs THEN 'listing_observation' ELSE 'listing_location_text' END AS place_basis,
      CASE WHEN canonical.slug IS NULL OR canonical.slug IN ('auction-extractor','listing-extractor')
        THEN lower(substring(CASE WHEN use_obs THEN s.observed_url ELSE s.listing_url END FROM '(?i)^https?://(?:www[.])?([^/:?#]+)'))
        ELSE canonical.slug END AS source,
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
    CROSS JOIN LATERAL (SELECT nullif(public.resolve_platform_slug(CASE WHEN use_obs THEN s.source_platform ELSE s.listing_source END),'') AS slug) canonical
    LEFT JOIN public.us_states region ON region.usps=CASE WHEN use_obs THEN s.state_code ELSE s.text_state END
    CROSS JOIN LATERAL (SELECT CASE WHEN use_obs THEN s.zcta WHEN s.text_state IS NOT NULL THEN s.stated[3] END AS zip) postal
    LEFT JOIN public.us_zctas crosswalk ON crosswalk.zcta=postal.zip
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
-- Recheck earlier pages for newly supported country text using the bounded walker.
-- County keys also became stricter, so a completed previous sweep is no longer a
-- completion witness under this rule. Prioritized cohorts can be resumed under the new rule.
-- A previous centroid-based county can never remain public while being revisited.
-- The rows are derived and the writer restores the keys supported by source ZIPs.
UPDATE public.map_listing_catalog SET county_fips=NULL,zip=NULL
WHERE coalesce(place_precision,'') NOT IN ('county','address','street','exact','gps','point')
  AND (county_fips IS NOT NULL OR zip IS NOT NULL);
DELETE FROM public.map_listing_priority;
UPDATE public.map_listing_walk SET next_block=0,ready_at=NULL WHERE singleton;
COMMIT;
