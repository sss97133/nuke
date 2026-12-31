-- valuation_by_ymm: the default question about a large group is answered from a stored row; a job rebuilds it.
--
-- WHY. Measured on production 2026-12-20, read-only, one statement at a time: a group nobody read lately comes from disk.
-- 1967 Mustang 8.3 s cold (12,714 blocks read), 1.3 s cached; 1967 Corvette 8.0 s, 1.2 s; 1969 Camaro (6,074 cars) passed the
-- 10 s limit, then took 8.6 s. Signed-out visitors got a timeout on 1966 Mustang twice in a row (bot_findings babc75fc).
-- The blocks are the cars' own vehicle, event and observation rows, so no index removes most of them.
--
-- WHAT. Table valuation_by_ymm_snapshot, one row per registered year group with 800 cars or more (37 on 2026-12-20, by
-- make_model_terminal_snapshot.payload cohort_count). valuation_by_ymm returns the row only when the caller asked the default
-- question (no window, no evidence date, no price, no subject car, USD, retrospective), the row is under 48 hours old, and
-- every vehicle it cites is still public. Anything else is computed as before. The document carries its own event window,
-- evidence_as_of and computed_at, which the page prints, so a stored answer says when it was read.
--
-- Touches: creates public.valuation_by_ymm_snapshot and valuation_by_ymm_snapshot_refresh(integer,integer), patches
-- valuation_by_ymm by one inserted block, adds cron job valuation-by-ymm-snapshot. No vehicle, event or observation is written.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.valuation_by_ymm_snapshot (
  subject_id        uuid PRIMARY KEY REFERENCES public.make_model_profiles(subject_id) ON DELETE CASCADE,
  payload           jsonb,
  cited_vehicle_ids uuid[] NOT NULL DEFAULT '{}',
  computed_at       timestamptz,
  compute_ms        integer,
  attempted_at      timestamptz NOT NULL DEFAULT now(),
  last_error        text
);
COMMENT ON TABLE public.valuation_by_ymm_snapshot IS
  'The default valuation_by_ymm document of each large registered year group, rebuilt by valuation_by_ymm_snapshot_refresh (job valuation-by-ymm-snapshot). payload NULL = never built; cited_vehicle_ids = every vehicle the document names, re-checked as public on each read; last_error = why the last try failed. 20261220201500.';
ALTER TABLE public.valuation_by_ymm_snapshot ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.valuation_by_ymm_snapshot FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.valuation_by_ymm_snapshot TO service_role;

DO $patch$
DECLARE
  def text := pg_get_functiondef('public.valuation_by_ymm(integer,text,text,timestamptz,timestamptz,timestamptz,text,numeric,uuid,text)'::regprocedure);
  old_text text := $old$    AND lower(canonical_model)=lower(btrim(p_model));
  IF v_subject_count=1 THEN
