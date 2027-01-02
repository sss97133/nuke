-- Three more sources of cars for sale: Fourbie Exchange, Maple Motors and Affordable Classics.
--
-- WHY THESE. About 35 sites were ranked on 2027-01-01 by how many cars they list that score 60 or more with compute_taste_score:
--   Fourbie Exchange       1,666 for sale; 91 of the 98 Chevrolet and GMC pages seen in its sitemap score 60 or more
--   Affordable Classics    39 for sale, 13 score 60 or more
--   Maple Motors           27 for sale, 10 score 60 or more
-- Each site's robots.txt allows the pages read here. Sites whose terms or robots.txt refuse readers were left out.
--
-- WHAT. Rows only, no schema change. Tables touched:
--   observation_sources              2 new (fourbie-exchange classifieds, maple-motors dealer); affordable-classics, registered
--                                    2026-12-09 without an address, gets its address, the listing kind and its evidence
--   listing_feeds                    1 per source, its sitemap. No paid page reads: the poller fetches these sites directly
--   classified_ask_sources           3, so their cars for sale reach the classified board
--   field_evidence_source_type_map   3, so field-evidence-source-type-assay knows what the rows are
--   source_flow_rules                3, so the daily quiet-source check names one that stops
--
-- The readers are in supabase/functions/_shared/labelledParser.ts and dealerParser.ts. ingest must answer dealer_labelled_native
-- before the poller reads a feed; until then the poll says "blocked: native dealer intake not deployed" and writes nothing.
-- Reverse: supabase/sql/revert_20270102020000_fourbie_maple_affordable_sources.sql
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '5s';

DO $registration$
BEGIN
  IF EXISTS (SELECT 1 FROM public.observation_sources
              WHERE base_url ~* '^https?://(www[.])?fourbieexchange[.]com' AND slug <> 'fourbie-exchange'
                 OR base_url ~* '^https?://(www[.])?maplemotors[.]com' AND slug <> 'maple-motors'
                 OR base_url ~* '^https?://(www[.])?affordableclassicsinc[.]com' AND slug <> 'affordable-classics') THEN
    RAISE EXCEPTION 'One of the three sites already has another canonical source; reconcile ownership before registration';
  END IF;

  INSERT INTO public.observation_sources
    (slug, display_name, category, base_url, supported_observations, species, species_set, species_evidence)
  VALUES
    ('fourbie-exchange', 'Fourbie Exchange', 'marketplace', 'https://fourbieexchange.com',
      ARRAY['listing']::public.observation_kind[], 'classifieds', ARRAY['classifieds']::public.source_species[],
      jsonb_build_object('examined_at', '2027-01-01', 'examined', jsonb_build_array(
        'https://fourbieexchange.com/listings',
        'https://fourbieexchange.com/listing/1973-chevrolet-k20-cheyenne',
        'https://fourbieexchange.com/sitemap/listings-1.xml'),
        'seen', 'Trucks and 4x4s posted by many dealers and private sellers. Each page names its seller and place, an asking price and a contact form, or says the vehicle has sold; no bids and no end time.',
        'extractor', 'dealer_labelled_v1',
        'listing_rule', 'only /listing/<slug> pages are listings')),
    ('maple-motors', 'Maple Motors', 'dealer', 'https://www.maplemotors.com',
      ARRAY['listing']::public.observation_kind[], 'dealer', ARRAY['dealer']::public.source_species[],
      jsonb_build_object('examined_at', '2027-01-01', 'examined', jsonb_build_array(
        'https://www.maplemotors.com/inventory',
        'https://www.maplemotors.com/inventory/1972-chevrolet-c-10-swb-3795',
        'https://www.maplemotors.com/sitemap.xml'),
        'seen', 'Own-site inventory of one Tennessee dealer; one page per car with a specification table, a stock number and an asking price; no bids and no end time.',
        'extractor', 'dealer_labelled_v1',
        'listing_rule', 'only /inventory/<slug> pages are listings; the sitemap lists the cars now in stock'))
  ON CONFLICT (slug) DO NOTHING;

  UPDATE public.observation_sources
     SET base_url = 'https://www.affordableclassicsinc.com',
         supported_observations = ARRAY['listing']::public.observation_kind[],
         species_evidence = jsonb_build_object('examined_at', '2027-01-01', 'examined', jsonb_build_array(
             'https://www.affordableclassicsinc.com/',
             'https://www.affordableclassicsinc.com/vehicle/1018239/1969-CHEVROLET-CAMARO-SS-396/',
             'https://www.affordableclassicsinc.com/sitemap.xml'),
           'seen', 'Own-site inventory of one Oregon dealer; one page per car with a specification table, VIN, stock number and an asking price; no bids and no end time.',
           'extractor', 'dealer_labelled_v1',
           'listing_rule', 'only /vehicle/<number>/<name>/ pages are listings',
           'before', species_evidence),
         updated_at = now()
   WHERE slug = 'affordable-classics' AND base_url IS NULL AND species = 'dealer';

  IF (SELECT count(*) FROM public.observation_sources
       WHERE 'listing' = ANY (supported_observations)
         AND (slug, base_url, species::text) IN (('fourbie-exchange', 'https://fourbieexchange.com', 'classifieds'),
           ('maple-motors', 'https://www.maplemotors.com', 'dealer'), ('affordable-classics', 'https://www.affordableclassicsinc.com', 'dealer'))) <> 3 THEN
    RAISE EXCEPTION 'An existing registration of these sources differs; preserve it for review';
  END IF;
