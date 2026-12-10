-- v_island_booking_feed: a stay's villa resolved through the villa supersede chain (island.villa_current, from
-- 20261211001000), so a stay landed on a villa later found to be a duplicate reads as its keeper. Same columns.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE VIEW public.v_island_booking_feed AS
SELECT e.id AS event_id, e.unit_key AS unit_id,
       coalesce(island.villa_current(e.villa_id), uv.villa_id) AS villa_id, e.unit_kind, e.area, e.bedrooms,
       e.night_start, e.night_end, e.nights, e.change,
       e.value_usd, e.value_is_estimate, e.value_rate_source AS rate_source, e.value_method,
       e.seen_by AS first_seen_by, e.observed_on,
       (e.observed_on::timestamp AT TIME ZONE 'America/St_Barthelemy') AS observed_at,
       CASE WHEN e.villa_id IS NOT NULL THEN 'matched' ELSE coalesce(uv.status, 'unmatched') END AS villa_match
FROM island.booking_event e
LEFT JOIN island.unit_villa uv ON uv.unit_id = e.unit_id
WHERE e.superseded_at IS NULL;
COMMENT ON COLUMN public.v_island_booking_feed.villa_id IS 'island.villa id, current through the supersede chain: the unit key''s villa, or the one villa the stay unit''s listings name (island.unit_villa).';

NOTIFY pgrst, 'reload schema';