$old$;
  new_text text := $new$    AND lower(canonical_model)=lower(btrim(p_model));
  -- valuation_snapshot_v1: the default question about a large group reads its stored document. The refresh never does.
  IF v_subject_count=1 AND p_event_before IS NULL AND p_event_from IS NULL AND p_evidence_as_of IS NULL
    AND p_price IS NULL AND p_subject_vehicle_id IS NULL AND p_currency='USD' AND p_knowledge_mode='retrospective'
    AND coalesce(current_setting('app.valuation_recompute', true), '') <> '1' THEN
    SELECT s.payload INTO v_result FROM public.valuation_by_ymm_snapshot s
    WHERE s.subject_id=v_subject AND s.payload IS NOT NULL AND s.computed_at > now() - interval '48 hours'
      -- one cited vehicle made private, deleted or ruled a part, and the document is computed again
      AND NOT EXISTS (SELECT 1 FROM unnest(s.cited_vehicle_ids) c(id) WHERE NOT EXISTS (
        SELECT 1 FROM public.vehicles v WHERE v.id=c.id AND v.is_public IS TRUE AND v.deleted_at IS NULL
          AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'));
    IF v_result IS NOT NULL THEN
      RETURN jsonb_set(v_result || jsonb_build_object('query',jsonb_build_object('year',p_year,'make',p_make,'model',p_model)),
        '{receipt,cohort,label}', to_jsonb(concat_ws(' ',p_year,p_make,p_model)));
    END IF;
  END IF;
  IF v_subject_count=1 THEN
$new$;
  n int;
BEGIN
  IF position('valuation_snapshot_v1' in def) > 0 THEN
    RETURN;
  END IF;
  n := (length(def) - length(replace(def, old_text, ''))) / length(old_text);
  IF n <> 1 THEN
    RAISE EXCEPTION 'valuation_by_ymm anchor drifted: the registered group lookup (found % times)', n;
  END IF;
  EXECUTE replace(def, old_text, new_text);
END
$patch$;

CREATE OR REPLACE FUNCTION public.valuation_by_ymm_snapshot_refresh(p_max integer DEFAULT 2, p_budget_s integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  r record; v jsonb; t0 timestamptz := clock_timestamp(); t1 timestamptz;
  n_ok int := 0; n_fail int := 0; v_err text;
BEGIN
  -- built as a visitor, and never answered from the stored row
  PERFORM set_config('request.jwt.claim.role', 'anon', true);
  PERFORM set_config('app.valuation_recompute', '1', true);
  FOR r IN
    SELECT p.subject_id, p.canonical_make, p.canonical_model, p.year
      FROM public.make_model_profiles p
      JOIN public.make_model_terminal_snapshot t ON t.subject_id = p.subject_id
      LEFT JOIN public.valuation_by_ymm_snapshot s ON s.subject_id = p.subject_id
     WHERE p.grain = 'year'
       AND CASE WHEN jsonb_typeof(t.payload #> '{cohort_count,value}') = 'number'
             THEN (t.payload #>> '{cohort_count,value}')::numeric >= 800 ELSE false END
       AND (s.subject_id IS NULL
         OR (s.last_error IS NULL AND s.attempted_at < now() - interval '20 hours')
         OR (s.last_error IS NOT NULL AND s.attempted_at < now() - interval '6 hours'))
     ORDER BY s.attempted_at NULLS FIRST, p.subject_id
     LIMIT greatest(coalesce(p_max, 0), 0)
  LOOP
    EXIT WHEN clock_timestamp() - t0 > make_interval(secs => greatest(coalesce(p_budget_s, 0), 0));
    t1 := clock_timestamp();
    v_err := NULL;
    BEGIN
      v := public.valuation_by_ymm(r.year, r.canonical_make, r.canonical_model);
      IF v ? 'error' THEN
        v_err := left(v ->> 'error', 300);
      ELSIF v #>> '{receipt,cohort,key}' IS DISTINCT FROM r.subject_id::text THEN
        v_err := 'its own make, model and year resolve to ' || coalesce(v #>> '{receipt,cohort,key}', 'no group');
      END IF;
    EXCEPTION
      WHEN query_canceled THEN v_err := 'cancelled after ' || round(extract(epoch FROM clock_timestamp() - t1)) || ' s';
      WHEN OTHERS THEN v_err := left(SQLERRM, 300);
    END;
    IF v_err IS NULL THEN
      INSERT INTO public.valuation_by_ymm_snapshot AS s (subject_id, payload, cited_vehicle_ids, computed_at, compute_ms, attempted_at, last_error)
      VALUES (r.subject_id, v,
        ARRAY(SELECT DISTINCT (x #>> '{}')::uuid
              FROM (SELECT jsonb_path_query(v, 'strict $.**.vehicle_id') AS x
                    UNION ALL SELECT jsonb_path_query(v, 'strict $.**.vehicleId')) ids
              WHERE jsonb_typeof(x) = 'string'),
        now(), (extract(epoch FROM clock_timestamp() - t1) * 1000)::int, now(), NULL)
      ON CONFLICT (subject_id) DO UPDATE
        SET payload = EXCLUDED.payload, cited_vehicle_ids = EXCLUDED.cited_vehicle_ids, computed_at = EXCLUDED.computed_at,
            compute_ms = EXCLUDED.compute_ms, attempted_at = EXCLUDED.attempted_at, last_error = NULL;
      n_ok := n_ok + 1;
    ELSE
      INSERT INTO public.valuation_by_ymm_snapshot AS s (subject_id, attempted_at, last_error)
      VALUES (r.subject_id, now(), v_err)
      ON CONFLICT (subject_id) DO UPDATE SET attempted_at = EXCLUDED.attempted_at, last_error = EXCLUDED.last_error;
      n_fail := n_fail + 1;
      -- a cancel has spent this statement's timer: stop here, the rows above are kept
      EXIT WHEN v_err LIKE 'cancelled%';
    END IF;
  END LOOP;
  RETURN jsonb_build_object('built', n_ok, 'failed', n_fail,
                            'seconds', round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
END
$fn$;
COMMENT ON FUNCTION public.valuation_by_ymm_snapshot_refresh(integer, integer) IS
  'Rebuilds the stored default valuation of up to p_max year groups of 800 cars or more whose row is missing or over 20 hours old, oldest first, inside p_budget_s seconds. Job valuation-by-ymm-snapshot. 20261220201500.';
REVOKE ALL ON FUNCTION public.valuation_by_ymm_snapshot_refresh(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.valuation_by_ymm_snapshot_refresh(integer, integer) TO service_role;

SELECT public.job_registry_register('valuation-by-ymm-snapshot', 'visitor-walks',
  'Keeps the default valuation of each large year group stored, so a first visit does not read 12,000 blocks from disk.',
  45000, 4, 0.2, interval '1 day', 0.01,
  '37 groups once per 20 h at 8-11 s cold each (measured 2026-12-20) is about 450 s a day, 0.5% of a day', 'visitor-walks thread', false, 3,
  'supabase/migrations/20261220201500_valuation_by_ymm_snapshot.sql');

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'valuation-by-ymm-snapshot';
  PERFORM cron.schedule('valuation-by-ymm-snapshot', '12,42 * * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '40s'; SET lock_timeout = '5s'; SELECT public.valuation_by_ymm_snapshot_refresh(2, 20);$cmd$);
END
$job$;

COMMIT;
