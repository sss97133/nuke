-- Apply the same exact terminal-lot test to the other houses, before
-- calculating their counts or totals. One car can move between venues.
-- Fingerprints cover production and the original SQL form in the contract.
-- Reverse with supabase/rollbacks/20261228221512_retire_prior_lot_houses_down.sql.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.market_pulse_live_houses()'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  expected text := CASE fingerprint
    WHEN '299b69801f313ea5fe8c3f6d017f5569' THEN '72314e9e8ad3b4a8c47d3497c57aff3c'
    WHEN '7d6c44c6de47b46a6a77e71d20e51e07' THEN '11ae830f378c68d97065f12b5dbb68e8'
  END;
  body text := pg_get_functiondef(target);
  edit record;
BEGIN
  IF fingerprint IN ('72314e9e8ad3b4a8c47d3497c57aff3c', '11ae830f378c68d97065f12b5dbb68e8') THEN RETURN; END IF;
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
