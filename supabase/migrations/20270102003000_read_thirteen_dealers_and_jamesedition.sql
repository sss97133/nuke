-- Read fourteen registered sources that had gone quiet: JamesEdition and thirteen dealers.
--
-- WHY. 53 sources NUKE once took cars from had none open on 2027-01-01. Most never had a reader of their own: one car or a few
-- landed by hand or from an auction site in 2025, and nothing came back for more. JamesEdition was read through a paid service
-- until 2026-04-25. Each site here was read on 2027-01-01: its robots.txt allows its car pages and no terms found refuse a
-- reader. The sites that do refuse one are not here. Cars for sale that day are in the table below.
--
-- WHAT. Rows only, no schema change. One temp table names the fourteen; from it:
--   observation_sources              14 existing rows: the listing kind, an address where there was none, the pages examined
--   listing_feeds                    14 new, each the site's own list of cars. No paid page reads
--   classified_ask_sources           14, so their cars for sale reach the classified board
--   field_evidence_source_type_map   14, so field-evidence-source-type-assay knows what the rows are
--   source_flow_rules                14, so the daily quiet-source check names one that stops
--
-- The reader is supabase/functions/_shared/flowParser.ts, with a row a site in flowSites.ts. ingest must answer dealer_flow_native
-- before the poller reads a feed; until then the poll says "blocked: native dealer intake not deployed" and writes nothing.
-- JamesEdition has no alarm_after_failures: whether it answers NUKE's own reader is not known until the first poll.
-- Reverse: supabase/sql/revert_20270102003000_read_thirteen_dealers_and_jamesedition.sql
BEGIN;
SET LOCAL statement_timeout = '20s';
SET LOCAL lock_timeout = '5s';

CREATE TEMP TABLE new_reads (slug text PRIMARY KEY, feed text, name text, list_url text, every_minutes integer, base_url text, page_url text, for_sale integer, quiet_after interval) ON COMMIT DROP;
INSERT INTO new_reads VALUES
    ('111-motorcars', 'motorcars_111', '111 Motorcars', 'https://www.111motorcars.com/sitemap-vehicle.xml.gz', 360, 'https://www.111motorcars.com', 'https://www.111motorcars.com/vehicle-details/used-1984-porsche-911-carrera-franklin-tn-id-67082178', 139, interval '14 days'),
    ('casciomotors', 'cascio_motors', 'Cascio Motors', 'https://www.casciomotors.com/sitemap-vehicle.xml.gz', 180, 'https://www.casciomotors.com', 'https://www.casciomotors.com/used-vehicles-scottsdale-az', 24, interval '21 days'),
    ('city-of-cars', 'city_of_cars', 'City of Cars', 'https://www.cityofcars.com/sitemap_inventory.xml', 360, 'https://www.cityofcars.com', 'https://www.cityofcars.com/inventory/2018-cadillac-xt5-luxury-1GYKNDRS8JZ111666', 70, interval '14 days'),
    ('garage-kept-motors', 'garage_kept_motors', 'Garage Kept Motors', 'https://www.garagekeptmotors.com/sitemap.xml', 360, 'https://www.garagekeptmotors.com', 'https://www.garagekeptmotors.com/used-vehicle-1951-hudson-hornet-c-26/', 196, interval '14 days'),
    ('blue-chip-fleet', 'blue_chip_fleet', 'Blue Chip Fleet', 'https://www.bluechipfleet.com/sitemap.xml', 360, 'https://www.bluechipfleet.com', 'https://www.bluechipfleet.com/inventory/v-ferrari-f12-tdf-tour-de-france-2017-rv11', 45, interval '21 days'),
    ('motorcars-international', 'motorcars_international', 'Motorcars International', 'https://www.motorcars-intl.com/sitemap.xml', 120, 'https://www.motorcars-intl.com', 'https://www.motorcars-intl.com/vehicle-details/2022-ferrari-f8-tributo-coupe-f5bfc3c410be4bd388b642d59270b0cb', 32, interval '21 days'),
    ('the-shop-clubs', 'the_shop_clubs', 'The Shop Clubs', 'https://autogroup.theshopclubs.com/inventory_usedcars-sitemap.xml', 720, 'https://autogroup.theshopclubs.com', 'https://autogroup.theshopclubs.com/inventory/chevrolet/corvette/501170/', 10, interval '45 days'),
    ('fantasy-junction', 'fantasy_junction', 'Fantasy Junction', 'https://fantasyjunction.com/inventory/', 180, 'https://www.fantasyjunction.com', 'https://fantasyjunction.com/inventory/1988-ferrari-testarossa-5', 37, interval '21 days'),
    ('mohr-imports', 'mohr_imports', 'Mohr Imports', 'https://www.mohrimports.com/inventory.html', 360, 'https://www.mohrimports.com', 'https://www.mohrimports.com/for-sale/porsche/2026-porsche-911-gt3-weissach-6-speed/1832.html', 34, interval '21 days'),
    ('grand-prix-classics', 'grand_prix_classics', 'Grand Prix Classics', 'https://grandprixclassics.com/inventory/cars', 720, 'https://www.grandprixclassics.com/inventory/cars', 'https://grandprixclassics.com/vehicle/2016-porsche-cayman-gt4', 16, interval '45 days'),
    ('wob', 'wob_cars', 'Wob', 'https://wobcars.com/our-inventory/', 720, 'https://wobcars.com', 'https://wobcars.com/product/2014-porsche-911-gt3-gmg-wc-package/', 9, interval '45 days'),
    ('hartek', 'hartek', 'Hartek', 'https://hartek.org/inventory', 720, 'https://hartek.org', 'https://hartek.org/2017-jeep-gr-cher-summit', 6, interval '90 days'),
    ('griots-motors', 'griots_motors', 'Griots Motors', 'https://www.griotsmotors.com/sales/inventory/', 720, 'https://www.griotsmotors.com', 'https://www.griotsmotors.com/inventory-cars/1962-jaguar-xke-series/', 2, interval '180 days'),
    ('jamesedition', 'jamesedition', 'JamesEdition', 'https://www.jamesedition.com/cars/chevrolet', 60, 'https://www.jamesedition.com/cars', 'https://www.jamesedition.com/cars/chevrolet/corvette/1998-chevrolet-corvette-coupe-2d-for-sale-17659371', 31000, interval '3 days');

