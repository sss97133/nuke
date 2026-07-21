-- VILLA AVAILABILITY organ, part 3 — the re-crawl reconciliation contract, server-side.
--
-- WHY SERVER-SIDE: the contract has an ordering constraint that cannot be honoured from a
--   client without transactions. Superseding a mutated block means (a) stamping the OLD row
--   with superseded_by = the new row's id, and (b) inserting the new row. Order (b,a)
--   violates vao_identity_uniq — both rows are live with the same block_identity. Order
--   (a,b) violates the superseded_by FK — the new row does not exist yet. The only correct
--   order is (a,b) inside ONE transaction with a DEFERRED FK. Hence this function, and
--   hence the ALTER below.
--
-- WHY IT MATTERS: 2,352 of Le Barth's 10,482 blocks (22.4%) already carry
--   updatedAt != createdAt — the source mutates blocks in place under a stable id, with a
--   p90 lag of 64 days. Without supersession those mutations silently overwrite history and
--   the cancellation signal — the most valuable thing in this dataset — is destroyed.

-- The superseded_by FK must be deferrable for the supersede-then-insert order to work.
ALTER TABLE villa_availability_observations
  DROP CONSTRAINT villa_availability_observations_superseded_by_fkey;
ALTER TABLE villa_availability_observations
  ADD CONSTRAINT villa_availability_observations_superseded_by_fkey
  FOREIGN KEY (superseded_by) REFERENCES villa_availability_observations(id)
  DEFERRABLE INITIALLY DEFERRED;

