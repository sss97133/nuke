-- An active vehicle flag is not evidence that a previous auction reopened.
-- Do not put that listing in live inventory or its totals. The normal refresh
-- still owns publication. No vehicle, event, snapshot or permission changes.
-- Fingerprints cover production and the original SQL form in the contract.
-- Reverse with supabase/rollbacks/20261228220505_retire_prior_lot_down.sql.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.market_pulse_live_build()'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  expected text := CASE fingerprint
    WHEN '8745ac2f09edd07b061799ec044bbf0d' THEN '3dedfc79d935e4f74bb89e3d0f08d251'
    WHEN 'd3286ea3ccff7fb4e74d6eddc975dc51' THEN '55a15fcbd8222523634d49b444c7a6c7'
  END;
  body text := pg_get_functiondef(target);
  edit record;
BEGIN
  IF fingerprint IN ('3dedfc79d935e4f74bb89e3d0f08d251', '55a15fcbd8222523634d49b444c7a6c7') THEN RETURN; END IF;
  IF expected IS NULL THEN RAISE EXCEPTION 'Unrecognized % (md5 %)', target, fingerprint; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$      AND v.auction_end_date::timestamptz > now()$a$,
     $b$      AND v.auction_end_date::timestamptz > now()
      -- The record may have inherited the next lot's deadline. Retire only
      -- its exact former URL, confirmed closed by both auction ledgers.
      AND CASE WHEN v.auction_outcome IN ('sold','reserve_not_met','cancelled') THEN NOT EXISTS (
        SELECT 1
        FROM public.auction_events_canonical closed
        WHERE closed.vehicle_id=v.id AND nullif(closed.source,'') IS NOT NULL
          AND closed.outcome IN ('sold','reserve_not_met','cancelled')
          AND closed.outcome=v.auction_outcome AND closed.auction_end_date<=now()
          AND v.listing_url ~ '^https?://[^/]+/[^[:space:]#]+$'
          AND rtrim(closed.source_url,'/')=rtrim(v.listing_url,'/')
          AND EXISTS (
            SELECT 1 FROM public.vehicle_events prior
            WHERE prior.vehicle_id=closed.vehicle_id AND prior.source_platform=closed.source AND prior.event_type='auction'
              AND prior.duplicate_of_event_id IS NULL AND prior.event_status IN ('ended',closed.outcome)
              AND prior.ended_at=closed.auction_end_date
              AND rtrim(prior.source_url,'/')=rtrim(closed.source_url,'/'))
          AND NOT EXISTS (
            SELECT 1 FROM public.vehicle_events current_lot
            WHERE current_lot.vehicle_id=closed.vehicle_id AND current_lot.source_platform=closed.source
              AND current_lot.event_type='auction' AND current_lot.duplicate_of_event_id IS NULL
              AND current_lot.event_status IN ('active','live')
              AND rtrim(current_lot.source_url,'/')=rtrim(closed.source_url,'/'))
          AND NOT EXISTS (
            SELECT 1 FROM public.auction_events_canonical open_lot
            WHERE open_lot.vehicle_id=closed.vehicle_id AND open_lot.source=closed.source AND open_lot.outcome='live'
              AND rtrim(open_lot.source_url,'/')=rtrim(closed.source_url,'/'))
        OFFSET 0
      ) ELSE true END$b$)
  ) AS changes(previous, replacement) LOOP
    IF cardinality(string_to_array(body, edit.previous)) <> 2 THEN
      RAISE EXCEPTION 'Ambiguous or missing edit in %', target;
    END IF;
    body := replace(body, edit.previous, edit.replacement);
  END LOOP;
  EXECUTE body;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) <> expected THEN
    RAISE EXCEPTION 'Unexpected result for %', target;
  END IF;
END
$patch$;
COMMIT;
