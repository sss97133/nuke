-- Villa calendar reconcile: horizon-aware release, carried block identity, dry run.
-- concierge_pulse: published events land through one writer, idempotent on event_key.
--
-- Why (2026-12-09): the St Barth daily calendar snapshots (30 hosts) land into
-- villa_availability_observations through reconcile_villa_calendar(). Three gaps in the
-- July writer would have corrupted the cancellation signal:
--   1. A block that ended before the read is no longer published by most sources. The July
--      writer released it as a cancellation (and its >50% guard refused the villa outright
--      after a five-month gap). A block wholly before p_horizon_start is now "lapsed": it
--      stays live as history, is not released and does not count toward the guard.
--   2. Sources clip a running stay to the read date (Airbnb, ...). Without carry-over the
--      clipped range has a new natural key, so the stay read as released + re-booked every
--      day. An id-less incoming block that starts within a day of p_horizon_start and ends
--      on the same day as a live block that started earlier IS that block: it keeps the live
--      row's identity and start.
--   3. Le Barth's July rows are keyed on its own block id; the daily snapshot carries only
--      dates. An id-less incoming block with the same start and end as a live block adopts
--      that block's identity, so a persisting block is never duplicated or released.
-- p_dry_run computes the same counts and writes nothing (no crawl row either).
--
-- concierge_pulse.source vocabulary (CHECK below): 'whisper' | 'instagram' | 'partner' |
-- 'manual' | an http(s) URL of the published page the row was read from.
-- event_key: the lander's stable key for one occurrence of one published event.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

DROP FUNCTION IF EXISTS public.reconcile_villa_calendar(uuid, text, text, text, timestamptz, text, numeric, jsonb, boolean, text);

CREATE FUNCTION public.reconcile_villa_calendar(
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

  IF v_live > 0 AND v_vanished > GREATEST(5, (v_live * 0.5)::int) THEN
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

COMMENT ON FUNCTION public.reconcile_villa_calendar(uuid, text, text, text, timestamptz, text, numeric, jsonb, boolean, text, date, boolean) IS
  'The one writer for villa_availability_observations + villa_calendar_crawls. One call = one read of one listing. '
  'p_horizon_start = the read date: live blocks ending on or before it are lapsed (kept, never released). '
  'Id-less blocks adopt a live identity on equal dates, or on equal end when clipped to the read date. '
  'p_dry_run returns the counts and writes nothing.';

-- concierge_pulse: published events.
ALTER TABLE public.concierge_pulse ADD COLUMN IF NOT EXISTS event_key text;
CREATE UNIQUE INDEX IF NOT EXISTS concierge_pulse_event_key_uniq
  ON public.concierge_pulse (event_key) WHERE event_key IS NOT NULL;

ALTER TABLE public.concierge_pulse DROP CONSTRAINT IF EXISTS concierge_pulse_source_check;
ALTER TABLE public.concierge_pulse ADD CONSTRAINT concierge_pulse_source_check
  CHECK (source = ANY (ARRAY['whisper', 'instagram', 'partner', 'manual']) OR source ~ '^https?://');

COMMENT ON COLUMN public.concierge_pulse.event_key IS
  'Stable key of one occurrence of one published event (lander: events_upcoming). NULL for whispers.';
COMMENT ON COLUMN public.concierge_pulse.source IS
  'whisper | instagram | partner | manual | the http(s) URL of the published page the row was read from.';

CREATE OR REPLACE FUNCTION public.concierge_land_pulse(p_rows jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_inserted int := 0;
  v_changed  int := 0;
  v_seen     int := COALESCE(jsonb_array_length(p_rows), 0);
BEGIN
  CREATE TEMP TABLE _p ON COMMIT DROP AS
  SELECT r->>'event_key' AS event_key, NULLIF(r->>'org_id','')::uuid AS org_id,
         r->>'headline' AS headline, NULLIF(r->>'note','') AS note,
         (r->>'starts_at')::timestamptz AS starts_at, (r->>'ends_at')::timestamptz AS ends_at,
         r->>'source' AS source, r->>'trust' AS trust,
         COALESCE(r->>'created_by', 'events_lander') AS created_by,
         COALESCE(ARRAY(SELECT jsonb_array_elements_text(r->'fits')), '{}'::text[]) AS fits
  FROM jsonb_array_elements(COALESCE(p_rows, '[]'::jsonb)) r;

  IF EXISTS (SELECT 1 FROM _p WHERE event_key IS NULL OR source !~ '^https?://') THEN
    RAISE EXCEPTION 'concierge_land_pulse: every row needs an event_key and a published source URL';
  END IF;

  WITH up AS (
    INSERT INTO concierge_pulse AS c (event_key, org_id, headline, note, starts_at, ends_at,
                                      source, trust, created_by, fits)
    SELECT event_key, org_id, headline, note, starts_at, ends_at, source, trust, created_by, fits FROM _p
    ON CONFLICT (event_key) WHERE event_key IS NOT NULL DO UPDATE
      SET org_id = EXCLUDED.org_id, headline = EXCLUDED.headline, note = EXCLUDED.note,
          starts_at = EXCLUDED.starts_at, ends_at = EXCLUDED.ends_at, source = EXCLUDED.source,
          trust = EXCLUDED.trust, fits = EXCLUDED.fits
      WHERE (c.org_id, c.headline, c.note, c.starts_at, c.ends_at, c.source, c.trust, c.fits)
        IS DISTINCT FROM
            (EXCLUDED.org_id, EXCLUDED.headline, EXCLUDED.note, EXCLUDED.starts_at, EXCLUDED.ends_at,
             EXCLUDED.source, EXCLUDED.trust, EXCLUDED.fits)
    RETURNING (xmax = 0) AS fresh
  )
  SELECT count(*) FILTER (WHERE fresh), count(*) FILTER (WHERE NOT fresh)
  INTO v_inserted, v_changed FROM up;

  RETURN jsonb_build_object('seen', v_seen, 'inserted', v_inserted, 'changed', v_changed,
                            'unchanged', v_seen - v_inserted - v_changed);
END;
$function$;

REVOKE ALL ON FUNCTION public.concierge_land_pulse(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.concierge_land_pulse(jsonb) TO service_role;

COMMENT ON FUNCTION public.concierge_land_pulse(jsonb) IS
  'Writer for published events into concierge_pulse. Upserts on event_key; an unchanged row is left alone. '
  'trust: T2 = published by the organiser or venue (confirmed), T3 = inferred from earlier editions (expected).';

NOTIFY pgrst, 'reload schema';
