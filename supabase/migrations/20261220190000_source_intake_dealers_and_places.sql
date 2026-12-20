-- 20261220190000_source_intake_dealers_and_places.sql
--
-- Sources: one registry reader, the map of places, and a steady dealer intake.
--
-- 1. v_source_intake: one row per listing-bearing observation_sources row with its feeds
--    (listing_feeds, through source_alias_mapping), their health, and the vehicle_events it
--    produced in the last 24 hours and 7 days. intake_state says flowing, slowing,
--    configured_no_flow, feeds_disabled or not_ingested.
-- 2. create_organization_batch also takes latitude/longitude (COALESCE-fill) and passes any
--    candidate external_keys through (appended once per key/value). discover-osm-places uses
--    it to land OpenStreetMap car dealers, garages, restorers and parts shops by domain, with
--    the OSM element, its tags and its coordinates as an ODbL-licensed external key.
--    Rows stay is_public = false and business_type NULL, as before.
-- 3. dealer_feed_probe_candidates(): organizations with their own website, no feed on that host
--    and no probe in 30 days, dealers first. onboard-dealer-feeds probes each one and registers
--    a listing_feeds row (fetch_strategy dealer_schema_org) when a detail page carries the
--    publisher's schema.org vehicle markup.
-- 4. Two scheduled jobs: onboard-dealer-feeds every 20 minutes (6 sites a run) and
--    discover-osm-places hourly (one state a run, the one visited longest ago).
--
-- Tables touched: organizations (through create_organization_batch only), observation_sources
-- and listing_feeds (through onboard-dealer-feeds only), extraction_runs (receipts), cron.job.

BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.create_organization_batch(
  p_orgs jsonb,
  p_source_slug text,
  p_force_new boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  c_writer constant text := 'create-organization-batch';
  v_prev_writer text := current_setting('app.writer', true);
  cand jsonb;
  v_name text;
  v_host text;
  v_canon text;
  v_duns text;
  v_uei text;
  v_org_id uuid;
  v_existing_website text;
  v_created integer := 0;
  v_enriched integer := 0;
  v_conflicts integer := 0;
  v_skipped integer := 0;
  v_ext_entry jsonb;
BEGIN
  IF p_orgs IS NULL OR jsonb_typeof(p_orgs) <> 'array' THEN
    RAISE EXCEPTION 'create_organization_batch: p_orgs must be a jsonb array';
  END IF;
  IF jsonb_array_length(p_orgs) > 5000 THEN
    RAISE EXCEPTION 'create_organization_batch: batch too large (%), cap 5000', jsonb_array_length(p_orgs);
  END IF;
  IF coalesce(btrim(p_source_slug), '') = '' THEN
    RAISE EXCEPTION 'create_organization_batch: p_source_slug required';
  END IF;

  PERFORM set_config('app.writer', c_writer, true);

  FOR cand IN SELECT * FROM jsonb_array_elements(p_orgs)
  LOOP
    v_name := nullif(btrim(cand->>'business_name'), '');
    v_duns := nullif(btrim(cand->>'duns'), '');
    v_uei  := nullif(btrim(cand->>'uei'), '');

    -- Canonicalize the website to https + no-www + origin (host only).
    v_host := lower(coalesce(cand->>'website', ''));
    v_host := regexp_replace(v_host, '^https?://', '', 'i');   -- scheme
    v_host := regexp_replace(v_host, '/.*$', '');              -- path/query
    v_host := regexp_replace(v_host, ':[0-9]+$', '');          -- port
    v_host := regexp_replace(v_host, '^www\.', '');            -- www
    v_host := nullif(btrim(v_host), '');
    v_canon := CASE WHEN v_host IS NULL THEN NULL ELSE 'https://' || v_host END;

    -- A row needs a canonical key: a website or a DUNS. Name-only candidates are skipped (no create).
    IF v_canon IS NULL AND v_duns IS NULL THEN
      v_skipped := v_skipped + 1;
      CONTINUE;
    END IF;
    IF v_name IS NULL THEN
      v_skipped := v_skipped + 1;   -- business_name is NOT NULL; cannot create without it
      CONTINUE;
    END IF;

    v_org_id := NULL;
    v_existing_website := NULL;

    IF NOT p_force_new THEN
      -- 1. website variant lookup
      IF v_canon IS NOT NULL THEN
        SELECT id, website INTO v_org_id, v_existing_website FROM public.organizations
        WHERE website = ANY (ARRAY[
          v_canon, v_canon || '/',
          'http://' || v_host, 'http://' || v_host || '/',
          'https://www.' || v_host, 'https://www.' || v_host || '/',
          'http://www.' || v_host, 'http://www.' || v_host || '/'
        ])
        LIMIT 1;
      END IF;
      -- 2. DUNS lookup (only when no website match)
      IF v_org_id IS NULL AND v_duns IS NOT NULL THEN
        SELECT id, website INTO v_org_id, v_existing_website FROM public.organizations
        WHERE metadata->>'duns' = v_duns
        LIMIT 1;
        -- DUNS matched a row that already has a DIFFERENT canonical domain -> conflict, do not merge.
        IF v_org_id IS NOT NULL AND v_canon IS NOT NULL AND v_existing_website IS NOT NULL
           AND v_existing_website <> v_canon THEN
          v_conflicts := v_conflicts + 1;
          CONTINUE;
        END IF;
      END IF;
    END IF;

    v_ext_entry := jsonb_strip_nulls(jsonb_build_object(
      'duns', v_duns, 'uei', v_uei));

    IF v_org_id IS NOT NULL THEN
      -- ENRICH: COALESCE-fill nulls only; merge metadata; append external_keys; never overwrite a set field.
      UPDATE public.organizations o SET
        business_name = coalesce(o.business_name, v_name),
        website       = coalesce(o.website, v_canon),
        city          = coalesce(o.city, nullif(btrim(cand->>'city'), '')),
        state         = coalesce(o.state, nullif(btrim(cand->>'state'), '')),
        zip_code      = coalesce(o.zip_code, nullif(btrim(cand->>'zip_code'), '')),
        latitude      = coalesce(o.latitude, (cand->>'latitude')::numeric),
        longitude     = coalesce(o.longitude, (cand->>'longitude')::numeric),
        metadata = coalesce(o.metadata, '{}'::jsonb)
          || jsonb_build_object('duns', coalesce(o.metadata->>'duns', v_duns))
          || jsonb_build_object('external_keys',
               coalesce(o.metadata->'external_keys', '[]'::jsonb)
               || CASE WHEN v_duns IS NOT NULL AND NOT (coalesce(o.metadata->'external_keys','[]'::jsonb) @> jsonb_build_array(jsonb_build_object('key','duns','value',v_duns)))
                       THEN jsonb_build_array(jsonb_build_object('key','duns','value',v_duns,'source',p_source_slug,'observed_at',now()))
                       ELSE '[]'::jsonb END
               || coalesce((SELECT jsonb_agg(k) FROM jsonb_array_elements(coalesce(cand->'external_keys','[]'::jsonb)) k
                            WHERE k ? 'key' AND k ? 'value'
                              AND NOT (coalesce(o.metadata->'external_keys','[]'::jsonb)
                                       @> jsonb_build_array(jsonb_build_object('key', k->>'key', 'value', k->>'value')))), '[]'::jsonb))
      WHERE o.id = v_org_id;
      v_enriched := v_enriched + 1;
    ELSE
      -- CREATE: entity key only; is_public=false; business_type NULL; no user stamps; staged keys in metadata.
      INSERT INTO public.organizations (
        business_name, website, city, state, zip_code, country, latitude, longitude, is_public, business_type,
        discovered_via, metadata)
      VALUES (
        v_name, v_canon,
        nullif(btrim(cand->>'city'), ''), nullif(btrim(cand->>'state'), ''), nullif(btrim(cand->>'zip_code'), ''),
        coalesce(nullif(btrim(cand->>'country'), ''), 'US'),
        (cand->>'latitude')::numeric, (cand->>'longitude')::numeric,
        false, NULL,
        'declared-source:' || p_source_slug,
        jsonb_strip_nulls(jsonb_build_object(
          'duns', v_duns,
          'org_intake', jsonb_build_object('source', p_source_slug, 'created_at', now()),
          'external_keys', nullif(
            CASE WHEN v_duns IS NOT NULL OR v_uei IS NOT NULL
              THEN jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
                     'key', CASE WHEN v_duns IS NOT NULL THEN 'duns' ELSE 'uei' END,
                     'value', coalesce(v_duns, v_uei), 'source', p_source_slug,
                     'method', 'declared-source-reader@v0', 'observed_at', now(), 'trust', 'T2')))
              ELSE '[]'::jsonb END
            || coalesce((SELECT jsonb_agg(k) FROM jsonb_array_elements(coalesce(cand->'external_keys','[]'::jsonb)) k
                         WHERE k ? 'key' AND k ? 'value'), '[]'::jsonb), '[]'::jsonb))));
      v_created := v_created + 1;
    END IF;
  END LOOP;

  IF v_created + v_enriched > 0 THEN
    INSERT INTO public.write_receipts (at, tbl, op, rows, writer, db_role, app_name, txid)
    VALUES (now(), 'organizations', 'INSERT', v_created + v_enriched, c_writer, current_user,
            current_setting('application_name', true), txid_current());
  END IF;

  PERFORM set_config('app.writer', coalesce(v_prev_writer, ''), true);

  RETURN jsonb_build_object('created', v_created, 'enriched', v_enriched,
                            'conflicts', v_conflicts, 'skipped_no_key', v_skipped,
                            'input', jsonb_array_length(p_orgs));
