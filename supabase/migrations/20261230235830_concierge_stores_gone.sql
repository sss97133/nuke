-- Three of the open stores added by 20261230194700 are no longer where July found them, as their first reading on 2026-12-30 showed.
-- None of the three addresses is asked again.
--   www.ngcreationstbarth.com  17:53 UTC  does not resolve, and the registry of .com knows no such domain. The other address an island
--                                         guide gives for the same shop, bracelets-st-barth.com, is not registered either.
--   caribwaterplay.com         18:23 UTC  its store answers 410, "gone". The shop has a new site, which still rents boards.
--   www.tawabart.com           17:23 UTC  its store answers 400. The shop sells on Shopify now.
-- Only what July read at the first is closed as withdrawn (32 pieces on 2026-12-30), because no page lists it any more. The 27 rentals of
-- Carib Waterplay and the 64 pieces of Tawa B'Art stay: both shops still trade, and nobody has read their new sites.
-- The page of the first shop also stops linking to its old address: anybody may register it tomorrow. The record keeps what it was.
-- Rows changed: three in concierge_partner_connections, 32 in concierge_products, one in organizations. None is added or deleted.
-- Contract: supabase/sql/test_concierge_partner_feed.sql
SET lock_timeout = '5s';
SET statement_timeout = '60s';
BEGIN;

WITH gone(endpoint, found, withdrawn) AS (VALUES
  ('www.ngcreationstbarth.com', 'the web shop is gone: its address is no longer registered', true),
  ('caribwaterplay.com', 'the store is gone from this address (410): the shop has a new site', false),
  ('www.tawabart.com', 'the store is gone from this address (400): the shop has moved to Shopify', false)
), stopped AS (
  -- A store that has been read since then is there after all, and keeps its place.
  UPDATE public.concierge_partner_connections c
     SET status = 'revoked', next_sync_at = NULL, last_error = g.found || ' [seen 2026-12-30]', updated_at = now()
    FROM gone g
   WHERE c.channel = 'woocommerce' AND c.endpoint = g.endpoint AND c.read_whole_at IS NULL
  RETURNING c.org_id, c.endpoint, g.found, g.withdrawn,
            (SELECT r.id FROM public.concierge_partner_sync_runs r WHERE r.connection_id = c.id ORDER BY r.started_at DESC LIMIT 1) AS run
), unlinked AS (
  UPDATE public.organizations o
     SET website = NULL, metadata = coalesce(o.metadata, '{}') || jsonb_build_object('website_gone', jsonb_build_object('was', o.website, 'why', s.found, 'seen', '2026-12-30'))
    FROM stopped s
   WHERE s.withdrawn AND o.id = s.org_id AND strpos(o.website, s.endpoint) > 0
)
UPDATE public.concierge_products p
   SET is_superseded = true, provenance = p.provenance || jsonb_build_object('closed_by_run', s.run, 'closed_because', 'withdrawn: ' || s.found)
  FROM stopped s
 WHERE s.withdrawn AND p.org_id = s.org_id AND p.method = 'woocommerce_store_api' AND p.source <> 'partner_feed'
   AND p.status = 'live' AND NOT p.is_superseded;

COMMIT;
