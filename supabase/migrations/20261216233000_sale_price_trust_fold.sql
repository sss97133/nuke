-- vehicle_sale_price_trust: the sale-price trust verdict as stored, typed, cited state, kept current by a dirty queue.
--
-- WHY. refresh-feed-mv (cron 447) has hit its 600 s statement_timeout on every run since 2026-12-13 08:20Z (6 runs a
-- day, about 1 DB-hour a day, and vehicle_valuation_feed stale for 3+ days); the governor paused it on 2026-12-16.
-- 20261213124700 made the view vehicle_sale_price_untrusted_ids read a stored set, rebuilt by the job before its
-- planner switches. The set is empty today and the view reads the live rule again (its comment is the pre-set one),
-- and the job command no longer rebuilds the set. So the feed refresh again expands the live rule inline, under
-- enable_indexscan/bitmapscan/nestloop = off, and its last branch calls vehicle_sale_price_untrusted() per vehicle,
-- whose ~10 EXISTS probes then cannot use idx_vehicle_events_vehicle.
-- WHAT.
--   1. vehicle_sale_price_trust: one row per vehicle with a sale price: the verdict
--      (vehicle_sale_price_untrusted(id, sale_price), the rule the view is contractually equal to), the first clause
--      that makes it untrusted (CHECK), and the event ids that carry that clause.
--   2. vehicle_sale_price_trust_dirty: the queue. Statement-level triggers on vehicle_events, vehicles,
--      vehicle_event_trust, vehicle_sale_price_untrusted_marks, vehicle_observations and record_quarantine enqueue the
--      vehicles a change can affect. A vehicles row UPDATE OF sale_price/sale_date/... fires on every such statement,
--      so an unchanged value costs one primary-key probe and enqueues nothing.
--   3. sale_price_trust_drain(p_budget_ms): seeds the queue once with every priced vehicle (in id ranges), then
--      re-evaluates queued vehicles within its budget. When the seed is done and the queue is empty, it points
--      vehicle_sale_price_untrusted_ids at the fold and scopes cron 447's three planner switches to the REFRESH
--      from its command (REFRESH CONCURRENTLY cannot run in a transaction block). Until then the view keeps
--      reading the live rule.
--   4. vehicle_sale_price_untrusted_ids_live keeps the rule text for audit and for the equivalence contract.
-- Cron: sale-price-trust-drain, every 2 minutes. Revert: supabase/rollbacks/20261216233000_sale_price_trust_fold_down.sql
SET lock_timeout = '20s';
SET statement_timeout = '60s';
BEGIN;

CREATE TABLE IF NOT EXISTS public.vehicle_sale_price_trust (
  vehicle_id         uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  sale_price         numeric NOT NULL,
  untrusted          boolean NOT NULL,
  reason             text NOT NULL CHECK (reason IN ('trusted', 'low_trust_only', 'no_sale_outcome', 'manual_mark',
                                                     'unverified_or_suspect', 'verified_price_mismatch',
                                                     'wrong_vehicle_duplicate', 'untrusted_unclassified')),
  evidence_event_ids uuid[] NOT NULL DEFAULT '{}',
  checked_at         timestamptz NOT NULL DEFAULT now(),
  CHECK (untrusted = (reason <> 'trusted'))
);
COMMENT ON TABLE public.vehicle_sale_price_trust IS
  'Stored verdict of vehicle_sale_price_untrusted(vehicle_id, sale_price) for every vehicle with a sale price, with the first clause that makes it untrusted and the event ids behind it. Maintained by sale_price_trust_drain from vehicle_sale_price_trust_dirty. Read by vehicle_sale_price_untrusted_ids once the fold is complete. GB-33, 2026-12-16.';
CREATE INDEX IF NOT EXISTS idx_vehicle_sale_price_trust_untrusted ON public.vehicle_sale_price_trust (vehicle_id) WHERE untrusted;
ALTER TABLE public.vehicle_sale_price_trust ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_sale_price_trust FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_sale_price_trust TO service_role;

