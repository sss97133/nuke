-- data-backfill 2026-12-22: a backfill producer yields when the queue it feeds is full.
-- Defect (rows): retained_listing_property_work grew from ~107k pending (2026-12-20) to 155,459 (2026-12-22 12:05Z).
-- Since 2026-12-21 18:00Z it gains ~2,200 rows/h and drains ~1,050/h (cron 517: 120 items per run, 12 runs/h,
-- governor cap 18/h). Every Mecum next_data_json_parse row added in the last 6 h (12,146 of 12,711) came from
-- lot pages that index_lot_page_reads queued: ~360 lots/h, each a new sale_result observation with ~6.3 properties.
-- Cause: index_lot_page_reads (20261220170000) sized itself only against the import_queue drain, not against the
-- projection queue its reads feed, so a 137k-lot backfill outruns the drain and every source's listing details
-- (BaT, Craigslist, C&B) wait behind it in first-due order (oldest pending 2026-12-09).
-- Fix: rule column max_downstream_pending. When retained_listing_property_work holds at least that many pending or
-- claimed rows, the tick queues nothing for that rule, so the backfill runs at the drain's pace and live listings keep
-- a short wait. 10,000 is about 10 hours of drain at the measured rate.
-- Revert: UPDATE index_lot_page_reads SET max_downstream_pending = NULL;
SET lock_timeout = '3s';
SET statement_timeout = '110s';

ALTER TABLE public.index_lot_page_reads
  ADD COLUMN IF NOT EXISTS max_downstream_pending integer CHECK (max_downstream_pending IS NULL OR max_downstream_pending > 0);
COMMENT ON COLUMN public.index_lot_page_reads.max_downstream_pending IS
  'Queue nothing for this rule while retained_listing_property_work has at least this many pending or claimed rows (the projection queue lot reads feed). NULL = no limit. Added 2026-12-22.';

UPDATE public.index_lot_page_reads
   SET max_downstream_pending = 10000,
       basis = basis || '; 2026-12-22: yields at 10,000 pending listing-property rows (drain ~1,050/h, reads added ~2,200/h)'
 WHERE extractor_version = 'mecum-index-v1' AND max_downstream_pending IS NULL;

CREATE OR REPLACE FUNCTION public.index_lot_page_reads_tick(p_scan integer DEFAULT 3000)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE c_sweep constant text := 'index-lot-page-reads'; r record; v_cur jsonb; v_after uuid; v_last uuid; v_scanned int;
        v_pending int; v_room int; v_queued int; v_total int := 0; v_out jsonb := '{}'::jsonb;
        v_downstream int; v_yielded jsonb := '{}'::jsonb;
BEGIN
  IF p_scan IS NULL OR p_scan NOT BETWEEN 100 AND 20000 THEN RAISE EXCEPTION 'scan 100..20000'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext(c_sweep)) THEN RETURN jsonb_build_object('skipped','locked'); END IF;
  INSERT INTO public.standing_sweep_cursors(sweep, last_result) VALUES (c_sweep, '{}'::jsonb) ON CONFLICT DO NOTHING;
  SELECT coalesce(last_result, '{}'::jsonb) INTO v_cur FROM public.standing_sweep_cursors WHERE sweep = c_sweep FOR UPDATE;
  FOR r IN SELECT * FROM public.index_lot_page_reads WHERE enabled LOOP
    v_after := nullif(v_cur->'after'->>r.extractor_version, '')::uuid;
    v_queued := 0; v_scanned := 0; v_last := v_after;
    IF r.max_downstream_pending IS NOT NULL THEN
      IF v_downstream IS NULL THEN
        SELECT count(*) INTO v_downstream FROM public.retained_listing_property_work w
         WHERE w.status IN ('pending', 'claimed');
      END IF;
      IF v_downstream >= r.max_downstream_pending THEN
        v_yielded := jsonb_set(v_yielded, ARRAY[r.extractor_version], to_jsonb(v_downstream));
        v_out := jsonb_set(v_out, ARRAY[r.extractor_version], to_jsonb(coalesce(v_last::text, '')));
        CONTINUE;  -- cursor stays where it was
      END IF;
    END IF;
    SELECT count(*) INTO v_pending FROM public.import_queue q
     WHERE q.extractor_version = r.queue_tag AND q.status IN ('pending', 'processing')
       AND q.raw_data->>'reason' = 'index_lot_page_read';
    v_room := r.max_pending - v_pending;
    IF v_room > 0 THEN
      WITH scan AS MATERIALIZED (
        SELECT v.id, v.listing_url, v.extractor_version FROM public.vehicles v
         WHERE (v_after IS NULL OR v.id > v_after) ORDER BY v.id LIMIT p_scan),
      cand AS (
        SELECT s.id, s.listing_url FROM scan s
         WHERE s.extractor_version = r.extractor_version AND s.listing_url ~ r.url_pattern
           AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = s.id AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL)
           AND NOT EXISTS (SELECT 1 FROM public.import_queue q WHERE q.listing_url = s.listing_url)
         ORDER BY s.id LIMIT v_room),
      ins AS (
        INSERT INTO public.import_queue (listing_url, status, priority, extractor_version, vehicle_id, raw_data)
        SELECT c.listing_url, 'pending', r.priority, r.queue_tag, c.id,
               jsonb_build_object('reason', 'index_lot_page_read', 'index_extractor_version', r.extractor_version, 'vehicle_id', c.id)
          FROM cand c
        ON CONFLICT (listing_url) DO NOTHING
        RETURNING vehicle_id)
      SELECT (SELECT count(*) FROM ins),
             (SELECT count(*) FROM scan),
             CASE WHEN (SELECT count(*) FROM cand) >= v_room THEN (SELECT max(id::text) FROM cand)::uuid
                  ELSE (SELECT id FROM scan ORDER BY id DESC LIMIT 1) END
        INTO v_queued, v_scanned, v_last;
      IF v_scanned < p_scan AND v_queued < v_room THEN v_last := NULL; END IF;  -- end of table: next pass from the start
    END IF;
    v_total := v_total + v_queued;
    v_out := jsonb_set(v_out, ARRAY[r.extractor_version], to_jsonb(coalesce(v_last::text, '')));
  END LOOP;
  UPDATE public.standing_sweep_cursors
     SET last_result = jsonb_build_object('after', v_out, 'queued', v_total, 'yielded', v_yielded), updated_at = now(),
         passes = passes + CASE WHEN v_out::text ~ '""' AND v_yielded = '{}'::jsonb THEN 1 ELSE 0 END
   WHERE sweep = c_sweep;
  RETURN jsonb_build_object('queued', v_total, 'after', v_out, 'yielded', v_yielded);
END $function$;
COMMENT ON FUNCTION public.index_lot_page_reads_tick(integer) IS 'Standing sweep over vehicles by id: for each enabled index_lot_page_reads rule, tops import_queue up to max_pending pending rows (raw_data.reason index_lot_page_read) for index-born vehicles whose lot page was never queued; queues nothing for a rule while retained_listing_property_work holds max_downstream_pending or more open rows. 2026-12-20, backpressure 2026-12-22.';
REVOKE ALL ON FUNCTION public.index_lot_page_reads_tick(integer) FROM PUBLIC, anon, authenticated, service_role;
