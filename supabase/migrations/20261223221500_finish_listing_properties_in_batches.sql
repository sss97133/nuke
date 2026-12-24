-- project-retained-listing-properties completed each item with its own API request. This adds one call that completes
-- up to 50 items, each through the unchanged finish_retained_listing_property, so the drain can take a second
-- 120-item claim per run without sending more requests. New function; no table changes. The job's budget limits
-- stay; its basis now states the larger intake.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '6s';

CREATE OR REPLACE FUNCTION public.finish_retained_listing_properties(p_worker text, p_items jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
SET lock_timeout TO '500ms'
AS $function$
DECLARE item jsonb; answers jsonb := '[]'::jsonb; finished boolean;
BEGIN
  IF p_worker IS NULL OR p_items IS NULL OR jsonb_typeof(p_items) <> 'array' THEN
    RAISE EXCEPTION 'Expected a worker and an array of completions' USING ERRCODE = '22023';
  END IF;
  IF jsonb_array_length(p_items) NOT BETWEEN 1 AND 50 THEN
    RAISE EXCEPTION 'Expected 1 to 50 completions' USING ERRCODE = '22023';
  END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(p_items) WITH ORDINALITY e(value, n) ORDER BY n LOOP
    -- One failing item (a lock timeout, a malformed key) answers null and leaves the others completed.
    BEGIN
      finished := public.finish_retained_listing_property((item->>'source')::uuid, (item->>'property')::uuid,
        p_worker, item->>'status', (item->>'result')::uuid);
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'finish_retained_listing_properties: % %', SQLSTATE, SQLERRM;
      finished := NULL;
    END;
    answers := answers || jsonb_build_array(finished);
  END LOOP;
  RETURN answers;
END
$function$;
COMMENT ON FUNCTION public.finish_retained_listing_properties(text, jsonb) IS
  'Completes up to 50 leased retained_listing_property_work items [{source, property, status, result}] through finish_retained_listing_property. Answers in order: true = persisted, false = lease or custody refused, null = that item errored. Called by the ingest-observation listing drain.';
REVOKE ALL ON FUNCTION public.finish_retained_listing_properties(text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finish_retained_listing_properties(text, jsonb) TO service_role;

DO $budget$
DECLARE
  target constant text := 'project-retained-listing-properties';
  g public.job_registry%ROWTYPE;
BEGIN
  SELECT * INTO STRICT g FROM public.job_registry WHERE jobname = target FOR UPDATE;
  IF NOT EXISTS (SELECT FROM cron.job WHERE jobname = target AND md5(command) = 'b7ee67fe2ea933dcd1e63485018d027e') THEN
    RAISE EXCEPTION 'Retained listing drain command changed. Recheck its budget before raising intake.';
  END IF;
  -- The governor times only the cron statement that queues the request, so the limits do not move with intake.
  PERFORM public.job_registry_set_budget(target, g.max_runtime_ms, g.max_runs_per_hour, g.max_failure_rate,
    g.failure_window, g.max_daily_db_share,
    '2026-12-23: up to 2 claims of 120 per run (was 1), same schedule, still 2 admissions at a time. Measured 09:29Z to 14:00Z: about 57 ms of Postgres time per item in the API (insert 32 ms, finish 24 ms), so at most 240 items = 14 s per run, outside this cron share. Prior basis: '
      || g.budget_basis,
    'migration 20261223221500');
END
$budget$;
COMMIT;
