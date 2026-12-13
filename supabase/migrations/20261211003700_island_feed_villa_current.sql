-- v_island_booking_feed: a stay's villa resolved through the villa supersede chain, so a stay landed on a villa later
-- found to be a duplicate reads as its keeper. Same columns, same rows.
--
-- Built on the body main carries in 20261210234000 (live stays only: superseded_at IS NULL; villa through
-- island.unit_villa; villa_match). The chain is walked inside the view, the same walk as island.villa_current(uuid):
-- that function runs as its caller and reads island.villa, and anon (who reads this view) has no USAGE on schema
-- island, so calling it here would refuse every logged-out read. Inside the view the walk runs as the view's owner.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE VIEW public.v_island_booking_feed AS
SELECT e.id AS event_id, e.unit_key AS unit_id,
       coalesce(vc.villa_id, uv.villa_id) AS villa_id, e.unit_kind, e.area, e.bedrooms,
       e.night_start, e.night_end, e.nights, e.change,
       e.value_usd, e.value_is_estimate, e.value_rate_source AS rate_source, e.value_method,
       e.seen_by AS first_seen_by, e.observed_on,
       (e.observed_on::timestamp AT TIME ZONE 'America/St_Barthelemy') AS observed_at,
       CASE WHEN e.villa_id IS NOT NULL THEN 'matched' ELSE coalesce(uv.status, 'unmatched') END AS villa_match
FROM island.booking_event e
LEFT JOIN island.unit_villa uv ON uv.unit_id = e.unit_id
LEFT JOIN LATERAL (
  WITH RECURSIVE c(id, superseded_by, depth) AS (
    SELECT v.id, v.superseded_by, 0 FROM island.villa v WHERE v.id = e.villa_id
    UNION ALL
    SELECT v.id, v.superseded_by, c.depth + 1
      FROM c JOIN island.villa v ON v.id = c.superseded_by
     WHERE c.depth < 16
  )
  SELECT c.id AS villa_id FROM c WHERE c.superseded_by IS NULL ORDER BY c.depth LIMIT 1
) vc ON true
WHERE e.superseded_at IS NULL;
COMMENT ON COLUMN public.v_island_booking_feed.villa_id IS 'island.villa id, current through the supersede chain: the unit key''s villa, or the one villa the stay unit''s listings name (island.unit_villa).';

NOTIFY pgrst, 'reload schema';
