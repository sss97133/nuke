-- vehicle_ownerships: the fold of sold lots into owner periods runs by itself.
--
-- Defect: fold_vehicle_ownership_periods(), the only writer of who held a car from one sale to the next, ran once, by hand, on
-- 2026-10-20, and got no job. Read live 2026-12-30, over the 9,840 cars sold since then with a named seller or buyer: 20,056 of their
-- 20,319 periods are missing, and 137 of 155 sales that fell through (the same seller listed the car again) carry no flag.
-- vehicle_resale_spans() reads those as sales that happened, and transfer-automator starts a transfer for them. Older cars moved on too:
-- in the first 400 of the table, 342 of 786 periods come out differently, because lots were keyed, dated and merged after that run.
-- Fix: the same writer takes named cars (p_ids) besides the next page, and fold-ownership-periods calls it every ten minutes: first for
-- the cars with a lot that ended in the last two days, sold or not (an unsold relisting is what flags a sale that fell through), then for
-- the next cars of a walk over the whole table, from where the last run stopped (listing_place_writer_cursors). The first walk takes the
-- pages that fit p_ms. Later ones take one page a run, for what changes behind a sale: an identity keyed late, a merged car, a corrected
-- outcome. The same inputs write nothing, not even a row lock (the writer used to lock every car of a page), and a changed period is
-- superseded, never deleted.
-- Measured 2026-12-30: the plan reads 300 cars in 0.7 s from a cold disk and in 0.05 s warm; the cars of three days are found in 0.1 s.
-- Nothing becomes public: owner periods and flags stay readable by the service role only.
-- Contract: supabase/sql/test_ownership_periods_job.sql. Undo: supabase/rollbacks/20261230233741_ownership_periods_job_down.sql
SET statement_timeout = '60s';
SET lock_timeout = '5s';

BEGIN;
-- One writer, two ways in. The body stays as it is live but for its signature, the choice of cars and which parents it locks.
DO $patch$
DECLARE
  c_old constant regprocedure := to_regprocedure('public.fold_vehicle_ownership_periods(uuid,integer,boolean)');
  c_edits constant text[] := ARRAY[
    ARRAY['p_apply boolean DEFAULT false)', 'p_apply boolean DEFAULT false, p_ids uuid[] DEFAULT NULL::uuid[])'],
    ARRAY[E'  SELECT array_agg(t.vehicle_id ORDER BY t.vehicle_id) INTO v_ids FROM (\n',
          E'  -- p_ids names the cars instead, each once.\n  IF cardinality(p_ids) > 2000 THEN\n    RAISE EXCEPTION ''p_ids takes 2000 cars at most'';\n  END IF;\n  IF p_ids IS NOT NULL THEN\n'
          '    SELECT array_agg(DISTINCT i.id) INTO v_ids FROM unnest(p_ids) AS i (id) WHERE i.id IS NOT NULL;\n  ELSE\n  SELECT array_agg(t.vehicle_id ORDER BY t.vehicle_id) INTO v_ids FROM (\n'],
    ARRAY[E'     GROUP BY a.vehicle_id ORDER BY a.vehicle_id LIMIT p_limit) t;\n', E'     GROUP BY a.vehicle_id ORDER BY a.vehicle_id LIMIT p_limit) t;\n  END IF;\n'],
    -- Only the parents of what will be written: a run that changes nothing locks, and so writes, nothing.
    ARRAY['PERFORM 1 FROM public.vehicles WHERE id = ANY (v_ids) ORDER BY id FOR KEY SHARE;',
          'PERFORM 1 FROM public.vehicles WHERE id IN (SELECT p.vehicle_id FROM _fold_plan p WHERE p.kind = ''period'' AND NOT EXISTS (SELECT 1 FROM _fold_live l WHERE l.vehicle_id = p.vehicle_id AND l.fold_key = p.fold_key AND l.fold_hash = p.fold_hash)) ORDER BY id FOR KEY SHARE;'],
    ARRAY['WHERE id IN (SELECT owner_identity_id FROM _fold_plan WHERE kind = ''period'') ORDER BY id FOR KEY SHARE;',
          'WHERE id IN (SELECT p.owner_identity_id FROM _fold_plan p WHERE p.kind = ''period'' AND NOT EXISTS (SELECT 1 FROM _fold_live l WHERE l.vehicle_id = p.vehicle_id AND l.fold_key = p.fold_key AND l.fold_hash = p.fold_hash)) ORDER BY id FOR KEY SHARE;']];
  v_def text;
  e text[];
