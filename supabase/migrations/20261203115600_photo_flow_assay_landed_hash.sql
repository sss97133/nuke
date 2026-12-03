-- assay_photo_reading_flow: the capture_sets section tests "in a landed set" against one hashed set of landed photo ids,
-- not an array scan of every landing set per photo.
--
-- Defect (prod, 2026-12-03, read-only EXPLAIN ANALYZE of the section's statement; cron.job_run_details). The watch
-- (photo-reading-flow-watch, hourly :55, 20 s budget) ran 1.3-9 s through 2026-12-02 07:55Z, then 16-20 s, and 17 of
-- the last 18 runs were cancelled at 20 s. The section reads the landing owner's 30-day uploads (2,789 photos) and, for
-- each, scans every non-dry capture_landing_sets row with vi.id = ANY (s.image_ids): 2,789 x 8,465 sets
-- (50,013 ids) = 23,608,546 rows removed by the join filter, 21.5 s of the statement's 22.1 s. Both sides grow with
-- the owner's library import.
-- Fix: vi.id NOT IN (SELECT unnest(image_ids) of the non-dry chunks' sets, NULLs dropped). PostgreSQL plans NOT IN over a
-- subquery as a hashed subplan, built once (50,013 ids, about 2.4 MB of the 12 MB work_mem). Read-only on prod
-- 2026-12-03: 22,114 ms -> 176 ms, the same counts by why ({duplicate 252, no_pixels 549, not_chunked 32,
-- read_after_plan 107, image_type_blocked 684} from both). A MATERIALIZED CTE with NOT EXISTS was tried first: the CTE's
-- row estimate (5) planned a nested loop over it, 5.3 s. Same rows: vi.id is the primary key (never NULL) and the
-- subquery drops NULL elements, so NOT IN is NOT EXISTS here; NULL dry matches in neither form.
-- Nothing else in the body changes. Patched by anchors over the live body (20261126054500, prosrc md5 3d4148c2...),
-- each anchor checked to occur once; a marker makes a replay a no-op.
-- Contract: supabase/sql/test_photo_flow_assay_landed_hash.sql
-- Revert: supabase/sql/revert_20261203115600_photo_flow_assay_landed_hash.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $patch$
DECLARE
  src text := (SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure('public.assay_photo_reading_flow(boolean)'));
  def text;
  n int;
  a2 text := $a$AND NOT EXISTS (SELECT 1 FROM capture_landing_sets s JOIN capture_landing_chunks c ON c.id = s.chunk_id
                                    WHERE NOT c.dry AND vi.id = ANY (s.image_ids))),$a$;
  -- photo_flow_assay_landed_hash_v1 (20261203115600): NOT IN over the unnested ids plans as a hashed subplan, built once
  r2 text := $r$AND vi.id NOT IN (SELECT x.image_id FROM capture_landing_sets s JOIN capture_landing_chunks c ON c.id = s.chunk_id
                                     CROSS JOIN LATERAL unnest(s.image_ids) AS x(image_id)
                                    WHERE NOT c.dry AND x.image_id IS NOT NULL /* photo_flow_assay_landed_hash_v1 */)),$r$;
BEGIN
  IF src IS NULL THEN RAISE EXCEPTION 'assay_photo_reading_flow(boolean) missing'; END IF;
  IF position('photo_flow_assay_landed_hash_v1' IN src) > 0 THEN RETURN; END IF;
  IF md5(src) <> '3d4148c2a23a4c1014ce713f26632664' THEN
    RAISE EXCEPTION 'assay_photo_reading_flow drifted from the 20261126054500 body (md5 %); re-read before patching', md5(src);
  END IF;
  def := pg_get_functiondef('public.assay_photo_reading_flow(boolean)'::regprocedure);
  n := (length(def) - length(replace(def, a2, ''))) / length(a2);
  IF n <> 1 THEN RAISE EXCEPTION 'landed anchor: % matches', n; END IF;
  EXECUTE replace(def, a2, r2);
END
$patch$;

COMMIT;
