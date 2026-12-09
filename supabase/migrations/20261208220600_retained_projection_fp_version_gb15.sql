-- GB-15 round 3 (2026-12-08). retained-projection-grade fingerprint versioning (v1 stays valid, v2 for new/changed rows, no mass regrade).
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
SET lock_timeout = '3s';
-- GB-15 r3 (2026-12-08): retained-projection-grade fingerprint versioning. Existing verdicts keep their v1
-- fingerprint and stay valid (fp_version = 1, metadata-only ADD COLUMN, no rewrite, no regrade). New and regraded
-- verdicts get v2: the same logical inputs minus the source row's physical ctid (a VACUUM FULL / repack moved rows
-- and staled verdicts with no input change) and with listing_page_snapshots.metadata narrowed to the two keys the
-- grader reads (vehicle_id, vehicle_matched), so unrelated metadata edits stop staling verdicts.
ALTER TABLE public.retained_projection_verdicts ADD COLUMN IF NOT EXISTS fp_version smallint NOT NULL DEFAULT 1;
ALTER TABLE public.retained_projection_verdicts ALTER COLUMN fp_version SET DEFAULT 2;
COMMENT ON COLUMN public.retained_projection_verdicts.fp_version IS
  'GB-15 r3: input_fp formula version. 1 = retained_projection_input_fps (pre-2026-12-08, still valid); 2 = retained_projection_input_fps_v v2. Compared like for like.';

