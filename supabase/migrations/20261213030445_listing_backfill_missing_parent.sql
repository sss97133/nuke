-- One missing marketplace vehicle used to abort the batch and starve the sales cursor.
-- Same invoker permissions, destination FKs, source, batch limit, schedule and auction-close guard.
-- No data replay here. Existing scheduled work resumes from its own cursor.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';

CREATE OR REPLACE FUNCTION public.trg_listing_snapshot_capture() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $fn$
DECLARE m public.marketplace_listings;
BEGIN
  BEGIN
    -- Sanitize the projection only. Never change the identifier on the source row.
    m := NEW;
    IF m.vehicle_id IS NOT NULL AND NOT EXISTS (SELECT FROM public.vehicles v WHERE v.id = m.vehicle_id) THEN
      m.vehicle_id := NULL;
    END IF;
    PERFORM public.listing_snapshot_capture_row(m, 'trg_listing_snapshot_capture');
    IF TG_OP = 'UPDATE' THEN PERFORM public.listing_outcome_from_ml(OLD, m); END IF;
  EXCEPTION WHEN OTHERS THEN
    -- never block ingestion; the failure is visible in the log and the snapshot gauge goes flat
    RAISE WARNING 'listing snapshot capture failed for %: %', NEW.id, SQLERRM;
  END;
  RETURN NULL;
END $fn$;

CREATE OR REPLACE FUNCTION public.listing_obs_backfill_fb(p_limit int DEFAULT 1000)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_cur uuid; v_max uuid; v_cnt int;
BEGIN
  SELECT coalesce(nullif(last_key, ''), '00000000-0000-0000-0000-000000000000')::uuid INTO v_cur
  FROM public.listing_obs_cursors WHERE source = 'fb' FOR UPDATE;
  CREATE TEMP TABLE _lfb ON COMMIT DROP AS SELECT * FROM public.marketplace_listings WHERE id > v_cur ORDER BY id LIMIT p_limit;
  SELECT (SELECT id FROM pg_temp._lfb ORDER BY id DESC LIMIT 1), count(*) INTO v_max, v_cnt FROM pg_temp._lfb;
  IF v_max IS NULL THEN
    UPDATE public.listing_obs_cursors SET done = true, updated_at = now() WHERE source = 'fb';
    RETURN 0;
  END IF;

  -- Keep the original assertion in the source and in the lander's missing-parent log.
  -- Every projection below uses the SAME staged listing version. Only its optional
  -- vehicle edge is unresolved. The listing FK, evidence and cursor remain atomic.
  WITH missing AS MATERIALIZED (
    SELECT m.id, m.vehicle_id FROM pg_temp._lfb m
    WHERE m.vehicle_id IS NOT NULL AND NOT EXISTS (SELECT FROM public.vehicles v WHERE v.id = m.vehicle_id)
  ), held AS (
    UPDATE pg_temp._lfb m SET vehicle_id = NULL FROM missing x WHERE m.id = x.id
    RETURNING m.id, x.vehicle_id
  )
  INSERT INTO public.marketplace_listing_event_log (run_id, listing_id, vehicle_id, action, detail)
  SELECT 'listing_obs_backfill_fb:' || txid_current(), h.id, h.vehicle_id, 'skipped_missing_vehicle',
         'Listing retained without vehicle binding' FROM held h;

  PERFORM public.listing_snapshot_capture_row(ROW(m.*)::public.marketplace_listings, 'listing_obs_backfill_fb')
  FROM pg_temp._lfb m;
  PERFORM public.listing_outcome_from_ml(NULL::public.marketplace_listings, ROW(m.*)::public.marketplace_listings)
  FROM pg_temp._lfb m;

  INSERT INTO public.listing_observations (marketplace_listing_id, vehicle_id, type_key, value_text, evidence_kind, source_field,
         span_start, excerpt, confidence, extractor, rule_id)
  SELECT m.id, m.vehicle_id, t.type_key, t.value_text, 'text_span', t.source_field, t.span_start, t.excerpt, t.confidence, 'txt-v1', t.rule_id
  FROM pg_temp._lfb m CROSS JOIN LATERAL public.listing_text_observe(m.title, left(coalesce(m.description, ''), 6000)) t
  ON CONFLICT (marketplace_listing_id, type_key, value_text, extractor)
    WHERE marketplace_listing_id IS NOT NULL AND auction_event_id IS NULL AND read_id IS NULL DO NOTHING;

  INSERT INTO public.listing_observations (marketplace_listing_id, vehicle_id, type_key, value_text, value_num, evidence_kind, source_field, confidence, extractor)
  SELECT m.id, m.vehicle_id, d.type_key, d.value_text, d.value_num, 'field', d.source_field, 1.0, 'derived-v1'
  FROM pg_temp._lfb m CROSS JOIN LATERAL (VALUES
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
END $fn$;

CREATE OR REPLACE FUNCTION public.listing_obs_backfill_next(p_limit int DEFAULT 800)
RETURNS text LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_src text; v_n int;
BEGIN
  SELECT source INTO v_src FROM public.listing_obs_cursors WHERE NOT done
  -- Keep the v3 baseline first. Alternate the two remaining lanes on the existing
  -- five-minute schedule even if the previous transaction rolled back its cursor.
  ORDER BY CASE WHEN source = 'v3bt' THEN 0
                WHEN source = 'fb' AND mod(floor(extract(epoch FROM statement_timestamp()) / 300), 2) = 0 THEN 1
                WHEN source = 'sales' THEN 2 ELSE 3 END
  LIMIT 1;
  IF v_src IS NULL THEN RETURN 'all done'; END IF;
  IF v_src = 'fb' THEN v_n := public.listing_obs_backfill_fb(p_limit);
  ELSE v_n := public.listing_obs_backfill_lots(v_src, p_limit); END IF;
  RETURN v_src || ':' || v_n;
END $fn$;

COMMIT;