END
$fn$;

COMMENT ON FUNCTION public.create_organization_batch(jsonb, text, boolean) IS
'Declared service-role BATCH organization creator keyed by canonical domain (migrations 20261007130000, 20261220190000). Per candidate {business_name, website, city, state, zip_code, country, latitude, longitude, duns, uei, external_keys[]}: canonicalizes website to https+no-www+origin, looks up by website variants then metadata.duns, and either COALESCE-fills an existing row (never overwriting a set field, coordinates included; merges metadata; appends external_keys once per key/value) or inserts the entity key (business_name NOT NULL, is_public=false, business_type NULL, discovered_via=declared-source:<slug>, no user stamps, DUNS/UEI and passed external keys staged in metadata.external_keys). A candidate with neither website nor DUNS, or no business_name, is skipped. A DUNS matching a row with a different canonical domain counts a conflict and is left untouched. force_new bypasses the lookup. One write_receipts row per call. SECURITY INVOKER; EXECUTE service_role only. Returns {created, enriched, conflicts, skipped_no_key, input}.';

CREATE OR REPLACE FUNCTION public.dealer_feed_probe_candidates(p_limit integer DEFAULT 8)
RETURNS TABLE(organization_id uuid, business_name text, website text, source_slug text, inventory_hint text)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $fn$
  WITH fed AS (
    SELECT DISTINCT lower(regexp_replace(coalesce(nullif(f.search_criteria->>'host', ''),
             split_part(regexp_replace(f.feed_url, '^https?://', '', 'i'), '/', 1)), '^www\.', '')) AS host
    FROM public.listing_feeds f
  ), probed AS (
    SELECT DISTINCT r.metadata->>'organization_id' AS org_id
    FROM public.extraction_runs r
    WHERE r.source = 'dealer-feed-probe' AND r.started_at > now() - interval '30 days'
  ), orgs AS (
    SELECT o.id, coalesce(o.business_name, o.name) AS business_name, o.website, o.inventory_url, o.business_type,
           lower(regexp_replace(split_part(regexp_replace(o.website, '^https?://', '', 'i'), '/', 1), '^www\.', '')) AS host
    FROM public.organizations o
    WHERE o.website ~* '^(https?://)?[a-z0-9.-]+\.[a-z]{2,}'
      AND coalesce(o.status, 'active') <> 'inactive'
      AND (o.business_type IS NULL
           OR o.business_type IN ('dealer', 'other', 'restoration_shop', 'performance_shop', 'builder', 'garage', 'auction_house', 'marketplace'))
  )
  SELECT o.id, o.business_name, o.website, os.slug, coalesce(o.inventory_url, ss.inventory_url)
  FROM orgs o
  LEFT JOIN LATERAL (SELECT s.slug FROM public.observation_sources s WHERE s.business_id = o.id ORDER BY s.created_at LIMIT 1) os ON true
  LEFT JOIN LATERAL (SELECT s.inventory_url FROM public.scrape_sources s WHERE s.business_id = o.id AND s.inventory_url IS NOT NULL LIMIT 1) ss ON true
  WHERE o.host <> '' AND o.business_name IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM fed WHERE fed.host = o.host)
    AND NOT EXISTS (SELECT 1 FROM probed WHERE probed.org_id = o.id::text)
  ORDER BY (o.business_type = 'dealer') DESC NULLS LAST, (coalesce(o.inventory_url, ss.inventory_url) IS NOT NULL) DESC, o.id
  LIMIT greatest(1, least(coalesce(p_limit, 8), 50));
