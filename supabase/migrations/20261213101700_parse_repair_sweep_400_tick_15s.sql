-- Parse repair (20261213101700): the sweep reads at most 400 rows a call; the tick may work for 15 s.
--
-- Measured 2026-12-13 after the keyed sweep deployed (08:38 UTC): four sweeps, all succeeded, 10.6 / 21.1 / 12.6 s at
-- 1,000 rows and 16.2 s at 800, cold. The Facebook rule reads the listing as well as the vehicle, so a row costs about
-- 15 to 20 ms cold. 400 rows keeps a cold call under 10 s. The tick ran 12 of 12 clean at an 8 s stop, about 35 rows a
-- call; a 15 s stop on the same 2-59/5 schedule roughly doubles that and still ends well inside its 30 s timeout.
-- Schedules are unchanged. Revert the stop to 8 s if DataFileRead waiters pass 15 or a vehicles writer times out.
-- Reversal: restore the two bodies from 20261213095300 (sweep) and 20261213053900 (tick).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

BEGIN;

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_sweep(p_n integer DEFAULT 400)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE c public.vehicle_parse_repair_cursor%ROWTYPE; v_n integer := least(greatest(coalesce(p_n, 400), 1), 400);
        v_ids uuid[]; v_new uuid[] := '{}'; v_unres uuid[] := '{}'; v_to timestamptz; v_queued integer;
BEGIN
  INSERT INTO public.vehicle_parse_repair_cursor (rules_version) VALUES (public.vehicle_parse_repair_rules_version())
  ON CONFLICT (singleton) DO NOTHING;
  SELECT * INTO c FROM public.vehicle_parse_repair_cursor FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('skipped', 'another sweep holds the cursor'); END IF;
  -- named rows first
  WITH d AS (DELETE FROM public.vehicle_parse_repair_backlog b
              WHERE b.vehicle_id IN (SELECT vehicle_id FROM public.vehicle_parse_repair_backlog ORDER BY named_at, vehicle_id LIMIT v_n)
             RETURNING b.vehicle_id)
  SELECT coalesce(array_agg(vehicle_id), '{}') INTO v_ids FROM d;
  -- then, once per rule set that asks for it, the vehicles with no canonical make, by key over idx_vehicles_make_unresolved
  IF cardinality(v_ids) < v_n AND c.unresolved_make_after IS NOT NULL THEN
    SELECT coalesce(array_agg(x.id), '{}') INTO v_unres FROM (
      SELECT v.id FROM public.vehicles v
       WHERE v.canonical_make_id IS NULL AND v.deleted_at IS NULL AND nullif(btrim(v.make), '') IS NOT NULL
         AND v.id > c.unresolved_make_after
       ORDER BY v.id LIMIT (v_n - cardinality(v_ids))) x;
    c.unresolved_make_after := CASE WHEN cardinality(v_unres) < v_n - cardinality(v_ids) THEN NULL ELSE v_unres[cardinality(v_unres)] END;
    v_ids := v_ids || v_unres;
  END IF;
  -- then rows created since the cursor, oldest first, up to a whole created_at value so equal stamps are never split
  v_to := c.created_after;
  IF cardinality(v_ids) < v_n THEN
    SELECT v.created_at INTO v_to FROM public.vehicles v
     WHERE v.created_at > coalesce(c.created_after, now() - interval '1 day') AND v.created_at <= now() - interval '1 minute'
     ORDER BY v.created_at OFFSET (v_n - cardinality(v_ids) - 1) LIMIT 1;
    IF v_to IS NULL THEN v_to := now() - interval '1 minute'; END IF;
    SELECT coalesce(array_agg(x.id), '{}') INTO v_new FROM (
      SELECT v.id FROM public.vehicles v
       WHERE v.created_at > coalesce(c.created_after, now() - interval '1 day') AND v.created_at <= v_to
       ORDER BY v.created_at LIMIT 2000) x;
  END IF;
  INSERT INTO public.vehicle_parse_repair_queue (vehicle_id, repair, writer, corrections, source, reason)
  SELECT k.vehicle_id, k.repair, k.writer, k.corrections, k.source, k.reason
    FROM public.vehicle_parse_repair_candidates(v_ids || v_new) k
   WHERE k.corrections <> '{}'::jsonb
  ON CONFLICT (vehicle_id, repair) DO NOTHING;
  GET DIAGNOSTICS v_queued = ROW_COUNT;
  UPDATE public.vehicle_parse_repair_cursor SET
    rules_version = public.vehicle_parse_repair_rules_version(), unresolved_make_after = c.unresolved_make_after, created_after = greatest(v_to, c.created_after), updated_at = now();
  RETURN jsonb_build_object('queued', v_queued, 'named', cardinality(v_ids) - cardinality(v_unres), 'unresolved_make', cardinality(v_unres), 'new', cardinality(v_new), 'created_after', v_to);
END $fn$;

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_tick(p_n integer DEFAULT 100)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE q record; v_res jsonb; v_status text; v_t0 timestamptz := clock_timestamp(); v_counts jsonb := '{}'::jsonb;
BEGIN
  FOR q IN SELECT * FROM public.vehicle_parse_repair_queue WHERE status = 'pending' ORDER BY id LIMIT greatest(p_n, 1) FOR UPDATE SKIP LOCKED
  LOOP
    EXIT WHEN clock_timestamp() - v_t0 > interval '15 seconds';  -- the writers' row locks on vehicles end with this call
    BEGIN
      IF q.writer = 'correct_vehicle_vin' THEN
        v_res := public.correct_vehicle_vin(q.vehicle_id, q.corrections -> 'vin' ->> 'expected', q.corrections -> 'vin' ->> 'value',
                   q.source || jsonb_build_object('asserted_by', 'vehicle_parse_repair:' || q.repair), q.reason);
        v_status := CASE v_res ->> 'status' WHEN 'corrected' THEN 'applied' WHEN 'stale' THEN 'stale' WHEN 'held_by' THEN 'held'
                                           WHEN 'not_found' THEN 'missing' ELSE 'refused' END;
      ELSE
        v_res := public.correct_vehicle_sale_provenance_batch(
                   jsonb_build_array(jsonb_build_object('vehicle_id', q.vehicle_id, 'corrections', q.corrections, 'reason', q.reason,
                     'source', q.source || jsonb_build_object('run_id', 'vehicle_parse_repair:' || q.repair))),
                   'vehicle_parse_repair:' || q.repair, q.reason);
        v_status := CASE WHEN (v_res ->> 'vehicles_corrected')::int > 0 THEN 'applied'
                         WHEN jsonb_array_length(v_res -> 'missing') > 0 THEN 'missing'
                         WHEN jsonb_array_length(v_res -> 'stale') > 0 THEN 'stale'
                         ELSE 'noop' END;
      END IF;
    EXCEPTION
      WHEN lock_not_available THEN CONTINUE;  -- the row is busy: it stays pending for the next tick
      WHEN OTHERS THEN v_status := 'refused'; v_res := jsonb_build_object('error', SQLERRM, 'sqlstate', SQLSTATE);
    END;
    UPDATE public.vehicle_parse_repair_queue SET status = v_status, result = v_res, done_at = now() WHERE id = q.id;
    v_counts := v_counts || jsonb_build_object(v_status, coalesce((v_counts ->> v_status)::int, 0) + 1);
  END LOOP;
  RETURN v_counts;
END $fn$;

COMMIT;
