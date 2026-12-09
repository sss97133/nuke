-- reconcile_villa_calendar: the >50% release guard refuses only a thin read.
--
-- 20261210180000's guard refused any read that would release more than half of a listing's live
-- (non-lapsed) blocks. Its purpose is a failed fetch: an empty or near-empty calendar. On the first
-- St Barth snapshot after the July landing it refused one Eden Rock listing whose calendar had been
-- rebooked (32 ranges read, 21 live, 12 gone). The guard now also requires the incoming set to hold
-- fewer than half as many blocks as are live. Same signature, grants unchanged.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.reconcile_villa_calendar(
  p_entity_id uuid, p_source text, p_method text, p_source_url text, p_observed_at timestamptz,
  p_trust text, p_confidence numeric, p_blocks jsonb,
  p_ok boolean DEFAULT true, p_error text DEFAULT NULL,
  p_horizon_start date DEFAULT NULL, p_dry_run boolean DEFAULT false)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_crawl_id   uuid;
  v_live       int;
  v_vanished   int;
  v_lapsed     int := 0;
  v_carried    int := 0;
  v_clipped    int := 0;
  v_inserted   int := 0;
  v_unchanged  int := 0;
  v_superseded int := 0;
  v_released   int := 0;
BEGIN
  IF NOT p_dry_run THEN
    INSERT INTO villa_calendar_crawls (entity_id, source, method, source_url, observed_at, ok,
                                       blocks_seen, error)
    VALUES (p_entity_id, p_source, p_method, p_source_url, p_observed_at, p_ok,
            COALESCE(jsonb_array_length(p_blocks), 0), p_error)
    ON CONFLICT (entity_id, source, observed_at) DO NOTHING;

    SELECT id INTO v_crawl_id FROM villa_calendar_crawls
    WHERE entity_id = p_entity_id AND source = p_source AND observed_at = p_observed_at;
  END IF;

  IF NOT p_ok THEN
    RETURN jsonb_build_object('crawl_id', v_crawl_id, 'ok', false, 'skipped_reconcile', true,
                              'dry_run', p_dry_run);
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

  CREATE TEMP TABLE _live ON COMMIT DROP AS
  SELECT o.id, o.block_identity, o.source_block_id, o.blocked_start, o.blocked_end, o.kind,
         o.structured_data
  FROM villa_availability_observations o
  WHERE o.entity_id = p_entity_id AND o.source = p_source AND NOT o.is_superseded;

  -- 3. same dates, no id: adopt the live block's identity (one live row per date pair only).
  UPDATE _incoming i SET block_identity = l.block_identity
  FROM (SELECT blocked_start, blocked_end, min(block_identity) AS block_identity
        FROM _live WHERE kind <> 'released'
        GROUP BY 1, 2 HAVING count(*) = 1) l
  WHERE i.source_block_id IS NULL
    AND i.blocked_start = l.blocked_start AND i.blocked_end = l.blocked_end
    AND i.block_identity <> l.block_identity
    AND NOT EXISTS (SELECT 1 FROM _incoming i2 WHERE i2.block_identity = l.block_identity);
  GET DIAGNOSTICS v_carried = ROW_COUNT;

  -- 2. clipped to the read date: same end, live block started earlier.
  IF p_horizon_start IS NOT NULL THEN
    UPDATE _incoming i
    SET block_identity = l.block_identity, blocked_start = l.blocked_start,
        structured_data = i.structured_data
          || jsonb_build_object('clipped_start', i.blocked_start, 'clipped_at_horizon', true)
    FROM (SELECT blocked_end, min(block_identity) AS block_identity, min(blocked_start) AS blocked_start
          FROM _live
          WHERE kind <> 'released' AND blocked_start < p_horizon_start AND blocked_end > p_horizon_start
          GROUP BY 1 HAVING count(*) = 1) l
    WHERE i.source_block_id IS NULL
      AND i.blocked_end = l.blocked_end
      AND i.blocked_start BETWEEN p_horizon_start - 1 AND p_horizon_start + 1
      AND l.blocked_start < i.blocked_start
      AND NOT EXISTS (SELECT 1 FROM _incoming i2 WHERE i2.block_identity = l.block_identity);
    GET DIAGNOSTICS v_clipped = ROW_COUNT;
  END IF;

  -- 1. lapsed: wholly before the read's horizon. History, not a cancellation.
  SELECT count(*) INTO v_lapsed FROM _live l
  WHERE p_horizon_start IS NOT NULL AND l.kind <> 'released' AND l.blocked_end <= p_horizon_start
    AND NOT EXISTS (SELECT 1 FROM _incoming i WHERE i.block_identity = l.block_identity);

  SELECT count(*) INTO v_live FROM _live l
  WHERE l.kind <> 'released'
    AND NOT (p_horizon_start IS NOT NULL AND l.blocked_end <= p_horizon_start);

  SELECT count(*) INTO v_vanished FROM _live l
  WHERE l.kind <> 'released'
    AND NOT (p_horizon_start IS NOT NULL AND l.blocked_end <= p_horizon_start)
    AND NOT EXISTS (SELECT 1 FROM _incoming i WHERE i.block_identity = l.block_identity);

  -- A failed fetch returns a thin calendar. A read that brings back at least half as many blocks as are
  -- live is a real read of a rebooked calendar (Eden Rock 'rockstar', 2026-12-08: 32 ranges read against
  -- 21 live after five months, 12 of them gone), so it reconciles.
  IF v_live > 0 AND v_vanished > GREATEST(5, (v_live * 0.5)::int)
     AND (SELECT count(*) FROM _incoming) < GREATEST(1, (v_live * 0.5)::int) THEN
    IF p_dry_run THEN
      RETURN jsonb_build_object('ok', true, 'dry_run', true, 'refused', true,
        'live', v_live, 'would_release', v_vanished, 'lapsed', v_lapsed,
        'seen', (SELECT count(*) FROM _incoming));
    END IF;
    RAISE EXCEPTION 'reconcile_villa_calendar: refusing crawl for villa % — would release % of % live blocks. Suspect a failed fetch, not mass cancellation.', p_entity_id, v_vanished, v_live;
  END IF;

  CREATE TEMP TABLE _mutated ON COMMIT DROP AS
  SELECT l.id AS old_id, gen_random_uuid() AS new_id, i.*
  FROM _live l
  JOIN _incoming i ON i.block_identity = l.block_identity
  WHERE (l.blocked_start IS DISTINCT FROM i.blocked_start
      OR l.blocked_end   IS DISTINCT FROM i.blocked_end
      OR l.kind          IS DISTINCT FROM i.kind);
  SELECT count(*) INTO v_superseded FROM _mutated;

  SELECT count(*) INTO v_inserted FROM _incoming i
  WHERE NOT EXISTS (SELECT 1 FROM _live l WHERE l.block_identity = i.block_identity);

  CREATE TEMP TABLE _released ON COMMIT DROP AS
  SELECT l.id AS old_id, gen_random_uuid() AS new_id, l.source_block_id,
         l.blocked_start, l.blocked_end, l.structured_data
  FROM _live l
  WHERE l.kind <> 'released'
    AND NOT (p_horizon_start IS NOT NULL AND l.blocked_end <= p_horizon_start)
    AND NOT EXISTS (SELECT 1 FROM _incoming i WHERE i.block_identity = l.block_identity);
  SELECT count(*) INTO v_released FROM _released;

  v_unchanged := (SELECT count(*) FROM _incoming) - v_inserted - v_superseded;

  IF p_dry_run THEN
    RETURN jsonb_build_object('ok', true, 'dry_run', true,
      'seen', (SELECT count(*) FROM _incoming), 'inserted', v_inserted,
      'unchanged', v_unchanged, 'superseded', v_superseded, 'released', v_released,
      'lapsed', v_lapsed, 'carried', v_carried, 'clipped', v_clipped);
  END IF;

  UPDATE villa_availability_observations o
  SET is_superseded = true, superseded_by = m.new_id
  FROM _mutated m WHERE o.id = m.old_id;

  INSERT INTO villa_availability_observations
    (id, entity_id, source_block_id, blocked_start, blocked_end, kind, crawl_id,
     source, method, observed_at, trust, confidence_score, structured_data)
  SELECT m.new_id, p_entity_id, m.source_block_id, m.blocked_start, m.blocked_end, m.kind,
         v_crawl_id, p_source, p_method, p_observed_at, p_trust, p_confidence, m.structured_data
  FROM _mutated m;

  INSERT INTO villa_availability_observations
    (entity_id, source_block_id, blocked_start, blocked_end, kind, crawl_id,
     source, method, observed_at, trust, confidence_score, structured_data)
  SELECT p_entity_id, i.source_block_id, i.blocked_start, i.blocked_end, i.kind,
         v_crawl_id, p_source, p_method, p_observed_at, p_trust, p_confidence, i.structured_data
  FROM _incoming i
  WHERE NOT EXISTS (SELECT 1 FROM _live l WHERE l.block_identity = i.block_identity);

  UPDATE villa_availability_observations o
  SET is_superseded = true, superseded_by = r.new_id
  FROM _released r WHERE o.id = r.old_id;

  INSERT INTO villa_availability_observations
    (id, entity_id, source_block_id, blocked_start, blocked_end, kind, crawl_id,
     source, method, observed_at, trust, confidence_score, structured_data)
  SELECT r.new_id, p_entity_id, r.source_block_id, r.blocked_start, r.blocked_end, 'released',
         v_crawl_id, p_source, p_method, p_observed_at, p_trust, p_confidence,
         r.structured_data || jsonb_build_object('released_from', r.old_id)
  FROM _released r;

  UPDATE villa_calendar_crawls
  SET blocks_landed = v_inserted + v_superseded, blocks_released = v_released
  WHERE id = v_crawl_id;

  RETURN jsonb_build_object('crawl_id', v_crawl_id, 'ok', true,
    'seen', (SELECT count(*) FROM _incoming), 'inserted', v_inserted,
    'unchanged', v_unchanged, 'superseded', v_superseded, 'released', v_released,
    'lapsed', v_lapsed, 'carried', v_carried, 'clipped', v_clipped);
END;
$function$;

REVOKE ALL ON FUNCTION public.reconcile_villa_calendar(uuid, text, text, text, timestamptz, text, numeric, jsonb, boolean, text, date, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reconcile_villa_calendar(uuid, text, text, text, timestamptz, text, numeric, jsonb, boolean, text, date, boolean) TO service_role;

NOTIFY pgrst, 'reload schema';