$fn$;

COMMENT ON FUNCTION public.dealer_feed_probe_candidates(integer) IS
'Organizations whose own website has no listing_feeds row on its host and no dealer-feed-probe receipt in 30 days; dealers and sites with a known inventory URL first. Read by onboard-dealer-feeds (migration 20261220190000).';

REVOKE ALL ON FUNCTION public.dealer_feed_probe_candidates(integer) FROM PUBLIC;
DO $grants$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN REVOKE ALL ON FUNCTION public.dealer_feed_probe_candidates(integer) FROM anon; END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN REVOKE ALL ON FUNCTION public.dealer_feed_probe_candidates(integer) FROM authenticated; END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN GRANT EXECUTE ON FUNCTION public.dealer_feed_probe_candidates(integer) TO service_role; END IF;
END $grants$;

CREATE OR REPLACE VIEW public.v_source_intake WITH (security_invoker = true) AS
WITH feeds AS (
  SELECT coalesce(nullif(f.search_criteria->>'observation_source_slug', ''), am.canonical_slug, f.source_slug) AS src,
         count(*) AS feeds,
         count(*) FILTER (WHERE f.enabled) AS enabled,
         count(*) FILTER (WHERE f.enabled AND f.last_polled_at > now() - interval '24 hours' AND coalesce(f.error_count, 0) = 0) AS healthy_24h,
         count(*) FILTER (WHERE f.enabled AND coalesce(f.error_count, 0) > 0) AS erroring,
         max(f.last_polled_at) AS last_polled_at,
         (array_agg(f.last_error ORDER BY f.last_polled_at DESC NULLS LAST) FILTER (WHERE f.last_error IS NOT NULL))[1] AS last_error,
         array_agg(DISTINCT coalesce(f.search_criteria->>'event_name', f.source_slug)) AS event_labels
  FROM public.listing_feeds f
  LEFT JOIN public.source_alias_mapping am ON am.raw_value = lower(f.source_slug)
  GROUP BY 1
), flow AS MATERIALIZED (
  SELECT coalesce(am.canonical_slug, e.source_platform) AS src, e.source_platform,
         count(*) FILTER (WHERE e.created_at > now() - interval '24 hours') AS n24, count(*) AS n7
  FROM public.vehicle_events e
  LEFT JOIN public.source_alias_mapping am ON am.raw_value = lower(e.source_platform)
  WHERE e.created_at > now() - interval '7 days'
  GROUP BY 1, 2
)
SELECT o.slug, o.display_name, o.category::text AS category, o.species::text AS species, o.base_url, o.regions_covered,
       o.business_id AS organization_id,
       coalesce(f.feeds, 0) AS feeds, coalesce(f.enabled, 0) AS feeds_enabled,
       coalesce(f.healthy_24h, 0) AS feeds_healthy_24h, coalesce(f.erroring, 0) AS feeds_erroring,
       f.last_polled_at, f.last_error,
       coalesce(fl.n24, 0) AS listings_24h, coalesce(fl.n7, 0) AS listings_7d,
       CASE WHEN coalesce(fl.n24, 0) > 0 THEN 'flowing'
            WHEN coalesce(fl.n7, 0) > 0 THEN 'slowing'
            WHEN coalesce(f.enabled, 0) > 0 THEN 'configured_no_flow'
            WHEN coalesce(f.feeds, 0) > 0 THEN 'feeds_disabled'
            ELSE 'not_ingested' END AS intake_state
