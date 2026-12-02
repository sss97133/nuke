-- price_basis_stamp_v1 (20261201200000): stamp hammer / premium / gross on sold auction_events
-- that still have a null price_basis, from the cited platform_fee_schedule via derive_price_components.
--
-- WHY. backfill_price_basis_batch (20261024070000) only writes rows already in price_basis_backfill_queue,
-- and nothing enqueues new sales or runs the batch. Sold lots therefore keep a null hammer_price, and
-- hammer-basis comps drop them. This is a missing writer, not a one-row patch.
--
-- WHAT.
-- 1. price_basis_stamp_row_v1(id, run_id): stamps one sold auction_events row when price_basis is null,
--    winning_bid is present, and derive_price_components returns a known basis (never writes 'unknown').
-- 2. AFTER INSERT OR UPDATE OF outcome, winning_bid, auction_end_date, source trigger, so new settlements
--    are stamped in the same transaction.
-- 3. price_basis_stamp_v1(p_dry_run default true, p_limit default 200, p_run_id, p_source): versioned
--    producer for rows already sold. Backs the previous typed columns up, then stamps. Revert-by-run
--    restores the backup and clears price_basis_run_id.
-- 4. Optional cron (if pg_cron is installed): every 10 minutes, apply a 200-row batch under the stable
--    run id price_basis_stamp_v1. Safe to re-run: already-stamped rows are skipped.
--
-- The legacy winning_bid column is never written. Existing non-null price_basis rows are left alone.
-- Also records the missing supabase_migrations.schema_migrations row for
-- 20261201120000_vehicle_claim_verification (applied in PR #4162; the history row was absent).
-- REVERT: supabase/sql/revert_20261201200000_price_basis_stamp.sql
--   (call price_basis_stamp_revert_v1 for each applied run first).
-- Contract: supabase/sql/test_price_basis_stamp.sql.

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

-- #4162 applied vehicle_claim_verification in production, but no schema_migrations row was written.
-- Record it here when the history table exists (prod); no-op on empty contract databases.
DO $hist$
BEGIN
  IF to_regclass('supabase_migrations.schema_migrations') IS NULL THEN
    RETURN;
  END IF;
  INSERT INTO supabase_migrations.schema_migrations (version, name, statements, created_by)
  SELECT '20261201120000',
         'vehicle_claim_verification',
         ARRAY['-- recorded by 20261201200000: 20261201120000_vehicle_claim_verification was already applied (PR #4162); this history row was missing']::text[],
         'shkylar@gmail.com'
  WHERE NOT EXISTS (
    SELECT 1 FROM supabase_migrations.schema_migrations
     WHERE version = '20261201120000' OR name = 'vehicle_claim_verification'
  );
END
$hist$;

CREATE TABLE IF NOT EXISTS public.price_basis_stamp_runs (
  run_id text PRIMARY KEY,
  dry_run boolean NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  reverted_at timestamptz,
  receipt jsonb NOT NULL DEFAULT '{}'::jsonb
);
ALTER TABLE public.price_basis_stamp_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.price_basis_stamp_runs FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.price_basis_stamp_runs TO service_role;
COMMENT ON TABLE public.price_basis_stamp_runs IS
  'One run of price_basis_stamp_v1. Revert with price_basis_stamp_revert_v1(run_id). 20261201200000.';

CREATE TABLE IF NOT EXISTS public.price_basis_stamp_backup (
  run_id text NOT NULL REFERENCES public.price_basis_stamp_runs (run_id),
  auction_event_id uuid NOT NULL,
  old_row jsonb NOT NULL,
  stamped_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, auction_event_id)
);
ALTER TABLE public.price_basis_stamp_backup ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.price_basis_stamp_backup FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.price_basis_stamp_backup TO service_role;
COMMENT ON TABLE public.price_basis_stamp_backup IS
  'Typed price-basis columns as they were before price_basis_stamp_v1 applied this run. 20261201200000.';

