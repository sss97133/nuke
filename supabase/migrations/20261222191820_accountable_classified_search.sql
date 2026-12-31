-- Existing Search, same source and role boundaries. No new job or refresh.
-- The old signature and saved-search caller keep every column in order.
-- The additional, fully specified signature makes evidence, place, driving,
-- seller-posted time and order usable in the same paged search.
-- Rollback: supabase/rollbacks/20261222191820_accountable_classified_search_down.sql
BEGIN;
SET LOCAL lock_timeout = '4s';
DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid =
    'public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer)'::regprocedure)
      IS DISTINCT FROM '1a675af76051e02ca42064e231c86e28' THEN
    RAISE EXCEPTION 'Rebase on the current band reader';
  END IF;
  IF to_regprocedure('public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean)') IS NOT NULL THEN
    RAISE EXCEPTION 'The evidence signature already exists';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.search_vehicles_in_band(
  p_price_min numeric,
  p_price_max numeric,
  p_sources text[],
  p_year_min integer,
  p_year_max integer,
  p_query text,
  p_require_running boolean,
  p_exclude_needs_work boolean,
  p_limit integer,
  p_offset integer,
  p_state text,
  p_sort text,
  p_photos_only boolean,
  p_posted_since timestamptz,
  p_require_driving boolean
) RETURNS TABLE (
  vehicle_id uuid,
  year integer,
  make text,
  model text,
  "trim" text,
  mileage integer,
  display_price numeric,
  asking_price numeric,
  discovery_source text,
  city text,
  state text,
  listing_location text,
  latitude double precision,
  longitude double precision,
  place_basis text,
  primary_image_url text,
  has_photos boolean,
  nuke_estimate numeric,
  deal_score numeric,
  deal_score_label text,
  feed_rank_score numeric,
  listing_started_at timestamptz,
  listing_clock_source text,
  days_on_market numeric,
  runs_and_drives boolean,
  needs_work boolean,
  needs_tires boolean,
  parts_or_bait boolean,
  title_issue boolean,
  condition_text_present boolean,
  cohort_n bigint,
  cohort_median_price double precision,
  cohort_median_days_on_market double precision,
  price_vs_cohort_median numeric,
  total_count bigint,
  price_source text,
  listing_url text,
  running_phrase text,
  condition_field text,
  native_listing_id text,
  listing_event_id uuid,
  listing_status text,
  last_recorded_at timestamptz,
  driving_phrase text,
  negotiation_phrase text,
  concern_phrase text
)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $fn$
  WITH band AS MATERIALIZED (
    SELECT s.*,
      (s.discovery_source IN ('facebook_marketplace', 'craigslist')) IS TRUE AS classified,
      round((extract(epoch FROM (coalesce(s.listing_ended_at, now()) - s.listing_started_at)) / 86400.0)::numeric, 1) AS days_on_market_calc
    FROM public.mv_vehicle_search_feed s
    WHERE s.is_for_sale IS TRUE AND s.display_price > 0
      AND (p_price_min IS NULL OR s.display_price >= p_price_min)
      AND (p_price_max IS NULL OR s.display_price <= p_price_max)
      AND (p_sources IS NULL OR cardinality(p_sources) = 0 OR s.discovery_source = ANY (p_sources))
      AND (p_year_min IS NULL OR s.year >= p_year_min)
      AND (p_year_max IS NULL OR s.year <= p_year_max)
      AND (nullif(btrim(p_query),'') IS NULL OR strpos(s.search_text, lower(btrim(p_query))) > 0)
      -- The older folded flag misses literal phrases such as "running and driving".
      AND (s.discovery_source IN ('facebook_marketplace','craigslist') OR NOT coalesce(p_require_running, false) OR s.runs_and_drives)
      AND (NOT coalesce(p_exclude_needs_work, false) OR NOT (s.needs_work OR s.parts_or_bait))
      AND (nullif(btrim(p_state), '') IS NULL OR upper(s.state) = upper(btrim(p_state)))
      AND (NOT coalesce(p_photos_only, false) OR s.has_photos AND nullif(btrim(s.primary_image_url), '') IS NOT NULL)
      AND (p_posted_since IS NULL OR (
        s.listing_clock_source IN ('vehicles.listing_posted_at', 'marketplace_listings.listing_created_at', 'vehicle_events.metadata.listing_posted_at')
        AND s.listing_started_at BETWEEN p_posted_since AND now()))
      AND ((s.discovery_source IN ('facebook_marketplace','craigslist')) IS NOT TRUE OR (
        s.price_source = 'asking_price' AND s.asking_price = s.display_price
        AND s.listing_ended_at IS NULL AND s.listing_url IS NOT NULL))
  ),
  -- The feed supplies the indexed price slice. Recheck the surviving ads
  -- against the existing source-specific expiry clock and the exact episode.
  -- A changed price, replaced page or closed ad waits for the next fold.
  episodes AS MATERIALIZED (
    SELECT s.vehicle_id, e.id AS listing_event_id, e.event_status::text AS listing_status,
      f.witnessed_at AS last_recorded_at,
      CASE WHEN s.discovery_source = 'facebook_marketplace' THEN
        substring(public.canonical_listing_url(s.listing_url) FROM '^https://facebook\.com/marketplace/item/([0-9]+)$')
      ELSE coalesce(public.craigslist_post_id(s.listing_url),
        substring(s.listing_url FROM '^https://(?:www\.)?craigslist\.org/view/d/[^/?#]+/([a-zA-Z0-9]+)(?:[?#/]|$)')) END AS page_id,
      CASE WHEN e.source_listing_id ~ '^[0-9]{6,24}$' THEN e.source_listing_id END AS post_id,
      v.listing_title AS headline,
      CASE WHEN v.description_generated_at IS NULL THEN v.description END AS description
    FROM band s
    JOIN LATERAL (
      SELECT x.event_id, x.witnessed_at FROM public.classified_asks_live x
      WHERE x.vehicle_id = s.vehicle_id AND x.source_platform = s.discovery_source AND x.live_until > now()
        AND x.current_price = s.display_price
      LIMIT 1
    ) f ON true
    JOIN LATERAL (
      SELECT a.id, a.event_status, a.source_listing_id
      FROM public.vehicle_events a
      WHERE a.id = f.event_id AND a.vehicle_id = s.vehicle_id AND a.event_type = 'listing'
        AND a.source_platform = s.discovery_source AND a.source_url = s.listing_url
        AND a.event_status = 'active' AND a.ended_at IS NULL AND a.sold_at IS NULL
        AND a.current_price = s.display_price
      LIMIT 1
    ) e ON true
    JOIN LATERAL (
      SELECT x.id, x.listing_title, x.description, x.description_generated_at
      FROM public.vehicles x
      WHERE x.id = s.vehicle_id AND x.is_public IS TRUE AND x.deleted_at IS NULL
        AND x.merged_into_vehicle_id IS NULL AND x.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND x.is_for_sale IS TRUE AND x.asking_price = s.display_price
        -- Preserve the case of the opaque Craigslist /view token.
        AND CASE WHEN s.discovery_source = 'craigslist' THEN
          regexp_replace(x.listing_url, '^https://www\.', 'https://') =
          regexp_replace(s.listing_url, '^https://www\.', 'https://')
          ELSE public.canonical_listing_url(x.listing_url) = public.canonical_listing_url(s.listing_url) END
      LIMIT 1
    ) v ON true
    WHERE s.classified
      AND (NOT (coalesce(p_require_running, false) OR coalesce(p_require_driving, false))
        OR concat_ws(' ',v.listing_title, left(v.description, 20000)) ~* '\y(runs|running|drives|starts)\y')
  ),
  -- Reuse the condition reader, and return bounded, literal phrases from
  -- seller text. A request to trade for a daily driver is not such evidence.
  interpreted AS MATERIALIZED (
    SELECT ep.vehicle_id, ep.listing_event_id, ep.listing_status, ep.last_recorded_at,
      ep.page_id, coalesce(ep.post_id,ep.page_id) AS native_id,
      CASE WHEN ep.headline IS NOT NULL THEN public.running_condition_match(ep.headline, true) END AS title_match,
      public.running_condition_match(left(ep.description, 20000), false) AS body_match,
      substring(ep.headline FROM '(?i)\y(runs (?:good|strong|perfect(?:ly)?|excellent)|drives good|starts and drives|running & driving)\y') AS extra_title,
      substring(left(ep.description, 20000) FROM '(?i)\y(runs (?:good|strong|perfect(?:ly)?|excellent)|drives good|starts and drives|running & driving)\y') AS extra_body,
      substring(ad.words FROM '(?i)\y((?:starts, )?runs,? (?:and|&) drives|running (?:and|&) driving|starts and drives|drives (?:good|great|well|excellent)|i drive (?:it|this|her)(?: to work| daily| every day)?|driven daily|gets driven (?:almost )?daily)\y') AS driving,
      substring(ad.words FROM '(?i)\y(price (?:is )?firm|firm (?:on price|price)|or best offer|o\.?b\.?o|open to offers|no offers|no haggle|(?:not |non[- ]?)?negotiable)\y') AS terms,
      -- Strip the negation with the verb so a later positive "needs" still wins.
      substring(regexp_replace(ad.words,
        '\y(?:do(?:es)?n[''’]?t|does not|do not|will not|won[''’]?t|no longer|never) (?:currently )?needs?\y',
        '', 'gi') FROM '(?i)\y((?:needs?|will need) (?:some |a |new |front |rear |a new )?(?:tires?|brakes?|brake (?:adjustment|work|pads)|master cylinder|clutch|transmission|engine|motor|battery|work|tlc|towed|to be towed)|(?:must|should) be (?:towed|trailered)|(?:bad|worn|slipping) (?:clutch|transmission)|hard to put in gear|clutch is worn|project (?:truck|car|vehicle)|(?:not |isn[''’]?t )road[ -]?worthy|prone to stalling|overheats|no brakes|parts only|for parts|non[ -]?running|does not (?:drive|run|start))\y') AS repair,
      substring(ad.words FROM '(?i)\y((?:body|interior|paint) (?:is )?rough|has (?:some )?rust|rust (?:on|in) (?:the )?(?:body|frame|floor|rockers?|fenders?)|no title|salvage title|rebuilt title|bill of sale only|needs paint)\y') AS caution,
      ad.words ~* '\y((?:do(?:es)?n[''’]?t|does not|won[''’]?t|will not|cannot|can[''’]?t|no longer|not|never) (?:currently |yet )?(?:run|runs|drive|drives|start|running|driving|(?:a )?turn[ -]?key|road[ -]?(?:ready|worthy))|(?:won[''’]?t|doesn[''’]?t|does not) (?:shift|move)|(?:trade (?:for|toward)|looking for|want(?:ed)?|seek(?:ing)?) [^.?!]{0,80}(?:runs|drives|running and driving)|(?:used to|last time) (?:runs|drives)|(?:runs|drives) (?:and|&) (?:drives|runs) (?:poorly|bad(?:ly)?|terribly)|(?:must|needs? to|has to|should) be (?:towed|trailered)|yard truck)\y'
        AS contradicted
    FROM episodes ep
    CROSS JOIN LATERAL (
      SELECT concat_ws(E'\n', ep.headline, left(ep.description, 20000)) AS words OFFSET 0
    ) ad
    WHERE ep.page_id IS NOT NULL
      AND (ep.post_id IS NULL OR ep.page_id !~ '^[0-9]+$' OR ep.page_id = ep.post_id)
  ),
  proof AS (
    SELECT i.vehicle_id, i.listing_event_id, i.listing_status, i.last_recorded_at,
      i.page_id, i.native_id, i.driving, i.terms, i.repair, i.caution,
      CASE WHEN NOT i.contradicted
        AND coalesce(i.title_match[1], 'running') = 'running'
        AND coalesce(i.body_match[1], 'running') = 'running'
        THEN coalesce(i.title_match[2], i.body_match[2], i.extra_title, i.extra_body) END AS claim,
      CASE WHEN i.title_match[2] IS NOT NULL OR (i.body_match[2] IS NULL AND i.extra_title IS NOT NULL)
        THEN 'vehicles.listing_title' ELSE 'vehicles.description' END AS cited_from
    FROM interpreted i
  ),
  candidates AS MATERIALIZED (
    SELECT s.*, ep.listing_event_id, ep.listing_status, ep.last_recorded_at, ep.native_id, ep.claim, ep.cited_from,
      ep.driving, ep.terms, ep.repair, ep.caution,
      row_number() OVER (
        PARTITION BY s.discovery_source, coalesce(ep.native_id, s.vehicle_id::text)
        ORDER BY ep.last_recorded_at DESC NULLS LAST, s.has_photos DESC NULLS LAST, s.feed_rank_score DESC NULLS LAST, s.vehicle_id
      ) AS copy,
      row_number() OVER (
        PARTITION BY s.discovery_source, coalesce(ep.page_id, s.vehicle_id::text)
        ORDER BY ep.last_recorded_at DESC NULLS LAST, s.has_photos DESC NULLS LAST, s.feed_rank_score DESC NULLS LAST, s.vehicle_id
      ) AS same_page
    FROM band s
    LEFT JOIN proof ep ON ep.vehicle_id = s.vehicle_id
    WHERE NOT s.classified OR ep.native_id IS NOT NULL
  ),
  cand AS MATERIALIZED (
    SELECT c.*, ARRAY[upper(c.make),upper(c.model)] AS model_key
    FROM candidates c
    WHERE c.copy = 1 AND c.same_page = 1 AND (NOT c.classified OR NOT coalesce(p_require_running, false) OR c.claim IS NOT NULL)
      AND (NOT coalesce(p_require_driving, false) OR c.claim IS NOT NULL AND c.driving IS NOT NULL)
      AND (NOT coalesce(p_exclude_needs_work, false) OR c.repair IS NULL)
  ),
  cohort AS MATERIALIZED (
    SELECT c.model_key, count(*) AS cohort_n,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY c.display_price) AS cohort_median_price,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY c.days_on_market_calc) AS cohort_median_days_on_market
    FROM cand c GROUP BY c.model_key
  ),
  total AS MATERIALIZED (SELECT count(*) AS total_count FROM cand)

  SELECT
    c.vehicle_id, c.year, c.make, c.model, c."trim", c.mileage,
    c.display_price, c.asking_price, c.discovery_source,
    c.city, c.state, c.listing_location,
    c.latitude, c.longitude, c.place_basis,
    c.primary_image_url, c.has_photos,
    c.nuke_estimate, c.deal_score, c.deal_score_label, c.feed_rank_score,
    c.listing_started_at, c.listing_clock_source, c.days_on_market_calc,
    CASE WHEN c.classified THEN c.claim IS NOT NULL ELSE c.runs_and_drives END, (c.needs_work OR c.repair IS NOT NULL), c.needs_tires, c.parts_or_bait, c.title_issue,
    c.condition_text_present,
    co.cohort_n, co.cohort_median_price, co.cohort_median_days_on_market,
    (c.display_price - co.cohort_median_price::numeric) AS price_vs_cohort_median,
    t.total_count,
    c.price_source, c.listing_url,
    c.claim, CASE WHEN c.claim IS NOT NULL THEN c.cited_from END, c.native_id,
    c.listing_event_id, c.listing_status, c.last_recorded_at,
    CASE WHEN c.claim IS NOT NULL THEN c.driving END, c.terms, coalesce(c.repair, c.caution)
  FROM cand c
  JOIN cohort co ON co.model_key = c.model_key
  CROSS JOIN total t
  ORDER BY
    CASE WHEN p_sort = 'newest' AND c.listing_clock_source IN
      ('vehicles.listing_posted_at','marketplace_listings.listing_created_at','vehicle_events.metadata.listing_posted_at')
      THEN c.listing_started_at END DESC NULLS LAST,
    CASE WHEN p_sort = 'lowest' THEN c.display_price END,
    c.feed_rank_score DESC NULLS LAST, c.listing_started_at DESC NULLS LAST, c.vehicle_id
  LIMIT least(greatest(coalesce(p_limit, 100), 1), 500)
  OFFSET greatest(coalesce(p_offset, 0), 0);
