-- fold_asset_creation_claims reads the lots that wait for a claim, not every lot.
--
-- FAULT. The fold found its work by sorting all current lots of the house by created_at and dropping the claimed ones.
-- The unclaimed lots are the newest, so it passed nearly every claimed lot first and hit the 60 s API limit
-- (net._http_response 1359, 2026-12-24 23:57:45Z). The newest claim is of 2026-11-17: nothing was claimed for five weeks.
-- Backlog, read-only 2026-12-25 00:10Z, a 1/512 slice of the asset ids: 80 unclaimed artwork lots, so about 41,000,
-- all bonhams, landed from 2026-11-16 17:37Z on.
--
-- SHAPE.
--   asset_creation_claim_pending   one row per (asset, lot) that waits. record_asset_lots adds it in the transaction that
--                                  lands the lot; the fold deletes it in the transaction that writes the claim.
--   asset_creation_claim_sweep     how far the lots landed before this file have been looked through, by asset id.
--   queue_unclaimed_asset_lots(n)  the next n lots of that sweep: one index probe per lot, only a lot without a claim is
--                                  read from the table. Each fold call takes one step until done_at is set.
-- Step size: 1,000 lots took 1.9 s on production with a cold cache (512 blocks read, 2026-12-25 00:38Z) and 5,000 passed
-- 10 s, so a call takes 2,000. The sweep is a small part of the 60 s a caller has.
-- Newest lot first: a run claims what it just landed, and what is left of its limit works off the backlog.
-- A failed call rolls back both, so its lots wait for the next one.
--
-- WHY NOT ids passed by the callers: a fold that fails would lose them, and each new caller would have to know.
-- WHY NOT an index on asset_observations: the claimed lots would still be in it; what is wanted is their absence.
--
-- NOT CHANGED: signatures, grants, receipts, which lines make a party, content_hash, school-label and none-printed claims.
-- Both functions are patched from the body production runs (equal to 20261113000000 and 20261224235850), checked by md5.
-- No scan here and no backfill. Undo: supabase/sql/revert_20261225061000_asset_creation_claims_pending.sql
-- Contract: supabase/sql/test_asset_creation_claims_pending.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

CREATE TABLE IF NOT EXISTS public.asset_creation_claim_pending (
  asset_id uuid NOT NULL,
  source_identifier text NOT NULL,
  source_id uuid NOT NULL,
  lot_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (asset_id, source_identifier)
);
CREATE INDEX IF NOT EXISTS asset_creation_claim_pending_next_idx ON public.asset_creation_claim_pending (source_id, lot_at DESC, asset_id);
COMMENT ON TABLE public.asset_creation_claim_pending IS
  'Artwork lots that wait for fold_asset_creation_claims. Added by record_asset_lots with the lot, or by queue_unclaimed_asset_lots for lots landed before 2026-12-25; deleted by the fold with the claim. A work list, not testimony: it can be rebuilt from asset_observations.';
COMMENT ON COLUMN public.asset_creation_claim_pending.lot_at IS 'When the waiting lot was recorded (asset_observations.created_at). The fold takes the newest first.';

CREATE TABLE IF NOT EXISTS public.asset_creation_claim_sweep (
  extraction_method text PRIMARY KEY,
  through_asset_id uuid NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000',
  lots_queued integer NOT NULL DEFAULT 0,
  stepped_at timestamptz,
  done_at timestamptz
);
COMMENT ON TABLE public.asset_creation_claim_sweep IS
  'How far queue_unclaimed_asset_lots has looked through the older lots for one claim method: every asset id up to through_asset_id is done. done_at set = finished, no further reads.';
INSERT INTO public.asset_creation_claim_sweep (extraction_method) VALUES ('house_catalogue_lines_v1') ON CONFLICT DO NOTHING;

ALTER TABLE public.asset_creation_claim_pending ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.asset_creation_claim_sweep ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.asset_creation_claim_pending, public.asset_creation_claim_sweep FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.asset_creation_claim_pending, public.asset_creation_claim_sweep TO service_role;

-- Custom plans: the range is a few thousand index entries, which a generic plan cannot know.
CREATE OR REPLACE FUNCTION public.queue_unclaimed_asset_lots(p_lots integer DEFAULT 2000)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public SET plan_cache_mode = force_custom_plan AS $$
DECLARE
  claim_method constant text := 'house_catalogue_lines_v1';
  from_id uuid; to_id uuid; last_step boolean := false; n integer;
