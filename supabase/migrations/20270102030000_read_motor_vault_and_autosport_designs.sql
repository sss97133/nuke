-- Read two more registered dealers that had gone quiet: Motor Vault and Autosport Designs.
--
-- WHY. Both allow readers in robots.txt, and both terms pages are blank when opened in a browser (2027-01-02), so nothing found
-- refuses one. Motor Vault's own list showed about 20 priced cars. Autosport Designs keeps some 400 pages, most of them sold, so
-- its list is read newest first. Corvette Mike was to be the third: its acceptable use policy bars automated readers.
--
-- WHAT. Rows only, as in 20270102003000: observation_sources (2 updated), listing_feeds, classified_ask_sources,
-- field_evidence_source_type_map and source_flow_rules (2 each). Parser: flowParser.ts, a row a site in flowSites.ts.
-- Reverse: supabase/sql/revert_20270102030000_read_motor_vault_and_autosport_designs.sql
BEGIN;
SET LOCAL statement_timeout = '20s';
SET LOCAL lock_timeout = '5s';

CREATE TEMP TABLE new_reads (slug text PRIMARY KEY, feed text, name text, list_url text, every_minutes integer, base_url text, page_url text, quiet_after interval, extra jsonb) ON COMMIT DROP;
INSERT INTO new_reads VALUES
    ('motor-vault', 'motor_vault', 'Motor Vault', 'https://www.motorvault.com/', 360, 'https://www.motorvault.com', 'https://www.motorvault.com/2023-porsche-911-gt3-chalk', interval '21 days', '{}'::jsonb),
    ('autosport-designs', 'autosport_designs', 'Autosport Designs', 'https://www.autosportdesigns.com/sitemap.xml', 360, 'https://www.autosportdesigns.com', 'https://www.autosportdesigns.com/used-vehicle-2006-aston-martin-v12-vanquish-s-c-2518/', interval '21 days', '{"newest_first": true}'::jsonb);

DO $sources$
DECLARE v_missing text[];
BEGIN
  SELECT array_agg(n.slug) INTO v_missing FROM new_reads n
   WHERE NOT EXISTS (SELECT 1 FROM public.observation_sources o WHERE o.slug = n.slug AND o.species::text = 'dealer');
  IF v_missing IS NOT NULL THEN RAISE EXCEPTION 'not registered as expected: %', array_to_string(v_missing, ', '); END IF;

  UPDATE public.observation_sources o
     SET base_url = coalesce(o.base_url, n.base_url),
         supported_observations = CASE WHEN 'listing' = ANY (coalesce(o.supported_observations, '{}')) THEN o.supported_observations
                                       ELSE coalesce(o.supported_observations, '{}') || 'listing'::public.observation_kind END,
         species_evidence = jsonb_build_object('examined_at', '2027-01-02', 'examined', jsonb_build_array(n.list_url, n.page_url),
           'seen', coalesce(o.species_evidence ->> 'seen', 'The seller''s own list of cars for sale, one page a car; no bids and no end time.'),
           'extractor', 'dealer_flow_v1', 'before', o.species_evidence),
         updated_at = now()
    FROM new_reads n
   WHERE o.slug = n.slug AND o.species_evidence ->> 'extractor' IS DISTINCT FROM 'dealer_flow_v1';
END
$sources$;

INSERT INTO public.listing_feeds (source_slug, display_name, feed_url, feed_type, search_criteria, enabled, poll_interval_minutes)
SELECT n.feed, n.name || ' - Cars for sale', n.list_url, 'html',
       jsonb_build_object('fetch_strategy', 'dealer_sitemap', 'alarm_after_failures', 4) || n.extra, true, n.every_minutes
  FROM new_reads n
ON CONFLICT (feed_url) DO NOTHING;

INSERT INTO public.classified_ask_sources (source_platform, observation_source_id, requires_price, admit_unpriced_with_photo, sweep_every_hours, basis)
SELECT n.name, o.id, true, true, 24, 'dealer inventory; current cars re-read every poll; unpriced asks with a photo admitted'
  FROM new_reads n JOIN public.observation_sources o ON o.slug = n.slug
ON CONFLICT (source_platform) DO NOTHING;

INSERT INTO public.field_evidence_source_type_map (raw_source_type, observation_source_slug, method, artifact_kind, provenance_role, basis, mapped_by)
SELECT n.feed, o.slug, 'listing_page', 'listing', 'asserted', 'observation_sources ' || o.slug || ' (' || o.species || '); written by extractor dealer_flow_v1',
       'migration 20270102030000_read_motor_vault_and_autosport_designs'
  FROM new_reads n JOIN public.observation_sources o ON o.slug = n.slug
ON CONFLICT (raw_source_type) DO NOTHING;

INSERT INTO public.source_flow_rules (source_key, display_name, quiet_after, basis)
SELECT regexp_replace(lower(n.slug), '[^a-z0-9]', '', 'g'), n.name, n.quiet_after,
       'A small dealer, read since 2027-01-02. First value, to be set from its own gaps.'
  FROM new_reads n
ON CONFLICT (source_key) DO NOTHING;

COMMIT;
