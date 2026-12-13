-- Labor rekey: avoid probing every candidate vehicle before either capped action.
-- No change to source membership, freshness, custody sample, queue clocks or limits.
-- Contract: supabase/sql/test_labor_seed_visibility.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name, least(nullif(setting::int, 0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 900 END)::text, true)
  FROM pg_settings WHERE name IN ('statement_timeout', 'lock_timeout');

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_labor_appraisal_enqueue(integer)'::regprocedure;
  prior constant text := '746e5793527482de6671bb2da860a405';
  expected constant text := '70f3553a0fbef86bb49dbc7977642e2d';
  definition text := pg_get_functiondef(target);
BEGIN
  IF md5(definition) = expected THEN RETURN; END IF;
  IF md5(definition) IS DISTINCT FROM prior THEN
    RAISE EXCEPTION 'Reconcile changed vehicle_labor_appraisal_enqueue definition (%)', md5(definition);
  END IF;
  EXECUTE replace(definition, $before$
  -- Resolve freshness once per distinct input vehicle. A withheld photo overrides
  -- even a fresh read. Both joins have at most one match per vehicle.
  INSERT INTO _labor_need
  WITH candidates AS MATERIALIZED (
    SELECT r.vehicle_id FROM public.receipts r WHERE r.vehicle_id IS NOT NULL
    UNION SELECT l.vehicle_id FROM public.receipt_vehicle_links l WHERE l.retired_at IS NULL AND l.vehicle_id IS NOT NULL
    UNION SELECT j.vehicle_id FROM public.evidence_judgment_requests j WHERE j.vehicle_id IS NOT NULL
    UNION SELECT o.vehicle_id FROM public.vehicle_observations o
           WHERE o.property_id = (SELECT op.id FROM public.observation_properties op WHERE op.property_key = 'image_visible_paint_stage')
             AND NOT o.is_superseded AND o.vehicle_id IS NOT NULL
  )
  -- PG17 can share btree descents across IDs. Keep the entire set in this
  -- snapshot and apply the two independent limits only in the queue statements.
  SELECT v.id FROM public.vehicles v
   WHERE v.is_public IS TRUE AND v.deleted_at IS NULL
     AND v.id = ANY (ARRAY(
       SELECT c.vehicle_id
         FROM candidates c
         LEFT JOIN public.vehicle_labor_appraisal_state s
           ON s.vehicle_id = c.vehicle_id AND s.folded_key = k AND s.error IS NULL AND s.read IS NOT NULL
          AND (s.evidence_changed_at IS NULL OR s.evidence_changed_at <= s.folded_at)
         LEFT JOIN _labor_withheld w ON w.vehicle_id = c.vehicle_id
        WHERE s.vehicle_id IS NULL OR w.vehicle_id IS NOT NULL
     ));
$before$, $after$
  -- Keep the four input arms, fresh-state test and withheld override intact.
  -- On a mass rekey stage just the public IDs the two writes can use.
  -- Both writes below still recheck queue membership, priority and leases.
  INSERT INTO _labor_need
  WITH candidates AS MATERIALIZED (
    SELECT r.vehicle_id FROM public.receipts r WHERE r.vehicle_id IS NOT NULL
    UNION SELECT l.vehicle_id FROM public.receipt_vehicle_links l WHERE l.retired_at IS NULL AND l.vehicle_id IS NOT NULL
    UNION SELECT j.vehicle_id FROM public.evidence_judgment_requests j WHERE j.vehicle_id IS NOT NULL
    UNION SELECT o.vehicle_id FROM public.vehicle_observations o
           WHERE o.property_id = (SELECT op.id FROM public.observation_properties op WHERE op.property_key = 'image_visible_paint_stage')
             AND NOT o.is_superseded AND o.vehicle_id IS NOT NULL
  ), due AS MATERIALIZED (
    SELECT c.vehicle_id
      FROM candidates c
      LEFT JOIN public.vehicle_labor_appraisal_state s
        ON s.vehicle_id = c.vehicle_id AND s.folded_key = k AND s.error IS NULL AND s.read IS NOT NULL
       AND (s.evidence_changed_at IS NULL OR s.evidence_changed_at <= s.folded_at)
      LEFT JOIN _labor_withheld w ON w.vehicle_id = c.vehicle_id
     WHERE s.vehicle_id IS NULL OR w.vehicle_id IS NOT NULL
  ), batch AS MATERIALIZED (
    -- On PG17 the single multi-key lookup wins on smaller sets. Around
    -- 3,000 due IDs the plans crossed in a 15,000-candidate replay.
    SELECT NOT EXISTS (SELECT 1 FROM due OFFSET 3000) AS small
  )
  SELECT v.id FROM public.vehicles v
   WHERE (SELECT small FROM batch)
     AND v.is_public IS TRUE AND v.deleted_at IS NULL
     AND v.id = ANY (ARRAY(SELECT vehicle_id FROM due))
  UNION ALL
  -- Same visibility snapshot, two disjoint queues. Sort each eligible stream
  -- before the correlated vehicle lookup. OFFSET 0 keeps these stages apart
  -- on PG17. Only visible hits consume each independent limit.
  (SELECT q.vehicle_id FROM (
      SELECT nd.vehicle_id
        FROM due nd
        JOIN public.model_fold_work w2 ON w2.vehicle_id = nd.vehicle_id
       WHERE w2.state = 'pending' AND w2.priority > 4
       ORDER BY nd.vehicle_id OFFSET 0
    ) q
   WHERE NOT (SELECT small FROM batch)
     AND EXISTS (SELECT 1 FROM public.vehicles v
                  WHERE v.id = q.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
                  OFFSET 0)
   ORDER BY q.vehicle_id
   LIMIT greatest(0, least(coalesce(p_limit, 500), 500)))
  UNION ALL
  (SELECT q.vehicle_id FROM (
      SELECT nd.vehicle_id
        FROM due nd
       WHERE NOT EXISTS (SELECT 1 FROM public.model_fold_signal g WHERE g.vehicle_id = nd.vehicle_id)
         AND NOT EXISTS (SELECT 1 FROM public.model_fold_work w WHERE w.vehicle_id = nd.vehicle_id AND w.state IN ('pending', 'leased'))
       ORDER BY nd.vehicle_id OFFSET 0
    ) q
   WHERE NOT (SELECT small FROM batch)
     AND EXISTS (SELECT 1 FROM public.vehicles v
                  WHERE v.id = q.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
                  OFFSET 0)
   ORDER BY q.vehicle_id
   LIMIT greatest(0, least(coalesce(p_limit, 500), 500)));
$after$);
  IF md5(pg_get_functiondef(target)) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected vehicle_labor_appraisal_enqueue result';
  END IF;
END
$patch$;
COMMIT;
