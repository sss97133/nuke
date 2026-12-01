-- PROPOSAL ONLY. Do not copy this file into supabase/migrations/ until it has
-- been reviewed and an explicit apply decision is made. A merge to main would
-- otherwise auto-apply any new file under supabase/migrations/ via
-- .github/workflows/supabase-deploy.yml.
--
-- Optional store for weekly AEO contact enrichment, with provenance on every
-- field (source URL, fetched_at, match method, confidence). The weekly
-- discovery function stays read-only and is not changed. This table is a
-- citation log, not an outreach sender: no trigger, no cron, no mail.
--
-- Fill it from scripts/aeo/enrich_dealer_queue.py output (COPY or INSERT)
-- after a human has reviewed the CSV. Never invent or pattern-guess an
-- email or phone. Allowed match_method values:
--   organizations_exact_name, bat_seller_monitors, bat_member_page_labeled_field.
--
-- Revert: DROP TABLE public.aeo_dealer_contact_enrichment;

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
  -- Published contact. Each value is nullable; a null means "not found", never a guess.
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
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (week_start, source, handle)
);

COMMENT ON TABLE public.aeo_dealer_contact_enrichment IS
  'v1 proposal. Cited contact enrichment for the weekly AEO dealer queue. Provenance is required on every filled field. service_role only. Not an outreach sender.';

REVOKE ALL ON TABLE public.aeo_dealer_contact_enrichment FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.aeo_dealer_contact_enrichment TO service_role;

COMMIT;