FROM public.observation_sources o
LEFT JOIN feeds f ON regexp_replace(lower(f.src), '[-_]', '', 'g') = regexp_replace(lower(o.slug), '[-_]', '', 'g')
LEFT JOIN LATERAL (
  SELECT sum(x.n24) AS n24, sum(x.n7) AS n7 FROM flow x
  WHERE regexp_replace(lower(x.src), '[-_]', '', 'g') = regexp_replace(lower(o.slug), '[-_]', '', 'g')
     OR x.source_platform = ANY (coalesce(f.event_labels, '{}'::text[]))
     OR x.source_platform = o.display_name
     OR lower(x.source_platform) = lower(o.slug)
) fl ON true
WHERE o.category::text IN ('auction', 'marketplace', 'classifieds', 'dealer', 'aggregator', 'shop');

COMMENT ON VIEW public.v_source_intake IS
'Source registry reader (migration 20261220190000): each listing-bearing observation_sources row with its listing_feeds (matched by slug, source_alias_mapping or the feed''s observation_source_slug), feed health, and vehicle_events created from it in the last 24 hours and 7 days. intake_state: flowing (events in 24h), slowing (7d only), configured_no_flow (enabled feeds, no events), feeds_disabled, not_ingested. Legacy duplicate slugs (cars-and-bids / cars_and_bids) read the same flow.';

REVOKE ALL ON public.v_source_intake FROM anon;
GRANT SELECT ON public.v_source_intake TO authenticated, service_role;

DO $$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname IN ('onboard-dealer-feeds', 'discover-osm-places');
  PERFORM cron.schedule('onboard-dealer-feeds', '7-59/20 * * * *',
    $cmd$SELECT net.http_post(url := get_service_url() || '/functions/v1/onboard-dealer-feeds',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
      body := '{"limit": 6}'::jsonb, timeout_milliseconds := 150000);$cmd$);
  PERFORM cron.schedule('discover-osm-places', '37 * * * *',
    $cmd$SELECT net.http_post(url := get_service_url() || '/functions/v1/discover-osm-places',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
      body := '{}'::jsonb, timeout_milliseconds := 150000);$cmd$);
END $$;

SELECT public.job_registry_register(
  'onboard-dealer-feeds', 'skylar',
  'Probes six organization websites a run for an inventory page whose detail pages carry schema.org vehicle markup, and registers each one found as a dealer_schema_org listing feed that poll-listing-feeds then visits daily.',
  2000, 3, 0.5, interval '24 hours', 0.01,
  'No finished runs (the job is new, 2026-12-20). The cron command only posts to the edge function through pg_net, which returns at once; 3 runs an hour. Failure rate 0.5 because an edge timeout is not a database failure. One percent of cron time until job_run_hourly has a week.',
  'source-intake migration 20261220190000', false, 3,
  'supabase/migrations/20261220190000_source_intake_dealers_and_places.sql')
 WHERE NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'onboard-dealer-feeds');

SELECT public.job_registry_register(
  'discover-osm-places', 'skylar',
  'One OpenStreetMap Overpass query a run for the US state visited longest ago: car dealers, garages, restorers and parts shops with their own website, landed through create_organization_batch.',
  2000, 1, 0.5, interval '24 hours', 0.01,
  'No finished runs (the job is new, 2026-12-20). The cron command only posts to the edge function through pg_net; one run an hour, so all 51 states in about two days and each revisited every two days. One percent of cron time until job_run_hourly has a week.',
  'source-intake migration 20261220190000', false, 3,
  'supabase/migrations/20261220190000_source_intake_dealers_and_places.sql')
 WHERE NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'discover-osm-places');

COMMIT;
