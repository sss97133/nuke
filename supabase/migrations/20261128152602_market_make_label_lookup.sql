-- Resolve the current canonical-name/alias vocabulary once per bounded market read.
-- Measured on one public seven-day recorded-family request, 2026-11-28:
-- warm verbatim inner SQL 359ms / 7,329 shared hits; replacement 282ms / 6,429.
-- The make lookup itself fell from 85ms / 909 hits to 4.6ms / 9 hits.
-- Both plans read zero disk blocks. This is not a cold-cache SLA or proof that
-- the intermittent five-second timeout is closed. Full response parity was
-- checked in one anonymous statement snapshot before this migration was built.
-- No new matching spellings, source rows, keys, folds, grants or planner settings.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '5s';

DO $patch$
DECLARE
  d text;
  source_hash text;
  old_lookup text := $old$make_resolved AS MATERIALIZED (
    SELECT k.make_l,k.canonical_make_id,mk.resolved_make_id FROM make_keys k
    LEFT JOIN LATERAL (
      SELECT CASE WHEN k.canonical_make_id IS NOT NULL AND count(*)=1
          AND min(cm.id::text)::uuid<>k.canonical_make_id THEN NULL
        ELSE COALESCE(k.canonical_make_id,
          CASE WHEN count(*)=1 THEN min(cm.id::text)::uuid END) END AS resolved_make_id
      FROM public.canonical_makes cm
      WHERE lower(cm.canonical_name)=k.make_l
        OR k.make_l=ANY(SELECT lower(a) FROM unnest(cm.aliases) a)
    ) mk ON true
  $old$;
  new_lookup text := $new$make_label_rows AS MATERIALIZED (
    -- One row per current make and matching spelling, preserving the reader's
    -- canonical-name/alias-only vocabulary and one-make-one-match count.
    SELECT DISTINCT cm.id,lower(label) AS make_l
    FROM public.canonical_makes cm
    CROSS JOIN LATERAL (
      SELECT cm.canonical_name AS label UNION ALL SELECT unnest(cm.aliases)
    ) labels
    WHERE label IS NOT NULL
  ), make_label_keys AS MATERIALIZED (
    SELECT make_l,count(*) AS make_count,min(id::text)::uuid AS named_make_id
    FROM make_label_rows GROUP BY make_l
  ), make_resolved AS MATERIALIZED (
    SELECT k.make_l,k.canonical_make_id,
      CASE WHEN k.canonical_make_id IS NOT NULL AND mk.make_count=1
          AND mk.named_make_id<>k.canonical_make_id THEN NULL
        ELSE COALESCE(k.canonical_make_id,
          CASE WHEN mk.make_count=1 THEN mk.named_make_id END) END AS resolved_make_id
    FROM make_keys k LEFT JOIN make_label_keys mk ON mk.make_l=k.make_l
  $new$;
BEGIN
  SELECT pg_get_functiondef(oid),md5(prosrc) INTO d,source_hash
  FROM pg_proc WHERE oid='public.get_market_trends(jsonb)'::regprocedure;
  IF source_hash='7d224a5649bb4c3a2f581400bdccb7a3' THEN RETURN; END IF;
  IF source_hash IS DISTINCT FROM '20ddde5d2ab456e7cd88e8ba8ef419a2'
    OR (length(d)-length(replace(d,old_lookup,'')))/length(old_lookup)<>1 THEN
    RAISE EXCEPTION 'get_market_trends changed; review its current definition before applying the make lookup';
  END IF;
  -- CREATE OR REPLACE from the existing definition keeps all other SQL,
  -- signature, invoker security, owner, ACL and function settings intact.
  EXECUTE replace(d,old_lookup,new_lookup);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.get_market_trends(jsonb)'::regprocedure)
    IS DISTINCT FROM '7d224a5649bb4c3a2f581400bdccb7a3' THEN
    RAISE EXCEPTION 'market make lookup replacement did not match its checked body';
  END IF;
END
$patch$;
COMMIT;
