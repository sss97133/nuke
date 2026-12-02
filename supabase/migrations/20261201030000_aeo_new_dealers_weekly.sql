-- Weekly new-dealer discovery queue and rate view (AEO outbound).
--
-- Read-only: CREATE FUNCTION / VIEW only. No table, policy, trigger, index, cron
-- job or data change. SECURITY INVOKER so table RLS applies; EXECUTE / SELECT
-- revoked from PUBLIC, anon and authenticated because rows can carry org email
-- and phone. service_role (and the owner) can call them.
--
-- First-seen is computed from public.auction_events only, back to 2025-01-01:
--   * BaT: dedup on seller_external_identity_id; also exclude a handle that
--     appears earlier as auction_events.seller_name on a row with a null
--     external id (seller_name is the filled identity field; bat_listings.
--     seller_username stopped being written around 2026-03 and is not used).
--   * Cars & Bids: dedup on lower(btrim(seller_name)). That source has no
--     listings after 2026-10-19 (a one-off backfill), so the branch returns no
--     rows until ingest resumes.
-- seller_type is populated from about the week of 2026-10-19; earlier weeks
-- are mostly untyped and the dealer queue is empty then.
-- Vehicle URLs are the public canonical face: https://nuke.ag/vehicle/:id
-- Contact is copied only from an exact organizations name / business_name or
-- bat_seller_monitors.seller_username match; otherwise contact_status is
-- needs_enrichment and the contact columns are null. Never invented.
--
-- Contract: SELECT * FROM public.aeo_new_dealers_weekly('2026-11-30');
--           SELECT * FROM public.aeo_new_seller_weekly_rates;
-- Revert: DROP VIEW public.aeo_new_seller_weekly_rates;
--         DROP FUNCTION public.aeo_new_seller_weekly_rates(date, date);
--         DROP FUNCTION public.aeo_new_dealers_weekly(date);

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.aeo_new_dealers_weekly(p_week_start date)
RETURNS TABLE (
  week_start date,
  source text,
  handle text,
  display_name text,
  seller_external_identity_id uuid,
  first_seen timestamptz,
  seller_type text,
  vehicle_id uuid,
  vehicle_year integer,
  vehicle_make text,
  vehicle_model text,
  vehicle_url text,
  organization_id uuid,
  website text,
  email text,
  phone text,
  contact_status text,
  contact_match_via text
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $fn$
  WITH
  bounds AS (
    SELECT d AS week_start,
           d::timestamp AT TIME ZONE 'UTC' AS week_from,
           (d + 7)::timestamp AT TIME ZONE 'UTC' AS week_to
    FROM (SELECT date_trunc('week', coalesce(p_week_start, (
                   CURRENT_TIMESTAMP AT TIME ZONE 'UTC'
                 )::date)::timestamp)::date AS d) s
  ),
  bat_window AS (
    SELECT ae.seller_external_identity_id,
           min(ae.auction_end_date) AS window_first,
           bool_or(ae.seller_type = 'dealer') AS any_dealer,
           bool_or(ae.seller_type = 'private') AS any_private,
           min(lower(btrim(ae.seller_name)))
             FILTER (WHERE ae.seller_name IS NOT NULL AND btrim(ae.seller_name) <> '')
             AS seller_name_key
    FROM public.auction_events ae
    JOIN bounds b ON true
    WHERE ae.source = 'bat'
      AND ae.auction_end_date >= b.week_from
      AND ae.auction_end_date < b.week_to
      AND ae.seller_external_identity_id IS NOT NULL
    GROUP BY 1
  ),
  bat_handles AS (
    SELECT w.*, lower(btrim(ei.handle)) AS handle, ei.handle AS display_name
    FROM bat_window w
    JOIN public.external_identities ei ON ei.id = w.seller_external_identity_id
  ),
  bat_prior_ids AS (
    SELECT DISTINCT ae.seller_external_identity_id
    FROM public.auction_events ae
    JOIN bounds b ON true
    WHERE ae.seller_external_identity_id IN (SELECT seller_external_identity_id FROM bat_window)
      AND ae.auction_end_date >= TIMESTAMPTZ '2025-01-01 00:00:00+00'
      AND ae.auction_end_date < b.week_from
  ),
  bat_prior_open_names AS (
    SELECT DISTINCT lower(btrim(ae.seller_name)) AS handle
    FROM public.auction_events ae
    JOIN bounds b ON true
    WHERE ae.source = 'bat'
      AND ae.seller_name IS NOT NULL AND btrim(ae.seller_name) <> ''
      AND ae.seller_external_identity_id IS NULL
      AND ae.auction_end_date >= TIMESTAMPTZ '2025-01-01 00:00:00+00'
      AND ae.auction_end_date < b.week_from
  ),
  bat_dealers AS (
    SELECT h.seller_external_identity_id,
           h.handle,
           h.display_name,
           h.window_first AS first_seen,
           CASE WHEN coalesce(h.any_private, false) THEN 'dealer+private' ELSE 'dealer' END AS seller_type
    FROM bat_handles h
    LEFT JOIN bat_prior_ids p ON p.seller_external_identity_id = h.seller_external_identity_id
    LEFT JOIN bat_prior_open_names n ON n.handle IN (h.handle, h.seller_name_key)
    WHERE p.seller_external_identity_id IS NULL
      AND n.handle IS NULL
      AND coalesce(h.any_dealer, false)
  ),
  cb_window AS (
    SELECT lower(btrim(ae.seller_name)) AS handle,
           min(ae.seller_name) FILTER (WHERE ae.seller_name IS NOT NULL) AS display_name,
           min(ae.auction_end_date) AS window_first,
           bool_or(ae.seller_type = 'dealer') AS any_dealer,
           bool_or(ae.seller_type = 'private') AS any_private
    FROM public.auction_events ae
    JOIN bounds b ON true
    WHERE ae.source = 'cars_and_bids'
      AND ae.seller_name IS NOT NULL AND btrim(ae.seller_name) <> ''
      AND ae.auction_end_date >= b.week_from
      AND ae.auction_end_date < b.week_to
    GROUP BY 1
  ),
  cb_prior AS (
    SELECT DISTINCT lower(btrim(ae.seller_name)) AS handle
    FROM public.auction_events ae
    JOIN bounds b ON true
    WHERE ae.source = 'cars_and_bids'
      AND ae.seller_name IS NOT NULL AND btrim(ae.seller_name) <> ''
      AND lower(btrim(ae.seller_name)) IN (SELECT handle FROM cb_window)
      AND ae.auction_end_date >= TIMESTAMPTZ '2025-01-01 00:00:00+00'
      AND ae.auction_end_date < b.week_from
  ),
  cb_dealers AS (
    SELECT w.handle, w.display_name, w.window_first AS first_seen,
           CASE WHEN coalesce(w.any_private, false) THEN 'dealer+private' ELSE 'dealer' END AS seller_type
    FROM cb_window w
    LEFT JOIN cb_prior p ON p.handle = w.handle
    WHERE p.handle IS NULL
      AND coalesce(w.any_dealer, false)
  ),
  org_keys AS (
    SELECT o.id, o.website, o.email, o.phone, lower(btrim(o.name)) AS key
    FROM public.organizations o
    WHERE o.name IS NOT NULL AND btrim(o.name) <> ''
    UNION
    SELECT o.id, o.website, o.email, o.phone, lower(btrim(o.business_name))
    FROM public.organizations o
    WHERE o.business_name IS NOT NULL AND btrim(o.business_name) <> ''
  ),
  monitors AS (
    SELECT DISTINCT lower(btrim(m.seller_username)) AS handle,
           m.organization_id, o.website, o.email, o.phone
    FROM public.bat_seller_monitors m
    JOIN public.organizations o ON o.id = m.organization_id
    WHERE m.seller_username IS NOT NULL AND m.organization_id IS NOT NULL
  ),
  bat_veh AS (
    SELECT DISTINCT ON (d.seller_external_identity_id)
           d.seller_external_identity_id, v.id AS vehicle_id, v.year, v.make, v.model
    FROM bat_dealers d
    JOIN public.auction_events ae
      ON ae.seller_external_identity_id = d.seller_external_identity_id
     AND ae.source = 'bat'
    JOIN public.vehicles v ON v.id = ae.vehicle_id
    WHERE v.is_public IS TRUE
      AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL
    ORDER BY d.seller_external_identity_id, ae.auction_end_date DESC NULLS LAST
  ),
  cb_veh AS (
    SELECT DISTINCT ON (d.handle)
           d.handle, v.id AS vehicle_id, v.year, v.make, v.model
    FROM cb_dealers d
    JOIN public.auction_events ae
      ON ae.source = 'cars_and_bids'
     AND lower(btrim(ae.seller_name)) = d.handle
    JOIN public.vehicles v ON v.id = ae.vehicle_id
    WHERE v.is_public IS TRUE
      AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL
    ORDER BY d.handle, ae.auction_end_date DESC NULLS LAST
  ),
  bat_rows AS (
    SELECT b.week_start,
           'bat'::text AS source,
           d.handle,
           d.display_name,
           d.seller_external_identity_id,
           d.first_seen,
           d.seller_type,
           v.vehicle_id,
           v.year AS vehicle_year,
           v.make AS vehicle_make,
           v.model AS vehicle_model,
           CASE WHEN v.vehicle_id IS NOT NULL
                THEN 'https://nuke.ag/vehicle/' || v.vehicle_id::text
           END AS vehicle_url,
           coalesce(m.organization_id, o.id) AS organization_id,
           nullif(btrim(coalesce(m.website, o.website)), '') AS website,
           nullif(btrim(coalesce(m.email, o.email)), '') AS email,
           nullif(btrim(coalesce(m.phone, o.phone)), '') AS phone,
           CASE WHEN nullif(btrim(coalesce(m.website, o.website)), '') IS NOT NULL
                  OR nullif(btrim(coalesce(m.email, o.email)), '') IS NOT NULL
                  OR nullif(btrim(coalesce(m.phone, o.phone)), '') IS NOT NULL
                THEN 'matched' ELSE 'needs_enrichment' END AS contact_status,
           CASE WHEN m.handle IS NOT NULL THEN 'bat_seller_monitors'
                WHEN o.id IS NOT NULL THEN 'organizations'
           END AS contact_match_via
    FROM bat_dealers d
    CROSS JOIN bounds b
    LEFT JOIN bat_veh v ON v.seller_external_identity_id = d.seller_external_identity_id
    LEFT JOIN monitors m ON m.handle = d.handle
    LEFT JOIN LATERAL (
      SELECT ok.id, ok.website, ok.email, ok.phone
      FROM org_keys ok
      WHERE ok.key = d.handle
      LIMIT 1
    ) o ON true
  ),
  cb_rows AS (
    SELECT b.week_start,
           'cars_and_bids'::text AS source,
           d.handle,
           d.display_name,
           NULL::uuid AS seller_external_identity_id,
           d.first_seen,
           d.seller_type,
           v.vehicle_id,
           v.year AS vehicle_year,
           v.make AS vehicle_make,
           v.model AS vehicle_model,
           CASE WHEN v.vehicle_id IS NOT NULL
                THEN 'https://nuke.ag/vehicle/' || v.vehicle_id::text
           END AS vehicle_url,
           o.id AS organization_id,
           nullif(btrim(o.website), '') AS website,
           nullif(btrim(o.email), '') AS email,
           nullif(btrim(o.phone), '') AS phone,
           CASE WHEN nullif(btrim(o.website), '') IS NOT NULL
                  OR nullif(btrim(o.email), '') IS NOT NULL
                  OR nullif(btrim(o.phone), '') IS NOT NULL
                THEN 'matched' ELSE 'needs_enrichment' END AS contact_status,
           CASE WHEN o.id IS NOT NULL THEN 'organizations' END AS contact_match_via
    FROM cb_dealers d
    CROSS JOIN bounds b
    LEFT JOIN cb_veh v ON v.handle = d.handle
    LEFT JOIN LATERAL (
      SELECT ok.id, ok.website, ok.email, ok.phone
      FROM org_keys ok
      WHERE ok.key = d.handle
      LIMIT 1
    ) o ON true
  )
  SELECT *
  FROM (SELECT * FROM bat_rows UNION ALL SELECT * FROM cb_rows) q
  ORDER BY first_seen, source, handle;
$fn$;

COMMENT ON FUNCTION public.aeo_new_dealers_weekly(date) IS
  'v1. New BaT and Cars & Bids dealers first seen in the UTC week of p_week_start (Monday; other dates truncate to that Monday; NULL uses the current UTC week). First-seen uses auction_events back to 2025-01-01 (BaT by seller_external_identity_id, plus seller_name on rows with a null external id; Cars & Bids by lower(btrim(seller_name))). bat_listings.seller_username is not used. Contact comes only from an exact organizations or bat_seller_monitors match; otherwise contact_status is needs_enrichment. Vehicle URL is https://nuke.ag/vehicle/:id for the newest public, not-deleted, not-merged vehicle. Read-only. service_role only.';

CREATE OR REPLACE FUNCTION public.aeo_new_seller_weekly_rates(p_from date, p_to date)
RETURNS TABLE (
  week_start date,
  source text,
  new_sellers bigint,
  new_dealer bigint,
  new_private bigint,
  new_both bigint,
  new_untyped bigint
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $fn$
  WITH
  bounds AS (
    SELECT date_trunc('week', coalesce(p_from, (
             CURRENT_TIMESTAMP AT TIME ZONE 'UTC'
           )::date - 77)::timestamp)::date AS range_from,
           date_trunc('week', coalesce(p_to, (
             CURRENT_TIMESTAMP AT TIME ZONE 'UTC'
           )::date)::timestamp)::date AS last_week
  ),
  span AS (
    SELECT b.range_from,
           (b.last_week + 7)::timestamp AT TIME ZONE 'UTC' AS range_to,
           b.range_from::timestamp AT TIME ZONE 'UTC' AS range_from_ts
    FROM bounds b
  ),
  bat_window AS (
    SELECT ae.seller_external_identity_id,
           min(ae.auction_end_date) AS window_first,
           bool_or(ae.seller_type = 'dealer') AS any_dealer,
           bool_or(ae.seller_type = 'private') AS any_private,
           min(lower(btrim(ae.seller_name)))
             FILTER (WHERE ae.seller_name IS NOT NULL AND btrim(ae.seller_name) <> '')
             AS seller_name_key
    FROM public.auction_events ae
    JOIN span s ON true
    WHERE ae.source = 'bat'
      AND ae.auction_end_date >= s.range_from_ts
      AND ae.auction_end_date < s.range_to
      AND ae.seller_external_identity_id IS NOT NULL
    GROUP BY 1
  ),
  bat_handles AS (
    SELECT w.*, lower(btrim(ei.handle)) AS handle
    FROM bat_window w
    JOIN public.external_identities ei ON ei.id = w.seller_external_identity_id
  ),
  bat_prior_ids AS (
    SELECT DISTINCT ae.seller_external_identity_id
    FROM public.auction_events ae
    JOIN span s ON true
    WHERE ae.seller_external_identity_id IN (SELECT seller_external_identity_id FROM bat_window)
      AND ae.auction_end_date >= TIMESTAMPTZ '2025-01-01 00:00:00+00'
      AND ae.auction_end_date < s.range_from_ts
  ),
  bat_prior_open_names AS (
    SELECT DISTINCT lower(btrim(ae.seller_name)) AS handle
    FROM public.auction_events ae
    JOIN span s ON true
    WHERE ae.source = 'bat'
      AND ae.seller_name IS NOT NULL AND btrim(ae.seller_name) <> ''
      AND ae.seller_external_identity_id IS NULL
      AND ae.auction_end_date >= TIMESTAMPTZ '2025-01-01 00:00:00+00'
      AND ae.auction_end_date < s.range_from_ts
  ),
  bat_new AS (
    SELECT 'bat'::text AS source,
           (date_trunc('week', h.window_first AT TIME ZONE 'UTC'))::date AS week_start,
           h.any_dealer, h.any_private
    FROM bat_handles h
    LEFT JOIN bat_prior_ids p ON p.seller_external_identity_id = h.seller_external_identity_id
    LEFT JOIN bat_prior_open_names n ON n.handle IN (h.handle, h.seller_name_key)
    WHERE p.seller_external_identity_id IS NULL AND n.handle IS NULL
  ),
  cb_window AS (
    SELECT lower(btrim(ae.seller_name)) AS handle,
           min(ae.auction_end_date) AS window_first,
           bool_or(ae.seller_type = 'dealer') AS any_dealer,
           bool_or(ae.seller_type = 'private') AS any_private
    FROM public.auction_events ae
    JOIN span s ON true
    WHERE ae.source = 'cars_and_bids'
      AND ae.seller_name IS NOT NULL AND btrim(ae.seller_name) <> ''
      AND ae.auction_end_date >= s.range_from_ts
      AND ae.auction_end_date < s.range_to
    GROUP BY 1
  ),
  cb_prior AS (
    SELECT DISTINCT lower(btrim(ae.seller_name)) AS handle
    FROM public.auction_events ae
    JOIN span s ON true
    WHERE ae.source = 'cars_and_bids'
      AND ae.seller_name IS NOT NULL AND btrim(ae.seller_name) <> ''
      AND lower(btrim(ae.seller_name)) IN (SELECT handle FROM cb_window)
      AND ae.auction_end_date >= TIMESTAMPTZ '2025-01-01 00:00:00+00'
      AND ae.auction_end_date < s.range_from_ts
  ),
  cb_new AS (
    SELECT 'cars_and_bids'::text AS source,
           (date_trunc('week', w.window_first AT TIME ZONE 'UTC'))::date AS week_start,
           w.any_dealer, w.any_private
    FROM cb_window w
    LEFT JOIN cb_prior p ON p.handle = w.handle
    WHERE p.handle IS NULL
  ),
  all_new AS (
    SELECT * FROM bat_new
    UNION ALL
    SELECT * FROM cb_new
  )
  SELECT n.week_start,
         n.source,
         count(*) AS new_sellers,
         count(*) FILTER (WHERE coalesce(n.any_dealer, false) AND NOT coalesce(n.any_private, false)) AS new_dealer,
         count(*) FILTER (WHERE coalesce(n.any_private, false) AND NOT coalesce(n.any_dealer, false)) AS new_private,
         count(*) FILTER (WHERE coalesce(n.any_dealer, false) AND coalesce(n.any_private, false)) AS new_both,
         count(*) FILTER (WHERE NOT coalesce(n.any_dealer, false) AND NOT coalesce(n.any_private, false)) AS new_untyped
  FROM all_new n
  GROUP BY 1, 2
  ORDER BY 1, 2;
$fn$;

COMMENT ON FUNCTION public.aeo_new_seller_weekly_rates(date, date) IS
  'v1. New BaT and Cars & Bids sellers per UTC week in [p_from, p_to] (each truncated to Monday; NULL from = 11 weeks before the current Monday (12 weeks inclusive), NULL to = current week). Same first-seen rules as aeo_new_dealers_weekly. Dealer vs private uses auction_events.seller_type (filled from about 2026-10-19). Read-only. service_role only.';

CREATE OR REPLACE VIEW public.aeo_new_seller_weekly_rates
  WITH (security_invoker = true) AS
  SELECT r.week_start, r.source, r.new_sellers, r.new_dealer, r.new_private, r.new_both, r.new_untyped
  FROM public.aeo_new_seller_weekly_rates(
    (date_trunc('week', (CURRENT_TIMESTAMP AT TIME ZONE 'UTC'))::date - 77),
    (date_trunc('week', (CURRENT_TIMESTAMP AT TIME ZONE 'UTC'))::date)
  ) r;

COMMENT ON VIEW public.aeo_new_seller_weekly_rates IS
  'v1. Last 12 UTC weeks inclusive (current Monday minus 11 weeks through the current partial week) of aeo_new_seller_weekly_rates(). service_role only.';

REVOKE ALL ON FUNCTION public.aeo_new_dealers_weekly(date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.aeo_new_seller_weekly_rates(date, date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.aeo_new_seller_weekly_rates FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.aeo_new_dealers_weekly(date) TO service_role;
GRANT EXECUTE ON FUNCTION public.aeo_new_seller_weekly_rates(date, date) TO service_role;
GRANT SELECT ON TABLE public.aeo_new_seller_weekly_rates TO service_role;

COMMIT;
