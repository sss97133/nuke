-- Refresh the derived gallery count after the listing makes an external BaT
-- gallery eligible. Use the existing queue, cron budget and gallery predicate.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc
    WHERE oid = 'public.drain_listing_photo_summary_queue(integer,integer)'::regprocedure
      AND NOT prosecdef AND md5(prosrc) IN ('cc6698696d42f6ce8522d3c08126bc45', '8b8c93aca7fc62eaec6f9189cfc605c4')
  ) THEN RAISE EXCEPTION 'Listing photo worker changed since review'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM cron.job WHERE jobname = 'drain-listing-photo-summary-queue' AND active
    AND command LIKE '%drain_listing_photo_summary_queue(20, 40)%'
  ) THEN RAISE EXCEPTION 'Existing listing photo worker paused or changed'; END IF;
END
$guard$;

-- Queue a bounded set of current listings only on first installation. Already
-- queued work retains its run_id and place. Recheck all facts at execution.
DO $queue$
DECLARE
  targets uuid[];
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc
      WHERE oid = 'public.drain_listing_photo_summary_queue(integer,integer)'::regprocedure)
      = '8b8c93aca7fc62eaec6f9189cfc605c4' THEN RETURN; END IF;
  SELECT array_agg(vehicle_id) INTO targets FROM (
    SELECT DISTINCT v.id AS vehicle_id
    FROM public.monitored_auctions a
    JOIN public.vehicles v ON v.id = a.vehicle_id
    WHERE a.is_live AND a.auction_end_time >= now()
      AND a.external_auction_url = v.listing_url
      AND v.listing_url LIKE 'https://bringatrailer.com/listing/%'
      AND v.image_count = 0 AND v.is_public AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND EXISTS (
        SELECT 1 FROM public.auction_events_canonical e
        WHERE e.vehicle_id = v.id AND e.source::text = 'bat' AND e.source_url = v.listing_url)
      AND EXISTS (
        SELECT 1 FROM public.vehicle_images i
        WHERE i.vehicle_id = v.id AND i.source = 'bat_import'
          AND i.vision_gate_status::text = 'pending' AND i.is_external AND i.user_id IS NULL
          AND i.is_sensitive IS NOT TRUE)
    ORDER BY v.id LIMIT 801
  ) q;
  IF cardinality(targets) > 800 THEN RAISE EXCEPTION 'Review expanded BaT listing population'; END IF;
  INSERT INTO public.vehicle_listing_photo_summary_queue (vehicle_id, run_id)
  SELECT id, 'bat_gallery_after_listing_v1' FROM unnest(targets) AS u(id)
  ON CONFLICT (vehicle_id) DO NOTHING;
END
$queue$;

CREATE OR REPLACE FUNCTION public.drain_listing_photo_summary_queue(p_chunk integer DEFAULT 50, p_budget_s integer DEFAULT 40)
RETURNS integer LANGUAGE plpgsql SET search_path = public AS $function$
DECLARE
  t0 timestamptz := clock_timestamp();
  ids uuid[]; rid text; done int := 0;
  candidates uuid[]; locked_ids uuid[]; repairs jsonb; removed int;
  batch_id uuid := gen_random_uuid();
