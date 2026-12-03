-- Contract for 20261203115600_photo_flow_assay_landed_hash.sql, on a fresh disposable database.
-- The capture_sets section's "in a landed set" test becomes NOT IN over the unnested ids (a hashed subplan) instead of an
-- array scan of every set per photo. Proves, on the 20261126054500 fixture with its stranded photos restored:
--   the whole assay output (every section, capture_sets by reason) is the same before and after;
--   a non-dry set holding a NULL element excludes nothing (a NOT IN without the IS NOT NULL filter would exclude every
--   photo: this assertion fails then); a photo only in a dry chunk's set still counts; one in a set is still excluded;
--   replay is a no-op; the revert restores the 20261126054500 body by md5.
-- Synthetic rows only. -- ALLOW_RAW_TESTIMONY_WRITE (local fixture, never production)
\set ON_ERROR_STOP on
\ir test_photo_flow_assay_capture_coverage.sql
\ir ../migrations/20261126054500_photo_flow_assay_capture_coverage.sql
SELECT pg_temp.ok(pg_temp.md5_of('public.assay_photo_reading_flow(boolean)') = '3d4148c2a23a4c1014ce713f26632664', 'parent: the 20261126054500 body (md5)');

-- the coverage contract ends with photos 6, 7, 8 and 13 planned into sets: take those sets out again, so they are stranded
DELETE FROM public.capture_landing_sets WHERE set_key IN ('set:6', 'set:7', 'set:8')
   OR (set_key = 'set:13' AND chunk_id IN (SELECT id FROM public.capture_landing_chunks WHERE NOT dry));
-- a non-dry set whose array holds a NULL element
INSERT INTO public.capture_landing_sets VALUES ((SELECT id FROM public.capture_landing_chunks WHERE t_from = '2019-01-05 08:00+00' LIMIT 1),
  'set:null', ARRAY[NULL::uuid]);

SELECT assay_photo_reading_flow(false) AS before \gset
SELECT pg_temp.ok((:'before')::jsonb #> '{capture_sets,by_reason}' = '{"no_pixels":1,"duplicate":1,"image_type_blocked":1,"awaiting_read":1,
    "awaiting_plan":3,"scorable_no_candidate":2}'::jsonb,
  'before: photos 1-8 and the dry-only 13 counted (6 and 7 sit under chunks planned minutes ago: awaiting_plan), 9 in a set not');

\ir ../migrations/20261203115600_photo_flow_assay_landed_hash.sql
SELECT pg_temp.ok((SELECT position('photo_flow_assay_landed_hash_v1' IN prosrc) > 0 AND position('= ANY (s.image_ids)' IN prosrc) = 0
                   FROM pg_proc WHERE oid = 'public.assay_photo_reading_flow(boolean)'::regprocedure), 'migration lands the NOT IN form');
SELECT assay_photo_reading_flow(false) AS after \gset
SELECT pg_temp.ok(((:'after')::jsonb - 'checked_at') = ((:'before')::jsonb - 'checked_at'),
  'after: the whole output equals the parent''s (NULL element excludes nothing, dry-only still counted, set member still excluded)');
SELECT pg_temp.raises($$SELECT assay_photo_reading_flow()$$, 'the raising form still raises while photos are stranded');

\ir ../migrations/20261203115600_photo_flow_assay_landed_hash.sql
SELECT assay_photo_reading_flow(false) AS replay \gset
SELECT pg_temp.ok(((:'replay')::jsonb - 'checked_at') = ((:'before')::jsonb - 'checked_at'), 'replay: no-op');
\ir revert_20261203115600_photo_flow_assay_landed_hash.sql
SELECT pg_temp.ok(pg_temp.md5_of('public.assay_photo_reading_flow(boolean)') = '3d4148c2a23a4c1014ce713f26632664', 'revert: the 20261126054500 body by md5');
\echo 'photo flow assay landed hash contract passed'
