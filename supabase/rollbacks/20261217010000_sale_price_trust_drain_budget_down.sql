-- Revert 20261217010000_sale_price_trust_drain_budget: restores the drain body from 20261216233000_sale_price_trust_fold.
SET lock_timeout = '20s';
SET statement_timeout = '60s';
BEGIN;
CREATE OR REPLACE FUNCTION public.sale_price_trust_drain(p_budget_ms integer DEFAULT 20000, p_batch integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  st public.vehicle_sale_price_trust_state;
  t0 timestamptz := clock_timestamp();
  v_budget interval := greatest(1000, least(coalesce(p_budget_ms, 20000), 45000)) * interval '1 millisecond';
  v_batch integer := greatest(1, least(coalesce(p_batch, 500), 5000));
  v_seeded integer := 0;
  v_done integer := 0;
  v_written integer := 0;
  v_removed integer := 0;
  v_last uuid;
  v_ids uuid[];
  v_qt timestamptz[];
  v_cut timestamptz;
  v_switched boolean := false;
  v_n integer;
  r record;
  v_cron text;
  v_new text;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('sale_price_trust_drain')) THEN
    RETURN jsonb_build_object('skipped', 'running');
  END IF;
  SELECT * INTO st FROM public.vehicle_sale_price_trust_state WHERE id FOR UPDATE;

  -- Seed: every vehicle, in id ranges, until the end of the table. Only priced ones are queued.
  WHILE NOT st.seed_done AND clock_timestamp() - t0 < v_budget LOOP
    SELECT array_agg(v.id ORDER BY v.id) INTO v_ids FROM (
      SELECT id FROM public.vehicles WHERE st.seed_cursor IS NULL OR id > st.seed_cursor ORDER BY id LIMIT 20000) v;
    IF v_ids IS NULL THEN
      st.seed_done := true;
    ELSE
      INSERT INTO public.vehicle_sale_price_trust_dirty (vehicle_id)
      SELECT v.id FROM public.vehicles v WHERE v.id = ANY (v_ids) AND v.sale_price IS NOT NULL
      ON CONFLICT (vehicle_id) DO NOTHING;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_seeded := v_seeded + v_n;
      st.seed_cursor := v_ids[array_length(v_ids, 1)];
    END IF;
  END LOOP;

  -- Drain: re-evaluate queued vehicles, oldest queue entry first.
  WHILE clock_timestamp() - t0 < v_budget LOOP
    v_cut := clock_timestamp();
    SELECT array_agg(d.vehicle_id), array_agg(d.queued_at) INTO v_ids, v_qt FROM (
      SELECT vehicle_id, queued_at FROM public.vehicle_sale_price_trust_dirty ORDER BY queued_at, vehicle_id
       LIMIT v_batch FOR UPDATE SKIP LOCKED) d;
    EXIT WHEN v_ids IS NULL;
    FOR r IN SELECT v.id, e.sale_price, e.untrusted, e.reason, e.evidence_event_ids
               FROM unnest(v_ids) v(id)
               LEFT JOIN LATERAL public.sale_price_trust_eval(v.id) e ON true
    LOOP
      IF r.sale_price IS NULL THEN
        DELETE FROM public.vehicle_sale_price_trust t WHERE t.vehicle_id = r.id;
        IF FOUND THEN v_removed := v_removed + 1; END IF;
      ELSE
        INSERT INTO public.vehicle_sale_price_trust AS t (vehicle_id, sale_price, untrusted, reason, evidence_event_ids, checked_at)
        VALUES (r.id, r.sale_price, r.untrusted, r.reason, r.evidence_event_ids, clock_timestamp())
        ON CONFLICT (vehicle_id) DO UPDATE
          SET sale_price = EXCLUDED.sale_price, untrusted = EXCLUDED.untrusted, reason = EXCLUDED.reason,
              evidence_event_ids = EXCLUDED.evidence_event_ids, checked_at = EXCLUDED.checked_at
          WHERE (t.sale_price, t.untrusted, t.reason, t.evidence_event_ids)
                IS DISTINCT FROM (EXCLUDED.sale_price, EXCLUDED.untrusted, EXCLUDED.reason, EXCLUDED.evidence_event_ids);
        IF FOUND THEN v_written := v_written + 1; END IF;
      END IF;
      v_done := v_done + 1;
    END LOOP;
    -- A change that arrived while the batch was evaluated re-queued the vehicle (queued_at moved): keep it.
    DELETE FROM public.vehicle_sale_price_trust_dirty d USING unnest(v_ids, v_qt) q(vehicle_id, queued_at)
     WHERE d.vehicle_id = q.vehicle_id AND d.queued_at = q.queued_at AND d.queued_at <= v_cut;
  END LOOP;

  -- Switch once: the seed is complete and nothing waits in the queue. The view becomes the compatibility layer over
  -- the fold, and cron 447's planner switches are scoped to its REFRESH transaction.
  IF NOT st.view_switched AND st.seed_done
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_sale_price_trust_dirty) THEN
    EXECUTE $v$CREATE OR REPLACE VIEW public.vehicle_sale_price_untrusted_ids AS
      SELECT t.vehicle_id FROM public.vehicle_sale_price_trust t WHERE t.untrusted$v$;
    COMMENT ON VIEW public.vehicle_sale_price_untrusted_ids IS
      'Vehicles whose sale_price is not trusted, read from the stored fold vehicle_sale_price_trust (compatibility layer for vehicle_valuation_feed and the treemap views). The rule text is vehicle_sale_price_untrusted_ids_live. GB-33, 2026-12-16.';
    -- REFRESH ... CONCURRENTLY cannot run inside a transaction block, so the switches cannot be wrapped in
    -- BEGIN/COMMIT. Once the view reads the stored fold, the refresh no longer expands the live rule, and the three
    -- switches (added to force a hash plan on that expansion) are dropped from the command.
    IF to_regclass('cron.job') IS NOT NULL THEN
      SELECT command INTO v_cron FROM cron.job WHERE jobname = 'refresh-feed-mv';
      IF v_cron LIKE '%SET enable_indexscan = off;%' THEN
        v_new := replace(replace(replace(v_cron, 'SET enable_indexscan = off; ', ''), 'SET enable_bitmapscan = off; ', ''),
                         'SET enable_nestloop = off; ', '');
        PERFORM cron.alter_job((SELECT jobid FROM cron.job WHERE jobname = 'refresh-feed-mv'), command := v_new);
        st.cron_before := v_cron;
      END IF;
    END IF;
    st.view_switched := true;
    st.view_switched_at := clock_timestamp();
    v_switched := true;
  END IF;

  UPDATE public.vehicle_sale_price_trust_state SET
    seed_cursor = st.seed_cursor, seed_done = st.seed_done, view_switched = st.view_switched,
    view_switched_at = st.view_switched_at, cron_before = st.cron_before, last_drain_at = clock_timestamp(),
    last_drain = jsonb_build_object('seeded', v_seeded, 'evaluated', v_done, 'written', v_written, 'removed', v_removed,
                                    'switched', v_switched, 'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000))
  WHERE id;
  RETURN (SELECT last_drain FROM public.vehicle_sale_price_trust_state WHERE id);
END
$fn$;
COMMENT ON FUNCTION public.sale_price_trust_drain(integer, integer) IS
  'Seeds and drains vehicle_sale_price_trust_dirty into vehicle_sale_price_trust within p_budget_ms; once complete, points vehicle_sale_price_untrusted_ids at the fold and scopes cron 447 planner switches. GB-33, 2026-12-16.';
REVOKE ALL ON FUNCTION public.sale_price_trust_drain(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sale_price_trust_drain(integer, integer) TO service_role;

ALTER FUNCTION public.sale_price_trust_drain(integer, integer) RESET statement_timeout;
COMMIT;
