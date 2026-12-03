-- Revert 20261203115600_photo_flow_assay_landed_hash.sql: put the per-set array scan back (the 20261126054500 body,
-- prosrc md5 3d4148c2a23a4c1014ce713f26632664). Refuses unless the live body carries the migration's marker.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $revert$
DECLARE
  def text := pg_get_functiondef('public.assay_photo_reading_flow(boolean)'::regprocedure);
  n int;
  a2 text := $a$AND NOT EXISTS (SELECT 1 FROM capture_landing_sets s JOIN capture_landing_chunks c ON c.id = s.chunk_id
                                    WHERE NOT c.dry AND vi.id = ANY (s.image_ids))),$a$;
  r2 text := $r$AND vi.id NOT IN (SELECT x.image_id FROM capture_landing_sets s JOIN capture_landing_chunks c ON c.id = s.chunk_id
                                     CROSS JOIN LATERAL unnest(s.image_ids) AS x(image_id)
                                    WHERE NOT c.dry AND x.image_id IS NOT NULL /* photo_flow_assay_landed_hash_v1 */)),$r$;
BEGIN
  n := (length(def) - length(replace(def, r2, ''))) / length(r2);
  IF n <> 1 THEN RAISE EXCEPTION 'revert: the 20261203115600 body is not live (% matches)', n; END IF;
  EXECUTE replace(def, r2, a2);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.assay_photo_reading_flow(boolean)'::regprocedure)
     <> '3d4148c2a23a4c1014ce713f26632664' THEN
    RAISE EXCEPTION 'revert did not restore the 20261126054500 body';
  END IF;
END
$revert$;
COMMIT;