DO $sources$
DECLARE v_missing text[];
BEGIN
  SELECT array_agg(n.slug) INTO v_missing FROM new_reads n
   WHERE NOT EXISTS (SELECT 1 FROM public.observation_sources o WHERE o.slug = n.slug AND o.species::text = CASE n.slug WHEN 'jamesedition' THEN 'aggregator' ELSE 'dealer' END);
  IF v_missing IS NOT NULL THEN RAISE EXCEPTION 'not registered as expected: %', array_to_string(v_missing, ', '); END IF;

  UPDATE public.observation_sources o
     SET base_url = coalesce(o.base_url, n.base_url),
         supported_observations = CASE WHEN 'listing' = ANY (coalesce(o.supported_observations, '{}')) THEN o.supported_observations
                                       ELSE coalesce(o.supported_observations, '{}') || 'listing'::public.observation_kind END,
         species_evidence = jsonb_build_object('examined_at', '2027-01-01', 'examined', jsonb_build_array(n.list_url, n.page_url),
           'seen', coalesce(o.species_evidence ->> 'seen', 'The seller''s own list of cars for sale, one page a car; no bids and no end time.'),
           'extractor', 'dealer_flow_v1', 'for_sale_then', n.for_sale, 'before', o.species_evidence),
         updated_at = now()
    FROM new_reads n
   WHERE o.slug = n.slug AND o.species_evidence ->> 'extractor' IS DISTINCT FROM 'dealer_flow_v1';
END
$sources$;

INSERT INTO public.listing_feeds (source_slug, display_name, feed_url, feed_type, search_criteria, enabled, poll_interval_minutes)
SELECT n.feed, n.name || ' - Cars for sale', n.list_url, 'html',
       jsonb_build_object('fetch_strategy', 'dealer_sitemap')
         || CASE n.slug
              WHEN 'jamesedition' THEN jsonb_build_object('rotate', jsonb_build_array(
                -- Every list page gets its turn, one a poll. Lengths as shown on 2027-01-01 for Chevrolet, room for the rest.
                jsonb_build_object('url', 'https://www.jamesedition.com/cars/chevrolet?page={page}', 'pages', 41),
                jsonb_build_object('url', 'https://www.jamesedition.com/cars/gmc?page={page}', 'pages', 5),
                jsonb_build_object('url', 'https://www.jamesedition.com/cars/ford?page={page}', 'pages', 40)))
              WHEN 'mohr-imports' THEN jsonb_build_object('alarm_after_failures', 4, 'more_urls', jsonb_build_array('https://www.mohrimports.com/inventory/2', 'https://www.mohrimports.com/inventory/3'))
              ELSE jsonb_build_object('alarm_after_failures', 4) END,
       true, n.every_minutes
  FROM new_reads n
ON CONFLICT (feed_url) DO NOTHING;

INSERT INTO public.classified_ask_sources (source_platform, observation_source_id, requires_price, admit_unpriced_with_photo, sweep_every_hours, basis)
SELECT CASE n.slug WHEN 'jamesedition' THEN 'jamesedition' ELSE n.name END, o.id, true, true, 24,
       CASE n.slug WHEN 'jamesedition' THEN 'marketplace lists read in turn; a dollar price is kept only for a car in the US; unpriced asks with a photo admitted'
                   ELSE 'dealer inventory; current cars re-read every poll; unpriced asks with a photo admitted' END
  FROM new_reads n JOIN public.observation_sources o ON o.slug = n.slug
ON CONFLICT (source_platform) DO NOTHING;

INSERT INTO public.field_evidence_source_type_map (raw_source_type, observation_source_slug, method, artifact_kind, provenance_role, basis, mapped_by)
SELECT n.feed, o.slug, 'listing_page', 'listing', 'asserted', 'observation_sources ' || o.slug || ' (' || o.species || '); written by extractor dealer_flow_v1',
       'migration 20270102003000_read_thirteen_dealers_and_jamesedition'
  FROM new_reads n JOIN public.observation_sources o ON o.slug = n.slug
ON CONFLICT (raw_source_type) DO NOTHING;

INSERT INTO public.source_flow_rules (source_key, display_name, quiet_after, basis)
SELECT regexp_replace(lower(n.slug), '[^a-z0-9]', '', 'g'), n.name, n.quiet_after,
       n.for_sale || ' cars for sale on 2027-01-01, the day its reader was written. First value, to be set from its own gaps.'
  FROM new_reads n
ON CONFLICT (source_key) DO NOTHING;

COMMIT;
