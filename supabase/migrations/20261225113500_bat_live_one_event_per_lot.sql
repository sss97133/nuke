-- One BaT lot could end up with two auction_events rows, its bids split between them. ingest_bat_live_events looked for the
-- lot's event only on the car it was about to write to. When the page reader had already filed the lot under the car that has
-- the VIN, and the monitor's own car still held a vehicle_events row for the URL, the writer made a second event there.
-- Measured 2026-12-25: 2,185 lots with bids on two events, 1,737 of them across two cars (2003-pontiac-sunfire-custom:
-- 27 bids on one, 9 on the other).
-- The writer now takes the first event made for the lot, on the monitor's car, the car the lot's row is on, or the car with
-- the VIN the page printed, and files the observation and comments with it. It reads idx_auction_events_bat_lot_slug.
-- Existing split lots are not joined here. Undo: supabase/rollbacks/20261225113500_bat_live_one_event_per_lot_down.sql
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';
SET LOCAL standard_conforming_strings = on;
DO $one_event$
DECLARE
  target constant regprocedure := 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
  previous constant text := '53c996994733b2edeffff610be1d3bf6';
  wanted constant text := '41685cc3ddc55d35be3127470f7836a3';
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

  EXECUTE replace(replace(replace(replace(replace(pg_get_functiondef(target),declared_old,declared_new),resolved_old,resolved_new),labelled_old,labelled_new),picked_old,picked_new),rowed_old,rowed_new);

  IF NOT EXISTS (
    SELECT FROM pg_proc p WHERE p.oid=target AND md5(p.prosrc)=wanted
      AND p.proacl IS NOT DISTINCT FROM before_fn.proacl AND p.proconfig IS NOT DISTINCT FROM before_fn.proconfig
      AND p.prosecdef=before_fn.prosecdef AND p.provolatile=before_fn.provolatile AND p.proowner=before_fn.proowner
  ) THEN RAISE EXCEPTION 'The live writer changed outside the lot event lookup'; END IF;
END
$one_event$;
COMMIT;