CREATE OR REPLACE FUNCTION public.retained_projection_input_fps_v(p_ids uuid[], p_force_v2 boolean DEFAULT false)
 RETURNS TABLE(projection_id uuid, fp_version smallint, input_fp text, p_time timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  -- Each id is fingerprinted with the version its stored verdict carries (v1 rows stay comparable as v1); ids with no
  -- verdict, or p_force_v2 (grading), get v2. CASE evaluates only the needed formula.
  SELECT o.id, z.ver,
         CASE WHEN z.ver = 1 THEN
           md5(concat_ws('|',
             p.xmin::text, p.ctid::text,
             ROW(o.is_superseded, o.agent_cost_cents, o.agent_model)::text,
             ROW(v.id, v.is_public, v.deleted_at, v.listing_kind, v.listing_url, v.discovery_url, v.year, v.make, v.model)::text,
             s::text, r::text, sp::text,
             ROW(n1.id, n1.success, n1.http_status, n1.platform, n1.listing_url, n1.html_sha256, n1.metadata, n1.fetched_at, n1.created_at)::text,
             ROW(n2.id, n2.success, n2.http_status, n2.platform, n2.listing_url, n2.html_sha256, n2.metadata, n2.fetched_at, n2.created_at)::text))
         ELSE
           md5(concat_ws('|', 'v2',
             p.xmin::text,
             ROW(o.is_superseded, o.agent_cost_cents, o.agent_model)::text,
             ROW(v.id, v.is_public, v.deleted_at, v.listing_kind, v.listing_url, v.discovery_url, v.year, v.make, v.model)::text,
             s::text, r::text, sp::text,
             ROW(n1.id, n1.success, n1.http_status, n1.platform, n1.listing_url, n1.html_sha256,
                 n1.metadata->>'vehicle_id', n1.metadata->'vehicle_matched', n1.fetched_at, n1.created_at)::text,
             ROW(n2.id, n2.success, n2.http_status, n2.platform, n2.listing_url, n2.html_sha256,
                 n2.metadata->>'vehicle_id', n2.metadata->'vehicle_matched', n2.fetched_at, n2.created_at)::text))
         END,
         greatest(p.ingested_at, p.observed_at)
    FROM public.vehicle_observations o
    JOIN public.vehicle_observations p ON p.id = o.source_observation_id
    LEFT JOIN public.retained_projection_verdicts d ON d.projection_id = o.id
    CROSS JOIN LATERAL (SELECT CASE WHEN p_force_v2 OR d.projection_id IS NULL THEN 2::smallint ELSE d.fp_version END AS ver) z
    LEFT JOIN public.vehicles v ON v.id = p.vehicle_id
    LEFT JOIN public.observation_sources s ON s.id = p.source_id
    LEFT JOIN public.observation_properties r ON r.id = o.property_id
    LEFT JOIN public.schema_proposals sp ON sp.id = r.proposed_by_proposal_id
    LEFT JOIN public.listing_page_snapshots n1 ON n1.id = CASE
      WHEN p.extraction_metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      THEN (p.extraction_metadata->>'snapshot_id')::uuid END
    LEFT JOIN public.listing_page_snapshots n2 ON n2.id = CASE
      WHEN p.raw_source_ref ~ '^listing_page_snapshots:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      THEN substr(p.raw_source_ref, 24)::uuid END
   WHERE o.id = ANY (p_ids)
     AND o.extraction_method = 'retained_listing_property_projection_v1'
$function$;
COMMENT ON FUNCTION public.retained_projection_input_fps_v(uuid[], boolean) IS
  'GB-15 r3: versioned input fingerprint. v1 body is byte-identical to retained_projection_input_fps (kept unchanged).';
REVOKE ALL ON FUNCTION public.retained_projection_input_fps_v(uuid[], boolean) FROM PUBLIC, anon, authenticated;

-- r3_773_grade_ids forward patch of public.retained_projection_grade_ids(uuid[],text) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.retained_projection_grade_ids(uuid[],text)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.retained_projection_grade_ids(uuid[],text)'::regprocedure;
  IF md5(src) <> '4909eff97dffd7b569d94330e3d79115' THEN RAISE EXCEPTION 'r3_773_grade_ids: live body md5 % is not the expected 4909eff97dffd7b569d94330e3d79115', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$(projection_id, admitted, body_key, input_fp, graded_at)$gbq$, ''))) / length($gbq$(projection_id, admitted, body_key, input_fp, graded_at)$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_grade_ids: anchor found % times', n; END IF;
  d := replace(d, $gbq$(projection_id, admitted, body_key, input_fp, graded_at)$gbq$, $gbq$(projection_id, admitted, body_key, input_fp, graded_at, fp_version)$gbq$);
  n := (length(d) - length(replace(d, $gbq$p_key, f.input_fp, statement_timestamp()$gbq$, ''))) / length($gbq$p_key, f.input_fp, statement_timestamp()$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_grade_ids: anchor found % times', n; END IF;
  d := replace(d, $gbq$p_key, f.input_fp, statement_timestamp()$gbq$, $gbq$p_key, f.input_fp, statement_timestamp(), f.fp_version$gbq$);
  n := (length(d) - length(replace(d, $gbq$FROM public.retained_projection_input_fps(p_ids) f$gbq$, ''))) / length($gbq$FROM public.retained_projection_input_fps(p_ids) f$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_grade_ids: anchor found % times', n; END IF;
  d := replace(d, $gbq$FROM public.retained_projection_input_fps(p_ids) f$gbq$, $gbq$FROM public.retained_projection_input_fps_v(p_ids, true) f   -- GB-15 r3: grading writes the v2 fingerprint$gbq$);
  n := (length(d) - length(replace(d, $gbq$graded_at = EXCLUDED.graded_at;$gbq$, ''))) / length($gbq$graded_at = EXCLUDED.graded_at;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_grade_ids: anchor found % times', n; END IF;
  d := replace(d, $gbq$graded_at = EXCLUDED.graded_at;$gbq$, $gbq$graded_at = EXCLUDED.graded_at, fp_version = EXCLUDED.fp_version;$gbq$);
  EXECUTE d;
END $gb15$;
-- r3_773_verdicts_for forward patch of public.retained_projection_verdicts_for(uuid[]) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.retained_projection_verdicts_for(uuid[])'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.retained_projection_verdicts_for(uuid[])'::regprocedure;
  IF md5(src) <> 'e0022621625f69cc8c00a5fbe39d5491' THEN RAISE EXCEPTION 'r3_773_verdicts_for: live body md5 % is not the expected e0022621625f69cc8c00a5fbe39d5491', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$FROM public.retained_projection_input_fps(ARRAY($gbq$, ''))) / length($gbq$FROM public.retained_projection_input_fps(ARRAY($gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_verdicts_for: anchor found % times', n; END IF;
  d := replace(d, $gbq$FROM public.retained_projection_input_fps(ARRAY($gbq$, $gbq$FROM public.retained_projection_input_fps_v(ARRAY(   -- GB-15 r3: like-for-like fingerprint version$gbq$);
  EXECUTE d;
END $gb15$;
-- r3_773_tick forward patch of public.retained_projection_grade_tick() (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.retained_projection_grade_tick()'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.retained_projection_grade_tick()'::regprocedure;
  IF md5(src) <> '0aa4e1204f0c03d279c6da08e91c5cf5' THEN RAISE EXCEPTION 'r3_773_tick: live body md5 % is not the expected 0aa4e1204f0c03d279c6da08e91c5cf5', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$LEFT JOIN public.retained_projection_input_fps(batch) f ON f.projection_id = d.projection_id$gbq$, ''))) / length($gbq$LEFT JOIN public.retained_projection_input_fps(batch) f ON f.projection_id = d.projection_id$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_tick: anchor found % times', n; END IF;
  d := replace(d, $gbq$LEFT JOIN public.retained_projection_input_fps(batch) f ON f.projection_id = d.projection_id$gbq$, $gbq$LEFT JOIN public.retained_projection_input_fps_v(batch) f ON f.projection_id = d.projection_id   -- GB-15 r3: v1 verdicts compare as v1 (no mass regrade)$gbq$);
  n := (length(d) - length(replace(d, $gbq$ORDER BY d.projection_id LIMIT chunk * 10) x;$gbq$, ''))) / length($gbq$ORDER BY d.projection_id LIMIT chunk * 10) x;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_tick: anchor found % times', n; END IF;
  d := replace(d, $gbq$ORDER BY d.projection_id LIMIT chunk * 10) x;$gbq$, $gbq$ORDER BY d.projection_id LIMIT chunk * 4) x;   -- GB-15 r3: 200-row sweep batches (a cold 500-row fingerprint batch ran 1.2 s+ and hit the 10 s limit under IO stalls)$gbq$);
  EXECUTE d;
END $gb15$;
select p.oid::regprocedure::text, md5(prosrc) from pg_proc p where p.oid in ('public.retained_projection_grade_ids(uuid[],text)'::regprocedure,'public.retained_projection_verdicts_for(uuid[])'::regprocedure,'public.retained_projection_grade_tick()'::regprocedure);