$fn$;

REVOKE ALL ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean) IS
  'One active classified page per native listing with price and source checks, bounded seller phrases and a last sighting. Classifications reflect the ad. They do not prove mechanical condition or current availability. Cohorts are asking listings inside the filters. Nonclassified feeds keep their existing semantics.';

CREATE OR REPLACE FUNCTION public.search_vehicles_in_band(
  p_price_min numeric DEFAULT NULL,
  p_price_max numeric DEFAULT NULL,
  p_sources text[] DEFAULT NULL,
  p_year_min integer DEFAULT NULL,
  p_year_max integer DEFAULT NULL,
  p_query text DEFAULT NULL,
  p_require_running boolean DEFAULT false,
  p_exclude_needs_work boolean DEFAULT false,
  p_limit integer DEFAULT 100,
  p_offset integer DEFAULT 0
) RETURNS TABLE (
  vehicle_id uuid,
  year integer,
  make text,
  model text,
  "trim" text,
  mileage integer,
  display_price numeric,
  asking_price numeric,
  discovery_source text,
  city text,
  state text,
  listing_location text,
  latitude double precision,
  longitude double precision,
  place_basis text,
  primary_image_url text,
  has_photos boolean,
  nuke_estimate numeric,
  deal_score numeric,
  deal_score_label text,
  feed_rank_score numeric,
  listing_started_at timestamptz,
  listing_clock_source text,
  days_on_market numeric,
  runs_and_drives boolean,
  needs_work boolean,
  needs_tires boolean,
  parts_or_bait boolean,
  title_issue boolean,
  condition_text_present boolean,
  cohort_n bigint,
  cohort_median_price double precision,
  cohort_median_days_on_market double precision,
  price_vs_cohort_median numeric,
  total_count bigint,
  price_source text,
  listing_url text
)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $fn$
  SELECT
    b.vehicle_id, b.year, b.make, b.model, b."trim",
    b.mileage, b.display_price, b.asking_price, b.discovery_source, b.city,
    b.state, b.listing_location, b.latitude, b.longitude, b.place_basis,
    b.primary_image_url, b.has_photos, b.nuke_estimate, b.deal_score, b.deal_score_label,
    b.feed_rank_score, b.listing_started_at, b.listing_clock_source, b.days_on_market, b.runs_and_drives,
    b.needs_work, b.needs_tires, b.parts_or_bait, b.title_issue, b.condition_text_present,
    b.cohort_n, b.cohort_median_price, b.cohort_median_days_on_market, b.price_vs_cohort_median, b.total_count,
    b.price_source, b.listing_url
  FROM public.search_vehicles_in_band(
    p_price_min, p_price_max, p_sources, p_year_min, p_year_max, p_query,
    p_require_running, p_exclude_needs_work, p_limit, p_offset,
    NULL::text, 'rank'::text, false, NULL::timestamptz, false
  ) AS b;
$fn$;
COMMENT ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer) IS
  'Compatibility projection of the band search, including for run_saved_vehicle_search. Classified results require current matching asks. A seller phrase supports a running claim. The driving filter and literal phrases are available in the longer signature.';

COMMIT;
