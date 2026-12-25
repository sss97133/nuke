-- Undo of 20261225061000_asset_creation_claims_pending.sql: both functions back to the bodies production ran before it (md5 checked), the
-- work list and its sweep dropped. Nothing is lost: the old fold finds unclaimed lots in asset_observations. Claims stay.
-- The old fold times out on a large house again: pause asset-lots-bonhams-walk first.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';
DO $undo$
DECLARE r record; v_md5 text; v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.record_asset_lots(text,jsonb)', 'c490e8e905ce29048ac9577f6fb2462d',
$now$      IF NOT inserted_asset THEN UPDATE public.assets SET updated_at = now() WHERE id = aid; END IF;
      INSERT INTO public.asset_creation_claim_pending (asset_id, source_identifier, source_id)
      SELECT a.id, sid, src.id FROM public.assets a
      WHERE a.id = aid AND a.asset_type = 'artwork'
        AND NOT EXISTS (SELECT 1 FROM public.asset_observations c WHERE c.asset_id = aid AND c.kind = 'creation_claim'
                          AND c.source_identifier = sid AND c.extraction_method = 'house_catalogue_lines_v1' AND c.superseded_by IS NULL)
      ON CONFLICT (asset_id, source_identifier) DO NOTHING;
$now$,
$was$      IF NOT inserted_asset THEN UPDATE public.assets SET updated_at = now() WHERE id = aid; END IF;
$was$),
    -- The loop first, then the variables it used: each step must compile.
    ('public.fold_asset_creation_claims(text,integer)', '2d26f67be7d6b735076430f5758cf318',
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
$now$,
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
$was$),
    ('public.fold_asset_creation_claims(text,integer)', NULL,
$now$n_skipped integer := 0; new_id uuid;
  asset_ids uuid[]; lot_ids text[];
$now$,
$was$n_skipped integer := 0; new_id uuid;
$was$)
  ) AS t(fn, from_md5, now, was) LOOP
    SELECT md5(p.prosrc), pg_get_functiondef(p.oid) INTO v_md5, v_def FROM pg_proc p WHERE p.oid = r.fn::regprocedure;
    IF r.from_md5 IS NOT NULL AND v_md5 <> r.from_md5 THEN RAISE EXCEPTION '% was changed after this file (md5 %)', r.fn, v_md5; END IF;
    EXECUTE replace(v_def, r.now, r.was);
  END LOOP;
  FOR r IN SELECT * FROM (VALUES
    ('public.record_asset_lots(text,jsonb)', '1dd28b8bb2b1c5241b4dd493e67ac010'),
    ('public.fold_asset_creation_claims(text,integer)', '9352119b5be1abb6a372c2e1a3f4b8e9')) AS t(fn, to_md5) LOOP
    SELECT md5(p.prosrc) INTO v_md5 FROM pg_proc p WHERE p.oid = r.fn::regprocedure;
    IF v_md5 <> r.to_md5 THEN RAISE EXCEPTION '%: not the earlier body (md5 %)', r.fn, v_md5; END IF;
  END LOOP;
END $undo$;
DROP FUNCTION IF EXISTS public.queue_unclaimed_asset_lots(integer);
DROP TABLE IF EXISTS public.asset_creation_claim_sweep;
DROP TABLE IF EXISTS public.asset_creation_claim_pending;
COMMIT;
