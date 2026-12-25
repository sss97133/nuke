-- Undo of 20261225113500, only from the exact body it installs. Events already joined stay joined.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';
SET LOCAL standard_conforming_strings = on;
DO $one_event$
DECLARE
  target constant regprocedure := 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
  previous constant text := '41685cc3ddc55d35be3127470f7836a3';
  wanted constant text := '53c996994733b2edeffff610be1d3bf6';
  declared_old constant text := $k$  fold_vehicle uuid; lot_vehicles integer;
$k$;
  declared_new constant text := $k$  fold_vehicle uuid; lot_vehicles integer; row_vehicle uuid; lot_event uuid;
$k$;
  resolved_old constant text := $k$        IF lot_vehicles IS DISTINCT FROM 1 THEN fold_vehicle:=m.vehicle_id; END IF;
      END IF;
$k$;
  resolved_new constant text := $k$        IF lot_vehicles IS DISTINCT FROM 1 THEN fold_vehicle:=m.vehicle_id; END IF;
      END IF;
      -- One auction event per lot. The page reader files a lot under the car that has its VIN while the monitor stays on the
      -- car made for the URL, so the lot's event can be on either: use the first one made, and the car it is on. Only the
      -- monitor's car, the car the lot's row is on and the car with the VIN the page printed count; any other car with an
      -- event for this URL is left alone. row_vehicle keeps the car whose vehicle_events row this lot updates.
      row_vehicle:=fold_vehicle;
      SELECT a.id,a.vehicle_id INTO lot_event,fold_vehicle
        FROM public.auction_events a JOIN public.vehicles h ON h.id=a.vehicle_id
        WHERE lower(substring(a.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
            =lower(substring(f->>'source_url' FROM 'bringatrailer\.com/listing/([^/?#]+)'))
          AND (a.vehicle_id IN (m.vehicle_id,row_vehicle)
            OR (h.deleted_at IS NULL AND h.merged_into_vehicle_id IS NULL AND length(btrim(h.vin))=17
              AND upper(btrim(h.vin))=upper(btrim(a.raw_data#>>'{listing_details,vin}'))
              AND upper(coalesce(nullif(btrim(v.vin),''),h.vin))=upper(h.vin)))
        ORDER BY a.duplicate_of IS NOT NULL,a.created_at,a.id LIMIT 1;
      fold_vehicle:=coalesce(fold_vehicle,row_vehicle);
$k$;
  labelled_old constant text := $k$'binding_resolved_by','lot_slug')$k$;
  labelled_new constant text := $k$'binding_resolved_by',
          CASE WHEN fold_vehicle=row_vehicle THEN 'lot_slug' ELSE 'lot_event' END)$k$;
  picked_old constant text := $k$        WHERE vehicle_id=fold_vehicle AND rtrim(source_url,'/')=f->>'source_url'
        ORDER BY updated_at DESC LIMIT 1;
$k$;
  picked_new constant text := $k$        WHERE id=lot_event;
$k$;
  rowed_old constant text := $k$WHERE e.vehicle_id=fold_vehicle AND e.source_platform='bat'$k$;
  rowed_new constant text := $k$WHERE e.vehicle_id IN (row_vehicle,fold_vehicle) AND e.source_platform='bat'$k$;
  before_fn pg_proc;
BEGIN
  SELECT * INTO STRICT before_fn FROM pg_proc WHERE oid=target;
  IF md5(before_fn.prosrc)=wanted THEN RETURN; END IF;
  IF md5(before_fn.prosrc)<>previous THEN
    RAISE EXCEPTION 'ingest_bat_live_events is not the body this change was written for; recheck it';
  END IF;

  EXECUTE replace(replace(replace(replace(replace(pg_get_functiondef(target),rowed_new,rowed_old),picked_new,picked_old),labelled_new,labelled_old),resolved_new,resolved_old),declared_new,declared_old);

  IF NOT EXISTS (
    SELECT FROM pg_proc p WHERE p.oid=target AND md5(p.prosrc)=wanted
      AND p.proacl IS NOT DISTINCT FROM before_fn.proacl AND p.proconfig IS NOT DISTINCT FROM before_fn.proconfig
      AND p.prosecdef=before_fn.prosecdef AND p.provolatile=before_fn.provolatile AND p.proowner=before_fn.proowner
  ) THEN RAISE EXCEPTION 'The live writer changed outside the lot event lookup'; END IF;
END
$one_event$;

-- Production's body before 20261225113500.
DO $known_body$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.preserve_bat_live_projection()'::regprocedure) NOT IN ('490a55344af51edea1ca1ffdeb8579f1','2cbf159dd64d06240689cb1e705c0055') THEN
    RAISE EXCEPTION 'preserve_bat_live_projection is not a body this change was written for; recheck it';
  END IF;
END
$known_body$;
CREATE OR REPLACE FUNCTION public.preserve_bat_live_projection()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  old_data jsonb;
  new_data jsonb;
  old_live jsonb;
  new_live jsonb;
  old_at timestamptz;
  new_at timestamptz;
BEGIN
  IF TG_TABLE_NAME = 'vehicle_events' THEN
    old_data := OLD.metadata;
    new_data := NEW.metadata;
    old_live := old_data -> 'live_stream';
    IF old_live IS NULL THEN RETURN NEW; END IF;
    new_live := new_data -> 'live_stream';
    -- Organization/image metadata maintenance does not rewrite an auction fact.
    IF old_live IS NOT DISTINCT FROM new_live
      AND (OLD.event_status, OLD.ended_at, OLD.sold_at, OLD.current_price, OLD.final_price,
           OLD.bid_count, OLD.view_count, OLD.watcher_count, OLD.high_bid)
          IS NOT DISTINCT FROM
          (NEW.event_status, NEW.ended_at, NEW.sold_at, NEW.current_price, NEW.final_price,
           NEW.bid_count, NEW.view_count, NEW.watcher_count, NEW.high_bid)
    THEN
      RETURN NEW;
    END IF;
  ELSE
    old_data := OLD.raw_data;
    new_data := NEW.raw_data;
    old_live := old_data -> 'live_stream';
    IF old_live IS NULL THEN RETURN NEW; END IF;
    new_live := new_data -> 'live_stream';
    IF old_live IS NOT DISTINCT FROM new_live
      AND (OLD.outcome, OLD.auction_end_date, OLD.high_bid, OLD.winning_bid, OLD.winning_bidder,
           OLD.total_bids, OLD.comments_count, OLD.page_views, OLD.watchers)
          IS NOT DISTINCT FROM
          (NEW.outcome, NEW.auction_end_date, NEW.high_bid, NEW.winning_bid, NEW.winning_bidder,
           NEW.total_bids, NEW.comments_count, NEW.page_views, NEW.watchers)
    THEN
      RETURN NEW;
    END IF;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.vehicle_observations o
    WHERE o.id = coalesce(new_live->>'last_observation_id', new_live->>'observation_id')::uuid
      AND o.vehicle_id = NEW.vehicle_id
      AND o.extraction_method = 'bat_public_live_v1'
      AND o.xmin = (pg_current_xact_id()::text::bigint % 4294967296)::text::xid
  ) THEN
    RETURN NEW;
  END IF;

  old_at := coalesce(old_live->>'last_frame_received_at', old_live->>'received_at')::timestamptz;
  new_at := (new_data #>> '{source_read,at}')::timestamptz;
  IF new_at IS NULL OR (old_at IS NOT NULL AND new_at <= old_at) THEN
    RETURN OLD;
  END IF;

  IF TG_TABLE_NAME = 'vehicle_events' THEN
    NEW.metadata := NEW.metadata || jsonb_build_object('live_stream', old_live);
  ELSE
    NEW.raw_data := NEW.raw_data || jsonb_build_object('live_stream', old_live);
  END IF;
  RETURN NEW;
END;
$function$;
COMMIT;
