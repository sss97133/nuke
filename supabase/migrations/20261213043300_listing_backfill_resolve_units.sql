-- listing-obs-backfill and resolve-marketplace-listing-vehicle: both jobs fail every run; each gets its cause fixed.
--
-- listing-obs-backfill (288 of 288 runs failed in 24 h to 2026-12-13 03:00Z, 968 in a row):
--   listing_snapshots_vehicle_id_fkey, vehicle 0c6e55f6-... not in vehicles. marketplace_listings.vehicle_id has no
--   key, so a listing can name a vehicle row that is gone (22 of the fb cursor's first 800), and
--   listing_snapshot_capture_row copied that id into listing_snapshots, which does have the key. The same copy fails
--   inside trg_listing_snapshot_capture on live writes, where it is swallowed as a WARNING and the snapshot is lost.
--   The fb cursor never moved, and listing_obs_backfill_next ran 'fb' before 'sales', so 'sales' never started.
--   FIX. A missing parent is unresolved: listing_snapshot_capture_row and listing_outcome_from_ml write vehicle_id
--   only when the vehicle row exists; listing_obs_backfill_fb nulls it in its batch and puts those listings on
--   marketplace_listing_vehicle_queue, where resolve_marketplace_listing_vehicle (which already clears a dangling
--   id before resolving) logs cleared_missing_vehicle, or follows vehicle_merge_terminal and logs followed_merge.
--   The dispatcher takes the source that ran longest ago, so 'sales' starts on the next run.
--   20261213043500 adds the key marketplace_listings.vehicle_id -> vehicles (NOT VALID, ON DELETE SET NULL).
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
-- Touches: six functions (grants unchanged), cron job resolve-marketplace-listing-vehicle's command. Row writes
-- are the jobs' own: marketplace_listing_vehicle_queue, marketplace_listing_vehicle_log, listing_* tables.
-- Reversal: restore the six bodies from 20261209280000 and 20261201161210 and the previous cron command
-- (SELECT public.resolve_marketplace_listing_vehicles_queue(NULL, 80)).

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.listing_snapshot_capture_row(m marketplace_listings, p_writer text)
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE v_id bigint; v_hash text;
BEGIN
  IF m.url IS NULL THEN RETURN NULL; END IF;
  v_hash := md5(concat_ws('|', m.title, m.description, coalesce(m.current_price, m.price)::text,
                          array_to_string(coalesce(m.all_images, ARRAY[m.image_url]), ','), lower(m.status), m.mileage::text, m.removed_at::text));
  INSERT INTO public.listing_snapshots (platform, source_url, marketplace_listing_id, vehicle_id, title, description, ask, mileage,
         location, seller_name, seller_profile_url, photo_urls, status, first_seen_at, last_seen_at, removed_at, attrs, content_hash, writer)
  VALUES (coalesce(m.platform, 'facebook_marketplace'), m.url, m.id,
          -- a listing whose vehicle row is gone is unresolved here; resolve_marketplace_listing_vehicle relinks it
          (SELECT v.id FROM public.vehicles v WHERE v.id = m.vehicle_id), m.title, m.description,
          coalesce(m.current_price, m.price), m.mileage, m.location, m.seller_name, m.seller_profile_url,
          coalesce(m.all_images, CASE WHEN m.image_url IS NULL THEN '{}'::text[] ELSE ARRAY[m.image_url] END),
          m.status, coalesce(m.first_seen_at, m.created_at), m.last_seen_at, m.removed_at,
          jsonb_strip_nulls(jsonb_build_object('year', coalesce(m.parsed_year, m.extracted_year), 'make', m.parsed_make, 'model', m.parsed_model,
            'transmission', m.transmission, 'exterior_color', m.exterior_color, 'listed_days_ago', m.listed_days_ago,
            'facebook_id', m.facebook_id, 'removal_reason', m.removal_reason)),
          v_hash, p_writer)
  ON CONFLICT (platform, source_url, content_hash) DO NOTHING
  RETURNING id INTO v_id;
  RETURN v_id;
END $function$;

CREATE OR REPLACE FUNCTION public.listing_outcome_from_ml(o marketplace_listings, n marketplace_listings)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE v_new numeric := coalesce(n.current_price, n.price); v_old numeric := coalesce(o.current_price, o.price);
        v_first timestamptz := coalesce(n.first_seen_at, n.created_at); v_c int := 0;
BEGIN
  INSERT INTO public.listing_outcomes (marketplace_listing_id, vehicle_id, outcome_kind, outcome_at, price, prev_price, days_from_first_seen, origin_table, origin_id)
  SELECT n.id, (SELECT v.id FROM public.vehicles v WHERE v.id = n.vehicle_id), k.kind, k.at, v_new, v_old, extract(epoch FROM (k.at - v_first)) / 86400.0, 'marketplace_listings', n.id::text
  FROM (VALUES
    ('delisted', n.removed_at, n.removed_at IS NOT NULL AND (o.id IS NULL OR o.removed_at IS NULL)),
    ('relisted', now(), o.id IS NOT NULL AND o.removed_at IS NOT NULL AND n.removed_at IS NULL),
    ('sold', coalesce(n.removed_at, n.last_seen_at, now()), lower(coalesce(n.status, '')) = 'sold' AND lower(coalesce(o.status, '')) <> 'sold'),
    ('price_cut', now(), o.id IS NOT NULL AND v_new < v_old),
    ('price_raise', now(), o.id IS NOT NULL AND v_new > v_old)
  ) k(kind, at, fire)
  WHERE k.fire AND k.at IS NOT NULL
  ON CONFLICT (origin_table, origin_id, outcome_kind, outcome_at) DO NOTHING;
  GET DIAGNOSTICS v_c = ROW_COUNT;
  RETURN v_c;
END $function$;

CREATE OR REPLACE FUNCTION public.listing_obs_backfill_fb(p_limit integer DEFAULT 1000)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public'
 SET statement_timeout TO '170s'
AS $function$
DECLARE v_cur uuid; v_max uuid; v_cnt int;
BEGIN
  SELECT coalesce(nullif(last_key, ''), '00000000-0000-0000-0000-000000000000')::uuid INTO v_cur
  FROM public.listing_obs_cursors WHERE source = 'fb' FOR UPDATE;
  CREATE TEMP TABLE _lfb ON COMMIT DROP AS SELECT * FROM public.marketplace_listings WHERE id > v_cur ORDER BY id LIMIT p_limit;
  SELECT (SELECT id FROM _lfb ORDER BY id DESC LIMIT 1), count(*) INTO v_max, v_cnt FROM _lfb;
  IF v_max IS NULL THEN
    UPDATE public.listing_obs_cursors SET done = true, updated_at = now() WHERE source = 'fb';
    RETURN 0;
  END IF;

  -- A listing whose vehicle row is gone (marketplace_listings.vehicle_id had no key): unresolved in this batch, and
  -- queued for resolve_marketplace_listing_vehicle, which logs cleared_missing_vehicle and resolves it again.
  CREATE TEMP TABLE _lfb_gone ON COMMIT DROP AS
    SELECT l.id FROM _lfb l
    WHERE l.vehicle_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = l.vehicle_id);
  INSERT INTO public.marketplace_listing_vehicle_queue (listing_id)
    SELECT g.id FROM _lfb_gone g ON CONFLICT (listing_id) DO NOTHING;
  UPDATE _lfb l SET vehicle_id = NULL WHERE l.id IN (SELECT g.id FROM _lfb_gone g);

  PERFORM public.listing_snapshot_capture_row(m, 'listing_obs_backfill_fb') FROM public.marketplace_listings m WHERE m.id IN (SELECT id FROM _lfb);
  PERFORM public.listing_outcome_from_ml(NULL::public.marketplace_listings, m) FROM public.marketplace_listings m WHERE m.id IN (SELECT id FROM _lfb);

  INSERT INTO public.listing_observations (marketplace_listing_id, vehicle_id, type_key, value_text, evidence_kind, source_field,
         span_start, excerpt, confidence, extractor, rule_id)
  SELECT m.id, m.vehicle_id, t.type_key, t.value_text, 'text_span', t.source_field, t.span_start, t.excerpt, t.confidence, 'txt-v1', t.rule_id
  FROM _lfb m CROSS JOIN LATERAL public.listing_text_observe(m.title, left(coalesce(m.description, ''), 6000)) t
  ON CONFLICT (marketplace_listing_id, type_key, value_text, extractor)
    WHERE marketplace_listing_id IS NOT NULL AND auction_event_id IS NULL AND read_id IS NULL DO NOTHING;

  INSERT INTO public.listing_observations (marketplace_listing_id, vehicle_id, type_key, value_text, value_num, evidence_kind, source_field, confidence, extractor)
  SELECT m.id, m.vehicle_id, d.type_key, d.value_text, d.value_num, 'field', d.source_field, 1.0, 'derived-v1'
  FROM _lfb m CROSS JOIN LATERAL (VALUES
      ('listing.desc_len', public.listing_bucket('listing.desc_len', length(coalesce(m.description, ''))), length(coalesce(m.description, ''))::numeric, 'marketplace_listings.description'),
      ('photo.count', public.listing_bucket('photo.count', cardinality(m.all_images)), cardinality(m.all_images)::numeric, 'marketplace_listings.all_images'),
      ('data.mileage', CASE WHEN m.mileage IS NULL OR m.mileage IN (0, 999999, 123456) THEN 'unknown' ELSE 'known' END, m.mileage::numeric, 'marketplace_listings.mileage'),
      ('market.days_on_market', public.listing_bucket('market.days_on_market',
           extract(epoch FROM (coalesce(m.removed_at, m.last_seen_at) - coalesce(m.first_seen_at, m.created_at))) / 86400.0),
         round((extract(epoch FROM (coalesce(m.removed_at, m.last_seen_at) - coalesce(m.first_seen_at, m.created_at))) / 86400.0)::numeric, 1), 'marketplace_listings.first_seen_at/removed_at'),
      ('market.channel', 'private', NULL::numeric, 'marketplace_listings.platform')
  ) d(type_key, value_text, value_num, source_field)
  WHERE d.value_text IS NOT NULL
  ON CONFLICT (marketplace_listing_id, type_key, value_text, extractor)
    WHERE marketplace_listing_id IS NOT NULL AND auction_event_id IS NULL AND read_id IS NULL DO NOTHING;

  UPDATE public.listing_obs_cursors SET last_key = v_max::text, updated_at = now() WHERE source = 'fb';
  RETURN v_cnt;
END $function$;

CREATE OR REPLACE FUNCTION public.listing_obs_backfill_next(p_limit integer DEFAULT 800)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'public'
 SET statement_timeout TO '170s'
AS $function$
DECLARE v_src text; v_n int;
BEGIN
  SELECT source INTO v_src FROM public.listing_obs_cursors WHERE NOT done
  -- the source that ran longest ago goes next (each run stamps its cursor), ties in the old fixed order
  ORDER BY updated_at, CASE source WHEN 'v3bt' THEN 1 WHEN 'fb' THEN 2 ELSE 3 END LIMIT 1;
  IF v_src IS NULL THEN RETURN 'all done'; END IF;
  IF v_src = 'fb' THEN v_n := public.listing_obs_backfill_fb(p_limit);
  ELSE v_n := public.listing_obs_backfill_lots(v_src, p_limit); END IF;
  RETURN v_src || ':' || v_n;
END $function$;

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
