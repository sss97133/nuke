-- Additive store for weekly AEO contact enrichment, with provenance on every
-- field. The weekly discovery function stays read-only and is not changed.
-- This table is a citation log, not an outreach sender: no trigger, no cron,
-- no mail, no seed. Merging to main auto-applies this file via
-- supabase-deploy.yml.
--
-- Access: RLS enabled, no policies for anon or authenticated. service_role
-- only (bypasses RLS). Revert: DROP TABLE public.aeo_dealer_contact_enrichment;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE public.aeo_dealer_contact_enrichment (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  week_start date NOT NULL,
  source text NOT NULL,
  handle text NOT NULL,
  display_name text,
  seller_external_identity_id uuid,
  website text,
  website_source_url text,
  website_fetched_at timestamptz,
  website_match_method text,
  website_confidence text,
  email text,
  email_source_url text,
  email_fetched_at timestamptz,
  email_match_method text,
  email_confidence text,
  phone text,
  phone_source_url text,
  phone_fetched_at timestamptz,
  phone_match_method text,
  phone_confidence text,
  location text,
  location_source_url text,
  location_fetched_at timestamptz,
  location_match_method text,
  location_confidence text,
  member_page_url text,
  member_page_http_status integer,
  member_page_fetch_status text,
  member_page_fetched_at timestamptz,
  contact_status text NOT NULL,
  reachable boolean NOT NULL DEFAULT false,
  listing_status text,
  listing_matched_name text,
  listing_matched_location text,
  listing_source_url text,
  listing_official_site text,
  listing_confidence text,
  listing_why text,
  listing_notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (week_start, source, handle)
);

COMMENT ON TABLE public.aeo_dealer_contact_enrichment IS
  'Cited contact enrichment for the weekly AEO dealer queue. Provenance is required on every filled field. RLS on; service_role only. Not an outreach sender. Seeded empty.';

ALTER TABLE public.aeo_dealer_contact_enrichment ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.aeo_dealer_contact_enrichment FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.aeo_dealer_contact_enrichment TO service_role;

COMMIT;