CREATE OR REPLACE FUNCTION public.price_basis_stamp_row_v1(p_id uuid, p_run_id text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE d record;
        e public.auction_events%ROWTYPE;
BEGIN
  IF p_run_id IS NULL OR length(p_run_id) = 0 THEN
    RAISE EXCEPTION 'price_basis_stamp_row_v1: run_id required';
  END IF;
  SELECT * INTO e FROM public.auction_events WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  IF e.price_basis IS NOT NULL OR e.outcome IS DISTINCT FROM 'sold' OR e.winning_bid IS NULL THEN
    RETURN false;
  END IF;
  SELECT * INTO d FROM public.derive_price_components(e.source, e.winning_bid, e.auction_end_date);
  IF NOT FOUND OR d.price_basis IS NULL OR d.price_basis = 'unknown' OR d.hammer_price IS NULL THEN
    RETURN false;
  END IF;
  INSERT INTO public.price_basis_stamp_runs (run_id, dry_run)
  VALUES (p_run_id, false)
  ON CONFLICT (run_id) DO NOTHING;
  INSERT INTO public.price_basis_stamp_backup (run_id, auction_event_id, old_row)
  VALUES (p_run_id, e.id, to_jsonb(e))
  ON CONFLICT (run_id, auction_event_id) DO NOTHING;
  UPDATE public.auction_events ae SET
    price_basis = d.price_basis,
    hammer_price = d.hammer_price,
    hammer_price_source = d.hammer_price_source,
    hammer_price_confidence = d.hammer_price_confidence,
    buyer_premium_amount = d.buyer_premium_amount,
    buyer_premium_rate = d.buyer_premium_rate,
    buyer_premium_source = d.buyer_premium_source,
    buyer_premium_confidence = d.buyer_premium_confidence,
    gross_price = d.gross_price,
    gross_price_source = d.gross_price_source,
    gross_price_confidence = d.gross_price_confidence,
    seller_fee_amount = d.seller_fee_amount,
    seller_fee_source = d.seller_fee_source,
    seller_fee_confidence = d.seller_fee_confidence,
    net_to_owner = d.net_to_owner,
    net_to_owner_source = d.net_to_owner_source,
    net_to_owner_confidence = d.net_to_owner_confidence,
    price_basis_run_id = p_run_id
  WHERE ae.id = p_id AND ae.price_basis IS NULL;
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.price_basis_stamp_row_v1(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.price_basis_stamp_row_v1(uuid, text) TO service_role;
COMMENT ON FUNCTION public.price_basis_stamp_row_v1(uuid, text) IS
  'Stamp one sold auction_events row from derive_price_components when price_basis is still null. 20261201200000.';

CREATE OR REPLACE FUNCTION public.price_basis_stamp_auction_trigger_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.price_basis_stamp_row_v1(NEW.id, 'price_basis_stamp_v1');
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.price_basis_stamp_auction_trigger_v1() FROM PUBLIC, anon, authenticated;
-- trigger function is invoked by the table trigger only; no GRANT EXECUTE to API roles.

DROP TRIGGER IF EXISTS trg_price_basis_stamp_v1 ON public.auction_events;
CREATE TRIGGER trg_price_basis_stamp_v1
  AFTER INSERT OR UPDATE OF outcome, winning_bid, auction_end_date, source
  ON public.auction_events
  FOR EACH ROW
  WHEN (NEW.price_basis IS NULL AND NEW.outcome = 'sold' AND NEW.winning_bid IS NOT NULL)
  EXECUTE FUNCTION public.price_basis_stamp_auction_trigger_v1();

CREATE OR REPLACE FUNCTION public.price_basis_stamp_v1(
  p_dry_run boolean DEFAULT true,
  p_limit integer DEFAULT 200,
  p_run_id text DEFAULT NULL,
  p_source text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_run text;
        v_n int := 0;
        v_eligible int;
        r record;
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 500 THEN
    RAISE EXCEPTION 'price_basis_stamp_v1: p_limit must be 1..500';
  END IF;
  v_run := coalesce(nullif(p_run_id, ''), 'price_basis_stamp_v1');
  SELECT count(*) INTO v_eligible
    FROM public.auction_events e
   WHERE e.outcome = 'sold' AND e.winning_bid IS NOT NULL
     AND e.price_basis IS NULL AND e.hammer_price IS NULL
     AND (p_source IS NULL OR e.source = p_source)
     AND EXISTS (SELECT 1 FROM public.platform_fee_schedule s WHERE s.platform = e.source AND s.role = 'buyer');
  IF p_dry_run THEN
    INSERT INTO public.price_basis_stamp_runs (run_id, dry_run, finished_at, receipt)
    VALUES (v_run || ':dry:' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'), true, now(),
            jsonb_build_object('eligible', v_eligible, 'limit', p_limit, 'source', p_source))
    ON CONFLICT (run_id) DO UPDATE SET receipt = excluded.receipt, finished_at = now();
    RETURN jsonb_build_object('ok', true, 'dry_run', true, 'eligible', v_eligible, 'limit', p_limit, 'source', p_source);
  END IF;
  INSERT INTO public.price_basis_stamp_runs (run_id, dry_run)
  VALUES (v_run, false)
  ON CONFLICT (run_id) DO UPDATE SET dry_run = false, reverted_at = NULL
  WHERE price_basis_stamp_runs.reverted_at IS NOT NULL OR price_basis_stamp_runs.dry_run;
  FOR r IN
    SELECT e.id, to_jsonb(e) AS old_row
      FROM public.auction_events e
     WHERE e.outcome = 'sold' AND e.winning_bid IS NOT NULL
       AND e.price_basis IS NULL AND e.hammer_price IS NULL
       AND (p_source IS NULL OR e.source = p_source)
       AND EXISTS (SELECT 1 FROM public.platform_fee_schedule s WHERE s.platform = e.source AND s.role = 'buyer')
     ORDER BY e.auction_end_date DESC NULLS LAST, e.id
     LIMIT p_limit
     FOR UPDATE OF e SKIP LOCKED
  LOOP
    INSERT INTO public.price_basis_stamp_backup (run_id, auction_event_id, old_row)
    VALUES (v_run, r.id, r.old_row)
    ON CONFLICT (run_id, auction_event_id) DO NOTHING;
    IF public.price_basis_stamp_row_v1(r.id, v_run) THEN
      v_n := v_n + 1;
    END IF;
  END LOOP;
  UPDATE public.price_basis_stamp_runs
     SET finished_at = now(),
         receipt = jsonb_build_object('stamped', v_n, 'eligible_before', v_eligible, 'limit', p_limit, 'source', p_source)
   WHERE run_id = v_run;
  RETURN jsonb_build_object('ok', true, 'dry_run', false, 'run_id', v_run, 'stamped', v_n, 'eligible_before', v_eligible);
END;
$$;
REVOKE ALL ON FUNCTION public.price_basis_stamp_v1(boolean, integer, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.price_basis_stamp_v1(boolean, integer, text, text) TO service_role;
COMMENT ON FUNCTION public.price_basis_stamp_v1(boolean, integer, text, text) IS
  'Versioned producer: stamp sold auction_events that still lack a price basis. Dry run by default. 20261201200000.';

CREATE OR REPLACE FUNCTION public.price_basis_stamp_revert_v1(p_run_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_n int := 0;
        r record;
BEGIN
  IF p_run_id IS NULL THEN RAISE EXCEPTION 'price_basis_stamp_revert_v1: run_id required'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.price_basis_stamp_runs WHERE run_id = p_run_id AND dry_run = false AND reverted_at IS NULL) THEN
    RAISE EXCEPTION 'price_basis_stamp_revert_v1: no applied run %', p_run_id;
  END IF;
  FOR r IN SELECT * FROM public.price_basis_stamp_backup WHERE run_id = p_run_id LOOP
    UPDATE public.auction_events e SET
      price_basis = (r.old_row->>'price_basis')::public.price_basis_t,
      hammer_price = (r.old_row->>'hammer_price')::numeric,
      hammer_price_source = r.old_row->>'hammer_price_source',
      hammer_price_confidence = r.old_row->>'hammer_price_confidence',
      buyer_premium_amount = (r.old_row->>'buyer_premium_amount')::numeric,
      buyer_premium_rate = (r.old_row->>'buyer_premium_rate')::numeric,
      buyer_premium_source = r.old_row->>'buyer_premium_source',
      buyer_premium_confidence = r.old_row->>'buyer_premium_confidence',
      gross_price = (r.old_row->>'gross_price')::numeric,
      gross_price_source = r.old_row->>'gross_price_source',
      gross_price_confidence = r.old_row->>'gross_price_confidence',
      seller_fee_amount = (r.old_row->>'seller_fee_amount')::numeric,
      seller_fee_source = r.old_row->>'seller_fee_source',
      seller_fee_confidence = r.old_row->>'seller_fee_confidence',
      net_to_owner = (r.old_row->>'net_to_owner')::numeric,
      net_to_owner_source = r.old_row->>'net_to_owner_source',
      net_to_owner_confidence = r.old_row->>'net_to_owner_confidence',
      price_basis_run_id = r.old_row->>'price_basis_run_id'
    WHERE e.id = r.auction_event_id
      AND e.price_basis_run_id = p_run_id;
    v_n := v_n + 1;
  END LOOP;
  UPDATE public.price_basis_stamp_runs SET reverted_at = now() WHERE run_id = p_run_id;
  RETURN jsonb_build_object('ok', true, 'run_id', p_run_id, 'restored', v_n);
END;
$$;
REVOKE ALL ON FUNCTION public.price_basis_stamp_revert_v1(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.price_basis_stamp_revert_v1(text) TO service_role;
COMMENT ON FUNCTION public.price_basis_stamp_revert_v1(text) IS
  'Restore typed price-basis columns backed up by price_basis_stamp_v1 for one run. 20261201200000.';

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'price-basis-stamp';
    PERFORM cron.schedule(
      'price-basis-stamp',
      '7-59/10 * * * *',
      $cron$SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.price_basis_stamp_v1(false, 200, 'price_basis_stamp_v1');$cron$
    );
  END IF;
END $$;

commit;
