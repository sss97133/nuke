-- ATTACK TESTS for the villa availability organ (SCHEMA_LAW §5 — "a gate without attack
-- tests is a hope"). Run against prod; all three are non-mutating (each either rolls back
-- or is rejected). Verified passing 2026-07-20 against qkgaybvrernstplzjaam with
-- 12,378 rows / 450 crawls, and prod row counts unchanged after all three.
--
-- Each test targets a failure mode named in the design's own risk register.

-- ---------------------------------------------------------------------------
-- TEST 1 — the circuit breaker. THE most important one.
-- Failure mode: Le Barth is a _next/data/{buildId} walk and the buildId rotates on every
-- redeploy. A mid-run rotation yields 404s that look EXACTLY like an emptied calendar.
-- Without the breaker, one bad crawl converts a villa's entire calendar into cancellations
-- — corrupting the single most valuable signal in the dataset.
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_id uuid; v_n int; v_res jsonb;
BEGIN
  SELECT entity_id, count(*) INTO v_id, v_n FROM villa_availability_observations
  WHERE source='lebarthvillas.com' AND NOT is_superseded GROUP BY 1 ORDER BY 2 DESC LIMIT 1;
  BEGIN
    v_res := reconcile_villa_calendar(v_id,'lebarthvillas.com','live_scrape',null,
               now(),'T3',0.7,'[]'::jsonb,true,null);
    RAISE EXCEPTION 'FAIL: breaker did not fire on % live blocks: %', v_n, v_res;
  EXCEPTION WHEN others THEN
    IF SQLERRM LIKE '%refusing crawl%' THEN
      RAISE NOTICE 'PASS 1: breaker fired on % live blocks', v_n;
    ELSE RAISE; END IF;
  END;
END $$;

-- ---------------------------------------------------------------------------
-- TEST 2 — the reconciliation contract end to end: one booking EXTENDED, one CANCELLED.
-- Expected: superseded=1, released=1, inserted=0, +2 rows, nothing updated in place.
-- Runs for real against a live villa, then rolls back via a deliberate exception.
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_id uuid; v_blocks jsonb; v_res jsonb; v_drop text; v_ext text;
        v_before int; v_after int; v_sup int; v_rel int;
BEGIN
  SELECT entity_id INTO v_id FROM villa_availability_observations
  WHERE source='lebarthvillas.com' AND NOT is_superseded AND blocked IS NOT NULL
  GROUP BY 1 HAVING count(*) BETWEEN 20 AND 60 ORDER BY 1 LIMIT 1;

  SELECT min(source_block_id), max(source_block_id) INTO v_ext, v_drop
  FROM villa_availability_observations
  WHERE entity_id=v_id AND source='lebarthvillas.com' AND NOT is_superseded;

  SELECT jsonb_agg(jsonb_build_object(
           'source_block_id', source_block_id,
           'blocked_start', blocked_start,
           'blocked_end', CASE WHEN source_block_id=v_ext THEN blocked_end+1 ELSE blocked_end END,
           'kind','unavailable','structured_data', structured_data))
  INTO v_blocks FROM villa_availability_observations
  WHERE entity_id=v_id AND source='lebarthvillas.com' AND NOT is_superseded
    AND source_block_id <> v_drop;

  SELECT count(*) INTO v_before FROM villa_availability_observations WHERE entity_id=v_id;
  v_res := reconcile_villa_calendar(v_id,'lebarthvillas.com','live_scrape',null,
             now(),'T3',0.7,v_blocks,true,null);
  SELECT count(*) INTO v_after FROM villa_availability_observations WHERE entity_id=v_id;

  SELECT count(*) INTO v_rel FROM villa_availability_observations
    WHERE entity_id=v_id AND kind='released' AND NOT is_superseded;
  SELECT count(*) INTO v_sup FROM villa_availability_observations
    WHERE entity_id=v_id AND is_superseded AND superseded_by IS NOT NULL;

  ASSERT (v_res->>'superseded')::int = 1, 'expected 1 superseded, got '||v_res::text;
  ASSERT (v_res->>'released')::int   = 1, 'expected 1 released, got '||v_res::text;
  ASSERT (v_res->>'inserted')::int   = 0, 'expected 0 inserted, got '||v_res::text;
  ASSERT v_after = v_before + 2, 'expected +2 rows, got '||(v_after-v_before);
  ASSERT v_rel = 1 AND v_sup = 2, 'tombstone/supersede bookkeeping wrong';

  RAISE EXCEPTION 'PASS 2 (rolling back): %', v_res::text;
END $$;
-- Observed 2026-07-20: {"seen":30,"inserted":0,"unchanged":29,"superseded":1,"released":1}

-- ---------------------------------------------------------------------------
-- TEST 3 — the naive double-insert the previous insert-only loader performed.
-- vao_identity_uniq must reject it, so idempotency does not depend on loader discipline.
-- ---------------------------------------------------------------------------
DO $$
DECLARE r villa_availability_observations%ROWTYPE;
BEGIN
  SELECT * INTO r FROM villa_availability_observations WHERE NOT is_superseded LIMIT 1;
  BEGIN
    INSERT INTO villa_availability_observations
      (entity_id, source_block_id, blocked_start, blocked_end, kind, source, method,
       observed_at, trust, confidence_score, structured_data)
    VALUES (r.entity_id, r.source_block_id, r.blocked_start, r.blocked_end, r.kind, r.source,
            r.method, r.observed_at, r.trust, r.confidence_score, r.structured_data);
    RAISE EXCEPTION 'FAIL: duplicate live block accepted';
  EXCEPTION WHEN unique_violation THEN
    RAISE NOTICE 'PASS 3: duplicate live block rejected by vao_identity_uniq';
  END;
END $$;