CREATE OR REPLACE FUNCTION reconcile_villa_calendar(
  p_entity_id   uuid,
  p_source      text,
  p_method      text,
  p_source_url  text,
  p_observed_at timestamptz,
  p_trust       text,
  p_confidence  numeric,
  p_blocks      jsonb,           -- [{source_block_id, blocked_start, blocked_end, kind, structured_data}]
  p_ok          boolean DEFAULT true,
  p_error       text    DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_crawl_id   uuid;
  v_live       int;
  v_inserted   int := 0;
  v_unchanged  int := 0;
  v_superseded int := 0;
  v_released   int := 0;
BEGIN
  -- Crawl ledger row. Idempotent on (entity_id, source, observed_at) — re-running the
  -- loader over an unchanged harvest reuses the existing crawl instead of inflating it.
  INSERT INTO villa_calendar_crawls (entity_id, source, method, source_url, observed_at, ok,
                                     blocks_seen, error)
  VALUES (p_entity_id, p_source, p_method, p_source_url, p_observed_at, p_ok,
          COALESCE(jsonb_array_length(p_blocks), 0), p_error)
  ON CONFLICT (entity_id, source, observed_at) DO NOTHING;

  SELECT id INTO v_crawl_id FROM villa_calendar_crawls
  WHERE entity_id = p_entity_id AND source = p_source AND observed_at = p_observed_at;

  -- A FAILED fetch records coverage and stops. Step 3 (releases) must NEVER run on a
  -- partial or failed crawl or it manufactures cancellations — Le Barth is a
  -- _next/data/{buildId} walk and the buildId rotates on redeploy, so mid-run 404s look
  -- exactly like an emptied calendar.
  IF NOT p_ok THEN
    RETURN jsonb_build_object('crawl_id', v_crawl_id, 'ok', false, 'skipped_reconcile', true);
  END IF;

  CREATE TEMP TABLE _incoming ON COMMIT DROP AS
  SELECT (b->>'source_block_id')                                    AS source_block_id,
         NULLIF(b->>'blocked_start','')::date                       AS blocked_start,
         NULLIF(b->>'blocked_end','')::date                         AS blocked_end,
         COALESCE(b->>'kind','unavailable')                         AS kind,
         COALESCE(b->'structured_data','{}'::jsonb)                 AS structured_data,
         COALESCE(b->>'source_block_id',
                  COALESCE((NULLIF(b->>'blocked_start','')::date - DATE '2000-01-01')::text,'?')
                  || '/' ||
                  COALESCE((NULLIF(b->>'blocked_end','')::date   - DATE '2000-01-01')::text,'?'))
                                                                    AS block_identity
  FROM jsonb_array_elements(COALESCE(p_blocks,'[]'::jsonb)) b;

  SELECT count(*) INTO v_live FROM villa_availability_observations
  WHERE entity_id = p_entity_id AND source = p_source AND NOT is_superseded;

  -- CIRCUIT BREAKER. A crawl that would retire most of a villa's live calendar is far more
  -- likely a scraper failure than a mass cancellation. Refuse rather than emit a fabricated
  -- demand spike. Threshold is deliberately generous for small calendars.
  IF v_live > 0 THEN
    IF (SELECT count(*) FROM villa_availability_observations o
        WHERE o.entity_id = p_entity_id AND o.source = p_source AND NOT o.is_superseded
          AND NOT EXISTS (SELECT 1 FROM _incoming i WHERE i.block_identity = o.block_identity))
       > GREATEST(5, (v_live * 0.5)::int)
    THEN
      RAISE EXCEPTION 'reconcile_villa_calendar: refusing crawl for villa % — would release >50%% of % live blocks. Suspect a failed fetch, not mass cancellation.', p_entity_id, v_live;
    END IF;
  END IF;

  -- STEP 1: identity present on both sides but endpoints/kind CHANGED. Supersede-then-insert,
  -- in that order, under the deferred FK.
  CREATE TEMP TABLE _mutated ON COMMIT DROP AS
  SELECT o.id AS old_id, gen_random_uuid() AS new_id, i.*
  FROM villa_availability_observations o
  JOIN _incoming i ON i.block_identity = o.block_identity
  WHERE o.entity_id = p_entity_id AND o.source = p_source AND NOT o.is_superseded
    AND (o.blocked_start IS DISTINCT FROM i.blocked_start
      OR o.blocked_end   IS DISTINCT FROM i.blocked_end
      OR o.kind          IS DISTINCT FROM i.kind);

  UPDATE villa_availability_observations o
  SET is_superseded = true, superseded_by = m.new_id
  FROM _mutated m WHERE o.id = m.old_id;
  GET DIAGNOSTICS v_superseded = ROW_COUNT;

  INSERT INTO villa_availability_observations
    (id, entity_id, source_block_id, blocked_start, blocked_end, kind, crawl_id,
     source, method, observed_at, trust, confidence_score, structured_data)
  SELECT m.new_id, p_entity_id, m.source_block_id, m.blocked_start, m.blocked_end, m.kind,
         v_crawl_id, p_source, p_method, p_observed_at, p_trust, p_confidence, m.structured_data
  FROM _mutated m;

  -- STEP 2: identity absent from live entirely = a NEW block (a booking).
  INSERT INTO villa_availability_observations
    (entity_id, source_block_id, blocked_start, blocked_end, kind, crawl_id,
     source, method, observed_at, trust, confidence_score, structured_data)
  SELECT p_entity_id, i.source_block_id, i.blocked_start, i.blocked_end, i.kind,
         v_crawl_id, p_source, p_method, p_observed_at, p_trust, p_confidence, i.structured_data
  FROM _incoming i
  WHERE NOT EXISTS (
    SELECT 1 FROM villa_availability_observations o
    WHERE o.entity_id = p_entity_id AND o.source = p_source
      AND NOT o.is_superseded AND o.block_identity = i.block_identity);
  GET DIAGNOSTICS v_inserted = ROW_COUNT;

  -- STEP 3: live blocks that did NOT appear in this fetch = RELEASED. This row is a
  -- cancellation, and it is the demand signal. Tombstone carries the OLD endpoints and
  -- shares block_identity with the row it retires (kind is excluded from the key).
  CREATE TEMP TABLE _released ON COMMIT DROP AS
  SELECT o.id AS old_id, gen_random_uuid() AS new_id, o.source_block_id,
         o.blocked_start, o.blocked_end, o.structured_data
  FROM villa_availability_observations o
  WHERE o.entity_id = p_entity_id AND o.source = p_source AND NOT o.is_superseded
    AND o.kind <> 'released'
    AND NOT EXISTS (SELECT 1 FROM _incoming i WHERE i.block_identity = o.block_identity);

  UPDATE villa_availability_observations o
  SET is_superseded = true, superseded_by = r.new_id
  FROM _released r WHERE o.id = r.old_id;
  GET DIAGNOSTICS v_released = ROW_COUNT;

  INSERT INTO villa_availability_observations
    (id, entity_id, source_block_id, blocked_start, blocked_end, kind, crawl_id,
     source, method, observed_at, trust, confidence_score, structured_data)
  SELECT r.new_id, p_entity_id, r.source_block_id, r.blocked_start, r.blocked_end, 'released',
         v_crawl_id, p_source, p_method, p_observed_at, p_trust, p_confidence,
         r.structured_data || jsonb_build_object('released_from', r.old_id)
  FROM _released r;

  v_unchanged := (SELECT count(*) FROM _incoming) - v_inserted - v_superseded;

  UPDATE villa_calendar_crawls
  SET blocks_landed = v_inserted + v_superseded, blocks_released = v_released
  WHERE id = v_crawl_id;

  RETURN jsonb_build_object('crawl_id', v_crawl_id, 'ok', true,
    'seen', (SELECT count(*) FROM _incoming), 'inserted', v_inserted,
    'unchanged', v_unchanged, 'superseded', v_superseded, 'released', v_released);
END;
$$;

REVOKE ALL ON FUNCTION reconcile_villa_calendar FROM public, anon, authenticated;

COMMENT ON FUNCTION reconcile_villa_calendar IS
  'The re-crawl reconciliation contract, one villa per call, one transaction each.
   Insert new blocks; supersede-and-reinsert mutated ones; tombstone (kind=released) the
   ones that vanished. Never UPDATEs a fact column, never DELETEs. Refuses to run its
   release pass on a failed fetch, and aborts the villa entirely if a crawl would retire
   more than half its live calendar — a failed scrape must never become a fabricated wave
   of cancellations. Idempotent: re-running over an unchanged harvest returns
   inserted=0, superseded=0, released=0.';