BEGIN
  -- One step at a time: a second call skips the held row and does nothing.
  SELECT w.through_asset_id INTO from_id FROM public.asset_creation_claim_sweep w
  WHERE w.extraction_method = claim_method AND w.done_at IS NULL FOR UPDATE SKIP LOCKED;
  IF from_id IS NULL THEN RETURN 0; END IF;
  -- Whole assets only: the step ends on an asset id, so no lot of an asset is left behind the mark.
  SELECT o.asset_id INTO to_id FROM public.asset_observations o
  WHERE o.kind = 'auction_lot' AND o.asset_id > from_id
  ORDER BY o.asset_id OFFSET greatest(1, least(coalesce(p_lots, 2000), 20000)) - 1 LIMIT 1;
  IF to_id IS NULL THEN to_id := 'ffffffff-ffff-ffff-ffff-ffffffffffff'; last_step := true; END IF;

  -- Any claim row counts, superseded or not: a superseded claim always has a successor for the same lot, and without that
  -- test both sides are answered from the unique indexes alone.
  -- OFFSET 0 keeps it one probe per lot: the planner guesses 1 row for an id range and would otherwise join the two ranges
  -- as a nested loop, every lot against every claim (production EXPLAIN, 2026-12-25).
  WITH unclaimed AS MATERIALIZED (
    SELECT o.asset_id, o.source_identifier, o.extraction_method, o.content_hash
    FROM public.asset_observations o
    WHERE o.kind = 'auction_lot' AND o.asset_id > from_id AND o.asset_id <= to_id
      AND NOT EXISTS (SELECT 1 FROM public.asset_observations c
                      WHERE c.kind = 'creation_claim' AND c.asset_id = o.asset_id AND c.source_identifier = o.source_identifier
                        AND c.extraction_method = claim_method OFFSET 0)
  )
  INSERT INTO public.asset_creation_claim_pending (asset_id, source_identifier, source_id, lot_at)
  SELECT l.asset_id, l.source_identifier, l.source_id, l.created_at
  FROM unclaimed u
  CROSS JOIN LATERAL (
    SELECT o.asset_id, o.source_identifier, o.source_id, o.created_at FROM public.asset_observations o
    WHERE o.kind = 'auction_lot' AND o.asset_id = u.asset_id AND o.source_identifier = u.source_identifier
      AND o.extraction_method = u.extraction_method AND o.content_hash = u.content_hash AND o.superseded_by IS NULL
      AND EXISTS (SELECT 1 FROM public.assets a WHERE a.id = o.asset_id AND a.asset_type = 'artwork')
    OFFSET 0) l
  ON CONFLICT (asset_id, source_identifier) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;

  UPDATE public.asset_creation_claim_sweep w
  SET through_asset_id = to_id, lots_queued = w.lots_queued + n, stepped_at = now(), done_at = CASE WHEN last_step THEN now() END
  WHERE w.extraction_method = claim_method;
  RETURN n;
END $$;
COMMENT ON FUNCTION public.queue_unclaimed_asset_lots(integer) IS
  'One step of the sweep for artwork lots landed before 2026-12-25 without a creation claim: reads the next n lots by asset id, queues the unclaimed ones, moves asset_creation_claim_sweep. Called by fold_asset_creation_claims; returns 0 at once when the sweep is done.';
REVOKE ALL ON FUNCTION public.queue_unclaimed_asset_lots(integer) FROM PUBLIC, anon, authenticated, service_role;

