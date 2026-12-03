-- Marketplace/classifieds timeline rows from PR #4346 were never relabeled:
-- its platform gate on track_auction_phase_transitions() is verified live
-- (Facebook Marketplace external_listings created 2026-12-03T04:50Z produce
-- zero timeline_events; 25/25 sampled post-merge vehicles have no auction_*
-- rows), but the anchor rows were never relabeled. Vehicle
-- 2548fe31-a274-4c0e-aabf-ff25f2b83e47 still carries auction_started
-- (2026-11-28) / auction_ended (2026-12-02) with
-- metadata->>'platform' = 'facebook_marketplace' — an exact match for
-- #4346's WHERE clauses — and updated_at = created_at on both rows
-- (re-verified live 2026-12-03 ~02:10 AST).
-- The reason the original UPDATEs did not change these rows is not readable
-- from PostgREST (schema_migrations and deploy-run logs are not exposed);
-- this retry is idempotent, so re-running the same statements is safe
-- regardless of which deploy step dropped them.
-- No rows are deleted; testimony is relabeled in place, exactly as #4346
-- intended. This is a data migration on timeline_events.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

UPDATE timeline_events
SET event_type = 'sale',
    title = 'Sold'
WHERE metadata->>'platform' IN ('facebook_marketplace', 'craigslist')
  AND event_type = 'auction_sold';

UPDATE timeline_events
SET event_type = 'other',
    title = 'Listed for Sale',
    description = format('Listed on %s',
      CASE metadata->>'platform'
        WHEN 'facebook_marketplace' THEN 'Facebook Marketplace'
        WHEN 'craigslist' THEN 'Craigslist'
      END)
WHERE metadata->>'platform' IN ('facebook_marketplace', 'craigslist')
  AND event_type IN ('auction_started', 'auction_listed');

UPDATE timeline_events
SET event_type = 'other',
    title = 'Listing Ended',
    description = format('Listing closed on %s',
      CASE metadata->>'platform'
        WHEN 'facebook_marketplace' THEN 'Facebook Marketplace'
        WHEN 'craigslist' THEN 'Craigslist'
      END)
WHERE metadata->>'platform' IN ('facebook_marketplace', 'craigslist')
  AND event_type = 'auction_ended';