BEGIN
  IF c_old IS NULL THEN
    IF to_regprocedure('public.fold_vehicle_ownership_periods(uuid,integer,boolean,uuid[])') IS NULL THEN
      RAISE EXCEPTION 'fold_vehicle_ownership_periods is missing: apply 20261020350000 first';
    END IF;
    RETURN;  -- applied before
  END IF;
  v_def := pg_get_functiondef(c_old);
  FOREACH e SLICE 1 IN ARRAY c_edits LOOP
    IF length(v_def) - length(replace(v_def, e[1], '')) <> length(e[1]) THEN
      RAISE EXCEPTION 'fold_vehicle_ownership_periods is not the version of 20261020350000: patch it by hand (%)', e[1];
    END IF;
    v_def := replace(v_def, e[1], e[2]);
  END LOOP;
  DROP FUNCTION public.fold_vehicle_ownership_periods(uuid, integer, boolean);
  EXECUTE v_def;
END $patch$;
REVOKE ALL ON FUNCTION public.fold_vehicle_ownership_periods(uuid, integer, boolean, uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fold_vehicle_ownership_periods(uuid, integer, boolean, uuid[]) TO service_role;
COMMENT ON FUNCTION public.fold_vehicle_ownership_periods(uuid, integer, boolean, uuid[]) IS
  'The only writer of identity-keyed owner periods. Takes the cars in p_ids, or the next p_limit cars after p_after that have a sold lot naming a party, computes ownership_fold_plan, and with p_apply supersedes changed or dropped periods (rows kept), inserts new ones and opens or resolves flags, in one transaction under an advisory lock. The parents of new rows are locked FOR KEY SHARE before the insert and a period whose vehicle or identity is gone is not written. Without p_apply it only reports the counts, including how every lot links to the lot before it and how many lots were skipped for a missing vehicle or identity. Returns next_after for the following page; done is true past the last car. Idempotent: unchanged periods are not rewritten. The job fold-ownership-periods runs it through fold_vehicle_ownership_periods_tick().';

CREATE OR REPLACE FUNCTION public.fold_vehicle_ownership_periods_tick(p_ms integer DEFAULT 4000, p_n integer DEFAULT 200)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $f$
DECLARE
  c_writer constant text := 'fold_vehicle_ownership_periods';
  c_from constant timestamptz := clock_timestamp();
  v_at public.listing_place_writer_cursors;
  v_new uuid[];
  v_page timestamptz;
  v_seen integer := 0;
  v_rows integer := 0;
  r jsonb;
BEGIN
  -- The writer's own lock, held to the end of this run: while another run writes, neither the periods nor the place move.
  IF NOT pg_try_advisory_xact_lock(hashtext(c_writer)) THEN
    RETURN jsonb_build_object('skipped', 'another fold run holds the lock');
  END IF;
  -- What just happened: the cars with a lot that ended in the last two days, whatever became of it.
  SELECT array_agg(z.id) INTO v_new FROM (
    SELECT a.vehicle_id AS id FROM public.auction_events a
     WHERE a.auction_end_date > now() - interval '2 days' AND a.auction_end_date <= now() AND a.vehicle_id IS NOT NULL
     GROUP BY a.vehicle_id ORDER BY max(a.auction_end_date) DESC LIMIT 1000) z;
  IF v_new IS NOT NULL THEN
    r := public.fold_vehicle_ownership_periods(p_apply => true, p_ids => v_new);
    v_rows := (r ->> 'would_insert')::integer + (r ->> 'would_supersede')::integer;
  END IF;

  -- Then the walk, from where the last run stopped.
  INSERT INTO public.listing_place_writer_cursors (writer, pass, updated_at) VALUES (c_writer, 0, now()) ON CONFLICT (writer) DO NOTHING;
  SELECT * INTO v_at FROM public.listing_place_writer_cursors c WHERE c.writer = c_writer FOR UPDATE;
  LOOP
    v_page := clock_timestamp();
    r := public.fold_vehicle_ownership_periods(v_at.after_id, p_n, true);
    IF (r ->> 'done')::boolean THEN
      v_at.after_id := NULL;
      v_at.pass := v_at.pass + 1;
      EXIT;
    END IF;
    v_at.after_id := (r ->> 'next_after')::uuid;
    v_seen := v_seen + (r ->> 'vehicles')::integer;
    v_rows := v_rows + (r ->> 'would_insert')::integer + (r ->> 'would_supersede')::integer;
    -- Another page only on the first walk, and only when one as long as this one still fits.
    EXIT WHEN v_at.pass > 0 OR clock_timestamp() + (clock_timestamp() - v_page) > c_from + make_interval(secs => p_ms / 1000.0);
  END LOOP;
  UPDATE public.listing_place_writer_cursors c
     SET after_id = v_at.after_id, pass = v_at.pass, last_seen = v_seen, last_rows = v_rows, updated_at = now()
   WHERE c.writer = c_writer;
  RETURN jsonb_build_object('ended', coalesce(cardinality(v_new), 0), 'walked', v_seen, 'rows', v_rows, 'pass', v_at.pass, 'after', v_at.after_id,
                            'ms', round(extract(epoch FROM clock_timestamp() - c_from) * 1000));
END $f$;
REVOKE ALL ON FUNCTION public.fold_vehicle_ownership_periods_tick(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fold_vehicle_ownership_periods_tick(integer, integer) TO service_role;
COMMENT ON FUNCTION public.fold_vehicle_ownership_periods_tick(integer, integer) IS
  'One step of the job fold-ownership-periods: folds the cars with a lot that ended in the last two days, then the next p_n cars of a walk over every car with a sold lot, on the first walk as many pages as fit p_ms. Its place is the row fold_vehicle_ownership_periods of listing_place_writer_cursors. service_role.';
COMMENT ON TABLE public.listing_place_writer_cursors IS
  'Cursor of each paged writer: the listing place writers (land_marketplace_listing_places, land_classiccars_url_places, land_dealer_page_places), resync_vehicle_canonical_make_tick (vehicles with no canonical make) and fold_vehicle_ownership_periods (owner periods of every car with a sold lot): the last source row id read, the pass, and the last run''s counts (rows read, rows written).';

DO $job$
BEGIN
  PERFORM cron.schedule('fold-ownership-periods', '7,17,27,37,47,57 * * * *',
    $cmd$SET lock_timeout = '2s'; SELECT public.fold_vehicle_ownership_periods_tick() WHERE NOT public.auction_close_yield('fold-ownership-periods');$cmd$);
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'fold-ownership-periods') THEN
    PERFORM public.job_registry_register('fold-ownership-periods', 'skylar',
      'Keeps who held a car between its sales (vehicle_ownerships, basis auction_sale) and the sales that fell through (ownership_fold_flags) in step with the lots: the cars whose lot just ended, then a walk over all.',
      9000, 6, 0.25, interval '1 day', 0.015,
      'Six runs an hour of about 4 s on the first walk (172,000 cars), then one page of 200 cars a run. Measured 2026-12-30: the plan for 300 cars 0.7 s from a cold disk, 0.05 s warm.',
      'migration 20261230233741_ownership_periods_job', false, 5, 'supabase/migrations/20261230233741_ownership_periods_job.sql');
  END IF;
  -- It steps aside while auctions close, like the other walks.
  UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["fold-ownership-periods"]'::jsonb)
   WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array' AND NOT (config_value -> 'jobs') ? 'fold-ownership-periods';
END $job$;
COMMIT;

RESET statement_timeout;
RESET lock_timeout;
