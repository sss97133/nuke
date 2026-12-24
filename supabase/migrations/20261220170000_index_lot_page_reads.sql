-- data-backfill 2026-12-20: a vehicle born from an auction index is always followed by a read of its lot page.
-- Defect (rows): extract-mecum land_index_lots (extractor_version mecum-index-v1, 2026-10-15/16) created 147,312
-- vehicles from Mecum's public lot index: year, make, model, result, no VIN (3,118 have one), description or photos.
-- 141,564 of them never got an import_queue row, so no lot page was ever read (11,516 are Corvettes).
-- Cause: the writer's own contract says "a page walk or re-fold adds later", but no scheduled job walks index-born
-- vehicles. enqueue_reverify only covers orphan-backfill-v1 events; the targets walk only covers source_targets.
-- Fix: index_lot_page_reads holds (extractor_version -> URL pattern, queue tag, cap). A standing sweep keeps at most
-- max_pending of those lots pending in import_queue under the drain's own tag, so the existing free direct-fetch drain
-- (extract-mecum batch_from_targets, skipFirecrawl) reads them through saveVehicle, which fills only missing fields.
-- The cap leaves each drain run room for upcoming sales, reverify rows and new targets. Low priority (5).
-- Revert: UPDATE index_lot_page_reads SET enabled=false; unschedule index-lot-page-reads.
SET lock_timeout = '3s';
SET statement_timeout = '110s';

CREATE TABLE IF NOT EXISTS public.index_lot_page_reads (
  extractor_version text PRIMARY KEY,
  url_pattern       text NOT NULL,
  queue_tag         text NOT NULL,
  max_pending       integer NOT NULL CHECK (max_pending BETWEEN 1 AND 200),
  priority          integer NOT NULL DEFAULT 5,
  enabled           boolean NOT NULL DEFAULT true,
  basis             text NOT NULL,
  created_at        timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.index_lot_page_reads IS 'Rule rows: vehicles written from an index (vehicles.extractor_version) whose lot page must still be read. index_lot_page_reads_tick queues their listing_url in import_queue under queue_tag, at most max_pending at a time. Added 2026-12-20 (data-backfill).';
COMMENT ON COLUMN public.index_lot_page_reads.extractor_version IS 'vehicles.extractor_version of the index writer.';
COMMENT ON COLUMN public.index_lot_page_reads.url_pattern IS 'POSIX regex a listing_url must match to be queued.';
COMMENT ON COLUMN public.index_lot_page_reads.queue_tag IS 'import_queue.extractor_version that the reading drain claims.';
COMMENT ON COLUMN public.index_lot_page_reads.max_pending IS 'Most rows of this rule pending at once, so the drain keeps room for its other work.';
COMMENT ON COLUMN public.index_lot_page_reads.priority IS 'import_queue.priority for queued rows (the drain orders by priority desc).';
COMMENT ON COLUMN public.index_lot_page_reads.enabled IS 'false stops new queueing.';
COMMENT ON COLUMN public.index_lot_page_reads.basis IS 'Measured gap and drain this rule relies on.';
COMMENT ON COLUMN public.index_lot_page_reads.created_at IS 'When the rule landed.';

INSERT INTO public.index_lot_page_reads (extractor_version, url_pattern, queue_tag, max_pending, basis) VALUES
  ('mecum-index-v1', '^https://www[.]mecum[.]com/lots/[0-9]+/[^/?#]+/$', 'mecum-targets:1', 20,
   '141,564 of 147,312 index-born vehicles had no import_queue row (2026-12-20); drained by extract-mecum batch_from_targets (cron mecum-targets-landing, mecum-reverify-drain-b), direct fetch only')
ON CONFLICT (extractor_version) DO NOTHING;

CREATE OR REPLACE FUNCTION public.index_lot_page_reads_tick(p_scan integer DEFAULT 3000)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE c_sweep constant text := 'index-lot-page-reads'; r record; v_cur jsonb; v_after uuid; v_last uuid; v_scanned int;
        v_pending int; v_room int; v_queued int; v_total int := 0; v_out jsonb := '{}'::jsonb;
BEGIN
  IF p_scan IS NULL OR p_scan NOT BETWEEN 100 AND 20000 THEN RAISE EXCEPTION 'scan 100..20000'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext(c_sweep)) THEN RETURN jsonb_build_object('skipped','locked'); END IF;
  INSERT INTO public.standing_sweep_cursors(sweep, last_result) VALUES (c_sweep, '{}'::jsonb) ON CONFLICT DO NOTHING;
  SELECT coalesce(last_result, '{}'::jsonb) INTO v_cur FROM public.standing_sweep_cursors WHERE sweep = c_sweep FOR UPDATE;
  FOR r IN SELECT * FROM public.index_lot_page_reads WHERE enabled LOOP
    SELECT count(*) INTO v_pending FROM public.import_queue q
     WHERE q.extractor_version = r.queue_tag AND q.status IN ('pending', 'processing')
       AND q.raw_data->>'reason' = 'index_lot_page_read';
    v_room := r.max_pending - v_pending;
    v_after := nullif(v_cur->'after'->>r.extractor_version, '')::uuid;
    v_queued := 0; v_scanned := 0; v_last := v_after;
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
     SET last_result = jsonb_build_object('after', v_out, 'queued', v_total), updated_at = now(),
         passes = passes + CASE WHEN v_out::text ~ '""' THEN 1 ELSE 0 END
   WHERE sweep = c_sweep;
  RETURN jsonb_build_object('queued', v_total, 'after', v_out);
END $function$;
COMMENT ON FUNCTION public.index_lot_page_reads_tick(integer) IS 'Standing sweep over vehicles by id: for each enabled index_lot_page_reads rule, tops import_queue up to max_pending pending rows (raw_data.reason index_lot_page_read) for index-born vehicles whose lot page was never queued. 2026-12-20.';
REVOKE ALL ON FUNCTION public.index_lot_page_reads_tick(integer) FROM PUBLIC, anon, authenticated, service_role;

SELECT cron.schedule('index-lot-page-reads', '*/2 * * * *',
  $$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '2s'; SELECT public.index_lot_page_reads_tick(3000);$$);
SELECT public.job_registry_register('index-lot-page-reads', 'data-backfill',
  'Keeps index-born vehicles (index_lot_page_reads rules) queued for a lot page read, a capped number at a time.',
  30000, 30, 0.2, interval '1 hour', 0.02, 'one 3k-row id scan and up to max_pending inserts per run', 'data-backfill thread', false, 3,
  'supabase/migrations/20261220170000_index_lot_page_reads.sql');
