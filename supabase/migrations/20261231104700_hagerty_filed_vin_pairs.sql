-- File the Hagerty lots whose number is on a car we already know, from the page we keep. No request goes to Hagerty.
-- extract-hagerty-listing resolved such a lot to that car and wrote nothing, and no pair was kept (26 lots, 2026-12-31: every
-- kept page names the car's number, none of the cars has an event for the lot). poll-listing-feeds then asked for them again
-- each day. From this change on the importer files the pair itself, and the poller leaves a filed pair alone.
-- Written through record_revision_item, the queue's own writer. No vehicle, event or testimony row changes.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

SELECT count(public.record_revision_item(
         q.listing_url, ARRAY['vehicle_link'], 'duplicate_key', 'relink', 'extract-hagerty-listing', p.id,
         jsonb_build_object('reason', 'vin_on_another_vehicle', 'vin', v.vin, 'vin_held_by_vehicle_id', v.id, 'filed_from', 'kept_page_20261231104700')))
  FROM public.import_queue q
  JOIN public.vehicles v ON v.id = q.vehicle_id AND v.deleted_at IS NULL AND length(btrim(v.vin)) >= 6
  JOIN LATERAL (SELECT s.id, s.html FROM public.listing_page_snapshots s
                 WHERE s.platform = 'hagerty' AND s.listing_url = q.listing_url AND s.success AND s.html IS NOT NULL
                 ORDER BY s.fetched_at DESC LIMIT 1) p ON position(upper(btrim(v.vin)) IN upper(p.html)) > 0
 WHERE q.source_id = '3c195228-5553-45fa-a5fe-bc620eb0ebd9'   -- scrape_sources: Hagerty
   AND q.status IN ('revision', 'complete') AND q.revision_reason = 'unlinked_capture' AND q.next_action = 'relink'
   AND q.raw_data->>'ingest_status' = 'matched'
   AND NOT coalesce(q.revision_detail ? 'vin_held_by_vehicle_id', false)
   AND NOT EXISTS (SELECT 1 FROM public.vehicle_events e WHERE e.vehicle_id = v.id AND e.source_platform = 'hagerty'
                    AND lower(e.source_listing_id) = lower(regexp_replace(q.listing_url, '^https?://(www\.)?', '')));
