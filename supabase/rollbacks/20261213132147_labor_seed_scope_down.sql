-- Inverse of 20261213132147. Refuse unexpected drift in either direction.
-- Change only the seed's need set query in vehicle_labor_appraisal_enqueue.
-- Keep the custody sample, logic key, limits, clocks and queue statements intact.
-- Contract: supabase/sql/test_vehicle_labor_appraisal_enqueue.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name, least(nullif(setting::int, 0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 900 END)::text, true)
  FROM pg_settings WHERE name IN ('statement_timeout', 'lock_timeout');

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_labor_appraisal_enqueue(integer)'::regprocedure;
  prior constant text := '746e5793527482de6671bb2da860a405';
  expected constant text := 'b201a558ec65589281e79949320d35a7';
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
  -- A routine run may need only a few rows. Give both queue statements the
  -- actual size of this temporary relation instead of the default estimate.
  ANALYZE pg_temp._labor_need;
$before$, $after$
  INSERT INTO _labor_need
  SELECT c.vehicle_id
    FROM (SELECT r.vehicle_id FROM public.receipts r WHERE r.vehicle_id IS NOT NULL
          UNION SELECT l.vehicle_id FROM public.receipt_vehicle_links l WHERE l.retired_at IS NULL AND l.vehicle_id IS NOT NULL
          UNION SELECT j.vehicle_id FROM public.evidence_judgment_requests j WHERE j.vehicle_id IS NOT NULL
          UNION SELECT o.vehicle_id FROM public.vehicle_observations o
                 WHERE o.property_id = (SELECT op.id FROM public.observation_properties op WHERE op.property_key = 'image_visible_paint_stage')
                   AND NOT o.is_superseded AND o.vehicle_id IS NOT NULL) c
    JOIN public.vehicles v ON v.id = c.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
   WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_labor_appraisal_state s
                      WHERE s.vehicle_id = c.vehicle_id AND s.folded_key = k AND s.error IS NULL AND s.read IS NOT NULL
                        AND (s.evidence_changed_at IS NULL OR s.evidence_changed_at <= s.folded_at))
      OR EXISTS (SELECT 1 FROM _labor_withheld w WHERE w.vehicle_id = c.vehicle_id);
$after$);
  IF md5(pg_get_functiondef(target)) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected vehicle_labor_appraisal_enqueue result';
  END IF;
END
$patch$;
COMMIT;