CREATE TABLE IF NOT EXISTS public.vehicle_sale_price_trust_dirty (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  queued_at  timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.vehicle_sale_price_trust_dirty IS
  'Vehicles whose vehicle_sale_price_trust row must be recomputed. Written by the sale_price_trust_dirty_* triggers; drained by sale_price_trust_drain. GB-33, 2026-12-16.';
ALTER TABLE public.vehicle_sale_price_trust_dirty ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_sale_price_trust_dirty FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_sale_price_trust_dirty TO service_role;

CREATE TABLE IF NOT EXISTS public.vehicle_sale_price_trust_state (
  id              boolean PRIMARY KEY DEFAULT true CHECK (id),
  seed_cursor     uuid,
  seed_done       boolean NOT NULL DEFAULT false,
  view_switched   boolean NOT NULL DEFAULT false,
  view_switched_at timestamptz,
  cron_before     text,
  last_drain_at   timestamptz,
  last_drain      jsonb
);
INSERT INTO public.vehicle_sale_price_trust_state (id) VALUES (true) ON CONFLICT DO NOTHING;
ALTER TABLE public.vehicle_sale_price_trust_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_sale_price_trust_state FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_sale_price_trust_state TO service_role;

-- The verdict and its citation for one vehicle.
CREATE OR REPLACE FUNCTION public.sale_price_trust_eval(p_vehicle_id uuid)
 RETURNS TABLE (sale_price numeric, untrusted boolean, reason text, evidence_event_ids uuid[])
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_price numeric;
  v_untrusted boolean;
  v_reason text := 'trusted';
  v_ev uuid[] := '{}';
BEGIN
  SELECT v.sale_price::numeric INTO v_price FROM public.vehicles v WHERE v.id = p_vehicle_id;
  IF v_price IS NULL THEN RETURN; END IF;
  v_untrusted := coalesce(public.vehicle_sale_price_untrusted(p_vehicle_id, v_price), false);
  IF v_untrusted THEN
    IF (EXISTS (SELECT 1 FROM public.vehicle_events lt WHERE lt.vehicle_id = p_vehicle_id
                 AND lt.final_price = v_price AND public.vehicle_event_low_trust(lt.id))
        AND NOT EXISTS (SELECT 1 FROM public.vehicle_events ok WHERE ok.vehicle_id = p_vehicle_id
                 AND ok.final_price = v_price AND NOT public.vehicle_event_low_trust(ok.id)
                 AND ok.sale_truth_role IS DISTINCT FROM 'duplicate')) THEN
      v_reason := 'low_trust_only';
      SELECT coalesce(array_agg(lt.id ORDER BY lt.id), '{}') INTO v_ev FROM public.vehicle_events lt
       WHERE lt.vehicle_id = p_vehicle_id AND lt.final_price = v_price AND public.vehicle_event_low_trust(lt.id);
    ELSIF (EXISTS (SELECT 1 FROM public.vehicle_events ns WHERE ns.vehicle_id = p_vehicle_id
                 AND ns.sale_outcome IN ('bid_to','no_sale','withdrawn') AND ns.final_price = v_price)
        AND NOT EXISTS (SELECT 1 FROM public.vehicle_events ok WHERE ok.vehicle_id = p_vehicle_id
                 AND ok.final_price = v_price AND ok.sale_outcome = 'sold')) THEN
      v_reason := 'no_sale_outcome';
      SELECT coalesce(array_agg(ns.id ORDER BY ns.id), '{}') INTO v_ev FROM public.vehicle_events ns
       WHERE ns.vehicle_id = p_vehicle_id AND ns.sale_outcome IN ('bid_to','no_sale','withdrawn') AND ns.final_price = v_price;
    ELSIF EXISTS (SELECT 1 FROM public.vehicle_sale_price_untrusted_marks mk WHERE mk.vehicle_id = p_vehicle_id
                 AND mk.retired_at IS NULL AND mk.sale_price = v_price) THEN
      v_reason := 'manual_mark';
      SELECT coalesce(array_agg(DISTINCT mk.source_event_id) FILTER (WHERE mk.source_event_id IS NOT NULL), '{}') INTO v_ev
        FROM public.vehicle_sale_price_untrusted_marks mk
       WHERE mk.vehicle_id = p_vehicle_id AND mk.retired_at IS NULL AND mk.sale_price = v_price;
    ELSIF (EXISTS (SELECT 1 FROM public.vehicle_events pv WHERE pv.vehicle_id = p_vehicle_id
                 AND (pv.price_verification IN ('unverified','contradicted') OR 'vehicle_id' = ANY (coalesce(pv.source_suspect, '{}')))
                 AND pv.final_price = v_price)
        AND NOT EXISTS (SELECT 1 FROM public.vehicle_events ok WHERE ok.vehicle_id = p_vehicle_id
                 AND ok.final_price = v_price AND (ok.price_verification IS NULL OR ok.price_verification = 'verified')
                 AND ok.sale_truth_role IS DISTINCT FROM 'duplicate'
                 AND NOT ('vehicle_id' = ANY (coalesce(ok.source_suspect, '{}'))))) THEN
      v_reason := 'unverified_or_suspect';
      SELECT coalesce(array_agg(pv.id ORDER BY pv.id), '{}') INTO v_ev FROM public.vehicle_events pv
       WHERE pv.vehicle_id = p_vehicle_id AND pv.final_price = v_price
         AND (pv.price_verification IN ('unverified','contradicted') OR 'vehicle_id' = ANY (coalesce(pv.source_suspect, '{}')));
    ELSIF (EXISTS (SELECT 1 FROM public.vehicle_events pv WHERE pv.vehicle_id = p_vehicle_id
                 AND pv.price_verification = 'verified' AND pv.final_price <> v_price
                 AND NOT ('vehicle_id' = ANY (coalesce(pv.source_suspect, '{}'))))
        AND NOT EXISTS (SELECT 1 FROM public.vehicle_events ok WHERE ok.vehicle_id = p_vehicle_id
                 AND ok.price_verification = 'verified' AND ok.final_price = v_price
                 AND NOT ('vehicle_id' = ANY (coalesce(ok.source_suspect, '{}'))))) THEN
      v_reason := 'verified_price_mismatch';
      SELECT coalesce(array_agg(pv.id ORDER BY pv.id), '{}') INTO v_ev FROM public.vehicle_events pv
       WHERE pv.vehicle_id = p_vehicle_id AND pv.price_verification = 'verified' AND pv.final_price <> v_price
         AND NOT ('vehicle_id' = ANY (coalesce(pv.source_suspect, '{}')));
    ELSIF EXISTS (SELECT 1 FROM public.vehicle_events e
                   JOIN public.vehicles v ON v.id = e.vehicle_id AND v.sale_price = e.final_price
                  WHERE v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
                    AND v.sale_date <> (e.sold_at AT TIME ZONE 'UTC')::date
                    AND EXISTS (SELECT FROM public.vehicle_event_comp_exclusions q
                                 WHERE q.reason = 'quarantined' AND q.event_id = e.id OFFSET 0)
                    AND e.sale_truth_role = 'duplicate' AND e.final_price > 0
                    AND NOT EXISTS (SELECT FROM public.vehicle_events ok
                                     WHERE ok.vehicle_id = e.vehicle_id AND (ok.sale_truth_role IS DISTINCT FROM 'duplicate'
                                       OR (ok.id <> e.id AND ok.final_price = e.final_price)))
                    AND NOT EXISTS (SELECT FROM public.vehicle_observations a
                                     WHERE a.vehicle_id = e.vehicle_id AND a.kind = 'sale_result'
                                       AND a.is_superseded IS NOT TRUE AND a.superseded_by IS NULL AND a.superseded_at IS NULL
                                       AND a.extraction_method IS DISTINCT FROM 'backfill-sale-results')
                    AND e.vehicle_id = p_vehicle_id AND e.final_price = v_price) THEN
      v_reason := 'wrong_vehicle_duplicate';
      SELECT coalesce(array_agg(e.id ORDER BY e.id), '{}') INTO v_ev FROM public.vehicle_events e
       WHERE e.vehicle_id = p_vehicle_id AND e.final_price = v_price AND e.sale_truth_role = 'duplicate';
    ELSE
      v_reason := 'untrusted_unclassified';
    END IF;
  END IF;
  RETURN QUERY SELECT v_price, v_untrusted, v_reason, v_ev;
END
$fn$;
REVOKE ALL ON FUNCTION public.sale_price_trust_eval(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sale_price_trust_eval(uuid) TO service_role;

-- Queue writers: statement-level, transition tables, one insert per changed vehicle.
CREATE OR REPLACE FUNCTION public.sale_price_trust_enqueue(p_ids uuid[]) RETURNS void
 LANGUAGE sql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
  INSERT INTO public.vehicle_sale_price_trust_dirty (vehicle_id)
  SELECT DISTINCT x FROM unnest(p_ids) x WHERE x IS NOT NULL
  ON CONFLICT (vehicle_id) DO UPDATE SET queued_at = clock_timestamp()
$fn$;
REVOKE ALL ON FUNCTION public.sale_price_trust_enqueue(uuid[]) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.sale_price_trust_dirty_events() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE ids uuid[];
BEGIN
  IF TG_OP = 'INSERT' THEN
    SELECT array_agg(DISTINCT n.vehicle_id) INTO ids FROM new_rows n;
  ELSIF TG_OP = 'DELETE' THEN
    SELECT array_agg(DISTINCT o.vehicle_id) INTO ids FROM old_rows o;
  ELSE
    SELECT array_agg(DISTINCT x.vehicle_id) INTO ids FROM (
      SELECT n.vehicle_id FROM new_rows n JOIN old_rows o ON o.id = n.id
       WHERE (n.vehicle_id, n.final_price, n.sale_outcome, n.sale_truth_role, n.price_verification, n.source_suspect, n.sold_at)
             IS DISTINCT FROM (o.vehicle_id, o.final_price, o.sale_outcome, o.sale_truth_role, o.price_verification, o.source_suspect, o.sold_at)
      UNION ALL
      SELECT o.vehicle_id FROM new_rows n JOIN old_rows o ON o.id = n.id
       WHERE n.vehicle_id IS DISTINCT FROM o.vehicle_id) x;
  END IF;
  PERFORM public.sale_price_trust_enqueue(ids);
  RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION public.sale_price_trust_dirty_vehicles() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE ids uuid[];
BEGIN
  IF TG_OP = 'INSERT' THEN
    SELECT array_agg(n.id) INTO ids FROM new_rows n WHERE n.sale_price IS NOT NULL;
  ELSIF TG_OP = 'DELETE' THEN
    DELETE FROM public.vehicle_sale_price_trust t USING old_rows o WHERE t.vehicle_id = o.id;
    DELETE FROM public.vehicle_sale_price_trust_dirty d USING old_rows o WHERE d.vehicle_id = o.id;
    RETURN NULL;
  ELSE
    SELECT array_agg(n.id) INTO ids FROM new_rows n JOIN old_rows o ON o.id = n.id
     WHERE (n.sale_price, n.sale_date, n.deleted_at, n.merged_into_vehicle_id)
           IS DISTINCT FROM (o.sale_price, o.sale_date, o.deleted_at, o.merged_into_vehicle_id);
  END IF;
  PERFORM public.sale_price_trust_enqueue(ids);
  RETURN NULL;
END
$fn$;

-- vehicle_event_trust and record_quarantine name an event; the vehicle comes from vehicle_events.
CREATE OR REPLACE FUNCTION public.sale_price_trust_dirty_event_refs() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE ids uuid[]; ev uuid[];
BEGIN
  IF TG_TABLE_NAME = 'vehicle_event_trust' THEN
    IF TG_OP = 'INSERT' THEN SELECT array_agg(DISTINCT n.event_id) INTO ev FROM new_rows n;
    ELSIF TG_OP = 'DELETE' THEN SELECT array_agg(DISTINCT o.event_id) INTO ev FROM old_rows o;
    ELSE SELECT array_agg(DISTINCT n.event_id) INTO ev FROM new_rows n JOIN old_rows o ON o.event_id = n.event_id AND o.run_id = n.run_id
          WHERE (n.trust, n.retired_at) IS DISTINCT FROM (o.trust, o.retired_at);
    END IF;
  ELSE
    IF TG_OP = 'INSERT' THEN SELECT array_agg(DISTINCT n.row_id) INTO ev FROM new_rows n WHERE n.tbl = 'vehicle_events';
    ELSIF TG_OP = 'DELETE' THEN SELECT array_agg(DISTINCT o.row_id) INTO ev FROM old_rows o WHERE o.tbl = 'vehicle_events';
    ELSE SELECT array_agg(DISTINCT n.row_id) INTO ev FROM new_rows n JOIN old_rows o ON o.id = n.id
          WHERE n.tbl = 'vehicle_events' AND (n.released_at, n.row_id) IS DISTINCT FROM (o.released_at, o.row_id);
    END IF;
  END IF;
  IF ev IS NOT NULL THEN
    SELECT array_agg(DISTINCT e.vehicle_id) INTO ids FROM public.vehicle_events e WHERE e.id = ANY (ev);
    PERFORM public.sale_price_trust_enqueue(ids);
  END IF;
  RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION public.sale_price_trust_dirty_marks() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE ids uuid[];
BEGIN
  IF TG_OP = 'INSERT' THEN SELECT array_agg(DISTINCT n.vehicle_id) INTO ids FROM new_rows n;
  ELSIF TG_OP = 'DELETE' THEN SELECT array_agg(DISTINCT o.vehicle_id) INTO ids FROM old_rows o;
  ELSE SELECT array_agg(DISTINCT n.vehicle_id) INTO ids FROM new_rows n JOIN old_rows o ON o.id = n.id
        WHERE (n.vehicle_id, n.sale_price, n.retired_at) IS DISTINCT FROM (o.vehicle_id, o.sale_price, o.retired_at);
  END IF;
  PERFORM public.sale_price_trust_enqueue(ids);
  RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION public.sale_price_trust_dirty_observations() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE ids uuid[];
BEGIN
  IF TG_OP = 'INSERT' THEN SELECT array_agg(DISTINCT n.vehicle_id) INTO ids FROM new_rows n WHERE n.kind = 'sale_result';
  ELSIF TG_OP = 'DELETE' THEN SELECT array_agg(DISTINCT o.vehicle_id) INTO ids FROM old_rows o WHERE o.kind = 'sale_result';
  ELSE SELECT array_agg(DISTINCT n.vehicle_id) INTO ids FROM new_rows n JOIN old_rows o ON o.id = n.id
        WHERE (n.kind = 'sale_result' OR o.kind = 'sale_result')
          AND (n.vehicle_id, n.kind, n.is_superseded, n.superseded_by, n.superseded_at, n.extraction_method)
              IS DISTINCT FROM (o.vehicle_id, o.kind, o.is_superseded, o.superseded_by, o.superseded_at, o.extraction_method);
  END IF;
  PERFORM public.sale_price_trust_enqueue(ids);
  RETURN NULL;
END
$fn$;

DO $trg$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE'] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS sale_price_trust_dirty_events_%s ON public.vehicle_events', lower(t));
    EXECUTE format('CREATE TRIGGER sale_price_trust_dirty_events_%s AFTER %s ON public.vehicle_events REFERENCING %s FOR EACH STATEMENT EXECUTE FUNCTION public.sale_price_trust_dirty_events()',
      lower(t), t, CASE t WHEN 'INSERT' THEN 'NEW TABLE AS new_rows' WHEN 'DELETE' THEN 'OLD TABLE AS old_rows' ELSE 'OLD TABLE AS old_rows NEW TABLE AS new_rows' END);
    EXECUTE format('DROP TRIGGER IF EXISTS sale_price_trust_dirty_vehicles_%s ON public.vehicles', lower(t));
    EXECUTE format('CREATE TRIGGER sale_price_trust_dirty_vehicles_%s AFTER %s ON public.vehicles REFERENCING %s FOR EACH STATEMENT EXECUTE FUNCTION public.sale_price_trust_dirty_vehicles()',
      lower(t), t, CASE t WHEN 'INSERT' THEN 'NEW TABLE AS new_rows' WHEN 'DELETE' THEN 'OLD TABLE AS old_rows' ELSE 'OLD TABLE AS old_rows NEW TABLE AS new_rows' END);
    EXECUTE format('DROP TRIGGER IF EXISTS sale_price_trust_dirty_marks_%s ON public.vehicle_sale_price_untrusted_marks', lower(t));
    EXECUTE format('CREATE TRIGGER sale_price_trust_dirty_marks_%s AFTER %s ON public.vehicle_sale_price_untrusted_marks REFERENCING %s FOR EACH STATEMENT EXECUTE FUNCTION public.sale_price_trust_dirty_marks()',
      lower(t), t, CASE t WHEN 'INSERT' THEN 'NEW TABLE AS new_rows' WHEN 'DELETE' THEN 'OLD TABLE AS old_rows' ELSE 'OLD TABLE AS old_rows NEW TABLE AS new_rows' END);
    IF to_regclass('public.vehicle_event_trust') IS NOT NULL THEN
      EXECUTE format('DROP TRIGGER IF EXISTS sale_price_trust_dirty_trust_%s ON public.vehicle_event_trust', lower(t));
      EXECUTE format('CREATE TRIGGER sale_price_trust_dirty_trust_%s AFTER %s ON public.vehicle_event_trust REFERENCING %s FOR EACH STATEMENT EXECUTE FUNCTION public.sale_price_trust_dirty_event_refs()',
        lower(t), t, CASE t WHEN 'INSERT' THEN 'NEW TABLE AS new_rows' WHEN 'DELETE' THEN 'OLD TABLE AS old_rows' ELSE 'OLD TABLE AS old_rows NEW TABLE AS new_rows' END);
    END IF;
    IF to_regclass('public.record_quarantine') IS NOT NULL THEN
      EXECUTE format('DROP TRIGGER IF EXISTS sale_price_trust_dirty_quarantine_%s ON public.record_quarantine', lower(t));
      EXECUTE format('CREATE TRIGGER sale_price_trust_dirty_quarantine_%s AFTER %s ON public.record_quarantine REFERENCING %s FOR EACH STATEMENT EXECUTE FUNCTION public.sale_price_trust_dirty_event_refs()',
        lower(t), t, CASE t WHEN 'INSERT' THEN 'NEW TABLE AS new_rows' WHEN 'DELETE' THEN 'OLD TABLE AS old_rows' ELSE 'OLD TABLE AS old_rows NEW TABLE AS new_rows' END);
    END IF;
    IF to_regclass('public.vehicle_observations') IS NOT NULL THEN
      EXECUTE format('DROP TRIGGER IF EXISTS sale_price_trust_dirty_obs_%s ON public.vehicle_observations', lower(t));
      EXECUTE format('CREATE TRIGGER sale_price_trust_dirty_obs_%s AFTER %s ON public.vehicle_observations REFERENCING %s FOR EACH STATEMENT EXECUTE FUNCTION public.sale_price_trust_dirty_observations()',
        lower(t), t, CASE t WHEN 'INSERT' THEN 'NEW TABLE AS new_rows' WHEN 'DELETE' THEN 'OLD TABLE AS old_rows' ELSE 'OLD TABLE AS old_rows NEW TABLE AS new_rows' END);
    END IF;
  END LOOP;
END
$trg$;
COMMIT;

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

DO $cron$
BEGIN
  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  PERFORM cron.schedule('sale-price-trust-drain', '*/2 * * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.sale_price_trust_drain(20000);$cmd$);
END
$cron$;
COMMIT;