BEGIN
  LOOP
    EXIT WHEN clock_timestamp() - t0 > make_interval(secs => p_budget_s);
    SELECT run_id INTO rid FROM vehicle_listing_photo_summary_queue ORDER BY enqueued_at LIMIT 1;
    EXIT WHEN rid IS NULL;
    SELECT array_agg(vehicle_id) INTO ids FROM (
      SELECT vehicle_id FROM vehicle_listing_photo_summary_queue WHERE run_id = rid
      ORDER BY enqueued_at LIMIT least(p_chunk, 50) FOR UPDATE SKIP LOCKED) z;
    EXIT WHEN ids IS NULL;
    PERFORM refresh_listing_photo_summary(ids, rid);

    -- Images can arrive just before their auction. Their insert trigger then
    -- writes zero. The same event that makes them eligible queues this refresh.
    -- A per-listing attribution count can differ from a gallery count.
    SELECT array_agg(v.id) INTO candidates
    FROM public.vehicles v
    WHERE v.id = ANY(ids) AND v.image_count = 0 AND v.is_public AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.listing_url LIKE 'https://bringatrailer.com/listing/%'
      AND EXISTS (
        SELECT 1 FROM public.auction_events_canonical e
        WHERE e.vehicle_id = v.id AND e.source::text = 'bat' AND e.source_url = v.listing_url)
      AND EXISTS (
        SELECT 1 FROM public.vehicle_images i
        WHERE i.vehicle_id = v.id AND i.source = 'bat_import' AND i.vision_gate_status::text = 'pending');

    IF candidates IS NOT NULL THEN
      -- Acquire in key order after the ordinary summary refresh. Leave any
      -- contended keys in the queue and finish this transaction after this chunk.
      SELECT array_agg(id) INTO locked_ids FROM (
        SELECT id FROM public.vehicles WHERE id = ANY(candidates)
        ORDER BY id FOR NO KEY UPDATE SKIP LOCKED) l;

      -- Re-read eligibility under the vehicle lock. Accept only galleries
      -- consisting entirely of public external BaT imports. The extra row is
      -- an overflow sentinel. Never publish a partial count.
      SELECT jsonb_agg(r) INTO repairs FROM (
        SELECT v.id, e.event_id, a.n, a.last_image_at
        FROM public.vehicles v
        CROSS JOIN LATERAL (
          SELECT ev.id AS event_id, ev.created_at
          FROM public.auction_events_canonical ev
          WHERE ev.vehicle_id = v.id AND ev.source::text = 'bat' AND ev.source_url = v.listing_url
          ORDER BY ev.created_at, ev.id LIMIT 1) e
        CROSS JOIN LATERAL (
          SELECT count(*)::int AS n, max(b.created_at) AS last_image_at
          FROM (SELECT i.* FROM public.vehicle_images i WHERE i.vehicle_id = v.id LIMIT 801) b
          HAVING count(*) BETWEEN 1 AND 800 AND count(b.created_at) = count(*)
             AND count(*) = count(*) FILTER (WHERE b.source = 'bat_import'
               AND b.vision_gate_status::text = 'pending' AND b.is_external AND b.user_id IS NULL
               AND b.is_sensitive IS NOT TRUE AND public.vehicle_image_gallery_eligible(b::public.vehicle_images))
        ) a
        WHERE v.id = ANY(locked_ids) AND v.image_count = 0 AND v.is_public AND v.deleted_at IS NULL
          AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
          AND v.listing_url LIKE 'https://bringatrailer.com/listing/%'
          AND a.last_image_at < e.created_at
      ) r;

      IF repairs IS NOT NULL THEN
        WITH changed AS (
          UPDATE public.vehicles v SET image_count = r.n
          FROM jsonb_to_recordset(repairs) r(id uuid, event_id uuid, n int, last_image_at timestamptz)
          WHERE v.id = r.id AND v.image_count = 0
          RETURNING v.id, v.image_count, r.event_id, r.last_image_at)
        INSERT INTO public.profile_fix_log
          (run_id, rule, vehicle_id, target_table, target_pk, column_name, op, before, after, evidence)
        SELECT batch_id, 'bat_gallery_after_listing_v1', id, 'vehicles', id, 'image_count', 'update',
               '0'::jsonb, to_jsonb(image_count), jsonb_build_object(
                 'via', 'vehicle_image_gallery_eligible', 'auction_event_id', event_id, 'last_image_at', last_image_at)
        FROM changed;
      END IF;
    END IF;

    DELETE FROM vehicle_listing_photo_summary_queue q
    WHERE q.vehicle_id = ANY(ids) AND q.run_id = rid
      AND (candidates IS NULL OR NOT q.vehicle_id = ANY(candidates) OR q.vehicle_id = ANY(locked_ids));
    GET DIAGNOSTICS removed = ROW_COUNT;
    done := done + removed;
    EXIT WHEN candidates IS NOT NULL;
  END LOOP;
  RETURN done;
END $function$;

COMMENT ON FUNCTION public.drain_listing_photo_summary_queue(integer,integer) IS
  'Refresh queued listing attributions within the time budget. Reconcile zero counts for eligible external BaT galleries recorded before their listing. Returns keys completed.';

COMMIT;