END
$registration$;

-- Fourbie's third sitemap file holds old, sold listings and is not read. Affordable Classics asks for ten seconds between
-- requests, so the poller takes four of its pages at a time, more often.
INSERT INTO public.listing_feeds (source_slug, display_name, feed_url, feed_type, search_criteria, enabled, poll_interval_minutes)
VALUES
  ('fourbie_exchange', 'Fourbie Exchange - Every listing', 'https://fourbieexchange.com/sitemap/listings-1.xml', 'html',
    jsonb_build_object('fetch_strategy', 'dealer_sitemap',
      'more_urls', jsonb_build_array('https://fourbieexchange.com/sitemap/listings-2.xml'),
      'listing_url_regex', 'https://(?:www\.)?fourbieexchange\.com/listing/[A-Za-z0-9][A-Za-z0-9-]*',
      'alarm_after_failures', 4), true, 180),
  ('maple_motors', 'Maple Motors - Every car in stock', 'https://www.maplemotors.com/sitemap.xml', 'html',
    jsonb_build_object('fetch_strategy', 'dealer_sitemap',
      'listing_url_regex', 'https://www\.maplemotors\.com/inventory/[a-z0-9][a-z0-9-]*',
      'alarm_after_failures', 4), true, 360),
  ('affordable_classics', 'Affordable Classics - Every car in stock', 'https://www.affordableclassicsinc.com/sitemap.xml', 'html',
    jsonb_build_object('fetch_strategy', 'dealer_sitemap',
      'listing_url_regex', 'https://www\.affordableclassicsinc\.com/vehicle/[0-9]+/[A-Za-z0-9-]+',
      'alarm_after_failures', 4), true, 180)
ON CONFLICT (feed_url) DO NOTHING;

INSERT INTO public.classified_ask_sources (source_platform, observation_source_id, requires_price, admit_unpriced_with_photo, sweep_every_hours, basis)
SELECT v.platform, s.id, true, true, 24, v.basis
  FROM (VALUES
    ('Fourbie Exchange',    'fourbie-exchange',    'marketplace sitemap; preferred vehicles first, a page read again when its date moves or after 5 days; unpriced asks with a photo admitted'),
    ('Maple Motors',        'maple-motors',        'dealer inventory; current cars re-read every 6 h; unpriced asks with a photo admitted'),
    ('Affordable Classics', 'affordable-classics', 'dealer inventory; four cars re-read every 3 h, each about every 30 h; unpriced asks with a photo admitted')
  ) v(platform, slug, basis)
  JOIN public.observation_sources s ON s.slug = v.slug
ON CONFLICT (source_platform) DO NOTHING;

INSERT INTO public.field_evidence_source_type_map
  (raw_source_type, observation_source_slug, method, artifact_kind, provenance_role, basis, mapped_by)
SELECT replace(s.slug, '-', '_'), s.slug, 'listing_page', 'listing', 'asserted',
       'observation_sources ' || s.slug || ' (' || s.species || '); written by extractor dealer_labelled_v1',
       'migration 20270102020000_fourbie_maple_affordable_sources'
  FROM public.observation_sources s
 WHERE s.slug IN ('fourbie-exchange', 'maple-motors', 'affordable-classics')
ON CONFLICT (raw_source_type) DO NOTHING;

INSERT INTO public.source_flow_rules (source_key, display_name, quiet_after, basis) VALUES
  ('fourbieexchange',    'Fourbie Exchange',    interval '3 days',  'Read every 3 hours from 2027-01-01; 1,666 for sale that day. First value, to be set from its own gaps.'),
  ('maplemotors',        'Maple Motors',        interval '21 days', 'One dealer, 27 cars on 2027-01-01, so new cars are weeks apart. First value, to be set from its own gaps.'),
  ('affordableclassics', 'Affordable Classics', interval '21 days', 'One dealer, 39 cars on 2027-01-01, so new cars are weeks apart. First value, to be set from its own gaps.')
ON CONFLICT (source_key) DO NOTHING;

COMMIT;
