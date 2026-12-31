-- A new auction can unlock an entire import after earlier photos were
-- already counted. Reuse the listing refresh and its short transaction.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc
    WHERE oid = 'public.drain_listing_photo_summary_queue(integer,integer)'::regprocedure
      AND NOT prosecdef AND md5(prosrc) IN ('8b8c93aca7fc62eaec6f9189cfc605c4', '8d3946cb5a8e50a38446d313f749c66c')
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
      = '8d3946cb5a8e50a38446d313f749c66c' THEN RETURN; END IF;
  SELECT array_agg(vehicle_id) INTO targets FROM (
    SELECT DISTINCT v.id AS vehicle_id
    FROM public.monitored_auctions a
    JOIN public.auction_events_canonical e ON e.source_url = a.external_auction_url AND e.source = 'bat'
    JOIN public.vehicles v ON v.id = e.vehicle_id AND v.bat_auction_url = e.source_url
    WHERE a.is_live AND a.auction_end_time >= now()
      AND a.external_auction_url LIKE 'https://bringatrailer.com/listing/%'
      AND v.image_count BETWEEN 1 AND 799 AND v.is_public AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND EXISTS (
        SELECT 1 FROM public.vehicle_images i
        WHERE i.vehicle_id = v.id
        LIMIT 1 OFFSET least(800, greatest(0, v.image_count)))
      AND NOT EXISTS (
        SELECT 1 FROM public.vehicle_images i
        WHERE i.vehicle_id = v.id LIMIT 1 OFFSET 800)
    ORDER BY v.id LIMIT 101
  ) q;
  IF cardinality(targets) > 100 THEN RAISE EXCEPTION 'Review expanded prior BaT gallery population'; END IF;
  INSERT INTO public.vehicle_listing_photo_summary_queue (vehicle_id, run_id)
  SELECT id, 'bat_gallery_after_prior_v1' FROM unnest(targets) AS u(id)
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

    -- Select through the event owner. A monitor can still name a separate
    -- discovery record after a VIN match. Never move a photo or an event.
    SELECT array_agg(v.id) INTO candidates
    FROM public.vehicles v
    WHERE v.id = ANY(ids) AND v.image_count BETWEEN 0 AND 799 AND v.is_public AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND (CASE WHEN v.image_count = 0 THEN v.listing_url ELSE v.bat_auction_url END)
          LIKE 'https://bringatrailer.com/listing/%'
      AND EXISTS (
        SELECT 1 FROM public.auction_events_canonical e
        WHERE e.vehicle_id = v.id AND e.source = 'bat'
          AND e.source_url = CASE WHEN v.image_count = 0 THEN v.listing_url ELSE v.bat_auction_url END)
      AND EXISTS (
        SELECT 1 FROM public.vehicle_images i
        WHERE i.vehicle_id = v.id AND i.source = 'bat_import' AND i.vision_gate_status::text = 'pending')
      AND (v.image_count = 0 OR EXISTS (
        SELECT 1 FROM public.vehicle_images i WHERE i.vehicle_id = v.id
        LIMIT 1 OFFSET least(800, greatest(0, v.image_count))));

    IF candidates IS NOT NULL THEN
      -- Acquire in key order after the ordinary summary refresh. Leave any
      -- contended keys in the queue and finish this transaction after this chunk.
      SELECT array_agg(id) INTO locked_ids FROM (
        SELECT id FROM public.vehicles WHERE id = ANY(candidates)
        ORDER BY id FOR NO KEY UPDATE SKIP LOCKED) l;

      -- All images must be eligible. For a nonzero count require an exact
      -- partition into previous imports and a single new batch immediately
      -- preceding this event. Row 801 disqualifies the whole gallery.
      SELECT jsonb_agg(r) INTO repairs FROM (
        SELECT v.id, v.image_count AS prior_n, e.event_id, a.n, a.last_image_at
        FROM public.vehicles v
        CROSS JOIN LATERAL (
          SELECT ev.id AS event_id, ev.created_at, ev.source_url
          FROM public.auction_events_canonical ev
          WHERE ev.vehicle_id = v.id AND ev.source = 'bat'
            AND ev.source_url = CASE WHEN v.image_count = 0 THEN v.listing_url ELSE v.bat_auction_url END
          ORDER BY ev.created_at, ev.id LIMIT 1) e
        CROSS JOIN LATERAL (
          SELECT count(*)::int AS n, max(b.created_at) AS last_image_at,
                 min(b.created_at) FILTER (WHERE c.fresh) AS first_new,
                 max(b.created_at) FILTER (WHERE NOT c.fresh) AS last_prior,
                 count(*) FILTER (WHERE NOT c.fresh) AS prior_count
          FROM (SELECT i.* FROM public.vehicle_images i WHERE i.vehicle_id = v.id LIMIT 801) b
          CROSS JOIN LATERAL (
            SELECT (b.source = 'bat_import' AND b.is_external AND b.vision_gate_status::text = 'pending'
              AND (v.image_count = 0 OR (b.exif_data->>'discovery_url' = e.source_url
                                    AND b.exif_data->>'source_url' = e.source_url))) IS TRUE AS fresh
          ) c
          HAVING count(*) BETWEEN 1 AND 800 AND count(b.created_at) = count(*)
             AND count(*) = count(*) FILTER (WHERE b.user_id IS NULL AND b.is_sensitive IS NOT TRUE
               AND public.vehicle_image_gallery_eligible(b::public.vehicle_images)
               -- Stored aliases can disguise site graphics and recommended lots.
               AND (v.image_count = 0 OR (b.storage_path IS NULL AND b.doc_flag IS NOT TRUE
                 AND coalesce(b.image_url, '') !~* '(/themes/|[.](svg|ico)([?#]|$))'
                 AND coalesce(b.source_url, '') !~* '(/themes/|[.](svg|ico)([?#]|$))'))
               AND (c.fresh OR (v.image_count > 0 AND (
                 (b.is_external AND b.source IN ('bat_import','external_import','ebay_motors','bat',
                                                   'broad_arrow','gooding','classiccars'))
                 OR (b.source = 'jamesedition' AND b.image_url LIKE 'https://img.jamesedition.com/%')
               ))))
        ) a
        WHERE v.id = ANY(locked_ids) AND v.image_count BETWEEN 0 AND 799 AND v.is_public AND v.deleted_at IS NULL
          AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
          AND e.source_url LIKE 'https://bringatrailer.com/listing/%'
          AND a.last_image_at < e.created_at AND a.n > v.image_count AND a.prior_count = v.image_count
          AND (v.image_count = 0 OR (
            a.first_new = a.last_image_at AND a.last_prior < a.first_new
            AND a.first_new >= e.created_at - interval '30 seconds'
            AND NOT EXISTS (
              SELECT 1 FROM public.auction_events_canonical other
              WHERE other.source = 'bat' AND other.source_url = e.source_url AND other.id <> e.event_id)
          ))
      ) r;

      IF repairs IS NOT NULL THEN
        WITH changed AS (
          UPDATE public.vehicles v SET image_count = r.n
          FROM jsonb_to_recordset(repairs) r(id uuid, prior_n int, event_id uuid, n int, last_image_at timestamptz)
          WHERE v.id = r.id AND v.image_count = r.prior_n
          RETURNING v.id, v.image_count, r.prior_n, r.event_id, r.last_image_at)
        INSERT INTO public.profile_fix_log
          (run_id, rule, vehicle_id, target_table, target_pk, column_name, op, before, after, evidence)
        SELECT batch_id, CASE WHEN prior_n = 0 THEN 'bat_gallery_after_listing_v1'
                              ELSE 'bat_gallery_after_prior_v1' END, id, 'vehicles', id, 'image_count', 'update',
               to_jsonb(prior_n), to_jsonb(image_count), jsonb_build_object(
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
  'Refresh queued listing attributions within the time budget. Reconcile eligible BaT imports recorded before their listing, including exact prior gallery totals. Returns keys completed.';

COMMIT;
