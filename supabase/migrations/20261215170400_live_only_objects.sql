-- Other live-only objects
--
-- vehicle_cohort_field_coverage (iOS data pane), assay_field_evidence_source_types + cron field-evidence-source-type-assay,
-- the live assay_model_fold and classified-asks-live-fold command, cron mecum-reverify-drain-b, and the partial index
-- idx_auction_events_canonical_listing_url. Not codified on purpose: scratch backup tables and the temporary tmp-mecum-price-promote job.
--
-- Codifies objects that were applied live (watchdog, 2026-12-08..15) and never committed. Nothing here changes behaviour:
-- every statement is CREATE ... IF NOT EXISTS, CREATE OR REPLACE with the live definition (pg_get_functiondef), or an
-- INSERT ... ON CONFLICT DO NOTHING, so it is a no-op on production and rebuilds the objects on a fresh database.
-- Rollback: supabase/rollbacks/20261215170400_live_only_objects_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';

CREATE OR REPLACE FUNCTION public.vehicle_cohort_field_coverage(p_make text, p_model text, p_year integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH cohort AS (
    SELECT v.*
    FROM public.vehicles v
    WHERE v.deleted_at IS NULL
      AND coalesce(v.is_public, true)
      AND lower(v.make) = lower(p_make)
      AND lower(v.model) = lower(p_model)
      AND (p_year IS NULL OR v.year = p_year)
  ),
  mix AS (
    SELECT coalesce(nullif(btrim(coalesce(c.canonical_platform, c.platform_source, c.source)), ''), 'unknown') AS source,
           count(*) AS n
    FROM cohort c
    GROUP BY 1
    ORDER BY 2 DESC
    LIMIT 8
  )
  SELECT jsonb_build_object(
    'source_mix',       (SELECT coalesce(jsonb_agg(jsonb_build_object('source', m.source, 'n', m.n) ORDER BY m.n DESC), '[]'::jsonb) FROM mix m),
    'population',       count(*),
    'vin_recorded',     count(*) FILTER (WHERE nullif(btrim(v.vin), '') IS NOT NULL),
    'vin_from_photo',   count(*) FILTER (WHERE v.vin_source_image_id IS NOT NULL),
    'year_sourced',     count(*) FILTER (WHERE nullif(btrim(v.year_source), '') IS NOT NULL),
    'year_conf_median', percentile_cont(0.5) WITHIN GROUP (ORDER BY v.year_confidence)
                          FILTER (WHERE v.year_confidence IS NOT NULL),
    'title_recorded',   count(*) FILTER (WHERE nullif(btrim(v.title_status), '') IS NOT NULL)
  )
  FROM cohort v;
$function$;

GRANT EXECUTE ON FUNCTION public.vehicle_cohort_field_coverage(text,text,integer) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.vehicle_cohort_field_coverage(text,text,integer) IS 'Per-cohort counts of VIN, year-source and title coverage, plus the source mix, from public.vehicles (iOS data pane).';

CREATE OR REPLACE FUNCTION public.assay_field_evidence_source_types()
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v text[];
begin
  select array_agg(raw_source_type) into v from field_evidence_unmapped_source_types();
  if v is not null then
    raise exception 'field_evidence.source_type without a field_evidence_source_type_map row: % (map each to observation_sources, method and artifact_kind; fix the extractor to write the canonical slug)', v;
  end if;
  return 'ok: every field_evidence.source_type is mapped';
end $function$;

COMMENT ON FUNCTION public.assay_field_evidence_source_types() IS 'Hourly health assay (cron field-evidence-source-type-assay). Fails when an extractor writes a new source_type that is not in field_evidence_source_type_map. Added by watchdog 2026-12-08 (field_evidence_source_type_assay_v1_20261208). Revert: select cron.unschedule(''field-evidence-source-type-assay''); drop function public.assay_field_evidence_source_types();';

CREATE OR REPLACE FUNCTION public.assay_model_fold()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare f record; v_yield boolean; v_data_dirty timestamptz; v_labor_dirty timestamptz; v_labor_n bigint;
begin
  select * into f from public.model_fold_freshness;
  if not f.enabled then return jsonb_build_object('enabled', false); end if;
  -- The newest tick skipped for auction closes under 2 minutes ago: the loop is yielding on purpose (auction_close_yield),
  -- so no ok tick and waiting signalled work are expected until the window is empty.
  select coalesce(t.status = 'skipped' and t.skip_reason like 'auction closes:%' and t.started_at > now() - interval '2 minutes', false)
    into v_yield
    from (select status, skip_reason, started_at from public.model_fold_ticks order by started_at desc limit 1) t;
  v_yield := coalesce(v_yield, false);
  if not v_yield and (f.last_ok_tick_at is null or f.last_ok_tick_at < now() - interval '15 minutes') then
    raise exception 'model_fold stale: last ok tick %', coalesce(f.last_ok_tick_at::text, 'never');
  end if;
  -- watchdog 2026-12-14: a labor_logic_key re-fold (logic change, enqueued at priority 4 by design) is a planned drain,
  -- not stuck data signals. Data signals keep the 3h age rule; a labor-only re-fold raises only when it is not draining.
  select min(w.first_dirty_at) filter (where not (coalesce(w.reasons,'{}') <@ '{labor_logic_key}'::text[] and cardinality(w.reasons) > 0)),
         min(w.first_dirty_at) filter (where coalesce(w.reasons,'{}') <@ '{labor_logic_key}'::text[] and cardinality(w.reasons) > 0),
         count(*) filter (where coalesce(w.reasons,'{}') <@ '{labor_logic_key}'::text[] and cardinality(w.reasons) > 0)
    into v_data_dirty, v_labor_dirty, v_labor_n
    from public.model_fold_work w where w.state in ('pending','leased') and w.priority < 5;
  if not v_yield and v_data_dirty < now() - interval '3 hours' then
    raise exception 'model_fold backlog: signalled work dirty since %', v_data_dirty;
  end if;
  if not v_yield and v_labor_dirty < now() - interval '3 hours' and f.folded_last_hour = 0 then
    raise exception 'model_fold labor re-fold not draining: % waiting since %, 0 folded last hour', v_labor_n, v_labor_dirty;
  end if;
  if f.dead > 50 then raise exception 'model_fold dead letters: %', f.dead; end if;
  if f.bad_ticks_1h >= 5 then raise exception 'model_fold bad ticks in last hour: %', f.bad_ticks_1h; end if;
  return jsonb_build_object('ok', true, 'pending', f.pending, 'dead', f.dead, 'folded_last_hour', f.folded_last_hour,
                            'signals_waiting', f.signals_waiting, 'last_ok_tick_at', f.last_ok_tick_at,
                            'labor_refold_waiting', v_labor_n, 'labor_refold_since', v_labor_dirty)
         || case when v_yield then jsonb_build_object('yielding_to_closes', true, 'oldest_signal_dirty_at', f.oldest_signal_dirty_at)
                 else '{}'::jsonb end;
end $function$;

CREATE INDEX IF NOT EXISTS idx_auction_events_canonical_listing_url ON public.auction_events USING btree (canonical_listing_url) WHERE (canonical_listing_url IS NOT NULL);

DO $cron$
DECLARE j bigint;
BEGIN
  IF to_regnamespace('cron') IS NULL THEN RAISE NOTICE 'pg_cron not installed; job field-evidence-source-type-assay not scheduled'; RETURN; END IF;
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'field-evidence-source-type-assay';
  IF j IS NULL THEN
    PERFORM cron.schedule('field-evidence-source-type-assay', '41 * * * *', $cmd$SET statement_timeout = '20s'; SELECT public.assay_field_evidence_source_types();$cmd$);
  ELSIF EXISTS (SELECT 1 FROM cron.job WHERE jobid = j AND (schedule IS DISTINCT FROM '41 * * * *' OR replace(command, E'\r', '') IS DISTINCT FROM $cmd$SET statement_timeout = '20s'; SELECT public.assay_field_evidence_source_types();$cmd$)) THEN
    PERFORM cron.alter_job(j, schedule := '41 * * * *', command := $cmd$SET statement_timeout = '20s'; SELECT public.assay_field_evidence_source_types();$cmd$);
  END IF;
END
$cron$;

DO $cron$
DECLARE j bigint;
BEGIN
  IF to_regnamespace('cron') IS NULL THEN RAISE NOTICE 'pg_cron not installed; job classified-asks-live-fold not scheduled'; RETURN; END IF;
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'classified-asks-live-fold';
  IF j IS NULL THEN
    PERFORM cron.schedule('classified-asks-live-fold', '7-59/10 * * * *', $cmd$SET client_min_messages = error;
BEGIN;
SET statement_timeout = '50s';
SET lock_timeout = '5s';
SELECT set_config('nuke.classified_refresh_due',
  (public.classified_asks_live_refold_stage(false) ? 'population_windows')::text, false);
COMMIT;
SELECT set_config('statement_timeout',
  greatest(1, floor(1000 * extract(epoch FROM
    statement_timestamp() + interval '50 seconds' - clock_timestamp()))::int)::text || 'ms', false);
DO $publish$
BEGIN
  IF current_setting('nuke.classified_refresh_due')::boolean THEN
    IF clock_timestamp() >= statement_timestamp() + interval '50 seconds' THEN
      RAISE EXCEPTION 'No classified population budget left' USING ERRCODE = '57014';
    END IF;
    -- The prior transaction released its lock. Refuse an intervening fold
    -- instead of publishing with this command's earlier transaction clock.
    IF NOT pg_try_advisory_xact_lock(hashtext('classified_asks_live_refold')) THEN
      RAISE EXCEPTION 'Classified fold busy before population';
    END IF;
    -- Read committed takes a fresh snapshot after acquiring the lock.
    IF NOT EXISTS (SELECT FROM public.platform_config
         WHERE config_key = 'classified_asks_live_fold_state' AND updated_at = statement_timestamp()) THEN
      RAISE EXCEPTION 'Classified fold superseded before population';
    END IF;
    PERFORM public.classified_ask_board_population_refresh();
  END IF;
END
$publish$;$cmd$);
  ELSIF EXISTS (SELECT 1 FROM cron.job WHERE jobid = j AND (schedule IS DISTINCT FROM '7-59/10 * * * *' OR replace(command, E'\r', '') IS DISTINCT FROM $cmd$SET client_min_messages = error;
BEGIN;
SET statement_timeout = '50s';
SET lock_timeout = '5s';
SELECT set_config('nuke.classified_refresh_due',
  (public.classified_asks_live_refold_stage(false) ? 'population_windows')::text, false);
COMMIT;
SELECT set_config('statement_timeout',
  greatest(1, floor(1000 * extract(epoch FROM
    statement_timestamp() + interval '50 seconds' - clock_timestamp()))::int)::text || 'ms', false);
DO $publish$
BEGIN
  IF current_setting('nuke.classified_refresh_due')::boolean THEN
    IF clock_timestamp() >= statement_timestamp() + interval '50 seconds' THEN
      RAISE EXCEPTION 'No classified population budget left' USING ERRCODE = '57014';
    END IF;
    -- The prior transaction released its lock. Refuse an intervening fold
    -- instead of publishing with this command's earlier transaction clock.
    IF NOT pg_try_advisory_xact_lock(hashtext('classified_asks_live_refold')) THEN
      RAISE EXCEPTION 'Classified fold busy before population';
    END IF;
    -- Read committed takes a fresh snapshot after acquiring the lock.
    IF NOT EXISTS (SELECT FROM public.platform_config
         WHERE config_key = 'classified_asks_live_fold_state' AND updated_at = statement_timestamp()) THEN
      RAISE EXCEPTION 'Classified fold superseded before population';
    END IF;
    PERFORM public.classified_ask_board_population_refresh();
  END IF;
END
$publish$;$cmd$)) THEN
    PERFORM cron.alter_job(j, schedule := '7-59/10 * * * *', command := $cmd$SET client_min_messages = error;
BEGIN;
SET statement_timeout = '50s';
SET lock_timeout = '5s';
SELECT set_config('nuke.classified_refresh_due',
  (public.classified_asks_live_refold_stage(false) ? 'population_windows')::text, false);
COMMIT;
SELECT set_config('statement_timeout',
  greatest(1, floor(1000 * extract(epoch FROM
    statement_timestamp() + interval '50 seconds' - clock_timestamp()))::int)::text || 'ms', false);
DO $publish$
BEGIN
  IF current_setting('nuke.classified_refresh_due')::boolean THEN
    IF clock_timestamp() >= statement_timestamp() + interval '50 seconds' THEN
      RAISE EXCEPTION 'No classified population budget left' USING ERRCODE = '57014';
    END IF;
    -- The prior transaction released its lock. Refuse an intervening fold
    -- instead of publishing with this command's earlier transaction clock.
    IF NOT pg_try_advisory_xact_lock(hashtext('classified_asks_live_refold')) THEN
      RAISE EXCEPTION 'Classified fold busy before population';
    END IF;
    -- Read committed takes a fresh snapshot after acquiring the lock.
    IF NOT EXISTS (SELECT FROM public.platform_config
         WHERE config_key = 'classified_asks_live_fold_state' AND updated_at = statement_timestamp()) THEN
      RAISE EXCEPTION 'Classified fold superseded before population';
    END IF;
    PERFORM public.classified_ask_board_population_refresh();
  END IF;
END
$publish$;$cmd$);
  END IF;
END
$cron$;

DO $cron$
DECLARE j bigint;
BEGIN
  IF to_regnamespace('cron') IS NULL THEN RAISE NOTICE 'pg_cron not installed; job mecum-reverify-drain-b not scheduled'; RETURN; END IF;
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'mecum-reverify-drain-b';
  IF j IS NULL THEN
    PERFORM cron.schedule('mecum-reverify-drain-b', '5-59/5 * * * *', $cmd$
  SELECT net.http_post(
    url := 'https://qkgaybvrernstplzjaam.supabase.co/functions/v1/extract-mecum',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || COALESCE(
        get_service_role_key_for_cron(),
        current_setting('app.settings.service_role_key', true),
        current_setting('app.service_role_key', true)
      )
    ),
    body := '{"action": "batch_from_targets", "limit": 40, "delay_ms": 2000}'::jsonb,
    timeout_milliseconds := 120000
  );
  $cmd$);
  ELSIF EXISTS (SELECT 1 FROM cron.job WHERE jobid = j AND (schedule IS DISTINCT FROM '5-59/5 * * * *' OR replace(command, E'\r', '') IS DISTINCT FROM $cmd$
  SELECT net.http_post(
    url := 'https://qkgaybvrernstplzjaam.supabase.co/functions/v1/extract-mecum',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || COALESCE(
        get_service_role_key_for_cron(),
        current_setting('app.settings.service_role_key', true),
        current_setting('app.service_role_key', true)
      )
    ),
    body := '{"action": "batch_from_targets", "limit": 40, "delay_ms": 2000}'::jsonb,
    timeout_milliseconds := 120000
  );
  $cmd$)) THEN
    PERFORM cron.alter_job(j, schedule := '5-59/5 * * * *', command := $cmd$
  SELECT net.http_post(
    url := 'https://qkgaybvrernstplzjaam.supabase.co/functions/v1/extract-mecum',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || COALESCE(
        get_service_role_key_for_cron(),
        current_setting('app.settings.service_role_key', true),
        current_setting('app.service_role_key', true)
      )
    ),
    body := '{"action": "batch_from_targets", "limit": 40, "delay_ms": 2000}'::jsonb,
    timeout_milliseconds := 120000
  );
  $cmd$);
  END IF;
END
$cron$;

COMMIT;
