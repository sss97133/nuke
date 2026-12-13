-- resolve-marketplace-listing-vehicle: every run since 2026-12-12 18:50Z was cancelled; each cause gets its fix.
-- (listing-obs-backfill's missing-parent failure is #4762, 20261213030445; this file does not touch its functions.)
--
-- resolve-marketplace-listing-vehicle (182 of 288 failed on its 30 s statement_timeout; last listing resolved
-- 2026-12-12 18:50Z; queue 81):
--   1. "SELECT ve.vehicle_id FROM vehicle_events ..." (71 cancels): idx_vehicle_events_platform_listing is INVALID
--      (its one-shot build job has failed on lock timeout daily since 12-10), so the planner walks all of
--      idx_vehicle_events_dedup (cost 24,243). 20261213043100 builds the index; here the lookup reads the events by
--      (source_platform, source_listing_id) first and joins the vehicle after.
--   2. "SELECT o.vehicle_id FROM marketplace_listings o ... OR marketplace_listing_canonical_url(...) = v_url"
--      (54 cancels): the third arm cannot use an index, so every listing resolved scans all 144,313. Measured
--      2026-12-13: 0 listings with a blank or padded facebook_id, and facebook_id is unique, so that arm can only
--      name the listing itself. Removed; the two url arms use idx_marketplace_listings_url.
--   3. The vehicles INSERT (45 cancels): trigger_auto_link_origin_org links the vehicle to its organization and
--      update_organization_stats recounts that organization (COUNT(DISTINCT) over 150-190k links) per vehicle.
--      The queue call sets app.skip_org_stats_trigger and steps total_vehicles once for the vehicles it created.
--   4. Three listings at the head of the queue (219 attempts each) fail vehicle_images_url_scheme_check: their
--      image_url is a withheld-URL marker, not a URL. Only http(s) values become vehicle_images or
--      primary_image_url; the queue takes the least-tried listings first.
--   5. One cancel rolled back the whole batch of 80. The queue call stops taking listings after 15 s, and the cron
--      command runs four calls of 20 with COMMIT between them (statement_timeout applies per statement), so each
--      call is its own unit of progress.
--   6. A listing naming a vehicle row that is gone was cleared silently before resolving; it is now counted in
--      marketplace_listing_vehicle_log as cleared_missing_vehicle, and a listing naming a merged vehicle follows
--      vehicle_merge_terminal (followed_merge). 20261213043500 adds the key on marketplace_listings.vehicle_id.
-- Touches: two functions (grants unchanged), cron job resolve-marketplace-listing-vehicle's command. Row writes are
-- the job's own: marketplace_listings.vehicle_id, marketplace_listing_vehicle_queue, marketplace_listing_vehicle_log,
-- vehicles, vehicle_images, businesses.total_vehicles.
-- Reversal: restore the two bodies from 20261201161210 and the previous cron command
-- (SELECT public.resolve_marketplace_listing_vehicles_queue(NULL, 80)).

-- guardrail-allow(testimony-write): resolve_marketplace_listing_vehicle: same write as 20261201161210 (copies a listing's photos into vehicle_images for the vehicle it creates or links); this file only narrows it to http(s) URLs.

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.resolve_marketplace_listing_vehicle(p_listing_id uuid, p_run_id text DEFAULT NULL::text, p_raise boolean DEFAULT true)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  m public.marketplace_listings%ROWTYPE;
  v_run text;
  v_url text;
  v_vin text;
  v_id uuid;
  v_created boolean := false;
  v_action text;
  v_detail text := NULL;
  v_city text;
  v_state text;
  v_price numeric;
  v_images text[];
  v_img_ids uuid[] := ARRAY[]::uuid[];
  v_img text;
  v_pos int := 0;
  v_new_img uuid;
  v_has_primary boolean;
  v_term uuid;
BEGIN
  v_run := nullif(btrim(coalesce(p_run_id, current_setting('app.run_id', true), '')), '');
  IF v_run IS NULL THEN
    v_run := 'resolve_marketplace_listing_vehicle:' || to_char(timezone('UTC', now()), 'YYYY-MM-DD') || ':' || txid_current()::text;
  END IF;
  PERFORM set_config('app.run_id', v_run, true);

  SELECT * INTO m FROM public.marketplace_listings WHERE id = p_listing_id;
  IF NOT FOUND THEN
    RETURN 'skipped_missing_listing';
  END IF;

  IF m.vehicle_id IS NOT NULL THEN
    -- merged away: the listing follows the merge chain to the vehicle that holds the record now
    v_term := public.vehicle_merge_terminal(m.vehicle_id);
    IF v_term IS NOT NULL AND v_term <> m.vehicle_id THEN
      UPDATE public.marketplace_listings SET vehicle_id = v_term WHERE id = m.id AND vehicle_id = m.vehicle_id;
      DELETE FROM public.marketplace_listing_vehicle_queue WHERE listing_id = m.id;
      INSERT INTO public.marketplace_listing_vehicle_log (run_id, listing_id, vehicle_id, action, detail)
      VALUES (v_run, m.id, v_term, 'followed_merge', m.vehicle_id::text);
      RETURN 'followed_merge';
    END IF;
    IF EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = m.vehicle_id AND v.deleted_at IS NULL) THEN
      DELETE FROM public.marketplace_listing_vehicle_queue WHERE listing_id = m.id;
      INSERT INTO public.marketplace_listing_vehicle_log (run_id, listing_id, vehicle_id, action, detail)
      VALUES (v_run, m.id, m.vehicle_id, 'skipped_already_linked', NULL);
      RETURN 'skipped_already_linked';
    END IF;
    -- dangling vehicle_id (no such vehicle, or deleted): counted in the log, then cleared so we can resolve
    INSERT INTO public.marketplace_listing_vehicle_log (run_id, listing_id, action, detail)
    VALUES (v_run, m.id, 'cleared_missing_vehicle', m.vehicle_id::text);
    UPDATE public.marketplace_listings SET vehicle_id = NULL WHERE id = m.id AND vehicle_id = m.vehicle_id;
    m.vehicle_id := NULL;
  END IF;

  IF coalesce(m.platform, 'facebook_marketplace') NOT IN ('facebook_marketplace', 'facebook-marketplace', 'facebook') THEN
    INSERT INTO public.marketplace_listing_vehicle_log (run_id, listing_id, action, detail)
    VALUES (v_run, m.id, 'skipped_platform', m.platform);
    RETURN 'skipped_platform';
  END IF;

  IF btrim(coalesce(m.facebook_id, '')) = '' THEN
    INSERT INTO public.marketplace_listing_vehicle_log (run_id, listing_id, action, detail)
    VALUES (v_run, m.id, 'skipped_no_facebook_id', NULL);
    RETURN 'skipped_no_facebook_id';
  END IF;

  v_url := public.marketplace_listing_canonical_url(m.facebook_id, m.url);
  v_vin := public.marketplace_listing_extract_vin(m.title, m.description);

  -- 1. Same facebook_id already linked to a live vehicle.
  SELECT o.vehicle_id INTO v_id
  FROM public.marketplace_listings o
  JOIN public.vehicles v ON v.id = o.vehicle_id AND v.deleted_at IS NULL
    AND coalesce(v.status, '') IS DISTINCT FROM 'merged'
    AND v.merged_into_vehicle_id IS NULL
  WHERE o.facebook_id = m.facebook_id
    AND o.id <> m.id
    AND o.vehicle_id IS NOT NULL
  ORDER BY o.last_seen_at DESC NULLS LAST
  LIMIT 1;

  IF v_id IS NOT NULL THEN
    v_action := 'matched_facebook_id';
  END IF;

  -- 2. Same canonical / raw URL already linked.
  IF v_id IS NULL AND v_url IS NOT NULL THEN
    SELECT o.vehicle_id INTO v_id
    FROM public.marketplace_listings o
    JOIN public.vehicles v ON v.id = o.vehicle_id AND v.deleted_at IS NULL
      AND coalesce(v.status, '') IS DISTINCT FROM 'merged'
      AND v.merged_into_vehicle_id IS NULL
    WHERE o.id <> m.id
      AND o.vehicle_id IS NOT NULL
      -- marketplace_listing_canonical_url(o.facebook_id, o.url) = v_url was a third arm here; it made this a scan of
      -- every listing, and with facebook_id unique and never blank or padded it can only name the listing itself.
      AND o.url IN (m.url, v_url)
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      v_action := 'matched_url';
    END IF;
  END IF;

  -- 3. VIN in the title or description.
  IF v_id IS NULL AND v_vin IS NOT NULL THEN
    SELECT v.id INTO v_id
    FROM public.vehicles v
    WHERE v.deleted_at IS NULL
      AND coalesce(v.status, '') IS DISTINCT FROM 'merged'
      AND v.merged_into_vehicle_id IS NULL
      AND v.vin IS NOT NULL
      AND upper(btrim(v.vin)) = v_vin
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      v_action := 'matched_vin';
    END IF;
  END IF;

  -- 4. Existing classified-listing identity: vehicles.listing_url or a listing event.
  IF v_id IS NULL AND v_url IS NOT NULL THEN
    SELECT v.id INTO v_id
    FROM public.vehicles v
    WHERE v.deleted_at IS NULL
      AND coalesce(v.status, '') IS DISTINCT FROM 'merged'
      AND v.merged_into_vehicle_id IS NULL
      AND v.listing_url = v_url
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      v_action := 'matched_listing_url';
    END IF;
  END IF;

  IF v_id IS NULL THEN
    SELECT ve.vehicle_id INTO v_id
    FROM (SELECT e.vehicle_id, e.extracted_at FROM public.vehicle_events e
          WHERE e.source_platform = 'facebook_marketplace'
            AND e.source_listing_id = btrim(m.facebook_id)
            AND e.event_type = 'listing'
          OFFSET 0) ve
    JOIN public.vehicles v ON v.id = ve.vehicle_id AND v.deleted_at IS NULL
      AND coalesce(v.status, '') IS DISTINCT FROM 'merged'
      AND v.merged_into_vehicle_id IS NULL
    ORDER BY ve.extracted_at DESC NULLS LAST
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      v_action := 'matched_listing_event';
    END IF;
  END IF;

  -- Do not use suggested_vehicle_id (soft YMM suggestion, not identity).
  -- Do not merge existing vehicles; Year+Make+Model remains a merge_proposal in ingest, not a link here.

  IF v_id IS NULL THEN
    v_price := coalesce(m.current_price, m.price::numeric);
    IF v_price IS NOT NULL AND v_price <= 0 THEN
      v_price := NULL;
    END IF;
    IF m.location ~ '^[^,]{2,},\s*[A-Z]{2}$' THEN
      v_city := btrim(split_part(m.location, ',', 1));
      v_state := btrim(split_part(m.location, ',', 2));
    END IF;

    BEGIN
      INSERT INTO public.vehicles (
        year, make, model, vin, status,
        primary_image_url,
        source, platform_source,
        description, mileage, transmission, color,
        asking_price, price,
        location, city, state,
        listing_url, listing_source,
        seller_name,
        origin_metadata
      ) VALUES (
        m.parsed_year,
        nullif(btrim(m.parsed_make), ''),
        nullif(btrim(m.parsed_model), ''),
        v_vin,
        'discovered',
        (SELECT btrim(u) FROM unnest(ARRAY[m.image_url] || coalesce(m.all_images, ARRAY[]::text[])) WITH ORDINALITY x(u, i)
          WHERE btrim(u) ~ '^https?://' ORDER BY i LIMIT 1),
        'facebook_marketplace',
        'facebook_marketplace',
        m.description,
        m.mileage,
        m.transmission,
        m.exterior_color,
        v_price,
        CASE WHEN v_price IS NOT NULL THEN round(v_price) END,
        m.location, v_city, v_state,
        v_url,
        'facebook_marketplace',
        nullif(btrim(m.seller_name), ''),
        jsonb_build_object(
          'producer', 'resolve_marketplace_listing_vehicle',
          'version', 'v1',
          'run_id', v_run
        )
      )
      RETURNING id INTO v_id;
      v_created := true;
      v_action := 'created_vehicle';
    EXCEPTION WHEN unique_violation THEN
      -- listing_url or VIN unique: treat as existing identity, do not merge blindly beyond that key.
      SELECT v.id INTO v_id
      FROM public.vehicles v
      WHERE v.deleted_at IS NULL
        AND (
          (v_url IS NOT NULL AND v.listing_url = v_url)
          OR (v_vin IS NOT NULL AND upper(btrim(v.vin)) = v_vin)
        )
        AND coalesce(v.status, '') IS DISTINCT FROM 'merged'
      LIMIT 1;
      IF v_id IS NULL THEN
        RAISE;
      END IF;
      v_action := 'matched_unique_conflict';
      v_detail := SQLERRM;
    END;
  END IF;

  -- Images: listing columns only (Muse often omits them; do not invent URLs).
  v_images := ARRAY(
    SELECT DISTINCT u
    FROM unnest(
      coalesce(m.all_images, ARRAY[]::text[])
      || CASE WHEN nullif(btrim(m.image_url), '') IS NOT NULL THEN ARRAY[m.image_url] ELSE ARRAY[]::text[] END
    ) AS u
    -- vehicle_images_url_scheme_check: a listing photo is an http(s) URL; a withheld-URL marker is not one
    WHERE btrim(u) ~ '^https?://'
  );

  IF v_id IS NOT NULL AND v_images IS NOT NULL AND array_length(v_images, 1) IS NOT NULL THEN
    SELECT (v.primary_image_url IS NOT NULL AND btrim(v.primary_image_url) <> '')
      INTO v_has_primary
    FROM public.vehicles v WHERE v.id = v_id;

    FOREACH v_img IN ARRAY v_images LOOP
      IF EXISTS (SELECT 1 FROM public.vehicle_images vi WHERE vi.vehicle_id = v_id AND vi.image_url = v_img) THEN
        CONTINUE;
      END IF;
      INSERT INTO public.vehicle_images (
        vehicle_id, image_url, position, display_order, is_primary,
        source, is_external, ai_processing_status, source_url
      ) VALUES (
        v_id, v_img, v_pos, v_pos,
        (NOT v_has_primary AND v_pos = 0),
        'facebook_marketplace', true, 'skipped', v_url
      )
      RETURNING id INTO v_new_img;
      v_img_ids := v_img_ids || v_new_img;
      v_pos := v_pos + 1;
    END LOOP;

    IF NOT v_has_primary AND v_images[1] IS NOT NULL THEN
      UPDATE public.vehicles
      SET primary_image_url = v_images[1],
          has_photos = true
      WHERE id = v_id
        AND (primary_image_url IS NULL OR btrim(primary_image_url) = '');
    ELSIF array_length(v_img_ids, 1) IS NOT NULL THEN
      UPDATE public.vehicles SET has_photos = true WHERE id = v_id AND has_photos IS DISTINCT FROM true;
    END IF;
  END IF;

  UPDATE public.marketplace_listings
  SET vehicle_id = v_id
  WHERE id = m.id
    AND vehicle_id IS NULL;

  DELETE FROM public.marketplace_listing_vehicle_queue WHERE listing_id = m.id;

  INSERT INTO public.marketplace_listing_vehicle_log (
    run_id, listing_id, vehicle_id, action, detail, created_vehicle, image_ids
  ) VALUES (
    v_run, m.id, v_id, v_action, v_detail, v_created, NULLIF(v_img_ids, ARRAY[]::uuid[])
  );

  RETURN v_action;
EXCEPTION WHEN others THEN
  INSERT INTO public.marketplace_listing_vehicle_log (run_id, listing_id, vehicle_id, action, detail)
  VALUES (coalesce(v_run, p_run_id, 'error'), p_listing_id, v_id, 'error', SQLERRM);
  UPDATE public.marketplace_listing_vehicle_queue
  SET attempts = attempts + 1, last_error = SQLERRM, last_attempt_at = now()
  WHERE listing_id = p_listing_id;
  IF p_raise THEN
    RAISE;
  END IF;
  RAISE WARNING 'resolve_marketplace_listing_vehicle %: %', p_listing_id, SQLERRM;
  RETURN 'error';
END;
$function$;

CREATE OR REPLACE FUNCTION public.resolve_marketplace_listing_vehicles_queue(p_run_id text DEFAULT NULL::text, p_limit integer DEFAULT 80)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_run text;
  v_limit int;
  r record;
  v_action text;
  v_counts jsonb := '{}'::jsonb;
  v_n int := 0;
  v_t0 timestamptz := clock_timestamp();
  v_new uuid[] := ARRAY[]::uuid[];
  v_skip text;
  v_left int := 0;
BEGIN
  v_limit := GREATEST(1, LEAST(coalesce(p_limit, 80), 200));
  v_run := nullif(btrim(p_run_id), '');
  IF v_run IS NULL THEN
    v_run := 'resolve_marketplace_listing_vehicle:' || to_char(timezone('UTC', now()), 'YYYY-MM-DD"T"HH24MI') || ':drain';
  END IF;
  PERFORM set_config('app.run_id', v_run, true);
  -- A new vehicle's organization link recounted the whole organization (recount_organization_stats: 150-190k
  -- links for the big ones) once per vehicle; the trigger is skipped here and the totals are stepped once below.
  v_skip := current_setting('app.skip_org_stats_trigger', true);
  PERFORM set_config('app.skip_org_stats_trigger', 'on', true);

  FOR r IN
    SELECT q.listing_id
    FROM public.marketplace_listing_vehicle_queue q
    -- a listing that keeps failing goes behind the ones not yet tried
    ORDER BY q.attempts, q.enqueued_at
    LIMIT v_limit
  LOOP
    -- 15 s of work per call: the caller's statement_timeout cancels the whole call, so the call ends first
    EXIT WHEN clock_timestamp() - v_t0 > interval '15 seconds';
    v_action := public.resolve_marketplace_listing_vehicle(r.listing_id, v_run, false);
    v_counts := v_counts || jsonb_build_object(v_action, coalesce((v_counts->>v_action)::int, 0) + 1);
    v_n := v_n + 1;
    IF v_action = 'created_vehicle' THEN
      v_new := v_new || ARRAY(SELECT l.vehicle_id FROM public.marketplace_listing_vehicle_log l
        WHERE l.listing_id = r.listing_id AND l.run_id = v_run AND l.created_vehicle ORDER BY l.id DESC LIMIT 1);
    END IF;
  END LOOP;

  PERFORM set_config('app.skip_org_stats_trigger', coalesce(v_skip, ''), true);
  IF cardinality(v_new) > 0 THEN
    -- the vehicles are new, so each is one more distinct vehicle for every organization it was linked to
    UPDATE public.businesses b SET total_vehicles = coalesce(b.total_vehicles, 0) + c.n, updated_at = now()
    FROM (SELECT ov.organization_id, count(DISTINCT ov.vehicle_id) n FROM public.organization_vehicles ov
          WHERE ov.vehicle_id = ANY (v_new) GROUP BY ov.organization_id) c
    WHERE b.id = c.organization_id;
  END IF;
  SELECT count(*) INTO v_left FROM public.marketplace_listing_vehicle_queue;

  RETURN jsonb_build_object('run_id', v_run, 'processed', v_n, 'actions', v_counts, 'queued', v_left,
    'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000));
END;
$function$;

DO $cron$
DECLARE v_job bigint := (SELECT jobid FROM cron.job WHERE jobname = 'resolve-marketplace-listing-vehicle');
BEGIN
  IF v_job IS NULL THEN RAISE EXCEPTION 'cron job resolve-marketplace-listing-vehicle is missing'; END IF;
  PERFORM cron.alter_job(v_job, command := $cmd$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.resolve_marketplace_listing_vehicles_queue(NULL, 20); COMMIT; SELECT public.resolve_marketplace_listing_vehicles_queue(NULL, 20); COMMIT; SELECT public.resolve_marketplace_listing_vehicles_queue(NULL, 20); COMMIT; SELECT public.resolve_marketplace_listing_vehicles_queue(NULL, 20);$cmd$);
END
$cron$;

COMMIT;