DO $patch$
DECLARE
  r record; v_oid oid; v_md5 text; v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    -- record_asset_lots: a new statement about an artwork lot without a claim puts the lot on the list.
    (1, 'public.record_asset_lots(text,jsonb)', '1dd28b8bb2b1c5241b4dd493e67ac010', 'c490e8e905ce29048ac9577f6fb2462d',
$was$      IF NOT inserted_asset THEN UPDATE public.assets SET updated_at = now() WHERE id = aid; END IF;
$was$,
$now$      IF NOT inserted_asset THEN UPDATE public.assets SET updated_at = now() WHERE id = aid; END IF;
      INSERT INTO public.asset_creation_claim_pending (asset_id, source_identifier, source_id)
      SELECT a.id, sid, src.id FROM public.assets a
      WHERE a.id = aid AND a.asset_type = 'artwork'
        AND NOT EXISTS (SELECT 1 FROM public.asset_observations c WHERE c.asset_id = aid AND c.kind = 'creation_claim'
                          AND c.source_identifier = sid AND c.extraction_method = 'house_catalogue_lines_v1' AND c.superseded_by IS NULL)
      ON CONFLICT (asset_id, source_identifier) DO NOTHING;
$now$),
    -- fold_asset_creation_claims: take from the list; the claim rules below the loop head stay as they are.
    (2, 'public.fold_asset_creation_claims(text,integer)', '9352119b5be1abb6a372c2e1a3f4b8e9', '2d26f67be7d6b735076430f5758cf318',
$was$n_skipped integer := 0; new_id uuid;
$was$,
$now$n_skipped integer := 0; new_id uuid;
  asset_ids uuid[]; lot_ids text[];
$now$),
    (3, 'public.fold_asset_creation_claims(text,integer)', NULL, '2d26f67be7d6b735076430f5758cf318',
$was$  FOR r IN
    SELECT o.id AS lot_obs_id, o.asset_id, o.source_identifier, o.source_url, o.observed_at,
           o.structured_data->'lines'->>0 AS line1, o.structured_data->'lines'->>1 AS line2, o.structured_data->>'department_code' AS dept
    FROM public.asset_observations o
    JOIN public.assets a ON a.id = o.asset_id
    WHERE o.source_id = src.id AND o.kind = 'auction_lot' AND o.superseded_by IS NULL AND a.asset_type = 'artwork'
      AND NOT EXISTS (SELECT 1 FROM public.asset_observations c WHERE c.asset_id = o.asset_id AND c.kind = 'creation_claim'
                        AND c.source_identifier = o.source_identifier AND c.extraction_method = method AND c.superseded_by IS NULL)
    ORDER BY o.created_at
    LIMIT greatest(1, least(coalesce(p_limit, 500), 5000))
  LOOP
$was$,
$now$  -- Older lots enter the list one bounded step per call; a finished sweep costs one row read.
  PERFORM public.queue_unclaimed_asset_lots(2000);
  -- Off the list and claimed in one transaction. A lot that got its claim elsewhere, or is no artwork, just leaves the list.
  WITH picked AS MATERIALIZED (
    SELECT p.asset_id, p.source_identifier FROM public.asset_creation_claim_pending p
    WHERE p.source_id = src.id
    ORDER BY p.lot_at DESC, p.asset_id
    LIMIT greatest(1, least(coalesce(p_limit, 500), 5000))
    FOR UPDATE SKIP LOCKED
  ), gone AS (
    DELETE FROM public.asset_creation_claim_pending p USING picked k
    WHERE p.asset_id = k.asset_id AND p.source_identifier = k.source_identifier
    RETURNING p.asset_id, p.source_identifier
  )
  SELECT array_agg(g.asset_id), array_agg(g.source_identifier) INTO asset_ids, lot_ids FROM gone g;

  -- LATERAL with OFFSET 0: one index probe per listed lot, whatever the planner thinks of the table's size.
  FOR r IN
    SELECT o.*
    FROM unnest(asset_ids, lot_ids) AS w(asset_id, source_identifier)
    CROSS JOIN LATERAL (
      SELECT o.id AS lot_obs_id, o.asset_id, o.source_identifier, o.source_url, o.observed_at, o.created_at,
             o.structured_data->'lines'->>0 AS line1, o.structured_data->'lines'->>1 AS line2, o.structured_data->>'department_code' AS dept
      FROM public.asset_observations o
      WHERE o.asset_id = w.asset_id AND o.source_identifier = w.source_identifier
        AND o.source_id = src.id AND o.kind = 'auction_lot' AND o.superseded_by IS NULL
        AND EXISTS (SELECT 1 FROM public.assets a WHERE a.id = o.asset_id AND a.asset_type = 'artwork')
        AND NOT EXISTS (SELECT 1 FROM public.asset_observations c WHERE c.asset_id = o.asset_id AND c.kind = 'creation_claim'
                          AND c.source_identifier = o.source_identifier AND c.extraction_method = method AND c.superseded_by IS NULL)
      OFFSET 0) o
    ORDER BY o.created_at
  LOOP
$now$)
  ) AS t(step, fn, before_md5, after_md5, was, now) ORDER BY step LOOP
    v_oid := r.fn::regprocedure;
    SELECT md5(p.prosrc), pg_get_functiondef(p.oid) INTO v_md5, v_def FROM pg_proc p WHERE p.oid = v_oid;
    CONTINUE WHEN v_md5 = r.after_md5;
    IF r.before_md5 IS NOT NULL AND v_md5 <> r.before_md5 THEN
      RAISE EXCEPTION '% is not a body this file knows (md5 %)', r.fn, v_md5;
    END IF;
    IF (length(v_def) - length(replace(v_def, r.was, ''))) <> length(r.was) THEN
      RAISE EXCEPTION '%: the text of step % is not there exactly once', r.fn, r.step;
    END IF;
    EXECUTE replace(v_def, r.was, r.now);
  END LOOP;
  FOR r IN SELECT * FROM (VALUES
    ('public.record_asset_lots(text,jsonb)', 'c490e8e905ce29048ac9577f6fb2462d'),
    ('public.fold_asset_creation_claims(text,integer)', '2d26f67be7d6b735076430f5758cf318')) AS t(fn, after_md5) LOOP
    SELECT md5(p.prosrc) INTO v_md5 FROM pg_proc p WHERE p.oid = r.fn::regprocedure;
    IF v_md5 <> r.after_md5 THEN RAISE EXCEPTION '%: unexpected result (md5 %)', r.fn, v_md5; END IF;
  END LOOP;
END $patch$;

COMMIT;
