-- Vehicle clock triggers and the live-row guard, for contracts that need production's own triggers around auction_events and vehicles.
-- simple_vehicle_update_trigger and trigger_update_vehicle_status: production's bodies of 2026-12-30, as in the contract of #5830.
-- preserve_bat_live_projection: verbatim from 20261004182500_bat_public_live_event_intake.sql.
-- The caller creates the tables and the CREATE TRIGGER lines.
CREATE OR REPLACE FUNCTION public.simple_vehicle_update_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  -- derived_projection_keeps_updated_at_v3_20261218: taxonomy, spec, metric, and completion drains
  -- only rewrite derived projections/counters (0 indexes on observation_count / completion_percentage).
  -- Keeping updated_at lets the write stay a HOT update instead of churning all 71 vehicles indexes.
  IF TG_OP = 'UPDATE' AND current_setting('app.writer', true) IN (
    'drain_vehicle_taxonomy_queue',
    'spec_project_v1',
    'drain_vehicle_metric_queue',
    'drain_vehicle_completion_queue'
  ) THEN
    NEW.updated_at = OLD.updated_at;
    RETURN NEW;
  END IF;
  NEW.updated_at = now();
  RETURN NEW;
END;
$function$;
CREATE OR REPLACE FUNCTION public.trigger_update_vehicle_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_filled INTEGER;
  v_score INTEGER;
  v_completeness_changed BOOLEAN;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    v_completeness_changed := row(
      OLD.make, OLD.model, OLD.year, OLD.vin, OLD.color, OLD.mileage,
      OLD.fuel_type, OLD.transmission, OLD.engine_size, OLD.horsepower,
      OLD.torque, OLD.drivetrain, OLD.body_style, OLD.doors, OLD.seats,
      OLD.weight_lbs, OLD.mpg_city, OLD.mpg_highway, OLD.msrp, OLD.current_value
    ) IS DISTINCT FROM row(
      NEW.make, NEW.model, NEW.year, NEW.vin, NEW.color, NEW.mileage,
      NEW.fuel_type, NEW.transmission, NEW.engine_size, NEW.horsepower,
      NEW.torque, NEW.drivetrain, NEW.body_style, NEW.doors, NEW.seats,
      NEW.weight_lbs, NEW.mpg_city, NEW.mpg_highway, NEW.msrp, NEW.current_value
    );

    IF NOT v_completeness_changed THEN
      IF current_setting('app.writer', true) IN (
        'drain_vehicle_taxonomy_queue',
        'spec_project_v1',
        'drain_vehicle_metric_queue',
        'drain_vehicle_completion_queue'
      ) THEN
        RETURN NEW;
      END IF;

      INSERT INTO public.vehicle_status_metadata (vehicle_id, last_activity_at, updated_at)
      VALUES (NEW.id, NOW(), NOW())
      ON CONFLICT (vehicle_id)
      DO UPDATE SET
          last_activity_at = NOW(),
          updated_at = NOW();
      RETURN NEW;
    END IF;
  END IF;

  v_filled :=
      (CASE WHEN NEW.make IS NOT NULL AND NEW.make <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.model IS NOT NULL AND NEW.model <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.year IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.vin IS NOT NULL AND NEW.vin <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.color IS NOT NULL AND NEW.color <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.mileage IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.fuel_type IS NOT NULL AND NEW.fuel_type <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.transmission IS NOT NULL AND NEW.transmission <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.engine_size IS NOT NULL AND NEW.engine_size <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.horsepower IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.torque IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.drivetrain IS NOT NULL AND NEW.drivetrain <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.body_style IS NOT NULL AND NEW.body_style <> '' THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.doors IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.seats IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.weight_lbs IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.mpg_city IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.mpg_highway IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.msrp IS NOT NULL THEN 1 ELSE 0 END) +
      (CASE WHEN NEW.current_value IS NOT NULL THEN 1 ELSE 0 END);
  v_score := (v_filled * 100) / 20;

  INSERT INTO public.vehicle_status_metadata (vehicle_id, data_completeness_score, last_activity_at, updated_at)
  VALUES (NEW.id, v_score, NOW(), NOW())
  ON CONFLICT (vehicle_id)
  DO UPDATE SET
      data_completeness_score = EXCLUDED.data_completeness_score,
      last_activity_at = NOW(),
      updated_at = NOW();

  RETURN NEW;
END;
$function$;
CREATE FUNCTION public.preserve_bat_live_projection() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,public AS $guard$
DECLARE old_data jsonb; new_data jsonb; old_live jsonb; new_live jsonb; old_at timestamptz; new_at timestamptz;
BEGIN
  old_data:=CASE WHEN TG_TABLE_NAME='vehicle_events' THEN to_jsonb(OLD)->'metadata' ELSE to_jsonb(OLD)->'raw_data' END;
  new_data:=CASE WHEN TG_TABLE_NAME='vehicle_events' THEN to_jsonb(NEW)->'metadata' ELSE to_jsonb(NEW)->'raw_data' END;
  old_live:=old_data->'live_stream'; new_live:=new_data->'live_stream';
  IF old_live IS NULL THEN RETURN NEW; END IF;
  -- Organization/image metadata maintenance does not rewrite an auction fact.
  IF old_live IS NOT DISTINCT FROM new_live AND
    (SELECT jsonb_object_agg(key,value) FROM jsonb_each(to_jsonb(OLD)) WHERE key IN
      ('event_status','ended_at','sold_at','current_price','final_price','bid_count','view_count','watcher_count',
       'outcome','auction_end_date','high_bid','winning_bid','winning_bidder','total_bids','comments_count','page_views','watchers'))
    IS NOT DISTINCT FROM
    (SELECT jsonb_object_agg(key,value) FROM jsonb_each(to_jsonb(NEW)) WHERE key IN
      ('event_status','ended_at','sold_at','current_price','final_price','bid_count','view_count','watcher_count',
       'outcome','auction_end_date','high_bid','winning_bid','winning_bidder','total_bids','comments_count','page_views','watchers'))
    THEN RETURN NEW; END IF;
  IF EXISTS(SELECT 1 FROM public.vehicle_observations o WHERE o.id=coalesce(new_live->>'last_observation_id',new_live->>'observation_id')::uuid
      AND o.vehicle_id=NEW.vehicle_id AND o.extraction_method='bat_public_live_v1'
      AND o.xmin=(pg_current_xact_id()::text::bigint % 4294967296)::text::xid) THEN RETURN NEW; END IF;
  old_at:=coalesce(old_live->>'last_frame_received_at',old_live->>'received_at')::timestamptz;
  new_at:=(new_data#>>'{source_read,at}')::timestamptz;
  IF new_at IS NULL OR (old_at IS NOT NULL AND new_at<=old_at) THEN RETURN OLD; END IF;
  IF TG_TABLE_NAME='vehicle_events' THEN NEW.metadata:=NEW.metadata||jsonb_build_object('live_stream',old_live);
  ELSE NEW.raw_data:=NEW.raw_data||jsonb_build_object('live_stream',old_live); END IF;
  RETURN NEW;
END;
$guard$;
