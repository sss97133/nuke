-- Record 58 live definitions, so a later change starts from what production runs: the ones the iPhone app's reads run,
-- and the rest of a batch of 18 readers that was moved to plpgsql in one transaction (get_user_garage, the 19th, is not here).
--
-- By 2026-12-24 these functions had been edited on production and no migration carried it. A CREATE built from the older
-- text in this directory would undo that silently. Each definition below is production's, exactly as
-- pg_get_functiondef gives it, with one exception named next. Most only move a LANGUAGE sql body into plpgsql with
-- plan_cache_mode = force_generic_plan. vehicle_price_facts also reads the untrusted sale prices once for all its cars,
-- through vehicle_sale_price_untrusted_read_batch, which no migration had created.
--
-- The exception: vehicle_axle_type_evidence gets back the definer_readers_scan_rules_v1 comment that the live edit
-- dropped (20261125234700 put it there). Only comment lines are added, so it returns the same rows, but its md5 changes
-- from ffeda59f44187f0842d3f0beeb635ace to 39c2374ed60ab32a484b26b02f78c831.
--
-- On production this rewrites that one function and nothing else: a function whose md5 is already the recorded one is
-- skipped. One that still has the last migrated definition is brought to the recorded one. Anything else stops the file.
-- Contract: supabase/sql/test_record_live_app_readers.sql. Undo: supabase/sql/revert_20261224235630_record_live_app_readers.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
-- pg_get_functiondef qualifies a type name only when the search path does not reach it; the md5s depend on this path.
SET LOCAL search_path = "$user", public, extensions;

CREATE OR REPLACE FUNCTION pg_temp.swap_definition(p_fn text, p_from text, p_to text, p_definition text) RETURNS void
LANGUAGE plpgsql AS $swap$
DECLARE
  v_oid oid := to_regprocedure(p_fn);
  v_now text := md5(pg_get_functiondef(v_oid));
BEGIN
  IF v_now = p_to THEN RETURN; END IF;  -- already there: write nothing
  IF v_now IS DISTINCT FROM p_from AND NOT coalesce(v_now = ANY (string_to_array(p_from, ' ')), false) THEN
    RAISE EXCEPTION '% changed since this file was written (md5 %)', p_fn, coalesce(v_now, 'missing');
  END IF;
  EXECUTE p_definition;
  IF md5(pg_get_functiondef(to_regprocedure(p_fn))) IS DISTINCT FROM p_to THEN
    RAISE EXCEPTION '% did not become the reviewed definition', p_fn;
  END IF;
END $swap$;

DO $new$ BEGIN
  PERFORM set_config('app.batch_reader_is_new', (to_regprocedure('public.vehicle_sale_price_untrusted_read_batch(uuid[])') IS NULL)::text, true);
END $new$;
SELECT pg_temp.swap_definition('public.vehicle_sale_price_untrusted_read_batch(uuid[])', NULL, 'd338fbb73146d23f7be9c7f91d69d55e', $live$
CREATE OR REPLACE FUNCTION public.vehicle_sale_price_untrusted_read_batch(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  viewer uuid := auth.uid();
  is_service boolean := (auth.role() = 'service_role');
  v_cached_untrusted uuid[];
  v_need_live uuid[];
BEGIN
  IF p_vehicle_ids IS NULL OR cardinality(p_vehicle_ids) = 0 THEN
    RETURN;
  END IF;

  SELECT
    array_agg(v.id) FILTER (WHERE t.vehicle_id IS NOT NULL AND d.vehicle_id IS NULL AND t.untrusted IS TRUE),
    array_agg(v.id) FILTER (WHERE t.vehicle_id IS NULL OR d.vehicle_id IS NOT NULL)
  INTO v_cached_untrusted, v_need_live
  FROM public.vehicles v
  LEFT JOIN public.vehicle_sale_price_trust t
    ON t.vehicle_id = v.id AND t.sale_price = v.sale_price::numeric
  LEFT JOIN public.vehicle_sale_price_trust_dirty d
    ON d.vehicle_id = v.id
  WHERE v.id = ANY(p_vehicle_ids)
    AND v.deleted_at IS NULL
    AND v.sale_price IS NOT NULL
    AND (v.is_public IS TRUE OR is_service
      OR (v.is_public IS FALSE AND viewer IS NOT NULL
        AND (viewer = v.user_id OR viewer = v.owner_id OR viewer = v.uploaded_by
          OR public.vehicle_user_has_access(v.id, viewer))));

  IF v_cached_untrusted IS NOT NULL AND cardinality(v_cached_untrusted) > 0 THEN
    RETURN QUERY SELECT unnest(v_cached_untrusted);
  END IF;

  IF v_need_live IS NULL OR cardinality(v_need_live) = 0 THEN
    RETURN;
  END IF;

  RETURN QUERY
  WITH v AS MATERIALIZED (
    SELECT v.id, v.sale_price, v.sale_date, v.merged_into_vehicle_id
    FROM public.vehicles v
    WHERE v.id = ANY(v_need_live)
      AND v.deleted_at IS NULL
      AND v.sale_price IS NOT NULL
  ),
  agg AS (
    SELECT
      v.id,
      v.sale_price,
      v.merged_into_vehicle_id,
      (coalesce(bool_or(e.final_price = v.sale_price AND e.is_low_trust), false)
       AND NOT coalesce(bool_or(e.final_price = v.sale_price AND NOT e.is_low_trust AND e.sale_truth_role IS DISTINCT FROM 'duplicate'), false))
      OR
      (coalesce(bool_or(e.final_price = v.sale_price AND e.sale_outcome IN ('bid_to','no_sale','withdrawn')), false)
       AND NOT coalesce(bool_or(e.final_price = v.sale_price AND e.sale_outcome = 'sold'), false))
      OR
      (coalesce(bool_or(e.final_price = v.sale_price AND (e.price_verification IN ('unverified','contradicted') OR 'vehicle_id' = ANY(coalesce(e.source_suspect, '{}')))), false)
       AND NOT coalesce(bool_or(e.final_price = v.sale_price AND (e.price_verification IS NULL OR e.price_verification = 'verified') AND e.sale_truth_role IS DISTINCT FROM 'duplicate' AND NOT ('vehicle_id' = ANY(coalesce(e.source_suspect, '{}')))), false))
      OR
      (coalesce(bool_or(e.price_verification = 'verified' AND e.final_price <> v.sale_price AND NOT ('vehicle_id' = ANY(coalesce(e.source_suspect, '{}')))), false)
       AND NOT coalesce(bool_or(e.price_verification = 'verified' AND e.final_price = v.sale_price AND NOT ('vehicle_id' = ANY(coalesce(e.source_suspect, '{}')))), false))
      AS ev_untrusted,
      count(e.id) FILTER (WHERE e.sale_truth_role IS DISTINCT FROM 'duplicate') AS non_dup_cnt,
      count(e.id) FILTER (WHERE e.final_price = v.sale_price) AS same_price_cnt,
      coalesce(bool_or(
        e.id IS NOT NULL
        AND e.final_price = v.sale_price
        AND e.sale_truth_role = 'duplicate'
        AND v.sale_date <> (e.sold_at AT TIME ZONE 'UTC')::date
        AND EXISTS (
          SELECT 1 FROM public.record_quarantine q
          WHERE q.tbl = 'vehicle_events' AND q.released_at IS NULL AND q.row_id = e.id
        )
      ), false) AS has_dup_quarantined
    FROM v
    LEFT JOIN LATERAL (
      SELECT
        e.id, e.final_price, e.sale_truth_role, e.sale_outcome,
        e.price_verification, e.source_suspect, e.sold_at,
        CASE WHEN e.final_price = v.sale_price THEN
          EXISTS (
            SELECT 1 FROM public.vehicle_event_trust t
            WHERE t.event_id = e.id AND t.retired_at IS NULL AND t.trust = 'low'
          )
        ELSE false END AS is_low_trust
      FROM public.vehicle_events e
      WHERE e.vehicle_id = v.id
    ) e ON true
    GROUP BY v.id, v.sale_price, v.merged_into_vehicle_id
  )
  SELECT a.id
  FROM agg a
  WHERE coalesce(a.ev_untrusted, false)
     OR EXISTS (
       SELECT 1 FROM public.vehicle_sale_price_untrusted_marks mk
       WHERE mk.vehicle_id = a.id AND mk.sale_price = a.sale_price AND mk.retired_at IS NULL
     )
     OR (
       a.merged_into_vehicle_id IS NULL
       AND a.sale_price > 0
       AND a.non_dup_cnt = 0
       AND a.same_price_cnt = 1
       AND a.has_dup_quarantined
       AND NOT EXISTS (
         SELECT 1 FROM public.vehicle_observations o
         WHERE o.vehicle_id = a.id AND o.kind = 'sale_result'
           AND o.is_superseded IS NOT TRUE AND o.superseded_by IS NULL AND o.superseded_at IS NULL
           AND o.extraction_method IS DISTINCT FROM 'backfill-sale-results'
       )
     );
END;
$function$
$live$);
DO $grants$ BEGIN
  IF current_setting('app.batch_reader_is_new')::boolean THEN
    REVOKE ALL ON FUNCTION public.vehicle_sale_price_untrusted_read_batch(uuid[]) FROM PUBLIC;
    GRANT EXECUTE ON FUNCTION public.vehicle_sale_price_untrusted_read_batch(uuid[]) TO anon, authenticated, service_role;
  END IF;
END $grants$;

SELECT pg_temp.swap_definition('public.accounting_activity_runs(uuid,integer)', 'e01e7b2f9aa6232dbaa9895f2608ebf1', '6e7faf1a60ed5b62f9b2cf78f0952ffa', $live$
CREATE OR REPLACE FUNCTION public.accounting_activity_runs(p_owner_id uuid, p_limit integer DEFAULT 12)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET enable_nestloop TO 'off'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH runs AS MATERIALIZED (
    SELECT d.id AS document_id, (r.value->>'run_id')::uuid AS run_id, (r.value->>'supersedes_run_id')::uuid AS prior_run_id,
      (r.value->>'actor_user_id')::uuid AS actor_user_id, r.value->>'key' AS run_key
    FROM public.financial_documents d
    CROSS JOIN LATERAL jsonb_array_elements(coalesce(d.attributes->'runs', '[]')) r
    WHERE d.owner_id = p_owner_id AND d.attributes->>'intake_mode' = 'financial_evidence_v1'
  ), cells AS MATERIALIZED (
    SELECT x.document_id, x.extraction_run_id, min(x.created_at) AS recorded_at, min(x.extractor) AS method
    FROM public.financial_document_extractions x
    WHERE x.owner_id = p_owner_id GROUP BY 1, 2
  ), recent AS MATERIALIZED (
    SELECT r.*, c.recorded_at, c.method,
      coalesce(substring(r.run_key from '^(.*?[-_:.]20[0-9]{6})(?:[-_:.]|$)'),
        regexp_replace(regexp_replace(coalesce(r.run_key, ''), '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}', '', 'gi'),
          '([-_:.]+(v?[0-9a-f]+)?)+$', '', 'i')) AS family
    FROM runs r JOIN cells c ON c.document_id = r.document_id AND c.extraction_run_id = r.run_id
    ORDER BY c.recorded_at DESC LIMIT 300
  ), marked AS (
    SELECT *, CASE WHEN lag(recorded_at) OVER w IS NULL OR lag(recorded_at) OVER w < recorded_at - interval '30 minutes'
                   THEN 1 ELSE 0 END AS starts
    FROM recent WINDOW w AS (PARTITION BY actor_user_id, family, method ORDER BY recorded_at)
  ), sessions AS (
    SELECT *, sum(starts) OVER (PARTITION BY actor_user_id, family, method ORDER BY recorded_at) AS seq FROM marked
  ), passes AS (
    SELECT actor_user_id, family, method, seq, min(recorded_at) AS started_at, max(recorded_at) AS ended_at,
      count(*) AS revisions, count(DISTINCT document_id) AS documents, array_agg(run_id) AS run_ids,
      (array_agg(document_id ORDER BY recorded_at DESC))[1] AS latest_document_id,
      bool_or(prior_run_id IS NULL) AS has_first_reading,
      min(recorded_at) <= (SELECT min(recorded_at) FROM recent) AS partial
    FROM sessions GROUP BY 1, 2, 3, 4
    ORDER BY max(recorded_at) DESC LIMIT least(greatest(coalesce(p_limit, 12), 1), 50)
  ), picked AS MATERIALIZED (
    SELECT s.document_id, s.run_id, s.prior_run_id, s.actor_user_id, s.family, s.method, s.seq
    FROM sessions s JOIN passes p USING (actor_user_id, family, method, seq)
  ), wanted AS MATERIALIZED (
    SELECT document_id, run_id::text AS run_id FROM picked
    UNION SELECT document_id, prior_run_id::text FROM picked WHERE prior_run_id IS NOT NULL
  ), versions AS MATERIALIZED (
    SELECT l.document_id, l.attributes->>'extraction_run_id' AS run_id, l.attributes->'accounting_record' AS record,
      md5((l.attributes->'accounting_record')::text) AS fingerprint
    FROM (SELECT DISTINCT document_id FROM wanted) wd
    JOIN public.financial_document_lines l ON l.document_id = wd.document_id
    WHERE l.owner_id = p_owner_id AND l.attributes ? 'accounting_record'
      AND (l.document_id, l.attributes->>'extraction_run_id') IN (SELECT w.document_id, w.run_id FROM wanted w)
  ), changed AS (
    -- A record changed when its new version is not among the prior run's versions (by value).
    SELECT k.actor_user_id, k.family, k.method, k.seq, n.record
    FROM picked k
    JOIN versions n ON n.document_id = k.document_id AND n.run_id = k.run_id::text
    LEFT JOIN versions o ON o.document_id = k.document_id AND o.run_id = k.prior_run_id::text AND o.fingerprint = n.fingerprint
    WHERE o.document_id IS NULL
  ), by_year AS (
    SELECT actor_user_id, family, method, seq, jsonb_object_agg(year, jsonb_build_object('records', n, 'amount', amount)) AS years,
      sum(n) AS records_changed
    FROM (SELECT actor_user_id, family, method, seq, coalesce(record->>'year', 'unknown') AS year, count(*) AS n,
            sum(abs(CASE WHEN record->>'amount' ~ '^-?[0-9]{1,15}(\.[0-9]{1,6})?$' THEN (record->>'amount')::numeric END))
              FILTER (WHERE record->>'record_kind' = 'retained_ledger_decision') AS amount
          FROM changed GROUP BY 1, 2, 3, 4, 5) y
    GROUP BY 1, 2, 3, 4
  ), questions AS (
    SELECT k.actor_user_id, k.family, k.method, k.seq, count(q.id) AS opened
    FROM picked k JOIN public.financial_review_queue q
      ON q.owner_id = p_owner_id AND q.document_id = k.document_id AND q.confidence_factors->>'extraction_run_id' = k.run_id::text
    GROUP BY 1, 2, 3, 4
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_user_id', p.actor_user_id, 'run_family', nullif(p.family, ''), 'method', p.method,
      'started_at', p.started_at, 'ended_at', p.ended_at, 'revisions', p.revisions, 'documents', p.documents,
      'records_changed', coalesce(b.records_changed, 0), 'years', coalesce(b.years, '{}'),
      'questions_opened', coalesce(q.opened, 0), 'first_reading', p.has_first_reading,
      'latest_document_id', p.latest_document_id, 'partial', p.partial) ORDER BY p.ended_at DESC), '[]')
  FROM passes p
  LEFT JOIN by_year b USING (actor_user_id, family, method, seq)
  LEFT JOIN questions q USING (actor_user_id, family, method, seq)
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.cohort_scope_rule(uuid)', 'f20420b5c96048021f05f1165455f7d4', '42642f68ae36e62a0a728ff00d746f9f', $live$
CREATE OR REPLACE FUNCTION public.cohort_scope_rule(p_subject_id uuid)
 RETURNS TABLE(canonical_make text, grain text, year integer, year_start integer, year_end integer, pattern text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN QUERY

  -- The one membership rule, as data: make, years and the word-boundary model regex built from the canonical model and
  -- its aliases, refusing model text that opens with another car's name (canonical_model_foreign_names).
  -- NULL pattern = no usable model words (cohort_members() then returns nothing).
  WITH p AS (
    SELECT mp.canonical_make, mp.grain, mp.year, mp.year_start, mp.year_end, mp.canonical_model, mp.canonical_model_id
      FROM public.make_model_profiles mp
     WHERE mp.subject_id = p_subject_id
  ), alts AS (
    SELECT string_agg(regexp_replace(lower(s.t), '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g'), '|') AS a
      FROM (
        SELECT lower(p.canonical_model) AS t FROM p
        UNION
        SELECT lower(al) FROM p JOIN public.canonical_models cm ON cm.id = p.canonical_model_id, unnest(cm.aliases) al
      ) s
     WHERE s.t IS NOT NULL AND length(trim(s.t)) > 0
  ), refused AS (
    SELECT string_agg(regexp_replace(f.foreign_name, '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g'), '|' ORDER BY f.foreign_name) AS f
      FROM p JOIN public.canonical_model_foreign_names f
        ON f.make = lower(btrim(p.canonical_make)) AND f.canonical_model = lower(btrim(p.canonical_model))
  )
  SELECT p.canonical_make, p.grain, p.year, p.year_start, p.year_end,
         CASE WHEN alts.a IS NOT NULL AND alts.a <> '' THEN
           CASE WHEN refused.f IS NOT NULL THEN '^(?!\s*(' || refused.f || ')\y).*' ELSE '' END || '\y(' || alts.a || ')\y' END
    FROM p CROSS JOIN alts CROSS JOIN refused;
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.establishment_basis(text[],text,integer,integer)', 'fabccdc9b2d6cc2c3788c415833c20b4', '3ee47cf8a134da8274ee9e84193db91b', $live$
CREATE OR REPLACE FUNCTION public.establishment_basis(p_classes text[], p_vin_basis text, p_sources integer, p_families integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
    SELECT jsonb_strip_nulls(jsonb_build_object('code', x.code, 'label', coalesce(vl.label, x.code), 'vin', x.vin,
             'sources', p_sources, 'source_families', p_families,
             'rule', 'establishment_rules/' || e.rule_key || '/' || e.rule_version))
      FROM public.establishment_rules e
     CROSS JOIN LATERAL (
       SELECT CASE WHEN 'derived' = ANY (p_classes) THEN 'derived'
                   WHEN 'receipt' = ANY (p_classes) THEN 'receipt'
                   WHEN 'decode' = ANY (p_classes) THEN 'vin_decode.' || coalesce(p_vin_basis, 'no_vin')
                   WHEN EXISTS (SELECT 1 FROM unnest(p_classes) c WHERE c LIKE 'reading%') AND 'claim' = ANY (p_classes) THEN 'independent.mixed'
                   WHEN EXISTS (SELECT 1 FROM unnest(p_classes) c WHERE c LIKE 'reading%') THEN 'independent.readings'
                   ELSE 'independent.claims' END AS code,
              CASE WHEN NOT (p_classes && '{receipt,derived}') AND 'decode' = ANY (p_classes) THEN coalesce(p_vin_basis, 'no_vin') END AS vin) x
      LEFT JOIN public.vocabulary_labels vl ON vl.domain = 'establishment_basis' AND vl.code = x.code
     WHERE e.rule_key = 'default'
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.get_capture_ledger(text,date,date,integer)', '2f1df974f75d5c3383291e3d557915ad', '16818d0f79f35a9da62a0b6801abb91f', $live$
CREATE OR REPLACE FUNCTION public.get_capture_ledger(p_tz text DEFAULT 'America/Los_Angeles'::text, p_from date DEFAULT (CURRENT_DATE - 365), p_to date DEFAULT NULL::date, p_limit integer DEFAULT 180)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH uid AS (SELECT auth.uid() AS id),
  fr AS MATERIALIZED (SELECT f.* FROM uid, LATERAL public.capture_ledger_states(uid.id, p_tz, p_from, p_to) f WHERE uid.id IS NOT NULL),
  sk AS MATERIALIZED (
    SELECT (COALESCE(k.taken_at, k.decided_at) AT TIME ZONE p_tz)::date AS day, k.reason
    FROM public.capture_skips k, uid
    WHERE k.user_id = uid.id AND uid.id IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_images vi WHERE vi.user_id = k.user_id AND (vi.exif_data->>'uuid') = k.asset_id)
      AND COALESCE(k.taken_at, k.decided_at) >= COALESCE(p_from::timestamp AT TIME ZONE p_tz, '-infinity'::timestamptz)
      AND COALESCE(k.taken_at, k.decided_at) < COALESCE((p_to + 1)::timestamp AT TIME ZONE p_tz, 'infinity'::timestamptz)
  ),
  day_frames AS (
    SELECT day, count(*) AS taken,
           count(*) FILTER (WHERE state = 'on_vehicle') AS on_vehicle, count(*) FILTER (WHERE state = 'unverified') AS unverified,
           count(*) FILTER (WHERE state = 'waiting') AS waiting, count(*) FILTER (WHERE state = 'held') AS held,
           count(*) FILTER (WHERE state = 'pulled') AS pulled, count(*) FILTER (WHERE state = 'private') AS private,
           count(*) FILTER (WHERE state = 'unsorted') AS unsorted, count(*) FILTER (WHERE state = 'failed') AS failed,
           count(*) FILTER (WHERE state = 'duplicate') AS duplicate,
           count(*) FILTER (WHERE state = 'no_file') AS no_file, count(*) FILTER (WHERE state = 'non_vehicle') AS non_vehicle,
           count(*) FILTER (WHERE state = 'junk') AS junk
    FROM fr GROUP BY day
  ),
  day_skips AS (
    SELECT day, sum(n)::bigint AS skipped, jsonb_object_agg(reason, n) AS skip_reasons
    FROM (SELECT day, reason, count(*) AS n FROM sk GROUP BY 1, 2) x GROUP BY day
  ),
  day_vehicles AS (
    SELECT x.day, jsonb_agg(jsonb_build_object('vehicle_id', v.id, 'name', trim(concat_ws(' ', v.year::text, v.make, v.model)), 'n', x.n)
                            ORDER BY x.n DESC, v.year, v.make) AS vehicles
    FROM (SELECT day, vehicle_id, count(*) AS n FROM fr WHERE state IN ('on_vehicle', 'unverified') GROUP BY 1, 2) x
    JOIN public.vehicles v ON v.id = x.vehicle_id
    GROUP BY x.day
  ),
  day_held AS (
    SELECT day, jsonb_object_agg(reason, n) AS held_reasons
    FROM (SELECT day, reason, count(*) AS n FROM fr WHERE state = 'held' GROUP BY 1, 2) y GROUP BY day
  ),
  days AS (SELECT day FROM day_frames UNION SELECT day FROM day_skips),
  per_day AS (
    SELECT d.day, COALESCE(f.taken, 0) AS taken, COALESCE(f.on_vehicle, 0) AS on_vehicle, COALESCE(f.unverified, 0) AS unverified,
           COALESCE(f.waiting, 0) AS waiting, COALESCE(f.held, 0) AS held, COALESCE(f.pulled, 0) AS pulled, COALESCE(f.private, 0) AS private,
           COALESCE(f.unsorted, 0) AS unsorted, COALESCE(f.failed, 0) AS failed, COALESCE(f.duplicate, 0) AS duplicate, COALESCE(s.skipped, 0) AS skipped,
           COALESCE(f.no_file, 0) AS no_file, COALESCE(f.non_vehicle, 0) AS non_vehicle, COALESCE(f.junk, 0) AS junk,
           COALESCE(v.vehicles, '[]'::jsonb) AS vehicles, COALESCE(h.held_reasons, '{}'::jsonb) AS held_reasons, COALESCE(s.skip_reasons, '{}'::jsonb) AS skip_reasons
    FROM days d
    LEFT JOIN day_frames f USING (day) LEFT JOIN day_skips s USING (day) LEFT JOIN day_vehicles v USING (day) LEFT JOIN day_held h USING (day)
    ORDER BY d.day DESC
    LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 180), 2000))
  ),
  tot AS (
    SELECT count(*) AS taken,
           count(*) FILTER (WHERE state = 'on_vehicle') AS on_vehicle, count(*) FILTER (WHERE state = 'unverified') AS unverified,
           count(*) FILTER (WHERE state = 'waiting') AS waiting, count(*) FILTER (WHERE state = 'held') AS held,
           count(*) FILTER (WHERE state = 'pulled') AS pulled, count(*) FILTER (WHERE state = 'private') AS private,
           count(*) FILTER (WHERE state = 'unsorted') AS unsorted, count(*) FILTER (WHERE state = 'failed') AS failed,
           count(*) FILTER (WHERE state = 'duplicate') AS duplicate,
           (SELECT count(*) FROM sk) AS skipped,
           count(*) FILTER (WHERE state = 'no_file') AS no_file, count(*) FILTER (WHERE state = 'non_vehicle') AS non_vehicle,
           count(*) FILTER (WHERE state = 'junk') AS junk
    FROM fr
  )
  SELECT jsonb_build_object(
    'generated_at', now(),
    'tz', p_tz,
    'days', COALESCE((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.day DESC) FROM per_day p), '[]'::jsonb),
    'days_total', (SELECT count(*) FROM days),
    'totals', (SELECT to_jsonb(t) FROM tot t),
    'rescan', (SELECT to_jsonb(r) FROM public.capture_rescan_requests r, uid
                WHERE r.user_id = uid.id AND r.finished_at IS NULL ORDER BY r.requested_at DESC LIMIT 1),
    'last_rescan', (SELECT to_jsonb(r) FROM public.capture_rescan_requests r, uid
                     WHERE r.user_id = uid.id AND r.finished_at IS NOT NULL ORDER BY r.finished_at DESC LIMIT 1)
  )
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.get_first_image_batch(uuid[])', '39cf279282e23b91f03f54f2a8cb11a1', '5db8249f53eb4b8f4ac2e45a37eeb170', $live$
CREATE OR REPLACE FUNCTION public.get_first_image_batch(vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, image_url text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
SELECT wanted.vehicle_id, cover.image_url
  FROM (SELECT DISTINCT unnest(vehicle_ids) AS vehicle_id) wanted
  CROSS JOIN LATERAL (
    SELECT admitted.image_url
    FROM (
    SELECT vi.id
    FROM public.vehicle_images_public vi
    -- The whole-car class (garage_cover_class), read only for an approved frame no cheap reading already places
    -- elsewhere, so the reading itself is opened for the few frames that can be a whole-car cover.
    CROSS JOIN LATERAL (
      SELECT CASE
        WHEN vi.vision_gate_status::text = 'approved'
          AND coalesce(vi.vehicle_zone ~ '^ext_' AND vi.vehicle_zone <> 'ext_undercarriage', true)
          AND coalesce(coalesce(vi.ai_detected_angle, vi.angle) IN ('exterior_three_quarter', 'exterior_front',
                'exterior_side', 'exterior_rear', 'exterior', 'front_three_quarter', 'front_3quarter',
                'front_3quarter_driver', 'front_3quarter_passenger', 'side', 'side_profile', 'front', 'rear',
                'driver_side', 'passenger_side'), true)
          AND coalesce(vi.image_category ~ '^exterior_body', true)
        THEN public.vehicle_image_cover_class(vi.id)
      END AS whole_car
    ) c
    WHERE vi.vehicle_id = wanted.vehicle_id
      AND vi.image_url IS NOT NULL
      AND vi.is_document IS NOT TRUE
      AND vi.is_duplicate IS NOT TRUE
      AND vi.is_superseded IS NOT TRUE
      AND vi.is_video IS NOT TRUE
      -- Preserve the existing cover source policy. Native capture relay is
      -- also a supported supplied-photo path; publication eligibility still
      -- applies below and source labels never establish ownership.
      AND coalesce(vi.source, '') NOT IN ('ssd_blast', 'drop-folder', 'hd_archive')
      AND vi.is_sensitive IS NOT TRUE
      AND (vi.is_primary = true OR vi.source IN
        ('iphoto', 'user_upload', 'manual', 'tech_capture', 'photo_auto_sync', 'capture_relay_ios')
        -- the owner's own cloud import is admitted only as a whole-car frame
        OR (vi.source = 'dropbox_import' AND c.whole_car IS NOT NULL))
      AND coalesce(vi.image_vehicle_match_status, '') NOT IN ('mismatch', 'unrelated')
      AND lower(coalesce(vi.image_medium, '')) NOT IN
        ('rendering', 'illustration', 'drawing', 'screenshot', 'document', 'logo')
      AND lower(coalesce(vi.image_category, '')) NOT IN
        ('documentation', 'document', 'receipt', 'screenshot', 'brochure', 'illustration', 'rendering', 'logo')
    ORDER BY
      -- v4: the best whole-car exterior first (lower class is better); a car with none keeps the v3 order below.
      c.whole_car NULLS LAST,
      -- The lead angle first, so every card that has one opens on the same view: the front three-quarter from
      -- the driver's side, then from the other front corner, then a three-quarter view no reading placed at the
      -- rear. A view reading or a zone reading is display evidence only; it decides no fact about the car.
      CASE
        WHEN vi.image_category IN ('interior', 'engine_mechanical', 'undercarriage', 'exterior_detail')
          OR coalesce(vi.ai_detected_angle, '') LIKE 'interior_%' THEN 9
        WHEN vi.vehicle_zone = 'ext_front_driver'
          AND coalesce(vi.ai_detected_angle, vi.angle, 'exterior_three_quarter') IN
            ('exterior_three_quarter', 'front_three_quarter', 'front_3quarter', 'front_3quarter_driver') THEN 0
        WHEN vi.vehicle_zone IN ('ext_front_passenger', 'ext_front_3q')
          AND coalesce(vi.ai_detected_angle, vi.angle, 'exterior_three_quarter') IN
            ('exterior_three_quarter', 'front_three_quarter', 'front_3quarter', 'front_3quarter_passenger') THEN 1
        WHEN coalesce(vi.ai_detected_angle, vi.angle) IN
            ('exterior_three_quarter', 'front_three_quarter', 'front_3quarter', 'front_3quarter_driver', 'front_3quarter_passenger')
          AND coalesce(vi.vehicle_zone, '') NOT LIKE 'ext_rear%' THEN 2
        ELSE 9
      END,
      -- Without a lead angle, the owner's chosen primary; then the v2 cover order.
      vi.is_primary DESC NULLS LAST,
      CASE
        WHEN vi.image_category IN ('interior', 'engine_mechanical', 'undercarriage', 'exterior_detail')
          OR coalesce(vi.ai_detected_angle, '') LIKE 'interior_%' THEN 3
        WHEN vi.ai_detected_angle IN
          ('exterior_three_quarter', 'front_three_quarter', 'rear_three_quarter',
           'exterior_front', 'front', 'exterior_side', 'side_profile', 'exterior_rear', 'rear') THEN 0
        WHEN vi.image_category = 'exterior_body' THEN 1
        ELSE 2
      END,
      vi.is_primary DESC NULLS LAST,
      vi.photo_quality_score DESC NULLS LAST,
      vi.taken_at DESC NULLS LAST,
      vi.created_at DESC NULLS LAST,
      vi.id
    -- Rank first, then test admission in order until one cover qualifies.
    -- OFFSET prevents the gate from being pushed ahead of this ordering.
    OFFSET 0
    ) ranked
    CROSS JOIN LATERAL (
      SELECT vi.image_url
      FROM public.vehicle_images_public vi
      WHERE vi.id = ranked.id AND vi.vehicle_id = wanted.vehicle_id
        AND vi.vehicle_image_gallery_eligible = true
      OFFSET 0
    ) admitted
    LIMIT 1
  ) cover
  ORDER BY wanted.vehicle_id;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.get_org_page(uuid,timestamp with time zone,integer)', 'f52b00dd7cee8cc122d300adf54f6789', '000f929e6afd0128c54d1a52769498a1', $live$
CREATE OR REPLACE FUNCTION public.get_org_page(p_org_id uuid, p_at timestamp with time zone DEFAULT now(), p_limit integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH org AS (
    SELECT b.id, b.business_name, b.business_type, b.city, b.state
    FROM businesses b
    WHERE b.id = p_org_id
  ),
  here AS (
    SELECT ol.latitude::float8 AS lat, ol.longitude::float8 AS lon
    FROM organization_locations ol
    WHERE ol.organization_id = p_org_id
      AND ol.latitude IS NOT NULL
      AND ol.longitude IS NOT NULL
  ),
  links AS (
    SELECT ov.vehicle_id, ov.relationship_type, ov.created_at
    FROM organization_vehicles ov
    WHERE ov.organization_id = p_org_id
      AND coalesce(ov.user_rejected, false) = false
      AND coalesce(ov.hidden_from_public, false) = false
      AND ov.vehicle_id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
    ORDER BY ov.created_at DESC
    LIMIT 2000
  ),
  contact AS (
    SELECT c.vehicle_id, c.last_at, c.hours_24h
    FROM org_vehicle_contact(p_org_id, p_at) c
  ),
  ranked AS (
    SELECT DISTINCT ON (l.vehicle_id)
      l.vehicle_id,
      l.relationship_type,
      l.created_at,
      coalesce(
        c.last_at,
        (SELECT vi.taken_at
         FROM vehicle_images vi
         WHERE vi.vehicle_id = l.vehicle_id
           AND vi.taken_at IS NOT NULL
           AND vi.taken_at <= p_at
           AND vehicle_image_gallery_eligible(vi)
         ORDER BY vi.taken_at DESC
         LIMIT 1)
      ) AS last_at,
      coalesce(c.hours_24h, 0) AS hours_24h
    FROM links l
    LEFT JOIN contact c USING (vehicle_id)
    ORDER BY l.vehicle_id, c.last_at DESC NULLS LAST, l.created_at DESC
  ),
  top AS (
    SELECT r.*, v.year, v.make, v.model, v.primary_image_url
    FROM ranked r
    JOIN vehicles v ON v.id = r.vehicle_id
    WHERE upper(coalesce(v.make, '')) <> 'UNRESOLVED'
      AND v.id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
    ORDER BY
      relation_weight(r.last_at, p_at) DESC,
      r.last_at DESC NULLS LAST,
      r.created_at DESC
    LIMIT greatest(1, least(p_limit, 200))
  )
  SELECT jsonb_build_object(
    'org', (
      SELECT jsonb_build_object(
        'id', o.id,
        'name', o.business_name,
        'type', o.business_type,
        'city', o.city,
        'state', o.state
      )
      FROM org o
    ),
    'as_of', p_at,
    'half_life_hours', 6,
    'dormant_below', 0.0625,
    'basis', jsonb_build_array(
      'photos within 150 m of the organization''s locations',
      'organization images',
      'timeline events',
      'contractor work'
    ),
    'you', (
      SELECT jsonb_build_object('role', r->>'role', 'relation', r->'relation')
      FROM jsonb_array_elements(user_org_relations(auth.uid(), p_at)->'relations') r
      WHERE auth.uid() IS NOT NULL AND r->>'organization_id' = p_org_id::text
      LIMIT 1
    ),
    'vehicles', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'vehicle_id', t.vehicle_id,
        'year', t.year,
        'make', t.make,
        'model', t.model,
        'relationship_type', t.relationship_type,
        'image_url', coalesce(
          (SELECT vi.image_url
           FROM vehicle_images vi
           WHERE vi.vehicle_id = t.vehicle_id
             AND vi.taken_at IS NOT NULL
             AND vehicle_image_gallery_eligible(vi)
             AND nullif(vi.image_url, '') IS NOT NULL
           ORDER BY
             (CASE WHEN vi.latitude IS NOT NULL AND vi.longitude IS NOT NULL AND EXISTS (
                SELECT 1 FROM here h
                WHERE abs(vi.latitude::float8 - h.lat) < 0.003
                  AND abs(vi.longitude::float8 - h.lon) < 0.003
              ) THEN 1 ELSE 0 END) DESC,
             vi.taken_at DESC
           LIMIT 1),
          (SELECT vi.image_url
           FROM vehicle_images vi
           WHERE vi.vehicle_id = t.vehicle_id
             AND vehicle_image_gallery_eligible(vi)
             AND nullif(vi.image_url, '') IS NOT NULL
           ORDER BY vi.created_at DESC
           LIMIT 1),
          t.primary_image_url
        ),
        'relation', jsonb_build_object(
          'weight', relation_weight(t.last_at, p_at),
          'state', relation_state(relation_weight(t.last_at, p_at)),
          'last_contribution_at', t.last_at,
          'contributions_24h', t.hours_24h
        )
      ) ORDER BY
        relation_weight(t.last_at, p_at) DESC,
        t.last_at DESC NULLS LAST,
        t.created_at DESC)
      FROM top t
    ), '[]'::jsonb),
    'vehicles_considered', (SELECT count(DISTINCT vehicle_id) FROM links),
    'vehicles_total', (
      SELECT count(DISTINCT x.vehicle_id)
      FROM (
        SELECT ov.vehicle_id
        FROM organization_vehicles ov
        JOIN vehicles v ON v.id = ov.vehicle_id
        WHERE ov.organization_id = p_org_id
          AND coalesce(ov.user_rejected, false) = false
          AND coalesce(ov.hidden_from_public, false) = false
          AND upper(coalesce(v.make, '')) <> 'UNRESOLVED'
          AND v.id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
        LIMIT 10001
      ) x
    )
  )
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.held_assets_read(integer)', 'ed01dd7da2d7d3b6c1c25fdd19bcbd9b', 'a61bb2fdbd125176fbc9344f349a620b', $live$
CREATE OR REPLACE FUNCTION public.held_assets_read(p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH me AS (SELECT auth.uid() AS uid),
  lim AS (SELECT greatest(1, least(coalesce(p_limit, 200), 1000)) AS n),
  mine_claims AS (
    SELECT o.asset_id, o.id, o.structured_data->>'role' AS role FROM public.asset_observations o, me
    WHERE me.uid IS NOT NULL AND o.superseded_by IS NULL AND o.extraction_method = 'asset_role_claim_v1'
      AND o.structured_data->>'party_user_id' = me.uid::text AND o.structured_data->>'claim_state' = 'stated'),
  base AS (
    SELECT a.*, public.asset_holder_is(a.id, me.uid) AS held, public.asset_is_legacy_compound(a.attributes) AS legacy
    FROM public.assets a, me
    WHERE me.uid IS NOT NULL AND a.status = 'active' AND a.asset_type IN ('artwork', 'automobilia', 'memorabilia', 'publication')
      AND (a.creator_id = me.uid OR a.owner_id = me.uid OR a.id IN (SELECT asset_id FROM mine_claims)
           OR EXISTS (SELECT 1 FROM public.asset_observations h WHERE h.asset_id = a.id AND h.kind = 'holding_claim' AND h.superseded_by IS NULL
                        AND h.structured_data->>'party_user_id' = me.uid::text))),
  classed AS (
    SELECT b.*, CASE WHEN b.held THEN 'held'
                     WHEN NOT b.legacy AND b.attributes->>'identity_basis' = 'photo_proposal' AND b.creator_id = (SELECT uid FROM me) THEN 'documented'
                     ELSE 'recorded' END AS standing
    FROM base b),
  shape AS (
    SELECT c.id, c.created_at, c.standing, jsonb_strip_nulls(jsonb_build_object(
      'id', c.id, 'asset_type', c.asset_type, 'title', c.title, 'visibility', c.visibility, 'created_at', c.created_at,
      'declared', c.attributes->'declared', 'identity_basis', c.attributes->>'identity_basis', 'standing', c.standing,
      'legacy_compound', CASE WHEN c.legacy THEN true END,
      'reasons', (SELECT jsonb_agg(DISTINCT r) FROM (
          SELECT 'legacy_compound' AS r WHERE c.legacy
          UNION ALL SELECT 'record_origin' WHERE c.creator_id = (SELECT uid FROM me) AND c.standing = 'recorded'
          UNION ALL SELECT mc.role || ':' || (public.asset_role_claim_status(mc.id)->>'qualification') FROM mine_claims mc WHERE mc.asset_id = c.id
        ) rr),
      'my_roles', (SELECT jsonb_agg(jsonb_build_object('role', mc.role, 'claim_id', mc.id, 'qualification', public.asset_role_claim_status(mc.id)->>'qualification') ORDER BY mc.role)
                   FROM mine_claims mc WHERE mc.asset_id = c.id),
      'documentation_records', (SELECT count(*) FROM public.asset_observations o WHERE o.asset_id = c.id AND o.kind = 'documentation_record' AND o.superseded_by IS NULL),
      'presentations', (SELECT count(*) FROM public.asset_observations o WHERE o.asset_id = c.id AND o.kind = 'auction_lot' AND o.superseded_by IS NULL),
      'photos', (SELECT count(*) FROM public.asset_observations o WHERE o.asset_id = c.id AND o.kind = 'photo_sighting' AND o.superseded_by IS NULL),
      'public_sale_recorded', EXISTS (SELECT 1 FROM public.asset_observations o WHERE o.asset_id = c.id AND o.kind = 'auction_lot' AND o.superseded_by IS NULL
                                        AND (o.structured_data->>'hammer_price')::numeric > 0))) AS j
    FROM classed c),
  proposed AS (
    SELECT a.* FROM public.assets a, me WHERE me.uid IS NOT NULL AND a.creator_id = me.uid AND a.status = 'pending' AND a.attributes->>'identity_basis' = 'photo_proposal'),
  prow AS (
    SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'id', p.id, 'title', p.title, 'kind', p.attributes->'proposal'->>'kind', 'labels', p.attributes->'proposal'->'labels',
      'photos', (p.attributes->'proposal'->>'photos')::int, 'span_from', p.attributes->'proposal'->>'span_from', 'span_to', p.attributes->'proposal'->>'span_to',
      'filenames', p.attributes->'proposal'->'filenames', 'labeller', p.attributes->'proposal'->>'labeller', 'proposed_at', p.attributes->>'proposed_at'))
      ORDER BY (p.attributes->'proposal'->>'span_to')::timestamptz DESC NULLS LAST) AS v
    FROM (SELECT * FROM proposed ORDER BY (attributes->'proposal'->>'span_to')::timestamptz DESC NULLS LAST LIMIT (SELECT n FROM lim)) p)
  SELECT CASE WHEN (SELECT uid FROM me) IS NULL THEN NULL ELSE jsonb_build_object(
    'assets', coalesce((SELECT jsonb_agg(s.j ORDER BY s.created_at DESC) FROM (SELECT * FROM shape WHERE standing = 'held' ORDER BY created_at DESC LIMIT (SELECT n FROM lim)) s), '[]'::jsonb),
    'total', (SELECT count(*) FROM classed WHERE standing = 'held'),
    'by_type', coalesce((SELECT jsonb_object_agg(asset_type, n) FROM (SELECT asset_type, count(*) n FROM classed WHERE standing = 'held' GROUP BY 1) t), '{}'::jsonb),
    'documented', coalesce((SELECT jsonb_agg(s.j ORDER BY s.created_at DESC) FROM (SELECT * FROM shape WHERE standing = 'documented' ORDER BY created_at DESC LIMIT (SELECT n FROM lim)) s), '[]'::jsonb),
    'documented_total', (SELECT count(*) FROM classed WHERE standing = 'documented'),
    'recorded', coalesce((SELECT jsonb_agg(s.j ORDER BY s.created_at DESC) FROM (SELECT * FROM shape WHERE standing = 'recorded' ORDER BY created_at DESC LIMIT (SELECT n FROM lim)) s), '[]'::jsonb),
    'recorded_total', (SELECT count(*) FROM classed WHERE standing = 'recorded'),
    'proposed', coalesce((SELECT v FROM prow), '[]'::jsonb),
    'proposed_total', (SELECT count(*) FROM proposed),
    'as_of', now()) END
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.identity_vehicle_relation(uuid,uuid,timestamp with time zone,timestamp with time zone)', '1923eff2ec63607f3c39c1225fceb265', 'dbcfbbdf96cc659800442a64f8c0b909', $live$
CREATE OR REPLACE FUNCTION public.identity_vehicle_relation(p_identity_id uuid, p_vehicle_id uuid, p_at timestamp with time zone DEFAULT now(), p_known_at timestamp with time zone DEFAULT now())
 RETURNS TABLE(relation text, provisional boolean, evidence_basis text, valid_from_earliest date, valid_from_latest date, valid_to_earliest date, valid_to_latest date, certain_at boolean, possible_at boolean, evidence_table text, evidence_id uuid, derived_from_id uuid, evidence_at timestamp with time zone, known_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH sold AS (
    -- The vehicle's recorded sale chain as known at p_known_at.
    SELECT ae.auction_end_date AS at
    FROM public.auction_events_canonical ae
    WHERE ae.vehicle_id = p_vehicle_id AND ae.outcome = 'sold' AND ae.auction_end_date IS NOT NULL
      AND ae.created_at <= p_known_at
  ), ev AS (
    -- Seller of record on a lot: held the vehicle at the close; acquired after the previous recorded sale.
    SELECT 'seller'::text AS rel, false AS prov, 'platform_seller_of_record'::text AS basis,
      (SELECT max(s.at) FROM sold s WHERE s.at < ae.auction_end_date)::date AS vfe,
      ae.auction_end_date::date AS vfl,
      ae.auction_end_date::date AS vte,
      CASE WHEN ae.outcome = 'sold' THEN ae.auction_end_date::date
           ELSE (SELECT min(s.at) FROM sold s WHERE s.at > ae.auction_end_date)::date END AS vtl,
      'auction_events'::text AS tbl, ae.id AS eid, NULL::uuid AS dfrom, ae.auction_end_date AS eat, ae.created_at AS kat
    FROM public.auction_events_canonical ae
    WHERE ae.vehicle_id = p_vehicle_id AND ae.seller_external_identity_id = p_identity_id
      AND ae.auction_end_date IS NOT NULL AND ae.created_at <= p_known_at
    UNION ALL
    -- Winner of a sold lot: held the vehicle from the close until, at the latest, the next recorded sale.
    SELECT 'buyer', false, 'platform_winner_of_record',
      ae.auction_end_date::date, ae.auction_end_date::date, ae.auction_end_date::date,
      (SELECT min(s.at) FROM sold s WHERE s.at > ae.auction_end_date)::date,
      'auction_events', ae.id, NULL::uuid, ae.auction_end_date, ae.created_at
    FROM public.auction_events_canonical ae
    WHERE ae.vehicle_id = p_vehicle_id AND ae.winning_bidder_external_identity_id = p_identity_id
      AND ae.outcome = 'sold' AND ae.auction_end_date IS NOT NULL AND ae.created_at <= p_known_at
    UNION ALL
    -- A transfer of record. Today every row is seeded from a sold lot; derived_from_id names that lot, so the
    -- transfer is not a second witness to it.
    SELECT CASE WHEN ot.from_identity_id = p_identity_id THEN 'transferor' ELSE 'transferee' END,
      false, 'transfer_of_record',
      CASE WHEN ot.from_identity_id = p_identity_id
           THEN (SELECT max(s.at) FROM sold s WHERE s.at < ot.sale_date)::date ELSE ot.sale_date::date END,
      ot.sale_date::date,
      ot.sale_date::date,
      CASE WHEN ot.from_identity_id = p_identity_id
           THEN ot.sale_date::date ELSE (SELECT min(s.at) FROM sold s WHERE s.at > ot.sale_date)::date END,
      'ownership_transfers', ot.id, CASE WHEN ot.trigger_table = 'auction_events' THEN ot.trigger_id END,
      ot.sale_date, ot.created_at
    FROM public.ownership_transfers ot
    WHERE ot.vehicle_id = p_vehicle_id AND p_identity_id IN (ot.from_identity_id, ot.to_identity_id)
      AND ot.sale_date IS NOT NULL AND ot.created_at <= p_known_at
      AND ot.status::text IS DISTINCT FROM 'cancelled'
    UNION ALL
    -- A listing episode keyed to a seller: held the vehicle when the episode ended.
    SELECT 'listing_seller', false, 'listing_seller_of_record',
      (SELECT max(s.at) FROM sold s WHERE s.at < coalesce(ve.sold_at, ve.ended_at))::date,
      coalesce(ve.sold_at, ve.ended_at)::date,
      coalesce(ve.sold_at, ve.ended_at)::date,
      CASE WHEN ve.sold_at IS NOT NULL THEN ve.sold_at::date
           ELSE (SELECT min(s.at) FROM sold s WHERE s.at > ve.ended_at)::date END,
      'vehicle_events', ve.id, NULL::uuid, coalesce(ve.sold_at, ve.ended_at), ve.created_at
    FROM public.vehicle_events ve
    WHERE ve.vehicle_id = p_vehicle_id AND ve.seller_external_identity_id = p_identity_id
      AND coalesce(ve.sold_at, ve.ended_at) IS NOT NULL AND ve.created_at <= p_known_at
    UNION ALL
    -- The identity's own ownership claims: testimony, provisional. A current owner held the vehicle when speaking.
    -- A past owner, shop, dealer or bystander relation had ended by then; a family relation may still hold.
    SELECT 'claimed_' || (o.structured_data->>'ownership_relation'), true,
      'testimony_' || (o.structured_data->>'window_precision'),
      (o.structured_data->>'window_start_earliest')::date,
      (o.structured_data->>'window_start_latest')::date,
      coalesce((o.structured_data->>'window_end_earliest')::date,
               CASE WHEN o.structured_data->>'ownership_relation' = 'owner_current' THEN o.observed_at::date END,
               (o.structured_data->>'window_start_latest')::date),
      coalesce((o.structured_data->>'window_end_latest')::date,
               CASE WHEN o.structured_data->>'ownership_relation' IN ('owner_past', 'shop', 'dealer', 'bystander')
                    THEN o.observed_at::date END),
      'vehicle_observations', o.id, o.source_comment_id, o.observed_at, o.ingested_at
    FROM public.vehicle_observations o
    JOIN public.observation_properties p ON p.id = o.property_id AND p.property_key = 'ownership_relation'
    WHERE o.vehicle_id = p_vehicle_id AND o.observer_id = p_identity_id
      AND o.structured_data->>'claim_contract' = 'ownership_claim_v1'
      AND o.ingested_at <= p_known_at
      AND (coalesce(o.is_superseded, false) = false OR o.superseded_at > p_known_at)
  )
  SELECT rel, prov, basis, vfe, vfl, vte, vtl,
    coalesce(vfl <= vte AND p_at::date BETWEEN vfl AND vte, false),
    (vfe IS NULL OR p_at::date >= vfe) AND (vtl IS NULL OR p_at::date <= vtl),
    tbl, eid, dfrom, eat, kat
  FROM ev
  ORDER BY eat NULLS LAST, tbl, eid;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.image_stage_coverage()', '82f803fd2acf6498be8130784153839f', '1c172ee88b09ab5ccda1fb3e9177febf', $live$
CREATE OR REPLACE FUNCTION public.image_stage_coverage()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
select jsonb_build_object(
    'checked_at', now(),
    'enabled', coalesce((select (config_value ->> 'enabled')::boolean from public.platform_config where config_key = 'image_stage_reconciler'), false),
    'user_ids', (select config_value -> 'user_ids' from public.platform_config where config_key = 'image_stage_reconciler'),
    'reconciler', (select coalesce(jsonb_object_agg(lane, jsonb_build_object('cursor_created_at', cursor_created_at, 'last_run_at', last_run_at,
                      'last_scanned', last_scanned, 'last_enqueued', last_enqueued, 'wrapped_at', wrapped_at)), '{}'::jsonb)
                     from public.image_stage_reconciler_state),
    'stages', (select coalesce(jsonb_object_agg(s.stage, jsonb_build_object(
        'required', s.required, 'required_version', s.required_version, 'contract', s.contract, 'producer', s.producer,
        'open', (select jsonb_build_object(
                   'queued', count(*) filter (where w.status = 'queued'),
                   'claimed', count(*) filter (where w.status = 'claimed'),
                   'due_now', count(*) filter (where w.status = 'queued' and w.not_before <= now()),
                   'oldest_queued_at', min(w.created_at) filter (where w.status = 'queued'),
                   'by_lane', coalesce((select jsonb_object_agg(lane, n) from (select w2.lane, count(*) n from public.image_stage_work w2
                                         where w2.stage = s.stage and w2.status in ('queued', 'claimed') group by 1) l), '{}'::jsonb),
                   'by_reason', coalesce((select jsonb_object_agg(reason, n) from (select w3.reason, count(*) n from public.image_stage_work w3
                                           where w3.stage = s.stage and w3.status in ('queued', 'claimed') group by 1) r), '{}'::jsonb))
                 from public.image_stage_work w where w.stage = s.stage and w.status in ('queued', 'claimed')),
        'closed', coalesce((select jsonb_object_agg(status, n) from (select w4.status, count(*) n from public.image_stage_work w4
                                           where w4.stage = s.stage and w4.status in ('done', 'dropped') group by 1) d), '{}'::jsonb),
        'current_receipt_by_outcome', coalesce((select jsonb_object_agg(outcome, n) from (select c.outcome, count(*) n from public.image_stage_current c
                                                where c.stage = s.stage group by 1) o), '{}'::jsonb),
        'out_of_attempts', (select count(*) from public.image_stage_current c where c.stage = s.stage
                             and c.outcome in ('unavailable', 'rate_limited') and c.attempt >= s.max_attempts),
        'receipts_6h', (select count(*) from public.image_stage_receipts r where r.stage = s.stage and r.observed_at > now() - interval '6 hours'),
        'receipts_24h', (select count(*) from public.image_stage_receipts r where r.stage = s.stage and r.observed_at > now() - interval '24 hours'),
        'last_receipt_at', (select max(r.observed_at) from public.image_stage_receipts r where r.stage = s.stage))), '{}'::jsonb)
      from public.image_pipeline_stages s))
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.job_reader_viewer(text,text[],jsonb,boolean)', '3e8049231e1780cdfdaea6415483a414', '2c770674fae5be335408ae6e7cd45f72', $live$
CREATE OR REPLACE FUNCTION public.job_reader_viewer(p_context text, p_slots text[], p_bridge jsonb, p_money_visible boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT jsonb_build_object('context', p_context, 'slots', to_jsonb(COALESCE(p_slots, '{}'::text[])),
    'money_visible', COALESCE(p_money_visible, false), 'contact_visible', false, 'decided_from', 'auth.uid()',
    'identity_bridge', COALESCE(p_bridge->>'state', 'none'))
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.keyed_claims_by_part(text,text,uuid)', 'b7d3503b75fcbbb5c0e85602be8475f4', 'e7369411af83a925c3005b78616388fc', $live$
CREATE OR REPLACE FUNCTION public.keyed_claims_by_part(p_part_key text, p_state_key text DEFAULT NULL::text, p_vehicle_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH want AS MATERIALIZED (
  -- The requested state resolved once, before any row is read: a condition key, or property=value.
  SELECT (SELECT ct.descriptor_id FROM public.condition_taxonomy ct WHERE ct.canonical_key=p_state_key) AS descriptor_id,
   (SELECT p.id FROM public.observation_properties p WHERE position('=' in coalesce(p_state_key,''))>0
      AND p.property_key=split_part(p_state_key,'=',1)) AS property_id,
   CASE WHEN position('=' in coalesce(p_state_key,''))>0 THEN split_part(p_state_key,'=',1) END AS property_key,
   CASE WHEN position('=' in coalesce(p_state_key,''))>0 THEN substr(p_state_key,position('=' in p_state_key)+1) END AS property_value),
 hits AS MATERIALIZED (
  -- The containment test is what idx_vobs_structured_data_gin answers; keep it first and literal.
  -- The state filter is applied here, so the row cap bounds the requested population, not the part's.
  SELECT o.id,o.vehicle_id,o.descriptor_id,o.property_id,o.structured_data
  FROM public.vehicle_observations o CROSS JOIN want
  WHERE nullif(btrim(p_part_key),'') IS NOT NULL
   AND o.structured_data @> jsonb_build_object('part_key',p_part_key)
   AND o.is_superseded IS NOT TRUE AND (o.descriptor_id IS NOT NULL OR o.property_id IS NOT NULL)
   AND o.vehicle_id IS NOT NULL AND (p_vehicle_id IS NULL OR o.vehicle_id=p_vehicle_id)
   AND (p_state_key IS NULL
     OR (want.descriptor_id IS NOT NULL AND o.descriptor_id=want.descriptor_id)
     OR (want.property_id IS NOT NULL AND o.property_id=want.property_id
         AND o.structured_data->>want.property_key=want.property_value))
  LIMIT 5000),
 keyed AS (
  SELECT h.id,h.vehicle_id,nullif(btrim(h.structured_data->>'part_side'),'') AS part_side,
   coalesce(ct.canonical_key,p.property_key||'='||coalesce(h.structured_data->>p.property_key,'')) AS state_key,
   ct.descriptor_type
  FROM hits h
  LEFT JOIN public.condition_taxonomy ct ON ct.descriptor_id=h.descriptor_id
  LEFT JOIN public.observation_properties p ON p.id=h.property_id),
 witnessed AS (
  SELECT k.vehicle_id,k.state_key,k.part_side,k.descriptor_type,k.id AS observation_id,i.id AS image_id,i.image_url,
   CASE WHEN i.taken_at IS NOT NULL AND isfinite(i.taken_at) THEN (i.taken_at AT TIME ZONE 'UTC')::date END AS capture_day
  FROM keyed k
  JOIN public.observation_witnesses w ON w.observation_id=k.id
  JOIN public.vehicle_images i ON i.id=w.image_id AND i.vehicle_id=k.vehicle_id
  WHERE k.state_key IS NOT NULL AND (p_state_key IS NULL OR k.state_key=p_state_key)
   AND public.vehicle_image_gallery_eligible(i)),
 claims AS (
  -- One claim per vehicle, state, side and capture day. A sighting whose photo has no capture time
  -- folds with nothing: when it happened relative to the others is unknown, so it stands alone.
  SELECT vehicle_id,state_key,part_side,min(descriptor_type) AS descriptor_type,capture_day,
   count(DISTINCT observation_id) AS n_rows,count(DISTINCT image_id) AS n_photos,
   jsonb_agg(DISTINCT jsonb_build_object('image_id',image_id,'image_url',image_url)) AS photos,
   jsonb_agg(DISTINCT observation_id) AS observation_ids
  FROM witnessed
  GROUP BY vehicle_id,state_key,part_side,capture_day,CASE WHEN capture_day IS NULL THEN observation_id END),
 per_vehicle AS (
  SELECT c.vehicle_id,
   jsonb_agg(jsonb_build_object('state_key',c.state_key,'part_side',c.part_side,'kind',c.descriptor_type,'capture_day',c.capture_day,
     'rows',c.n_rows,'photo_count',c.n_photos,'photos',c.photos,'observation_ids',c.observation_ids)
     ORDER BY c.capture_day NULLS LAST,c.state_key,c.part_side NULLS FIRST,c.observation_ids::text) AS claims,
   (SELECT jsonb_agg(jsonb_build_object('capture_day',d.capture_day,'part_side',d.part_side,'states',d.states)
       ORDER BY d.capture_day,d.part_side NULLS FIRST)
     FROM (SELECT c2.capture_day,c2.part_side,jsonb_agg(DISTINCT c2.state_key) AS states FROM claims c2
       WHERE c2.vehicle_id=c.vehicle_id AND c2.capture_day IS NOT NULL GROUP BY c2.capture_day,c2.part_side) d) AS days,
   count(DISTINCT c.capture_day) AS n_days,sum(c.n_photos) AS photo_citations
  FROM claims c GROUP BY c.vehicle_id)
 SELECT jsonb_build_object(
  'as_of',statement_timestamp(),'logic_version','keyed_claims_by_part/20261116061000',
  'part_key',p_part_key,'state_key',p_state_key,
  'part_in_registry',EXISTS(SELECT 1 FROM public.subject_taxonomy t WHERE t.subject_key=p_part_key AND t.is_active IS NOT FALSE),
  -- A state is a live condition key, or property=value on a registered property.
  'state_in_registry',CASE WHEN p_state_key IS NULL THEN NULL ELSE
     EXISTS(SELECT 1 FROM public.condition_taxonomy ct WHERE ct.canonical_key=p_state_key AND ct.deprecated_at IS NULL)
     OR EXISTS(SELECT 1 FROM want WHERE want.property_id IS NOT NULL) END,
  'vehicles',(SELECT count(*) FROM per_vehicle pv JOIN public.vehicles v ON v.id=pv.vehicle_id AND v.deleted_at IS NULL),
  'claims',(SELECT count(*) FROM claims c JOIN public.vehicles v ON v.id=c.vehicle_id AND v.deleted_at IS NULL),
  'proven',0,'proven_basis','no store records reader agreement, receipt support or an owner decision on a claim',
  'limits','part read from structured_data.part_key; at most 5000 keyed rows of the requested part and state per call; photos are gallery-eligible only',
  'results',coalesce((SELECT jsonb_agg(jsonb_build_object('vehicle_id',pv.vehicle_id,'year',v.year,'make',v.make,'model',v.model,
     'days_seen',pv.n_days,'days',coalesce(pv.days,'[]'::jsonb),'claims',pv.claims)
     ORDER BY pv.photo_citations DESC,pv.vehicle_id)
    FROM per_vehicle pv JOIN public.vehicles v ON v.id=pv.vehicle_id AND v.deleted_at IS NULL),'[]'::jsonb))
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.listing_plan_discovery_items(jsonb)', '0c3f3582befcc0e57077ebf32bc1d960', '62c77c51f3d5680e443418f5ba3c9fe6', $live$
CREATE OR REPLACE FUNCTION public.listing_plan_discovery_items(p_raw jsonb)
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN QUERY
  SELECT item FROM (
    SELECT 1 AS g, o AS o, jsonb_build_object('path', '/raw_extraction/flags/' || (o - 1) || '/f', 'kind', 'defect_or_condition', 'text', e->>'f',
        'extra', jsonb_build_object('extraction_reported_severity', CASE WHEN jsonb_typeof(e->'sev') = 'string' THEN e->>'sev' END)) AS item
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_raw->'flags') = 'array' THEN p_raw->'flags' ELSE '[]'::jsonb END) WITH ORDINALITY x(e, o)
      WHERE jsonb_typeof(e->'f') = 'string' AND btrim(e->>'f') <> ''
    UNION ALL SELECT 2, 1, jsonb_build_object('path', '/raw_extraction/cond_note', 'kind', 'condition_summary', 'text', p_raw->>'cond_note')
      WHERE jsonb_typeof(p_raw->'cond_note') = 'string' AND btrim(p_raw->>'cond_note') <> ''
    UNION ALL SELECT 3, 1, jsonb_build_object('path', '/raw_extraction/cond', 'kind', 'condition_summary', 'text', 'condition label: ' || (p_raw->>'cond'))
      WHERE jsonb_typeof(p_raw->'cond') = 'string' AND btrim(p_raw->>'cond') <> ''
    UNION ALL SELECT 4, o, jsonb_build_object('path', '/raw_extraction/work/' || (o - 1) || '/w', 'kind', 'reported_completed_work', 'text', e->>'w',
        'extra', jsonb_build_object('reported_work_date', e->'d', 'reported_work_by', e->'s'))
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_raw->'work') = 'array' THEN p_raw->'work' ELSE '[]'::jsonb END) WITH ORDINALITY x(e, o)
      WHERE jsonb_typeof(e->'w') = 'string' AND btrim(e->>'w') <> ''
    UNION ALL SELECT 5, o, jsonb_build_object('path', '/raw_extraction/mods/' || (o - 1), 'kind', 'modification', 'text', e#>>'{}')
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_raw->'mods') = 'array' THEN p_raw->'mods' ELSE '[]'::jsonb END) WITH ORDINALITY x(e, o)
      WHERE jsonb_typeof(e) = 'string' AND btrim(e#>>'{}') <> ''
    UNION ALL SELECT 6, o, jsonb_build_object('path', '/raw_extraction/docs/' || (o - 1), 'kind', 'document_or_title', 'text', e#>>'{}')
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_raw->'docs') = 'array' THEN p_raw->'docs' ELSE '[]'::jsonb END) WITH ORDINALITY x(e, o)
      WHERE jsonb_typeof(e) = 'string' AND btrim(e#>>'{}') <> ''
    UNION ALL SELECT 7, 1, jsonb_build_object('path', '/raw_extraction/title', 'kind', 'document_or_title', 'text', 'title status: ' || (p_raw->>'title')
        || CASE WHEN jsonb_typeof(p_raw->'title_st') = 'string' THEN ' (' || (p_raw->>'title_st') || ')' ELSE '' END)
      WHERE jsonb_typeof(p_raw->'title') = 'string' AND btrim(p_raw->>'title') <> ''
    UNION ALL SELECT 8, 1, jsonb_build_object('path', '/raw_extraction/miles', 'kind', 'odometer', 'text', 'reported mileage: ' || (p_raw->>'miles') || ' '
        || CASE WHEN jsonb_typeof(p_raw->'mi_unit') = 'string' THEN p_raw->>'mi_unit' ELSE 'unit unstated' END)
      WHERE p_raw->'miles' IS NOT NULL AND p_raw->'miles' <> 'null'::jsonb) q
  ORDER BY g, o;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.listing_plan_empty_finding(text)', '68f2e50a14bc5b0254200a2f358622e3', '7169fd16e070c5e8663c55b0214b46a0', $live$
CREATE OR REPLACE FUNCTION public.listing_plan_empty_finding(p_system text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT jsonb_build_object('inspection_type', 'pre_purchase', 'system', p_system, 'verdict', NULL, 'finding', NULL, 'severity', NULL,
    'evidence_photo_ref', NULL, 'inspector_actor_id', NULL, 'observed_at', NULL)
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.listing_plan_facets(text)', '5020c48fb54fabfa7435f0d5b437dbd9', '91fffc6baa51dc3e1afa95f2fcdb871b', $live$
CREATE OR REPLACE FUNCTION public.listing_plan_facets(p_quote text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT COALESCE(jsonb_agg(name ORDER BY o), '[]'::jsonb) FROM (VALUES
    (1, 'maintenance', '\b(?:maint(?:enance|ained)?|servic\w*|receipts?|records?|oil\s+chang\w*|replac\w*|rebuil\w*|repair\w*|timing\s+(?:belt|chain)|water\s+pump|heater\s+core|brakes?|tires?|tyres?|clutch)\b'),
    (2, 'unresolved_work', '\b(?:needs?|due|overdue|inoperative|doesn[''’]t\s+work|not\s+working|bypass\w*|leak\w*|misfir\w*|overheat\w*|smok\w*|noise|vibrat\w*|check\s+engine|warning\s+light|defrost|a\/c)\b'),
    (3, 'mileage', '\b(?:odometer|mileage|miles?|kilomet(?:er|re)s?|\d+(?:[,.]\d+)?\s*k\s*(?:mi|mile|km)|tmu|actual\s+miles?|rolled\s+over)\b'),
    (4, 'usage', '\b(?:tow\w*|haul\w*|commut\w*|daily\s+driv\w*|highway|short\s+trips?|off[- ]road|idle\w*|fleet|commercial|work\s+truck|farm|plow\w*|raced?|track\s+use)\b'),
    (5, 'storage', '\b(?:stor(?:ed|age)|garage\w*|carport|sitting|sat\s+(?:for|since)|parked|covered|indoors?|outdoors?)\b'),
    (6, 'exposure', '\b(?:salt\w*|coast\w*|snow|winter|humid\w*|flood\w*|desert|climate|weather|sun\s+damage|road\s+salt|dry\s+state)\b'),
    (7, 'condition', '\b(?:rust\w*|corro\w*|rot|undercoat\w*|undercarriage|frame|wear|worn|crack\w*|dent\w*|scratch\w*|repaint\w*|paint|damage\w*|accident|collision)\b'),
    (8, 'ownership', '\b(?:own(?:er|ers|ed|ership)?|bought|purchased|acquir\w*|sold|title|previous|since\s+\d{4})\b')) f(o, name, re)
  WHERE p_quote ~* public.listing_plan_re(re)
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.listing_plan_keyword_table()', '337cf2aed74d2357ba002da5f48eb979', 'a886bf954b45d05c63b627d407e05db5', $live$
CREATE OR REPLACE FUNCTION public.listing_plan_keyword_table()
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT $json${"schema_version":"buying_plan_keywords_v1","reviewed_at":"2026-10-19","review_state":"operator_reviewed_pending_owner_review","note":"Search vocabulary from claim text to seed reference rows. A match proposes a candidate operation for inspection; it is not a diagnosis, a repair decision or a price. Hours come from labor_operations / stage_transition_labor_map as read live and stay seed_uncalibrated. Extend only from reviewed misses.","listing_image_sources":{"bringatrailer.com":["bat_import"]},"identity_series_families":[{"family":"gm_ck_truck","tokens":["C10","C20","C30","K5","K10","K20","K30","C1500","C2500","C3500","K1500","K2500","K3500"]},{"family":"lexus_lx","tokens":["LX450","LX470","LX570"]}],"entries":[{"id":"dent","system":"body","pattern":"\\bdent(s|ed|ing)?\\b","exclude":"\\b(no|without)\\s+dents?\\b|paintless dent repair","targets":[{"type":"labor_operation","code":"BODY-DENT-SMALL"},{"type":"labor_operation","code":"BODY-DENT-MED"},{"type":"labor_operation","code":"BODY-DENT-LARGE"}],"target_choice":"alternatives_size_unknown","parts_terms":[]},{"id":"rust_body","system":"body","pattern":"\\b(rust|rusted|rusty|corrosion|corroded|rot|rotted|bubbl\\w*)\\b","exclude":"\\brust[- ]free\\b|\\bno (visible )?rust\\b|\\bwithout rust\\b|\\b(rust\\w*|corro\\w*)\\s+(\\w+\\s+)?(bolts?|studs?|nuts?|screws?|fasteners?)\\b","targets":[{"type":"labor_operation","code":"BODY-RUST-SPOT"},{"type":"labor_operation","code":"BODY-RUST-PANEL"},{"type":"stage_row","category":"body","from_stage":"stripped","to_stage":"fabricated","zone_pattern":"panel_*"}],"target_choice":"alternatives_extent_unknown","parts_terms":[]},{"id":"paint_refinish","system":"body","pattern":"\\b(fad\\w*|touch[- ]?up|scratch\\w*|blemish\\w*|chip(s|ped)?|clear ?coat (failure|peel\\w*)|peel\\w*|oxidi[sz]\\w*|paint imperfection\\w*|imperfections)\\b","targets":[{"type":"labor_operation","code":"PAINT-COMPLETE-PANEL"},{"type":"stage_chain","rows":[{"category":"body","from_stage":"fabricated","to_stage":"primed","zone_pattern":"panel_*"},{"category":"body","from_stage":"primed","to_stage":"blocked","zone_pattern":"panel_*"},{"category":"body","from_stage":"blocked","to_stage":"basecoated","zone_pattern":"panel_*"},{"category":"body","from_stage":"basecoated","to_stage":"clearcoated","zone_pattern":"panel_*"}]}],"target_choice":"per_panel_panel_count_unknown","parts_terms":[]},{"id":"bumper","system":"body","pattern":"\\bbumpers?\\b","requires":"\\b(cut|dent\\w*|damag\\w*|bent|crack\\w*|rust\\w*|scratch\\w*|missing)\\b","targets":[{"type":"labor_operation","code":"TRIM-BUMPERS-FRONT"},{"type":"labor_operation","code":"TRIM-BUMPERS-REAR"}],"target_choice":"alternatives_position_unknown","parts_terms":["bumper"]},{"id":"exhaust","system":"other","pattern":"\\b(muffler|exhaust)\\b","requires":"\\b(leak\\w*|rust\\w*|loud|hole\\w*|damag\\w*|broken|rattl\\w*)\\b","targets":[{"type":"labor_operation","code":"EXH-MUFFLER-RR"}],"target_choice":"single","parts_terms":["muffler"]},{"id":"brakes","system":"brakes","pattern":"\\bbrakes?\\b","requires":"\\b(inadequate|worn|squeal\\w*|grind\\w*|pull\\w*|soft|spongy|leak\\w*|need\\w*|due|seized|rust\\w*|drums?)\\b","targets":[{"type":"labor_operation","code":"MECH-BRAKES-FRONT"},{"type":"labor_operation","code":"MECH-BRAKES-REAR"},{"type":"labor_operation","code":"MECH-BRAKES-ALL"},{"type":"stage_row","category":"chassis","from_stage":"stock","to_stage":"refreshed","zone_pattern":"*"}],"target_choice":"alternatives_scope_unknown","parts_terms":["brake"]},{"id":"parking_brake","system":"brakes","pattern":"\\b(parking brake|e-?brake|emergency brake)\\b","targets":[{"type":"labor_operation","code":"MECH-EBRAKE-REBUILD"}],"target_choice":"single","parts_terms":[]},{"id":"seat_upholstery","system":"interior","pattern":"\\b(bolster|seat (tear|torn|split|crack\\w*|wear)|torn|split seam|upholster\\w*|seat cover\\w*)\\b","exclude":"\\breupholster(ed|y)\\b","targets":[{"type":"labor_operation","code":"INT-SEATS-RR"},{"type":"stage_row","category":"interior","from_stage":"needs_work","to_stage":"recovered","zone_pattern":"*"}],"target_choice":"alternatives_scope_unknown","parts_terms":["seat cover"]},{"id":"carpet","system":"interior","pattern":"\\bcarpet\\w*\\b","requires":"\\b(worn|stain\\w*|torn|faded|wear|damag\\w*)\\b","targets":[{"type":"labor_operation","code":"INT-CARPET-RR"}],"target_choice":"single","parts_terms":["carpet"]},{"id":"headliner","system":"interior","pattern":"\\bheadliner\\b","requires":"\\b(sag\\w*|torn|stain\\w*|droop\\w*|damag\\w*)\\b","targets":[{"type":"labor_operation","code":"INT-HEADLINER-RR"}],"target_choice":"single","parts_terms":["headliner"]},{"id":"dash","system":"interior","pattern":"\\b(dash|dashboard|dash pad)\\b","requires":"\\b(crack\\w*|warp\\w*|damag\\w*|split)\\b","targets":[{"type":"labor_operation","code":"INT-DASH-RR"}],"target_choice":"single","parts_terms":["dash pad"]},{"id":"windshield","system":"body","pattern":"\\bwindshield\\b","requires":"\\b(crack\\w*|chip\\w*|pit\\w*|delaminat\\w*)\\b","targets":[{"type":"labor_operation","code":"GLASS-WINDSHIELD"}],"target_choice":"single","parts_terms":["windshield"]},{"id":"cooling","system":"cooling","pattern":"\\b(radiator|overheat\\w*|coolant leak\\w*)\\b","requires":"\\b(leak\\w*|overheat\\w*|clog\\w*|damag\\w*|need\\w*)\\b","targets":[{"type":"labor_operation","code":"MECH-RADIATOR-RR"}],"target_choice":"single","parts_terms":["radiator"]},{"id":"gauges","system":"electrical","pattern":"\\b(gauges?|instrument cluster|speedometer|odometer)\\b","requires":"\\b(non-?functional|inoperative|not working|doesn['’]t work|broken|intermittent)\\b","targets":[{"type":"labor_operation","code":"ELEC-GAUGES"}],"target_choice":"single","parts_terms":["gauge"]},{"id":"wiring_repair","system":"electrical","pattern":"\\b(wiring|electrical (issue|gremlin|fault)\\w*)\\b","requires":"\\b(issue\\w*|fault\\w*|gremlin\\w*|damag\\w*|need\\w*|intermittent|non-?functional|inoperative)\\b","targets":[{"type":"stage_row","category":"electrical","from_stage":"partial","to_stage":"complete","zone_pattern":"*"}],"target_choice":"single","parts_terms":[]},{"id":"transmission","system":"drivetrain","pattern":"\\b(transmission|gearbox)\\b","requires":"\\b(slip\\w*|leak\\w*|grind\\w*|hard shift\\w*|need\\w*|rebuild)\\b","targets":[{"type":"stage_row","category":"powertrain","from_stage":"needs_work","to_stage":"trans_rebuilt","zone_pattern":"*"}],"target_choice":"single","parts_terms":[]},{"id":"tailshaft_seal","system":"drivetrain","pattern":"\\b(tail ?shaft|rear main) seal\\b","targets":[{"type":"labor_operation","code":"TRANS-TAILSHAFT-SEAL"}],"target_choice":"single","parts_terms":[]},{"id":"engine_health","system":"engine_bay","pattern":"\\b(smok\\w*|misfir\\w*|knock\\w*|blow-?by|low compression|burn\\w* oil)\\b","targets":[{"type":"stage_row","category":"powertrain","from_stage":"needs_work","to_stage":"rebuilt","zone_pattern":"*"}],"target_choice":"single","parts_terms":[]},{"id":"front_suspension","system":"suspension","pattern":"\\b(ball joints?|tie rods?|front end|steering play|wander\\w*|bushings?)\\b","requires":"\\b(worn|loose|play|need\\w*|wander\\w*|crack\\w*)\\b","targets":[{"type":"labor_operation","code":"MECH-SUSPENSION-FRONT"}],"target_choice":"single","parts_terms":["ball joint"]},{"id":"lights","system":"electrical","pattern":"\\b(headlights?|taillights?|tail lights?)\\b","requires":"\\b(crack\\w*|broken|inoperative|non-?functional|haz\\w*|out)\\b","targets":[{"type":"labor_operation","code":"ELEC-HEADLIGHTS"},{"type":"labor_operation","code":"ELEC-TAILLIGHTS"}],"target_choice":"alternatives_position_unknown","parts_terms":["headlight","taillight"]},{"id":"trim_exterior","system":"body","pattern":"\\b(grille|mirrors?|moldings?|mouldings?)\\b","requires":"\\b(crack\\w*|broken|missing|damag\\w*|pitt\\w*|dent\\w*)\\b","targets":[{"type":"labor_operation","code":"TRIM-GRILLE"},{"type":"labor_operation","code":"TRIM-MIRRORS"},{"type":"labor_operation","code":"TRIM-MOLDINGS-SIDE"}],"target_choice":"alternatives_part_unknown","parts_terms":["grille","molding"]}]}$json$::jsonb
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.listing_plan_question(text,text)', '99df494867769bf12929394ef6216558', '4500c6b8ef8cae5e4ff9a9c0718cc332', $live$
CREATE OR REPLACE FUNCTION public.listing_plan_question(p_kind text, p_text text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT CASE p_kind
    WHEN 'listing_statement' THEN 'Review this listing statement and inspect what it describes: '
    WHEN 'defect_or_condition' THEN 'Inspect and record whether this holds: '
    WHEN 'condition_summary' THEN 'Assess the stated condition summary against the vehicle: '
    WHEN 'reported_completed_work' THEN 'Verify the reported work (parts present, receipts, workmanship): '
    WHEN 'modification' THEN 'Verify the modification is present and record its installation quality: '
    WHEN 'document_or_title' THEN 'Sight the document or record and note what it shows: '
    WHEN 'odometer' THEN 'Record the odometer reading and check supporting documentation: '
    ELSE 'Inspect: ' END || p_text
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.listing_plan_re(text)', '569e396a7abdcf775c912c07213b009b', '0e6823145c65658bdbc3daad8b22eeff', $live$
CREATE OR REPLACE FUNCTION public.listing_plan_re(p_js text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT replace(p_js, '\b', '\y')
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.listing_plan_review_flags(text)', '2c08e37d2023be3adc984c3fd657489a', 'ab41a29e6b1cf85b4e98aec2345d1612', $live$
CREATE OR REPLACE FUNCTION public.listing_plan_review_flags(p_quote text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT to_jsonb(array_remove(ARRAY[
    CASE WHEN position('?' IN p_quote) > 0 THEN 'question_present' END,
    CASE WHEN p_quote ~* '\y(?:if|would|could|should|might|assuming)\y' THEN 'conditional_or_uncertain_language' END,
    CASE WHEN p_quote ~* '\y(?:no|not|never|without|unknown|unsure|don[''’]t)\y' THEN 'negation_or_unknown_language' END,
    CASE WHEN p_quote ~* '\y(?:these|those|all\s+of|million[- ]mile|run\s+forever|my\s+other)\y' THEN 'subject_scope_needs_review' END], NULL))
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.market_day_over_day(integer)', '0946f7e2aa7dbf4367610a92b859a22a', '07c53ac6b49ab57cebf98bd6bf51fecc', $live$
CREATE OR REPLACE FUNCTION public.market_day_over_day(p_limit integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH lim AS (SELECT least(greatest(coalesce(p_limit, 10), 1), 50) AS n),
  hd AS (SELECT max(day) AS d1 FROM public.market_source_days),
  hp AS (SELECT max(day) AS d0 FROM public.market_source_days, hd WHERE day < hd.d1),
  last_sale AS (
    SELECT source AS house, max(sale_date) AS last_sale_date
    FROM public.mv_family_sales WHERE sale_date <= current_date GROUP BY source
  ),
  sold_by_day AS (
    SELECT source AS house,
           count(*) FILTER (WHERE sale_date = current_date)     AS today,
           count(*) FILTER (WHERE sale_date = current_date - 1) AS yesterday,
           count(*) FILTER (WHERE sale_date = current_date - 2) AS day_before
    FROM public.mv_family_sales
    WHERE sale_date BETWEEN current_date - 2 AND current_date
    GROUP BY source
  ),
  houses AS (
    SELECT coalesce(t.house, t.display_name) AS house,
           sum(t.map_sales)::bigint AS map_sales, sum(t.map_sales - coalesce(p.map_sales, 0))::bigint AS d_map_sales,
           sum(t.sales_12m)::bigint AS sales_12m, sum(t.sales_12m - coalesce(p.sales_12m, 0))::bigint AS d_sales_12m,
           sum(t.landed_lots)::bigint AS landed_lots, sum(t.landed_lots - coalesce(p.landed_lots, 0))::bigint AS d_landed_lots
    FROM public.market_source_days t
    CROSS JOIN hd CROSS JOIN hp
    LEFT JOIN public.market_source_days p ON p.day = hp.d0 AND p.source_slug = t.source_slug
    WHERE t.day = hd.d1 AND t.house IS NOT NULL
    GROUP BY 1
  ),
  bd AS (SELECT max(day) AS d1 FROM public.market_brand_days),
  bp AS (SELECT max(day) AS d0 FROM public.market_brand_days, bd WHERE day < bd.d1),
  brands AS (
    SELECT t.brand, t.sold, t.sold - p.sold AS d_sold, t.usd - p.usd AS d_usd,
           t.sold_12m, t.sold_12m - p.sold_12m AS d_sold_12m
    FROM public.market_brand_days t CROSS JOIN bd CROSS JOIN bp
    JOIN public.market_brand_days p ON p.day = bp.d0 AND p.brand = t.brand
    WHERE t.day = bd.d1 AND t.sold IS DISTINCT FROM p.sold
  ),
  fd AS (SELECT max(day) AS d1 FROM public.market_family_days),
  fp AS (SELECT max(day) AS d0 FROM public.market_family_days, fd WHERE day < fd.d1),
  families AS (
    SELECT t.brand, t.family_key, t.family, t.sold, t.sold - p.sold AS d_sold,
           t.measured_sold_12m, t.measured_sold_12m - p.measured_sold_12m AS d_measured_sold_12m
    FROM public.market_family_days t CROSS JOIN fd CROSS JOIN fp
    JOIN public.market_family_days p ON p.day = fp.d0 AND p.brand = t.brand AND p.family_key = t.family_key
    WHERE t.day = fd.d1 AND t.sold IS DISTINCT FROM p.sold
  ),
  intake AS (
    SELECT source_key,
           sum(records) FILTER (WHERE hour >= date_trunc('day', now()))::bigint AS today,
           sum(records) FILTER (WHERE hour >= date_trunc('day', now()) - interval '1 day'
                                  AND hour <  date_trunc('day', now()))::bigint AS yesterday
    FROM public.market_source_hours
    WHERE hour >= date_trunc('day', now()) - interval '1 day'
    GROUP BY source_key
  )
  SELECT jsonb_build_object(
    'as_of', now(),
    'house_day', (SELECT d1 FROM hd), 'house_prev_day', (SELECT d0 FROM hp),
    'brand_day', (SELECT d1 FROM bd), 'brand_prev_day', (SELECT d0 FROM bp),
    'map_refreshed_at', (SELECT max(refreshed_at) FROM public.treemap_refreshes),
    'houses', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'house', h.house, 'map_sales', h.map_sales, 'd_map_sales', h.d_map_sales,
        'sales_12m', h.sales_12m, 'd_sales_12m', h.d_sales_12m,
        'landed_lots', h.landed_lots, 'd_landed_lots', h.d_landed_lots,
        'last_sale_date', ls.last_sale_date,
        'sold_today', coalesce(s.today, 0), 'sold_yesterday', coalesce(s.yesterday, 0), 'sold_day_before', coalesce(s.day_before, 0)
      ) ORDER BY h.map_sales DESC NULLS LAST)
      FROM houses h
      LEFT JOIN last_sale ls ON ls.house = h.house
      LEFT JOIN sold_by_day s ON s.house = h.house), '[]'::jsonb),
    'intake', coalesce((
      SELECT jsonb_agg(jsonb_build_object('source_key', source_key, 'today', coalesce(today, 0), 'yesterday', coalesce(yesterday, 0))
        ORDER BY coalesce(yesterday, 0) + coalesce(today, 0) DESC)
      FROM intake), '[]'::jsonb),
    'brands', coalesce((
      SELECT jsonb_agg(to_jsonb(b) ORDER BY abs(b.d_sold) DESC, b.brand)
      FROM (SELECT * FROM brands ORDER BY abs(d_sold) DESC, brand LIMIT (SELECT n FROM lim)) b), '[]'::jsonb),
    'families', coalesce((
      SELECT jsonb_agg(to_jsonb(f) ORDER BY abs(f.d_sold) DESC, f.brand, f.family_key)
      FROM (SELECT * FROM families ORDER BY abs(d_sold) DESC, brand, family_key LIMIT (SELECT n FROM lim)) f), '[]'::jsonb)
  )
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.observation_is_public(observation_kind,jsonb)', 'a19d4d1abf5af344878d05bf98be0f49', '13e704b2afa4665639ad7e5efcfb2c0b', $live$
CREATE OR REPLACE FUNCTION public.observation_is_public(p_kind observation_kind, p_data jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_text text;
BEGIN
  IF p_kind IS NULL OR p_kind NOT IN (
    'listing'::public.observation_kind,
    'sale_result'::public.observation_kind,
    'comment'::public.observation_kind,
    'bid'::public.observation_kind,
    'specification'::public.observation_kind,
    'condition'::public.observation_kind,
    'media'::public.observation_kind,
    'splice'::public.observation_kind
  ) THEN
    RETURN false;
  END IF;
  IF p_data IS NULL THEN
    RETURN true;
  END IF;
  v_text := p_data::text;
  IF v_text ~* '"(invoice_number|line_items|subtotal|tax|total_amount|receipt_id|file_url|receipt_type|vendor_address|client_billing|billing|billed_usd|paid_usd|cost_usd|price_usd|amount_usd|payment_method|payment|payments|amount_paid|balance_due|order_number|order_contents|order|client|correct_owner|prior_owner_id|correct_owner_discovered_person_id|customer_name|client_name|email|phone|total_?paid|balance_?remaining|full_?name|first_?name|last_?name|given_?name|family_?name|legal_?name|buyer_?name|seller_?name|owner_?name|person_?name|technician_?name|participant_?name|contact_?name)"\s*:' THEN
    RETURN false;
  END IF;
  IF p_kind IN ('condition'::public.observation_kind, 'media'::public.observation_kind)
     AND v_text ~* '(invoice|receipt|\$\s?[0-9])' THEN
    RETURN false;
  END IF;
  RETURN true;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.observation_source_label(uuid)', 'cb06c0ce930dbb394b4a4510c1bf2092', '0b5212d351db9ef66173d457ab12e258', $live$
CREATE OR REPLACE FUNCTION public.observation_source_label(p_source_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
    SELECT jsonb_build_object('slug', s.slug, 'label', coalesce(nullif(btrim(s.display_name), ''), s.slug))
    FROM public.observation_sources s WHERE s.id = p_source_id
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.popup_vehicle_intel(uuid,uuid,jsonb)', '26fdf6e2697b17625216f35e43c79b75', 'be638252a9090f657000abe10374dfde', $live$
CREATE OR REPLACE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid, p_auction_event_id uuid, p_request jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_now timestamptz := statement_timestamp();
  v_lot record;
  v_mode text := coalesce(p_request->>'knowledge_mode','current_recorded_state');
  v_filter text := coalesce(p_request->>'evidence_filter','all_discussion');
  v_offset integer := 0;
  v_hash text := p_request->>'snapshot_hash';
  v_event_to timestamptz;
  v_recorded_to timestamptz;
  v_from timestamptz;
  v_url text;
  v_aliases integer;
  v_result jsonb;
  v_value text;
  v_trajectory boolean := false;
  v_bucket timestamptz;
BEGIN
  IF p_request IS NULL OR jsonb_typeof(p_request) <> 'object' THEN
    RETURN jsonb_build_object('state','unavailable','reason','invalid_measurement_request');
  END IF;
  IF p_vehicle_id IS NULL OR p_auction_event_id IS NULL
    OR EXISTS(SELECT FROM jsonb_object_keys(p_request) k WHERE k NOT IN
      ('knowledge_mode','cutoff','event_cutoff','recorded_cutoff','offset','snapshot_hash','evidence_filter','include_trajectory','evidence_bucket'))
    OR (p_request ? 'knowledge_mode' AND (jsonb_typeof(p_request->'knowledge_mode') <> 'string'
      OR v_mode NOT IN ('current_recorded_state','recorded_input_reconstruction')))
    OR (p_request ? 'evidence_filter' AND (jsonb_typeof(p_request->'evidence_filter') <> 'string'
      OR v_filter NOT IN ('all_discussion','text','media_only','no_captured_content')))
    OR (p_request ? 'include_trajectory' AND jsonb_typeof(p_request->'include_trajectory') <> 'boolean')
    OR (p_request ? 'offset' AND (jsonb_typeof(p_request->'offset') <> 'number'
      OR NOT pg_input_is_valid(p_request->>'offset','integer')))
    OR (p_request ? 'snapshot_hash' AND (jsonb_typeof(p_request->'snapshot_hash') <> 'string'
      OR v_hash !~ '^[0-9a-f]{32}$')) THEN
    RETURN jsonb_build_object('state','unavailable','reason','invalid_measurement_request');
  END IF;
  v_trajectory := coalesce((p_request->>'include_trajectory')::boolean,false);
  IF p_request ? 'evidence_bucket' AND NOT v_trajectory THEN
    RETURN jsonb_build_object('state','unavailable','reason','trajectory_required_for_bucket');
  END IF;
  v_offset := coalesce((p_request->>'offset')::integer,0);
  IF v_offset < 0 OR v_offset > 5000 OR (v_offset > 0 AND v_hash IS NULL) THEN
    RETURN jsonb_build_object('state','unavailable','reason','invalid_evidence_continuation');
  END IF;
  -- All clocks must be finite, explicitly zoned instants. No natural-language timestamp parsing.
  FOREACH v_value IN ARRAY ARRAY['cutoff','event_cutoff','recorded_cutoff','evidence_bucket'] LOOP
    IF p_request ? v_value AND (jsonb_typeof(p_request->v_value) <> 'string'
      OR p_request->>v_value !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$'
      OR NOT pg_input_is_valid(p_request->>v_value,'timestamptz')) THEN
      RETURN jsonb_build_object('state','unavailable','reason','invalid_cutoff');
    END IF;
  END LOOP;
  SELECT e.id,e.vehicle_id,e.source_url,e.auction_end_date INTO v_lot
  FROM public.auction_events_canonical e JOIN public.vehicles v ON v.id=e.vehicle_id
  WHERE e.id=p_auction_event_id AND e.vehicle_id=p_vehicle_id AND e.source IN ('bat','bringatrailer')
    AND e.source_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
    AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND v.status IS DISTINCT FROM 'merged' AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('state','unavailable','reason','unknown_or_ineligible_episode');
  END IF;
  IF v_lot.auction_end_date IS NULL OR NOT isfinite(v_lot.auction_end_date) THEN
    RETURN jsonb_build_object('state','unavailable','reason','episode_close_unestablished');
  END IF;
  v_url := rtrim(v_lot.source_url,'/');
  SELECT count(*) INTO v_aliases FROM (
    SELECT e.id FROM public.auction_events_canonical e JOIN public.vehicles v ON v.id=e.vehicle_id
    WHERE e.source IN ('bat','bringatrailer') AND e.source_url IN (v_url,v_url||'/')
      AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.status IS DISTINCT FROM 'merged' AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    LIMIT 2
  ) aliases;
  IF v_aliases <> 1 THEN
    RETURN jsonb_build_object('state','unavailable','reason','ambiguous_source_episode');
  END IF;
  v_from := v_lot.auction_end_date-interval '14 days';
  IF v_mode='recorded_input_reconstruction' THEN
    IF NOT p_request ? 'cutoff' OR p_request ?| ARRAY['event_cutoff','recorded_cutoff'] THEN
      RETURN jsonb_build_object('state','unavailable','reason','reconstruction_cutoff_required');
    END IF;
    v_recorded_to := (p_request->>'cutoff')::timestamptz;
    v_event_to := least(v_recorded_to,v_lot.auction_end_date);
  ELSE
    IF p_request ? 'cutoff' OR ((p_request ?| ARRAY['event_cutoff','recorded_cutoff']) AND v_hash IS NULL)
      OR (v_hash IS NOT NULL AND NOT p_request ?& ARRAY['event_cutoff','recorded_cutoff']) THEN
      RETURN jsonb_build_object('state','unavailable','reason','pinned_evidence_cutoffs_required');
    END IF;
    v_recorded_to := coalesce((p_request->>'recorded_cutoff')::timestamptz,v_now);
    v_event_to := coalesce((p_request->>'event_cutoff')::timestamptz,least(v_now,v_lot.auction_end_date));
  END IF;
  IF NOT isfinite(v_recorded_to) OR NOT isfinite(v_event_to) OR v_recorded_to>v_now
    OR v_event_to>least(v_recorded_to,v_lot.auction_end_date) OR v_event_to<v_from THEN
    RETURN jsonb_build_object('state','unavailable','reason','cutoff_outside_episode_window');
  END IF;

  v_bucket := (p_request->>'evidence_bucket')::timestamptz;
  IF v_bucket IS NOT NULL AND (NOT isfinite(v_bucket) OR v_bucket<>date_trunc('hour',v_bucket)
    OR v_bucket>v_event_to OR v_bucket+interval '1 hour'<=v_from) THEN
    RETURN jsonb_build_object('state','unavailable','reason','invalid_trajectory_bucket');
  END IF;

  WITH held AS MATERIALIZED (
    SELECT c.id,c.vehicle_id,c.auction_event_id,c.comment_type,c.bid_amount,c.posted_at,c.created_at,
      c.is_seller,c.external_identity_id,c.comment_text,c.media_urls,c.bat_comment_id,c.source_url
    FROM public.auction_comments c WHERE c.auction_event_id=p_auction_event_id
    ORDER BY c.id LIMIT 5001
  ), audit AS MATERIALIZED (
    SELECT count(*) AS n,coalesce(sum(octet_length(comment_text)),0) AS text_bytes,
      coalesce(sum(cardinality(media_urls)),0) AS media_references,
      count(*) FILTER(WHERE vehicle_id IS DISTINCT FROM p_vehicle_id) AS parent_conflicts,
      count(*) FILTER(WHERE source_url IS NOT NULL AND (source_url !~ '^https://(www[.])?bringatrailer[.]com/listing/[a-z0-9-]+/?(#comment-[0-9]+)?$'
        OR rtrim(regexp_replace(regexp_replace(source_url,'^https://www[.]','https://'),'#comment-[0-9]+$',''),'/')<>v_url)) AS locator_conflicts
    FROM held
  ), measured AS MATERIALIZED (
    SELECT h.*,isfinite(h.posted_at) AND h.posted_at BETWEEN v_from AND v_event_to AS event_eligible,
      isfinite(h.created_at) AND h.created_at<=v_recorded_to AS recorded_eligible,
      h.bid_amount IS NULL AND h.comment_type IN
        ('question','answer','observation','seller_update','seller_response','expert_opinion') AS discussion,
      coalesce(h.comment_text ~ '[^[:space:]]',false) AS has_text,
      (SELECT count(*) FROM unnest(h.media_urls) u WHERE nullif(btrim(u),'') IS NOT NULL) AS media_links,
      char_length(h.comment_text) AS characters,
      regexp_count(h.comment_text,'[^[:space:]]+') AS whitespace_tokens,
      regexp_count(h.comment_text,'[?]') AS question_marks,
      h.comment_text ~* 'https?://' AS url_marker,
      h.comment_text ~* '[0-9]+([.][0-9]+)?[[:space:]]*(hp|bhp|psi|nm|kw|rpm|miles|mi|km|liters|litres|lbs|lb)([^[:alpha:]]|$)' AS numeric_unit_marker,
      i.id AS keyed_identity
    FROM held h LEFT JOIN public.external_identities i ON i.id=h.external_identity_id AND i.platform='bat'
    WHERE (SELECT n<=5000 AND text_bytes<=4194304 AND media_references<=10000
      AND parent_conflicts=0 AND locator_conflicts=0 FROM audit)
  ), eligible AS MATERIALIZED (
    SELECT * FROM measured WHERE event_eligible AND recorded_eligible AND discussion
  ), hourly AS MATERIALIZED (
    SELECT date_trunc('hour',posted_at) AS bucket_start,count(*) AS discussion_entries,
      count(*) FILTER(WHERE has_text) AS text_entries,
      count(*) FILTER(WHERE NOT has_text AND media_links>0) AS media_only_entries,
      count(*) FILTER(WHERE NOT has_text AND media_links=0) AS no_captured_content_entries,
      coalesce(sum(whitespace_tokens) FILTER(WHERE has_text),0) AS whitespace_tokens,
      count(*) FILTER(WHERE has_text AND question_marks>0) AS question_mark_entries,
      count(*) FILTER(WHERE has_text AND url_marker) AS url_marker_entries,
      count(*) FILTER(WHERE has_text AND numeric_unit_marker) AS numeric_unit_marker_entries,
      count(*) FILTER(WHERE is_seller IS TRUE) AS seller_flagged_entries,
      count(*) FILTER(WHERE is_seller IS NULL) AS unknown_seller_flag_entries,
      count(DISTINCT keyed_identity) AS keyed_participant_count,
      count(*) FILTER(WHERE keyed_identity IS NULL) AS unkeyed_participant_entries
    FROM eligible WHERE v_trajectory GROUP BY date_trunc('hour',posted_at)
  ), bucket_windows AS MATERIALIZED (
    SELECT b AS bucket_start,greatest(b,v_from) AS window_start,
      least(b+interval '1 hour',v_event_to) AS window_end,
      extract(epoch FROM least(b+interval '1 hour',v_event_to)-greatest(b,v_from)) AS window_seconds
    FROM generate_series(date_trunc('hour',v_from),date_trunc('hour',v_event_to),interval '1 hour') b
    WHERE v_trajectory
  ), trajectory AS MATERIALIZED (
    SELECT w.*,coalesce(h.discussion_entries,0) AS discussion_entries,
      coalesce(h.text_entries,0) AS text_entries,coalesce(h.media_only_entries,0) AS media_only_entries,
      coalesce(h.no_captured_content_entries,0) AS no_captured_content_entries,
      coalesce(h.whitespace_tokens,0) AS whitespace_tokens,
      coalesce(h.question_mark_entries,0) AS question_mark_entries,
      coalesce(h.url_marker_entries,0) AS url_marker_entries,
      coalesce(h.numeric_unit_marker_entries,0) AS numeric_unit_marker_entries,
      coalesce(h.seller_flagged_entries,0) AS seller_flagged_entries,
      coalesce(h.unknown_seller_flag_entries,0) AS unknown_seller_flag_entries,
      coalesce(h.keyed_participant_count,0) AS keyed_participant_count,
      coalesce(h.unkeyed_participant_entries,0) AS unkeyed_participant_entries,
      round(coalesce(h.discussion_entries,0)*3600.0/nullif(w.window_seconds,0),6) AS entries_per_window_hour,
      sum(coalesce(h.discussion_entries,0)) OVER(ORDER BY w.bucket_start) AS cumulative_discussion_entries
    FROM bucket_windows w LEFT JOIN hourly h USING(bucket_start)
  ), snapshot AS MATERIALIZED (
    SELECT md5((jsonb_build_object('method','auction_comment_surface','version',1,'vehicle',p_vehicle_id,
      'lot',p_auction_event_id,'url',v_url,'recorded_close',v_lot.auction_end_date,'mode',v_mode,
      'event_cutoff',v_event_to,'recorded_cutoff',v_recorded_to,'filter',v_filter,
      'source_rows',coalesce((SELECT jsonb_agg(to_jsonb(m) ORDER BY m.id) FROM measured m),'[]'::jsonb))
      ||CASE WHEN v_trajectory THEN jsonb_build_object('trajectory_method','auction_comment_hourly_v1')
        ELSE '{}'::jsonb END)::text) AS hash
  ), filtered AS MATERIALIZED (
    SELECT *,row_number() OVER(ORDER BY posted_at,id) AS ordinal FROM eligible
    WHERE (v_filter='all_discussion' OR (v_filter='text' AND has_text)
      OR (v_filter='media_only' AND NOT has_text AND media_links>0)
      OR (v_filter='no_captured_content' AND NOT has_text AND media_links=0))
      AND (v_bucket IS NULL OR date_trunc('hour',posted_at)=v_bucket)
  )
  SELECT CASE
    WHEN a.parent_conflicts>0 OR a.locator_conflicts>0 THEN
      jsonb_build_object('state','unavailable','reason','conflicting_comment_source_relation')
    WHEN a.n>5000 THEN jsonb_build_object('state','unavailable','reason','comment_input_limit_exceeded','truncated',true)
    WHEN a.text_bytes>4194304 OR a.media_references>10000 THEN
      jsonb_build_object('state','unavailable','reason','comment_input_size_exceeded','truncated',true)
    WHEN v_hash IS NOT NULL AND v_hash<>s.hash THEN
      jsonb_build_object('state','unavailable','reason','evidence_snapshot_changed')
    ELSE jsonb_build_object('contract_version',1,'state','partial','reason','retained_keyed_inputs_only',
      'method_id','auction_comment_surface','method_version',1,'knowledge_mode',v_mode,
      'vehicle_id',p_vehicle_id,'auction_event_id',p_auction_event_id,'source_url',v_url||'/',
      'measured_at',v_now,'event_cutoff',v_event_to,'recorded_cutoff',v_recorded_to,
      'close_at_as_currently_recorded',v_lot.auction_end_date,'window_from',v_from,
      'window_basis','recorded_close_minus_14_days_not_observed_opening',
      'historical_forecast_receipt',false,'complete_external_capture',false,'truncated',false,
      'units',jsonb_build_object('volume','retained_source_entries','tokens','whitespace_separated_runs',
        'characters','postgres_character_count','markers','literal_pattern_presence',
        'media','nonblank_stored_media_references_not_verified_assets',
        'expertise','unmeasured','literacy','unmeasured'),
      'pattern_profiles',jsonb_build_object('tokens','posix_nonspace_runs_v1',
        'questions','literal_ascii_question_mark_v1','urls','http_or_https_marker_v1',
        'numeric_units','english_automotive_unit_marker_v1'),
      'coverage',jsonb_build_object('keyed_source_rows',a.n,
        'unknown_event_time',(SELECT count(*) FROM measured WHERE posted_at IS NULL OR NOT isfinite(posted_at)),
        'unknown_recording_time',(SELECT count(*) FROM measured WHERE created_at IS NULL OR NOT isfinite(created_at)),
        'outside_event_window',(SELECT count(*) FROM measured WHERE event_eligible IS FALSE),
        'recorded_after_cutoff',(SELECT count(*) FROM measured WHERE event_eligible AND created_at>v_recorded_to),
        'source_bid_marked_rows',(SELECT count(*) FROM measured WHERE comment_type='bid' OR bid_amount IS NOT NULL),
        'other_source_labels',(SELECT count(*) FROM measured WHERE discussion IS NOT TRUE AND comment_type IS DISTINCT FROM 'bid' AND bid_amount IS NULL),
        'discussion_posted_by_cutoff',(SELECT count(*) FROM measured WHERE discussion AND event_eligible),
        'discussion_recorded_by_cutoff',(SELECT count(*) FROM eligible),
        'unkeyed_source_rows','not_assessed','semantic_classification','not_assessed'),
      'features',(SELECT jsonb_build_object('discussion_entries',count(*),
        'text_entries',count(*) FILTER(WHERE has_text),
        'media_only_entries',count(*) FILTER(WHERE NOT has_text AND media_links>0),
        'no_captured_text_or_media_entries',count(*) FILTER(WHERE NOT has_text AND media_links=0),
        'whitespace_tokens',coalesce(sum(whitespace_tokens) FILTER(WHERE has_text),0),
        'median_whitespace_tokens',percentile_cont(0.5) WITHIN GROUP(ORDER BY whitespace_tokens) FILTER(WHERE has_text),
        'question_mark_entries',count(*) FILTER(WHERE has_text AND question_marks>0),
        'question_mark_count',coalesce(sum(question_marks) FILTER(WHERE has_text),0),
        'url_marker_entries',count(*) FILTER(WHERE has_text AND url_marker),
        'numeric_unit_marker_entries',count(*) FILTER(WHERE has_text AND numeric_unit_marker),
        'seller_flagged_entries',count(*) FILTER(WHERE is_seller IS TRUE),
        'unknown_seller_flag_entries',count(*) FILTER(WHERE is_seller IS NULL),
        'keyed_participant_count',count(DISTINCT keyed_identity),
        'unkeyed_participant_entries',count(*) FILTER(WHERE keyed_identity IS NULL)) FROM eligible),
      'evidence',jsonb_build_object('snapshot_hash',s.hash,'offset',v_offset,'limit',20,'filter',v_filter,
        'matching_entries',(SELECT count(*) FROM filtered),
        'has_more',(SELECT count(*)>v_offset+20 FROM filtered),
        'next_offset',CASE WHEN (SELECT count(*)>v_offset+20 FROM filtered) THEN v_offset+20 END,
        'contributors',coalesce((SELECT jsonb_agg(jsonb_build_object('comment_id',f.id,
          'auction_event_id',f.auction_event_id,'vehicle_id',f.vehicle_id,'native_comment_id',f.bat_comment_id,
          'source_url',v_url||'/'||CASE WHEN f.bat_comment_id>0 THEN '#comment-'||f.bat_comment_id ELSE '' END,
          'source_locator_basis',CASE WHEN f.source_url IS NULL THEN 'typed_lot_relation_only' ELSE 'source_and_typed_lot_relation' END,
          'source_comment_type',f.comment_type,'is_seller',f.is_seller,'posted_at',f.posted_at,'db_recorded_at',f.created_at,
          'characters',CASE WHEN f.has_text THEN f.characters END,
          'whitespace_tokens',CASE WHEN f.has_text THEN f.whitespace_tokens END,
          'question_marks',CASE WHEN f.has_text THEN f.question_marks END,
          'url_marker',CASE WHEN f.has_text THEN f.url_marker END,
          'numeric_unit_marker',CASE WHEN f.has_text THEN f.numeric_unit_marker END,
          'external_identity_id',f.keyed_identity,'media_reference_count',f.media_links,
          'excerpt',CASE WHEN f.has_text THEN left(f.comment_text,600) END,
          'excerpt_truncated',coalesce(f.characters>600,false)) ORDER BY f.ordinal)
          FROM filtered f WHERE f.ordinal>v_offset AND f.ordinal<=v_offset+20),'[]'::jsonb)))
      ||CASE WHEN v_trajectory THEN jsonb_build_object('trajectory',jsonb_build_object(
        'contract_version',1,'method_id','auction_comment_hourly_v1','bucket_unit','UTC_hour',
        'nominal_bucket_seconds',3600,'event_time_basis','posted_at',
        'count_unit','retained_eligible_discussion_entries',
        'rate_basis','eligible_window_seconds_not_observed_capture_uptime',
        'zero_basis','zero_retained_eligible_entries_not_zero_external_activity',
        'participant_basis','distinct_keyed_platform_identities_per_bucket_not_additive_people',
        'buckets',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.bucket_start) FROM trajectory t),'[]'::jsonb)))
      ELSE '{}'::jsonb END
    END INTO v_result FROM audit a CROSS JOIN snapshot s;
  IF v_trajectory AND v_result->>'state'='partial' THEN
    v_result := jsonb_set(v_result,'{evidence,bucket_start}',coalesce(to_jsonb(v_bucket),'null'::jsonb));
  END IF;
  RETURN v_result;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.profile_money_flows_v1(uuid)', '6fdb503fcf79239ff6c53fce972f1e85', '96835ad56713ae9fcdfa93861646357f', $live$
CREATE OR REPLACE FUNCTION public.profile_money_flows_v1(p_user_id uuid)
 RETURNS TABLE(scope text, evidence_table text, evidence_id uuid, direction text, basis text, amount numeric, currency text, occurred_on date, counterparty text, vehicle_id uuid, organization_id uuid, flags text[], trusted boolean)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH viewer AS (
    SELECT coalesce((SELECT auth.uid()) = p_user_id, false) OR coalesce((SELECT auth.role()) = 'service_role', false) AS own),
  me AS (
    SELECT ARRAY[p.full_name, p.username] AS names FROM public.profiles p WHERE p.id = p_user_id),
  rc AS (
    SELECT r.*, coalesce(r.total_amount, r.total) AS amt,
           CASE WHEN r.vehicle_id IS NOT NULL THEN r.vehicle_id
                WHEN r.scope_type = 'vehicle' AND r.scope_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                  THEN r.scope_id::uuid END AS vid
    FROM public.receipts r
    WHERE r.user_id = p_user_id AND (SELECT own FROM viewer)
      AND r.is_superseded IS NOT TRUE AND r.duplicate_of IS NULL),
  receipt_rows AS (
    SELECT 'personal'::text AS scope, 'receipts'::text AS evidence_table, rc.id AS evidence_id,
           CASE WHEN rc.document_kind::text = 'vehicle_sale' THEN 'in'
                WHEN rc.document_kind::text IN ('tax_form', 'financial_statement', 'letter_notice') THEN 'not_a_flow'
                WHEN rc.document_kind::text IN ('vehicle_transaction', 'insurance_document') OR rc.document_kind IS NULL THEN 'unknown'
                ELSE 'out' END AS direction,
           CASE WHEN rc.document_kind::text = 'vehicle_sale' THEN 'sale_document_total' ELSE 'receipt_total' END AS basis,
           rc.amt AS amount,
           upper(nullif(btrim(rc.currency), '')) AS currency,
           coalesce(rc.receipt_date, rc.transaction_date, rc.purchase_date) AS occurred_on,
           rc.vendor_name AS counterparty, rc.vid AS vehicle_id, NULL::uuid AS organization_id,
           public.profile_vendor_name_flags_v1(rc.vendor_name, (SELECT names FROM me))
             || CASE WHEN rc.amt IS NULL OR rc.amt = 0 OR rc.amount_check::text = 'no_amount' THEN ARRAY['no_amount'] ELSE '{}'::text[] END
             || CASE WHEN rc.amt < 0 THEN ARRAY['negative_amount'] ELSE '{}'::text[] END
             || CASE WHEN rc.amount_check::text = 'implausible' THEN ARRAY['amount_implausible']
                     WHEN rc.amount_check IS NULL OR rc.amount_check::text = 'unchecked' THEN ARRAY['amount_unchecked'] ELSE '{}'::text[] END
             || CASE WHEN nullif(btrim(rc.currency), '') IS NULL THEN ARRAY['currency_unrecorded'] ELSE '{}'::text[] END AS flags
    FROM rc),
  payment_rows AS (
    SELECT 'personal', 'payment_events', pe.id,
           CASE WHEN pe.direction IN ('in', 'out') THEN pe.direction ELSE 'unknown' END,
           'payment', pe.amount_usd,
           'USD',  -- the column is amount_usd: the currency is part of the schema, not a guess
           (pe.paid_at AT TIME ZONE 'UTC')::date,
           pe.counterparty_name,
           CASE WHEN pe.scope_type = 'vehicle' THEN pe.scope_id END,
           coalesce(pe.counterparty_org_id, CASE WHEN pe.scope_type = 'org' THEN pe.scope_id END),
           CASE WHEN pe.source_observation_id IS NULL AND pe.source_url IS NULL THEN ARRAY['unsourced'] ELSE '{}'::text[] END
             || CASE WHEN pe.amount_usd IS NULL OR pe.amount_usd <= 0 THEN ARRAY['no_amount'] ELSE '{}'::text[] END
    FROM public.payment_events pe
    WHERE pe.user_id = p_user_id AND (SELECT own FROM viewer) AND pe.is_superseded IS NOT TRUE),
  -- A deal jacket is the user's own when the user created it; an organization's when it belongs to an organization the user is an
  -- active principal of. Never matched by a name (entity_owner is free text and two profiles are named Skylar).
  my_orgs AS (
    SELECT DISTINCT oc.organization_id FROM public.organization_contributors oc
    WHERE oc.user_id = p_user_id AND oc.status = 'active'
      AND oc.role IN ('owner', 'co_founder', 'board_member', 'manager', 'employee')),
  dj AS (
    SELECT d.*, CASE WHEN d.created_by = p_user_id THEN 'personal' ELSE 'organization' END AS jscope
    FROM public.deal_jackets d
    WHERE (SELECT own FROM viewer)
      AND (d.created_by = p_user_id OR d.organization_id IN (SELECT organization_id FROM my_orgs))),
  jacket_rows AS (
    SELECT dj.jscope, 'deal_jackets', dj.id, x.direction, x.basis, x.amount, NULL::text, x.on_date, NULL::text,
           dj.vehicle_id, dj.organization_id,
           ARRAY['currency_unrecorded'] || CASE WHEN x.amount <= 0 THEN ARRAY['no_amount'] ELSE '{}'::text[] END
    FROM dj CROSS JOIN LATERAL (VALUES
      ('out', 'acquisition_cost', coalesce(dj.total_initial_cost, dj.initial_cost), dj.acquisition_date),
      ('in', 'sale_buyer_paid', coalesce(dj.total_selling_price, dj.sale_price_inc_doc), dj.sold_date),
      ('in', 'sale_net_proceeds', dj.net_auction_proceeds, dj.sold_date),
      ('not_a_flow', 'gross_profit', dj.gross_profit, dj.sold_date)
    ) AS x(direction, basis, amount, on_date)
    WHERE x.amount IS NOT NULL)
  SELECT u.*, cardinality(u.flags) = 0 AS trusted
  FROM (SELECT * FROM receipt_rows UNION ALL SELECT * FROM payment_rows UNION ALL SELECT * FROM jacket_rows) AS u
  ORDER BY u.occurred_on NULLS LAST, u.evidence_table, u.evidence_id, u.basis;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.profile_vehicle_relationships_read_v1(uuid)', '50354207399833df21ee177a800092fb', 'fa7bcedf7f9c495a8187cb5507d88343', $live$
CREATE OR REPLACE FUNCTION public.profile_vehicle_relationships_read_v1(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH viewer AS (
    SELECT coalesce((SELECT auth.uid()) = p_user_id, false) OR coalesce((SELECT auth.role()) = 'service_role', false) AS own),
  -- A deal jacket is shown only when the account itself may read it (its creator, a public jacket, or an active
  -- member of the jacket's organization for a non-privileged one), mirroring the deal_jackets policies.
  e AS (SELECT ev.* FROM public._profile_vehicle_evidence_v1(p_user_id, NULL) ev
        WHERE ev.evidence_table <> 'deal_jackets'
           OR EXISTS (SELECT 1 FROM public.deal_jackets dj WHERE dj.id = ev.evidence_id
                        AND (dj.created_by = p_user_id OR dj.visibility::text = 'public'
                             OR (dj.visibility::text IN ('org', 'principals')
                                 AND dj.organization_id IN (SELECT oc.organization_id FROM public.organization_contributors oc
                                   WHERE oc.user_id = p_user_id AND oc.status = 'active'
                                     AND oc.role IN ('owner', 'admin', 'co_founder', 'board_member', 'manager', 'employee', 'technician')))))),
  c AS (SELECT * FROM public._profile_ownership_class_v1(p_user_id)),
  roles AS (
    SELECT e.vehicle_id,
           CASE WHEN e.signal LIKE 'owner\_%' THEN 'owner'
                WHEN e.signal LIKE 'contribution\_%' THEN 'contributor'
                WHEN e.signal = 'consigned' THEN 'consignment_agent'
                WHEN e.signal = 'org_inventory' THEN 'organization_inventory'
                WHEN e.signal = 'org_past_inventory' THEN 'organization_past_inventory'
                WHEN e.signal = 'org_custody' THEN 'custody' END AS role,
           e.organization_id,
           max(e.confidence) AS confidence,
           count(*) AS evidence_count,
           jsonb_agg(DISTINCT e.kind ORDER BY e.kind) AS kinds,
           jsonb_agg(e.evidence_table || ':' || e.evidence_id ORDER BY e.evidence_table, e.evidence_id) AS ids,
           bool_and(e.evidence_table = 'organization_vehicles') AS public_ids,
           min(e.observed_at) AS first_at, max(e.observed_at) AS last_at
    FROM e WHERE e.signal NOT IN ('conflict', 'denial', 'assertion')
    GROUP BY 1, 2, 3),
  veh AS (
    SELECT v.id, v.year, v.make, v.model, v.is_public, v.owner_id = p_user_id AS owner_id_is_user, v.entry_type
    FROM public.vehicles v WHERE v.id IN (SELECT DISTINCT e.vehicle_id FROM e)),
  per_vehicle AS (
    SELECT veh.id, veh.year,
           jsonb_build_object(
             'vehicle_id', veh.id, 'year', veh.year, 'make', veh.make, 'model', veh.model,
             -- A visitor sees owner only when a title backs it; a private purchase, payment or jacket stays unresolved.
             'ownership_class', CASE WHEN (SELECT own FROM viewer) THEN c.ownership_class
                                     WHEN c.ownership_class = 'contributor' THEN c.ownership_class
                                     WHEN c.ownership_class = 'owner' AND c.owner_ids::text LIKE '%ownership_verifications:%' THEN 'owner'
                                     ELSE 'unresolved' END,
             'ownership_confidence', CASE WHEN (SELECT own FROM viewer) OR c.ownership_class = 'contributor'
                                            OR (c.ownership_class = 'owner' AND c.owner_ids::text LIKE '%ownership_verifications:%')
                                          THEN c.confidence END,
             'roles', (SELECT jsonb_agg(jsonb_build_object(
                         'role', r.role, 'organization_id', r.organization_id, 'confidence', r.confidence,
                         'evidence_count', r.evidence_count, 'evidence_kinds', r.kinds,
                         'evidence_ids', CASE WHEN (SELECT own FROM viewer) OR r.public_ids THEN
                                           CASE WHEN r.role = 'contributor' AND r.evidence_count > 50
                                                THEN NULL ELSE r.ids END END,
                         'evidence_ids_via', CASE WHEN r.role = 'contributor' AND r.evidence_count > 50 AND (SELECT own FROM viewer)
                                                  THEN '_profile_vehicle_evidence_v1(user, vehicle)' END,
                         'first_at', r.first_at, 'last_at', r.last_at)
                       ORDER BY r.role, r.organization_id NULLS FIRST)
                       FROM roles r WHERE r.vehicle_id = veh.id
                         AND ((SELECT own FROM viewer)
                              OR r.role = 'contributor'
                              -- visitors see an organization role only from a public organization link, never from a jacket
                              OR (r.role IN ('organization_inventory', 'custody') AND r.kinds ? 'org_link')
                              OR (r.role = 'owner' AND r.kinds ? 'title_verification'))),
             'conflicts', CASE WHEN (SELECT own FROM viewer) THEN c.conflict_ids END,
             'denials', CASE WHEN (SELECT own FROM viewer) THEN c.denial_ids END,
             'asserted', CASE WHEN (SELECT own FROM viewer) THEN
                           jsonb_build_object('owner_id_is_user', coalesce(veh.owner_id_is_user, false), 'entry_type', veh.entry_type) END
           ) AS j
    FROM veh LEFT JOIN c ON c.vehicle_id = veh.id
    WHERE (SELECT own FROM viewer) OR veh.is_public IS TRUE)
  SELECT jsonb_build_object(
    'function', 'profile_vehicle_relationships_read', 'version', 1, 'user_id', p_user_id,
    'evidence_visible', (SELECT own FROM viewer),
    'class_counts', (SELECT jsonb_object_agg(k, n ORDER BY k) FROM (
                       SELECT (p.j ->> 'ownership_class') AS k, count(*) AS n FROM per_vehicle p GROUP BY 1) s),
    'vehicles', (SELECT jsonb_agg(p.j ORDER BY p.year NULLS LAST, p.id) FROM per_vehicle p),
    'rule', 'Roles come from evidence rows only (see _profile_vehicle_evidence_v1). vehicles.owner_id and entry_type are shown under asserted and never count as evidence. Owner needs a title, purchase record or own deal jacket; photos or creating the record make a contributor; anything pointing at ownership without proof is a conflict and leaves the vehicle ambiguous.')
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.read_vehicle_taxonomy_fold(uuid)', 'af468e6880e0dc0d8c3d732ca1df5fd3', 'e18f0cdf98b4265980e6937e0d9f2b01', $live$
CREATE OR REPLACE FUNCTION public.read_vehicle_taxonomy_fold(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '5s'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH existing(fold) AS MATERIALIZED (
 WITH existing AS MATERIALIZED (
 SELECT coalesce((SELECT jsonb_build_object('vehicle_id',q.vehicle_id,'receipt_id',r.id,'receipt',r.receipt,
  'computed_at',r.computed_at,'last_verified_at',q.last_verified_at,'last_error',q.last_error,
  'stale',q.next_due_at IS NOT NULL OR q.last_error IS NOT NULL OR q.last_receipt_id IS NULL
     OR q.generation<>(SELECT generation FROM public.vehicle_taxonomy_replay_state WHERE id)
     OR v.deleted_at IS NOT NULL OR v.status IS NOT DISTINCT FROM 'merged'
     OR EXISTS(SELECT 1 FROM public.vehicle_taxonomy_invalidations WHERE vehicle_id=q.vehicle_id)
     OR row(v.canonical_body_style,v.canonical_vehicle_type) IS DISTINCT FROM row(r.canonical_body_style,r.canonical_vehicle_type),
  'canonical_columns_match',r.id IS NOT NULL AND row(v.canonical_body_style,v.canonical_vehicle_type) IS NOT DISTINCT FROM row(r.canonical_body_style,r.canonical_vehicle_type),
  'factory_reference',jsonb_build_object('status',coalesce(work.status,'not_queued'),
   'reason',work.last_error,'observation_id',o.id,'ingested_at',o.ingested_at,'verified_at',work.completed_at,
   'supporting_taxonomy_revision_id',o.source_vin_taxonomy_revision_id::text,
   'receipt',o.structured_data->'vin_reference_receipt','physical_configuration_verified',false,
   'stale',work.status IS DISTINCT FROM 'done' OR NOT public.vin_reference_result_matches(r.id,o.id)
    OR NOT public.vin_reference_is_current(r.id) OR q.next_due_at IS NOT NULL OR q.last_error IS NOT NULL
    OR q.generation<>(SELECT generation FROM public.vehicle_taxonomy_replay_state WHERE id)
    OR EXISTS(SELECT 1 FROM public.vehicle_taxonomy_invalidations WHERE vehicle_id=q.vehicle_id)))
 FROM public.vehicle_taxonomy_recompute_queue q LEFT JOIN public.vehicle_taxonomy_revisions r ON r.id=q.last_receipt_id
 JOIN public.vehicles v ON v.id=q.vehicle_id LEFT JOIN public.vin_reference_intake_queue work ON work.revision_id=r.id
 LEFT JOIN public.vehicle_observations o ON o.id=work.observation_id WHERE q.vehicle_id=$1),
 jsonb_build_object('status','not_queued','stale',true)) AS fold),
 source AS MATERIALIZED (
  SELECT fold,fold#>'{factory_reference,receipt}' AS receipt,
   fold#>>'{factory_reference,receipt,fields,DisplacementL}' AS raw_liters FROM existing
 ), typed AS MATERIALIZED (
  SELECT *,CASE WHEN receipt#>'{fields,DisplacementL}' IS NOT NULL
    AND jsonb_typeof(receipt#>'{fields,DisplacementL}')='string'
    AND length(raw_liters)<=64 AND raw_liters ~ '^[0-9]+(\.[0-9]+)?$'
    THEN raw_liters::numeric END AS liters FROM source
 ), property AS MATERIALIZED (
  SELECT id FROM public.observation_properties
  WHERE property_key='engine_displacement_l' AND namespace='core' AND deprecated_at IS NULL
   AND data_type='numeric' AND unit='liters' AND verification_scope='class'
   AND cardinality='single' AND applies_to_kinds=ARRAY['specification']::public.observation_kind[]
 )
 SELECT CASE WHEN NOT fold ? 'factory_reference' THEN fold ELSE
  jsonb_set(fold,'{factory_reference,property_projections}',
   CASE WHEN fold#>'{factory_reference,stale}'='false'::jsonb AND liters>0
    AND receipt->>'role'='factory_reference'
    AND receipt->>'method'='protected_retained_vin_reference_v1'
    AND receipt->'physical_configuration_verified'='false'::jsonb
    AND EXISTS(SELECT 1 FROM property)
   THEN jsonb_build_object('engine_displacement_l',jsonb_build_object(
    'property_id',(SELECT id FROM property),'property_key','engine_displacement_l',
    'value',liters,'data_type','numeric','unit','liters','verification_scope','class',
    'claim_role','factory_reference','physical_configuration_verified',false,
    'source_field','DisplacementL','source_value',raw_liters,
    'source_observation_id',fold#>'{factory_reference,observation_id}',
    'supporting_taxonomy_revision_id',fold#>'{factory_reference,supporting_taxonomy_revision_id}',
    'source_sha256',receipt->'source_sha256','source_recorded_at',receipt->'source_recorded_at',
    'recorded_clock_basis',receipt->'recorded_clock_basis',
    'ingested_at',fold#>'{factory_reference,ingested_at}'))
   ELSE '{}'::jsonb END) END FROM typed
 ), source AS MATERIALIZED (
  SELECT fold,fold#>'{factory_reference,receipt}' receipt,
   fold#>>'{factory_reference,receipt,fields,EngineConfiguration}' raw_configuration FROM existing
 ), property AS MATERIALIZED (
  SELECT id FROM public.observation_properties WHERE namespace='core'
   AND property_key='engine_configuration' AND deprecated_at IS NULL
   AND data_type='string' AND unit IS NULL AND verification_scope='class'
   AND cardinality='single' AND applies_to_kinds=ARRAY['specification']::public.observation_kind[]
 )
 SELECT CASE WHEN NOT fold ? 'factory_reference' THEN fold ELSE
  jsonb_set(fold,'{factory_reference,property_projections}',
   coalesce(fold#>'{factory_reference,property_projections}','{}'::jsonb) ||
   CASE WHEN fold#>'{factory_reference,stale}'='false'::jsonb
    AND receipt->>'role'='factory_reference' AND receipt->>'method'='protected_retained_vin_reference_v1'
    AND receipt->'physical_configuration_verified'='false'::jsonb
    AND jsonb_typeof(receipt#>'{fields,EngineConfiguration}')='string'
    AND length(raw_configuration)<=500 AND btrim(raw_configuration)<>''
    AND raw_configuration !~* '^(N/?A|Not Applicable|Not Available|Not Reported|Unknown|0( - Not Applicable)?)$'
    AND EXISTS(SELECT 1 FROM property)
   THEN jsonb_build_object('engine_configuration',jsonb_build_object(
    'property_id',(SELECT id FROM property),'property_key','engine_configuration',
    'value',raw_configuration,'data_type','string','unit',NULL,'verification_scope','class',
    'claim_role','factory_reference','physical_configuration_verified',false,
    'source_field','EngineConfiguration','source_value',raw_configuration,
    'source_observation_id',fold#>'{factory_reference,observation_id}',
    'supporting_taxonomy_revision_id',fold#>'{factory_reference,supporting_taxonomy_revision_id}',
    'source_sha256',receipt->'source_sha256','source_recorded_at',receipt->'source_recorded_at',
    'recorded_clock_basis',receipt->'recorded_clock_basis','ingested_at',fold#>'{factory_reference,ingested_at}'))
   ELSE '{}'::jsonb END) END FROM source
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.reader_lineage(text)', '1833381721264e1fbfa1e971ab9f563b', '2128d6ee68f908b1bca0b52910f4f29d', $live$
CREATE OR REPLACE FUNCTION public.reader_lineage(p_agent_model text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
    SELECT lower(m.provider)
      FROM public.model_registry m
     WHERE m.slug = btrim(p_agent_model)
       AND m.caller_kind IN ('platform', 'user_byok')
       AND nullif(btrim(m.provider), '') IS NOT NULL AND lower(m.provider) <> 'unknown'
     LIMIT 1
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.resolve_vehicle_identity_marks(text,text,integer,text,text,text)', 'dcb1d565c4674131fe7ad2159d34a46a', 'babc7a7191889253616c6281f644dcf3', $live$
CREATE OR REPLACE FUNCTION public.resolve_vehicle_identity_marks(p_brand text, p_family text DEFAULT NULL::text, p_year integer DEFAULT NULL::integer, p_series text DEFAULT NULL::text, p_trim text DEFAULT NULL::text, p_body text DEFAULT NULL::text)
 RETURNS SETOF vehicle_identity_marks
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN QUERY
  WITH args AS (
    SELECT
      nullif(btrim(p_brand), '') AS brand,
      nullif(btrim(p_family), '') AS family,
      p_year AS yr,
      nullif(btrim(p_series), '') AS series,
      nullif(btrim(p_trim), '') AS trim_pkg,
      nullif(btrim(p_body), '') AS body
  )
  SELECT m.*
  FROM public.vehicle_identity_marks m
  CROSS JOIN args a
  WHERE m.vetted = true
    -- uncoded_badge_rule_v1: a series or trim badge naming neither a series code nor a trim package is a brand-wide
    -- mark; it cannot be asserted as this vehicle's series or trim.
    AND NOT (m.mark_kind IN ('series_badge', 'trim_badge') AND m.series_code IS NULL AND m.trim_package IS NULL)
    AND a.brand IS NOT NULL
    AND lower(m.brand) = lower(a.brand)
    AND (
      a.family IS NULL
      OR m.family IS NULL
      OR lower(m.family) = lower(a.family)
      OR lower(coalesce(m.series_code, '')) = lower(a.family)
      OR position(lower(m.family) in lower(a.family)) > 0
      OR (
        lower(m.family) = 'pickup'
        AND (
          lower(a.family) IN (
            'c10', 'k10', 'c20', 'k20', 'c30', 'k30', 'r10', 'v10', 'r20', 'v20',
            '3100', '3600', '3800', 'apache', 'cameo', 'silverado',
            'c1500', 'k1500', 'c2500', 'k2500', 'c3500', 'k3500',
            'sierra', 'syclone', 's10', 's-10', 'sonoma', 'caballero',
            'f-1', 'f-100', 'f-150', 'f-250', 'f-350', 'f-450',
            'power wagon', 'd100', 'd150', 'w100', 'w150', 'w200', 'c/k'
          )
          OR lower(a.family) ~ '\y(pickup|c10|k10|c20|k20|c30|k30|3100|3600|apache|cameo|silverado|c1500|k1500|sierra|syclone|f-100|f-150|f-250|f-350|power wagon)\y'
        )
      )
    )
    AND (a.yr IS NULL OR (a.yr >= m.year_start AND a.yr <= m.year_end))
    AND (
      m.series_code IS NULL
      OR (
        a.series IS NOT NULL
        AND (
          lower(m.series_code) = lower(a.series)
          OR position(lower(m.series_code) in lower(a.series)) > 0
          OR (lower(a.series) = 'k10' AND lower(m.series_code) = 'c10')
          OR (lower(a.series) = 'k20' AND lower(m.series_code) = 'c20')
          OR (lower(a.series) = 'k30' AND lower(m.series_code) = 'c30')
          OR (lower(a.series) = 'k1500' AND lower(m.series_code) = 'c1500')
        )
      )
      OR (
        a.family IS NOT NULL
        AND (
          lower(m.series_code) = lower(a.family)
          OR position(lower(m.series_code) in lower(a.family)) > 0
          OR (lower(a.family) = 'k10' AND lower(m.series_code) = 'c10')
          OR (lower(a.family) = 'k20' AND lower(m.series_code) = 'c20')
          OR (lower(a.family) = 'k30' AND lower(m.series_code) = 'c30')
          OR (lower(a.family) = 'k1500' AND lower(m.series_code) = 'c1500')
        )
      )
      OR (
        a.series IS NULL
        AND a.trim_pkg IS NULL
        AND a.body IS NULL
        AND lower(coalesce(a.family, '')) IN ('', 'pickup', 'c/k')
      )
    )
    AND (
      m.trim_package IS NULL
      OR (
        a.trim_pkg IS NOT NULL
        AND (
          lower(m.trim_package) = lower(a.trim_pkg)
          OR lower(regexp_replace(m.trim_package, '\s*\(.*$', '')) = lower(a.trim_pkg)
        )
      )
      OR (
        a.trim_pkg IS NULL
        AND a.family IS NOT NULL
        AND (
          (
            position(lower(m.trim_package) in lower(a.family)) > 0
            AND NOT (lower(m.trim_package) = 'cheyenne' AND position('cheyenne super' in lower(a.family)) > 0)
            AND NOT (lower(m.trim_package) = 'custom' AND (position('custom deluxe' in lower(a.family)) > 0 OR position('super custom' in lower(a.family)) > 0))
            AND NOT (lower(m.trim_package) = 'sierra' AND (position('sierra grande' in lower(a.family)) > 0 OR position('sierra classic' in lower(a.family)) > 0 OR position('high sierra' in lower(a.family)) > 0))
          )
        )
      )
      OR (
        a.series IS NULL
        AND a.trim_pkg IS NULL
        AND a.body IS NULL
        AND lower(coalesce(a.family, '')) IN ('', 'pickup', 'c/k')
      )
    )
    AND (
      m.body_style IS NULL
      OR (
        a.body IS NOT NULL
        AND (
          lower(m.body_style) = lower(a.body)
          OR position(lower(m.body_style) in lower(a.body)) > 0
          OR position(lower(a.body) in lower(m.body_style)) > 0
        )
      )
      OR (
        a.body IS NULL
        AND a.family IS NOT NULL
        AND position(lower(m.body_style) in lower(a.family)) > 0
      )
      OR (
        a.series IS NULL
        AND a.trim_pkg IS NULL
        AND a.body IS NULL
        AND lower(coalesce(a.family, '')) IN ('', 'pickup', 'c/k')
      )
    )
  ORDER BY
    (m.trim_package IS NOT NULL) DESC,
    (m.series_code IS NOT NULL) DESC,
    (m.body_style IS NOT NULL) DESC,
    (m.family IS NOT NULL) DESC,
    (m.year_end - m.year_start) ASC,
    m.year_start DESC;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.retained_craigslist_odometer_matches(vehicle_observations,vehicle_observations)', '8c793d7bc85917241a946c65bd714fdf', '20ae00c813101f0efd17dbc09439de2d', $live$
CREATE OR REPLACE FUNCTION public.retained_craigslist_odometer_matches(p vehicle_observations, o vehicle_observations)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN coalesce(public.retained_craigslist_odometer_value_matches(p,o)
    AND public.observation_is_public(p.kind,p.structured_data)
    AND EXISTS(SELECT FROM public.vehicles v WHERE v.id=p.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item')
    AND EXISTS(SELECT FROM public.observation_sources s WHERE s.id=p.source_id AND s.slug='craigslist' AND 'listing'=ANY(s.supported_observations))
    AND EXISTS(SELECT FROM public.observation_properties r WHERE r.id=o.property_id AND r.property_key='mileage_miles' AND r.namespace='core' AND r.label='Odometer Reading (mi)' AND r.data_type='integer'
      AND r.unit='miles' AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL AND 'listing'=ANY(r.applies_to_kinds)),false);
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.retained_craigslist_year_matches(vehicle_observations,vehicle_observations)', 'fa4521449ed7592a3bc6ae05319660bf', '4762386ee4c6087078f219a9348fa48a', $live$
CREATE OR REPLACE FUNCTION public.retained_craigslist_year_matches(p vehicle_observations, o vehicle_observations)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN coalesce(public.retained_craigslist_year_value_matches(p,o)
    AND public.observation_is_public(p.kind,p.structured_data)
    AND EXISTS(SELECT FROM public.vehicles v WHERE v.id=p.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item')
    AND EXISTS(SELECT FROM public.observation_sources s WHERE s.id=p.source_id AND s.slug='craigslist' AND 'listing'=ANY(s.supported_observations))
    AND EXISTS(SELECT FROM public.observation_properties r WHERE r.id=o.property_id AND r.property_key='year' AND r.namespace='core' AND r.label='Model Year' AND r.data_type='integer'
      AND r.unit IS NULL AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL AND 'listing'=ANY(r.applies_to_kinds)),false);
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.retained_description_identity_matches(vehicle_observations,vehicle_observations)', '1baa74cb493c5159b509c287969ac17e', '4c9944cfeef4393864aff9bf602f332b', $live$
CREATE OR REPLACE FUNCTION public.retained_description_identity_matches(p vehicle_observations, o vehicle_observations)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN coalesce(public.retained_description_identity_value_matches(p,o) AND public.observation_is_public(p.kind,p.structured_data)
    AND EXISTS(SELECT FROM public.vehicles v WHERE v.id=p.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item')
    AND EXISTS(SELECT FROM public.observation_sources s WHERE s.id=p.source_id AND s.slug='bat' AND 'specification'=ANY(s.supported_observations))
    AND EXISTS(SELECT FROM public.observation_properties r WHERE r.id=o.property_id AND r.property_key=o.structured_data->>'property_key' AND r.property_key IN('make','model') AND r.namespace='core' AND r.label=CASE r.property_key WHEN 'make' THEN 'Make' ELSE 'Model' END AND r.data_type='string'
      AND r.unit IS NULL AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL AND 'specification'=ANY(r.applies_to_kinds)),false);
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.retained_description_presentation_witness(text,text)', 'aa2c5bbd33f7af47d73af58ad23ae8d7', '1451b19120c3c7fe9379444fd2b8f719', $live$
CREATE OR REPLACE FUNCTION public.retained_description_presentation_witness(p_key text, p_text text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
DECLARE sentence text;finish text[];interior text[];drive text[];value text;w jsonb;route text[];selectable boolean;qualified_text text;
BEGIN
 IF p_key NOT IN('interior_color','exterior_color','drivetrain_layout') OR p_text IS NULL OR octet_length(p_text)<100 OR octet_length(p_text)>32000 THEN RETURN NULL;END IF;
 FOR sentence IN SELECT btrim(t,E' \t\r\n') FROM regexp_split_to_table(p_text,E'(?<=[.!?])[ \t\r\n]+|[\r\n]+')t LOOP
  IF p_key='drivetrain_layout' THEN
   finish:=NULL; interior:=NULL;
   route:=regexp_match(sentence,'^(?:Power is (?:sent|delivered|routed)|The \d+(?:\.\d+)?(?:-lit(?:er|re)|ci) (?:V\d{1,2}|inline[- ](?:four|six|\d)|flat[- ](?:four|six|\d)) (?:routes|sends|delivers) power) to (?:the )?','i');
   drive:=CASE WHEN route IS NOT NULL THEN regexp_match(substr(sentence,length(route[1])+1),'^(rear or all four|rear|front) wheels?\y','i') END;
   selectable:=lower(drive[1])='rear or all four';
   IF selectable AND (sentence !~* '\y(dual[- ]range|two[- ]speed|2[- ]speed|part[- ]time) transfer case\y'
    OR sentence ~* '\y(if|when|only|all[- ]wheel|AWD|front[- ]wheel)\y') THEN RETURN NULL;END IF;
   IF NOT coalesce(selectable,false) AND (sentence ~* '^Power is (sent|delivered|routed)\y' OR route IS NOT NULL) AND drive IS NULL THEN RETURN NULL;END IF;
   value:=CASE WHEN drive IS NULL THEN NULL WHEN selectable THEN '4WD' WHEN lower(drive[1])='rear' THEN 'RWD' ELSE 'FWD' END;
  ELSE
   route:=NULL; drive:=NULL; selectable:=NULL;
   finish:=regexp_match(sentence,'(?:^(?:Finished|The (?:car|truck|vehicle|motorcycle|bike) is (?:finished|refinished)|It is (?:finished|refinished)) in ([A-Za-z][A-Za-z0-9 /()''-]{0,79}?) over ([A-Za-z][A-Za-z0-9 /()''-]{0,79}?) (leather|vinyl|cloth)(?=[ ,.;]|$)){1,1}?','i');
   IF p_key='interior_color' AND finish IS NULL THEN
    interior:=regexp_match(sentence,'(?:^The (?:cabin|interior|seats) (?:is|are) (?:trimmed|upholstered|finished) in ([A-Za-z][A-Za-z0-9 /()''-]{0,79}?) (leather|vinyl|cloth)(?=[ ,.;]|$)){1,1}?','i');
   ELSE
    interior:=NULL;
   END IF;
   value:=CASE WHEN p_key='exterior_color' THEN finish[1] ELSE coalesce(finish[2],interior[1]) END;
  END IF;
  IF value IS NULL THEN CONTINUE;END IF;
  qualified_text:=CASE WHEN p_key='drivetrain_layout' AND selectable THEN regexp_replace(sentence,'\yrear or all four wheels?\y','selectable wheels','i') ELSE sentence END;
  IF octet_length(sentence)>500 OR qualified_text ~* '\y(unknown|unspecified|not|no|without|or|would|could|might|may|should|planned|proposed|intend|originally|previously|formerly|removed|spare|uninstalled|other|another)\y|["“”]'
   OR value<>btrim(value,E' \t\r\n') OR value ~* '\yand\y' THEN RETURN NULL;END IF;
  IF p_key='drivetrain_layout' AND NOT coalesce(selectable,false) AND (sentence ~* '\y(if|when|only|transfer case|all four|all[- ]wheel|four[- ]wheel|AWD|4WD)\y'
   OR (value='RWD' AND sentence ~* '\yfront\y') OR (value='FWD' AND sentence ~* '\yrear\y')) THEN RETURN NULL;END IF;
  IF w IS NOT NULL AND w->>'value'<>value THEN RETURN NULL;END IF;
  IF w IS NULL THEN w:=jsonb_build_object('source_value',sentence,'value',value);END IF;
 END LOOP;RETURN w;
END $function$
$live$);

SELECT pg_temp.swap_definition('public.retained_description_property_matches(vehicle_observations,vehicle_observations)', '087b07e89f4cd85498342a377fc9b658', 'fc6baf741a36eee651f28c5baf361ead', $live$
CREATE OR REPLACE FUNCTION public.retained_description_property_matches(p vehicle_observations, o vehicle_observations)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT coalesce(public.retained_description_property_value_matches(p,o)
  AND EXISTS(SELECT FROM public.vehicles v WHERE v.id=p.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item')
  AND EXISTS(SELECT FROM public.observation_sources s WHERE s.id=p.source_id AND s.slug='bat' AND o.kind::text=ANY(s.supported_observations::text[]))
  AND EXISTS(SELECT FROM public.observation_properties r WHERE r.id=o.property_id AND r.property_key=o.structured_data->>'property_key' AND r.namespace='core' AND r.deprecated_at IS NULL AND o.kind::text=ANY(r.applies_to_kinds::text[])),false)
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.retained_description_year_matches(vehicle_observations,vehicle_observations)', '07c4ff31ddb2baa9e71a9067df1f18c6', 'bcb1ead6f5982a0d4b5ef3502188e70d', $live$
CREATE OR REPLACE FUNCTION public.retained_description_year_matches(p vehicle_observations, o vehicle_observations)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN coalesce(public.retained_description_year_value_matches(p,o) AND public.observation_is_public(p.kind,p.structured_data)
    AND EXISTS(SELECT FROM public.vehicles v WHERE v.id=p.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item')
    AND EXISTS(SELECT FROM public.observation_sources s WHERE s.id=p.source_id AND s.slug='bat' AND 'specification'=ANY(s.supported_observations))
    AND EXISTS(SELECT FROM public.observation_properties r WHERE r.id=o.property_id AND r.property_key='year' AND r.namespace='core' AND r.label='Model Year' AND r.data_type='integer'
      AND r.unit IS NULL AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL AND 'specification'=ANY(r.applies_to_kinds)),false);
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.retained_listing_identity_matches(vehicle_observations,vehicle_observations)', '0c45dc375f11c8a72d001fba59767574', '7b2ec915d658c6d4b0de49d467e5eae5', $live$
CREATE OR REPLACE FUNCTION public.retained_listing_identity_matches(p vehicle_observations, o vehicle_observations)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN coalesce(public.retained_listing_identity_value_matches(p,o)
    AND EXISTS(SELECT FROM public.vehicles v WHERE v.id=p.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item')
    AND EXISTS(SELECT FROM public.observation_sources s WHERE s.id=p.source_id AND ((s.slug='bat' OR (s.slug='mecum' AND p.extraction_method='public_lot_index' AND o.structured_data->>'property_key' IN('year','make','model'))) OR public.retained_native_listing_source(p)) AND 'specification'=ANY(s.supported_observations))
    AND EXISTS(SELECT FROM public.observation_properties r WHERE r.id=o.property_id AND r.property_key=o.structured_data->>'property_key' AND r.namespace='core'
     AND r.deprecated_at IS NULL AND r.ratified_at IS NOT NULL AND r.unit IS NULL
     AND r.data_type=CASE WHEN o.structured_data->>'property_key'='year' THEN 'integer' ELSE 'string' END
     AND r.label=CASE o.structured_data->>'property_key' WHEN 'year' THEN 'Model Year' WHEN 'make' THEN 'Make' WHEN 'model' THEN 'Model' ELSE 'VIN' END
     AND 'specification'=ANY(r.applies_to_kinds)),false);
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.retained_projection_body_key(oid[])', '37027df93bfe84b97317d728f67dc014', 'f2fac8a32249107f48207b62bed8ac03', $live$
CREATE OR REPLACE FUNCTION public.retained_projection_body_key(p_fns oid[])
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_res text;
BEGIN
  SELECT CASE WHEN count(*) = coalesce(cardinality(p_fns), 0) AND count(*) > 0 THEN
           md5(string_agg(p.oid::regprocedure::text || ':' || p.prosecdef::text || ':' || p.provolatile::text || ':'
                          || coalesce(p.proconfig::text, '') || ':' || p.prosrc, '|' ORDER BY p.oid)) END
    INTO v_res
    FROM pg_proc p WHERE p.oid = ANY (p_fns);
  RETURN v_res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.text_redact_contact(text)', 'e501bbcfa7e44e36b2495ab828e8fff9', 'aeaf56243d22bdb7290aba68f891b2e7', $live$
CREATE OR REPLACE FUNCTION public.text_redact_contact(p_text text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
-- Same patterns as the email and phone rows of contact_redaction_rules.
  SELECT regexp_replace(regexp_replace(p_text,
    '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.(?!(?:jpe?g|png|webp|gif|avif|heic|svg)\M)[A-Za-z]{2,}', '[contact through Nuke]', 'g'),
    '(?i)(\(\d{3}\)|(?<!\m(?:(?:vin|vins|chassis)(?: ?(?:#|(?:no|num|nr|number|code|plate)\M\.?))?|(?:serial|engine|motor|frame|body|casting|part|stock|transmission|gearbox|lot|title)(?: ?#| (?:no|num|nr|number|code)\M\.?))(?: (?:is|was|as|of|reads))?[ \t:=#]{0,3})\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', '[contact through Nuke]', 'g')
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_axle_type_evidence(uuid)', '298580be78e779eb45df765ade72d929 ffeda59f44187f0842d3f0beeb635ace', '39c2374ed60ab32a484b26b02f78c831', $live$
CREATE OR REPLACE FUNCTION public.vehicle_axle_type_evidence(p_vehicle_id uuid)
 RETURNS TABLE(origin text, item_id uuid, image_id uuid, shop text, day date, axle_type text, printed text, method text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH v AS (
    SELECT v.id FROM public.vehicles v
     WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
       AND (v.is_public IS TRUE OR auth.role() = 'service_role' OR (auth.uid() IS NOT NULL AND (v.user_id = auth.uid()
            OR v.owner_id = auth.uid() OR v.uploaded_by = auth.uid() OR public.vehicle_user_has_access(v.id, auth.uid()))))),
  -- (a) paper: the cheap words test first, then the placement and the line kind on the few lines that name a type.
  raw AS MATERIALIZED (
    SELECT i.id AS item_id, r.vendor_name, i.description, i.part_number, i.total_price, i.hours,
           i.line_date, l.page_date, r.receipt_date, nullif(btrim(i.performer), '') AS performer,
           public.axle_type_from_words(i.description) AS ty
      FROM v
      JOIN public.receipt_vehicle_links l ON l.vehicle_id = v.id AND l.status = 'linked' AND l.retired_at IS NULL
      JOIN public.receipts r ON r.id = l.receipt_id AND r.is_superseded IS NOT TRUE AND r.duplicate_of IS NULL
      JOIN public.receipt_items i ON i.receipt_id = r.id
     WHERE i.description ~* '(posi|limited|lsd|locker|spool|traction|trac.?lok|sure.?grip|safe.?t|true.?trac|open)'
       AND public.axle_type_from_words(i.description) IS NOT NULL),
  paper AS (
    SELECT w.item_id, w.ty,
           nullif(left(btrim(public.text_redact_contact(w.vendor_name)), 300), '') AS shop,
           public.axle_printed_words(w.description) AS printed,
           coalesce(CASE WHEN w.line_date <= current_date + 1 THEN w.line_date END,
                    CASE WHEN w.page_date <= current_date + 1 THEN w.page_date END,
                    CASE WHEN w.receipt_date <= current_date + 1 THEN w.receipt_date END) AS day
      FROM raw w
      CROSS JOIN LATERAL (
        SELECT public.receipt_line_kind(w.description, w.part_number, w.total_price, w.hours, w.line_date, w.performer) AS kind
      ) k
     WHERE public.receipt_line_system(w.description) = 'axle'
       AND (k.kind IN ('labor', 'note')
            OR (k.kind = 'part'
                AND w.part_number IS NULL AND lower(w.description) ~
                  '\y(check and repair|repair|rebuild|install(ation)?|replace|swap|convert(ed)?|labor|set ?up|service)\y'))),
  -- (b) photos: filter extraction_method BEFORE detoasting structured_data via jsonb_path_exists.
  ph_cand AS MATERIALIZED (
    SELECT o.id AS obs_id, o.extraction_method, o.observed_at, o.structured_data
      FROM v
      JOIN public.vehicle_observations o
        ON o.vehicle_id = v.id
       AND o.extraction_method = 'reviewed_image_analysis_v1'
       AND o.is_superseded IS NOT TRUE
       AND o.superseded_by IS NULL),
  ph AS MATERIALIZED (
    SELECT o.obs_id, o.extraction_method, o.observed_at, w.printed,
           CASE WHEN w.src = 'text' THEN 0 ELSE 1 END AS rank, w.ty,
           CASE WHEN o.structured_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                THEN (o.structured_data->>'image_id')::uuid END AS img
      FROM ph_cand o
      CROSS JOIN LATERAL (
        SELECT 'text' AS src, x->>'text' AS printed, public.axle_type_from_words(x->>'text', false) AS ty
          FROM jsonb_array_elements(CASE WHEN jsonb_typeof(o.structured_data->'text_regions') = 'array' THEN o.structured_data->'text_regions' ELSE '[]'::jsonb END) x
        UNION ALL
        SELECT 'label', x->>'label', public.axle_type_from_words(x->>'label', false)
          FROM jsonb_array_elements(CASE WHEN jsonb_typeof(o.structured_data->'components_seen') = 'array' THEN o.structured_data->'components_seen' ELSE '[]'::jsonb END) x
         WHERE x->>'label' ~* 'differential|\ydiff\y|axle|rear.?end|carrier'
      ) w
     WHERE jsonb_path_exists(o.structured_data, '$ ? (exists($.components_seen[*] ? (@.label like_regex "differential|\bdiff\b|axle|rear.?end|carrier" flag "i")) && (exists($.text_regions[*] ? (@.text like_regex "limited|posi|lsd|locker|spool|traction|trac.?lok|sure.?grip|safe.?t|true.?trac" flag "i")) || exists($.components_seen[*] ? (@.label like_regex "limited|posi|lsd|locker|spool|traction|trac.?lok|sure.?grip|safe.?t|true.?trac" flag "i"))))')
       AND w.ty IS NOT NULL),
  one AS (
    SELECT DISTINCT ON (coalesce(p.img::text, p.obs_id::text), p.ty) p.*
      FROM ph p ORDER BY coalesce(p.img::text, p.obs_id::text), p.ty, p.rank, p.obs_id)
  SELECT 'paper', p.item_id, NULL::uuid, p.shop, p.day, p.ty, p.printed, 'receipt_items'
    FROM paper p
  UNION ALL
  -- definer_readers_scan_rules_v1 (20261125234700): the printed words are a text region (rank 0) or a component label
  -- of a photo reading, so they reach a caller through the worker under the image rule rows: text regions are withheld
  -- from a caller who is not the photo's uploader, tied or service_role; a label keeps its words, the plate withheld.
  SELECT CASE WHEN o.rank = 0 THEN 'photo_text' ELSE 'photo_label' END, o.obs_id, o.img, NULL::text,
         o.observed_at::date, o.ty,
         public.axle_printed_words(CASE WHEN o.rank = 0 THEN s.d -> 'text_regions' -> 0 ->> 'text'
                                        ELSE s.d -> 'components_seen' -> 0 ->> 'label' END),
         o.extraction_method
    FROM one o
    CROSS JOIN LATERAL (
      SELECT public.image_scan_metadata_for_viewer(
               jsonb_build_object('byok_deep_analysis', CASE WHEN o.rank = 0
                 THEN jsonb_build_object('text_regions', jsonb_build_array(jsonb_build_object('text', o.printed)))
                 ELSE jsonb_build_object('components_seen', jsonb_build_array(jsonb_build_object('label', o.printed))) END),
               (SELECT vi.user_id FROM public.vehicle_images vi WHERE vi.id = o.img), p_vehicle_id,
               COALESCE((SELECT c.rules FROM public.image_scan_rules_compiled c WHERE c.surface = 'vehicle_images.ai_scan_metadata'),
                        public.image_scan_rules('vehicle_images.ai_scan_metadata'))) -> 'byok_deep_analysis' AS d) s;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_facet_containment_map(text[])', 'b14b9c39e28e4558ad45aabf1aa2319d', 'de5555eef18d83f0df53a58510f98309', $live$
CREATE OR REPLACE FUNCTION public.vehicle_facet_containment_map(p_vals text[])
 RETURNS TABLE(norm0 text, norm text)
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  IF p_vals IS NULL OR cardinality(p_vals) = 0 THEN RETURN; END IF;
  RETURN QUERY
  WITH tk AS MATERIALIZED (
    SELECT DISTINCT x AS norm0, array_remove(regexp_split_to_array(x, '[^a-z0-9]+'), '') AS tok
    FROM unnest(p_vals) x WHERE x IS NOT NULL),
  tc0 AS MATERIALIZED (
    SELECT a.norm0,
           (SELECT b.tok FROM tk b WHERE a.tok <@ b.tok ORDER BY cardinality(b.tok) DESC, b.norm0 LIMIT 1) AS ttok,
           (SELECT b.norm0 FROM tk b WHERE a.tok <@ b.tok ORDER BY cardinality(b.tok) DESC, b.norm0 LIMIT 1) AS norm
    FROM tk a
    WHERE cardinality(a.tok) > 0
      AND NOT EXISTS (SELECT 1 FROM tk b, tk c
                       WHERE a.tok <@ b.tok AND a.tok <@ c.tok AND NOT (b.tok <@ c.tok) AND NOT (c.tok <@ b.tok)))
  SELECT t0.norm0, t0.norm FROM tc0 t0
  WHERE t0.norm IS DISTINCT FROM t0.norm0
    AND NOT EXISTS (SELECT 1 FROM tk x, tk y
                     WHERE cardinality(x.tok) > 0 AND cardinality(y.tok) > 0
                       AND x.tok <@ t0.ttok AND y.tok <@ t0.ttok AND NOT (x.tok <@ y.tok) AND NOT (y.tok <@ x.tok));
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_facet_cylinder_count(text)', 'eb2afc9773d73b5fd8924a2668ded8f0', '2e94054e84c6e95a15c66a1682ddd7b6', $live$
CREATE OR REPLACE FUNCTION public.vehicle_facet_cylinder_count(p_value text)
 RETURNS integer
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_low text;
  v_res integer;
BEGIN
  IF p_value IS NULL THEN RETURN NULL; END IF;
  v_low := lower(p_value);
  IF position('cyl' IN v_low) = 0 THEN RETURN NULL; END IF;
  IF v_low ~ '(^|[^0-9.,])[0-9]{1,2} *(or|and|to|/|&|-) *[0-9]{1,2}[ -]*cyl' THEN RETURN NULL; END IF;
  SELECT CASE WHEN count(DISTINCT w.n) = 1 AND min(w.n) IN (1, 2, 3, 4, 5, 6, 8, 10, 12, 16) THEN min(w.n) END
    INTO v_res
  FROM regexp_matches(v_low,
    '(?<![0-9.,#a-z])([0-9]{1,2}|two|three|four|five|six|eight|ten|twelve|sixteen)[ -]*cyl(?![a-z.]*[ -]*head)', 'g') m
  CROSS JOIN LATERAL (SELECT CASE m[1] WHEN 'two' THEN 2 WHEN 'three' THEN 3 WHEN 'four' THEN 4 WHEN 'five' THEN 5
    WHEN 'six' THEN 6 WHEN 'eight' THEN 8 WHEN 'ten' THEN 10 WHEN 'twelve' THEN 12 WHEN 'sixteen' THEN 16
    ELSE m[1]::int END AS n) w;
  RETURN v_res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_facet_grade_overlay(jsonb,jsonb)', '1d2027ad539c46ba03f394220704d9ee', '2a5d4acd272ed17214f3f2f8db4bf6da', $live$
CREATE OR REPLACE FUNCTION public.vehicle_facet_grade_overlay(p_doc jsonb, p_fold jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  vis_n int; priv int; fs text; pub boolean; has_val boolean; vis_norm text; d jsonb;
  rank_of constant jsonb := '{"missing": 0, "conflict": 0, "claim": 1, "reading": 2, "established": 3}';
BEGIN
  IF p_doc IS NULL OR p_fold IS NULL OR jsonb_typeof(p_fold) <> 'object' OR jsonb_typeof(p_doc) <> 'object' THEN
    RETURN p_doc;
  END IF;
  SELECT count(*) INTO vis_n
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_doc->'sources') = 'array' THEN p_doc->'sources' ELSE '[]'::jsonb END) s
   WHERE s->>'class' IS DISTINCT FROM 'record';
  priv := coalesce((p_fold->>'n')::int, 0) - vis_n;
  IF priv <= 0 THEN RETURN p_doc; END IF;        -- the caller sees every witness the fold counted (or the fold is stale)
  fs := p_fold->>'status';
  pub := coalesce((p_fold->>'publishable')::boolean, false);
  has_val := coalesce(p_doc->>'status', 'missing') <> 'missing';
  vis_norm := coalesce(p_doc->>'normalized', p_doc->>'value');
  d := p_doc || jsonb_build_object('private_witnesses', priv);
  -- The rule row decides whether the fold may raise the caller's grade; until then it keeps or lowers it.
  IF NOT coalesce((p_fold->>'may_raise')::boolean, false)
     AND coalesce((rank_of->>fs)::int, 0) > coalesce((rank_of->>coalesce(p_doc->>'status', 'missing'))::int, 0) THEN
    RETURN d;
  END IF;
  IF NOT has_val THEN
    d := d || jsonb_build_object('status', fs,
                                 'value', CASE WHEN pub AND fs <> 'conflict' THEN p_fold->'value' END,
                                 'normalized', CASE WHEN pub AND fs <> 'conflict' THEN p_fold->'normalized' END,
                                 'value_private', NOT pub);
  ELSIF NOT pub THEN
    RETURN d;                                    -- a grade beside a visible value would tell the private value
  ELSIF p_doc->>'status' = 'conflict' THEN
    RETURN d;
  ELSIF fs = 'conflict' THEN
    d := d || jsonb_build_object('status', 'conflict', 'value', NULL, 'normalized', NULL, 'stated', NULL,
                                 'sides', jsonb_build_array(jsonb_build_object('value', p_doc->'value',
                                   'normalized', p_doc->'normalized', 'sources', p_doc->'sources', 'witnesses', vis_n)));
  ELSIF (p_fold->>'normalized') IS NOT DISTINCT FROM vis_norm THEN
    d := d || jsonb_build_object('status', fs);
  ELSE
    RETURN p_doc;                                -- the values differ: the fold is stale; the caller's grade stands
  END IF;
  IF d->>'status' = 'established' THEN
    d := d || jsonb_build_object('basis', p_fold->'basis', 'needed', NULL);
  ELSE
    d := d || jsonb_build_object('basis', NULL);
  END IF;
  RETURN d;
END $function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_facet_key_norm(text,text,text,text,integer)', 'f148503987ea29e3c836120dcdbbac65', 'f203e117261c78cd4b31984cf9ba1a31', $live$
CREATE OR REPLACE FUNCTION public.vehicle_facet_key_norm(p_item_key text, p_kind text, p_value text, p_make text, p_year integer)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE f public.vehicle_facet_key_formats; toks text[]; kept text[]; t text; code text; yy text; lv text;
BEGIN
  SELECT * INTO f FROM public.vehicle_facet_key_formats WHERE item_key = p_item_key;
  IF NOT FOUND OR p_value IS NULL THEN RETURN public.vehicle_facet_norm(p_kind, p_value); END IF;
  IF f.vocabulary = 'canonical_body_styles' THEN
    lv := lower(btrim(p_value));
    SELECT CASE WHEN count(*) = 1 THEN lower(min(c.canonical_name)) END INTO code
      FROM public.canonical_body_styles c
     WHERE c.is_active IS NOT FALSE AND (lower(c.canonical_name) = lv OR lv = ANY (SELECT lower(a) FROM unnest(c.aliases) a));
    RETURN coalesce(code, public.vehicle_facet_norm(p_kind, p_value));
  END IF;
  toks := array_remove(regexp_split_to_array(upper(btrim(p_value)), '[^A-Z0-9]+'), '');
  IF cardinality(toks) = 0 THEN RETURN NULL; END IF;
  -- other fields' codes on the same line
  SELECT array_agg(x ORDER BY o) INTO kept FROM unnest(toks) WITH ORDINALITY u(x, o)
   WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_decode_rules r
                      WHERE r.rule_key = ANY (f.strip_rule_keys) AND r.superseded_at IS NULL AND upper(r.code) = u.x
                        AND (r.make IS NULL OR lower(r.make) = lower(p_make))
                        AND (p_year IS NULL OR ((r.year_min IS NULL OR r.year_min <= p_year) AND (r.year_max IS NULL OR r.year_max >= p_year))));
  kept := coalesce(kept, '{}');
  yy := CASE WHEN p_year IS NOT NULL THEN right(p_year::text, 2) END;
  IF f.strip_model_year AND yy IS NOT NULL AND cardinality(kept) > 1 THEN kept := array_remove(kept, yy); END IF;
  IF f.code_rule_key IS NOT NULL THEN
    FOREACH t IN ARRAY kept LOOP
      SELECT upper(r.code) INTO code FROM public.vehicle_decode_rules r
       WHERE r.rule_key = f.code_rule_key AND r.superseded_at IS NULL
         AND (r.make IS NULL OR lower(r.make) = lower(p_make))
         AND (NOT f.match_vehicle_year OR p_year IS NULL
              OR ((r.year_min IS NULL OR r.year_min <= p_year) AND (r.year_max IS NULL OR r.year_max >= p_year)))
         AND (upper(r.code) = t
              OR (f.suffix_qualifier IS NOT NULL AND r.qualifiers ? f.suffix_qualifier
                  AND t = upper(r.code) || upper(r.qualifiers ->> f.suffix_qualifier)))
       ORDER BY length(r.code) DESC LIMIT 1;
      IF code IS NOT NULL THEN RETURN lower(code); END IF;
    END LOOP;
  END IF;
  IF cardinality(kept) = 0 THEN RETURN public.vehicle_facet_norm(p_kind, p_value); END IF;
  RETURN lower(array_to_string(kept, ' '));
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_hold(uuid)', '8e3642bcf285f3ef306fee223f344989', '89a17822473aa119a081c3c5b64c538d', $live$
CREATE OR REPLACE FUNCTION public.vehicle_hold(p_vehicle_id uuid)
 RETURNS TABLE(statement_id uuid, vehicle_id uuid, sell_event_id uuid, buy_event_id uuid, bought_on date, sold_on date, buy_usd numeric, sell_usd numeric, spend_usd numeric, statement_kind text, witness_class text, brand text, family_key text, method text, index_buy_usd numeric, index_sell_usd numeric, n_buy integer, n_sell integer, counterfactual_usd numeric, hold_cents numeric, hold_cents_low numeric, hold_cents_high numeric, unmeasured_reason text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH st AS (
    SELECT s.* FROM public.reported_spend_statements s
     WHERE s.vehicle_id = p_vehicle_id AND s.superseded_by IS NULL AND s.spend_scope <> 'task'
  ), sp AS (
    SELECT * FROM public.vehicle_resale_spans(p_vehicle_id)
  ), pap AS (
    SELECT p.sell_event_id, max(p.papers) AS papers, max(p.paper_usd) AS paper_usd
      FROM public.vehicle_paper_spend(p_vehicle_id) p GROUP BY p.sell_event_id
  ), fam AS (
    SELECT f.brand, f.family_key FROM public.mv_family_sales f WHERE f.vehicle_id = p_vehicle_id
     ORDER BY f.sale_date DESC NULLS LAST LIMIT 1
  ), j AS (
    SELECT st.id, st.vehicle_id, st.sell_event_id, sp.buy_event_id, sp.bought_on, sp.sold_on, sp.buy_usd, sp.sell_usd,
           st.low_usd, st.statement_kind, st.witness_class, fam.brand, fam.family_key, sp.usable,
           ib.index_usd AS ib, ie.index_usd AS ie, ib.n AS nb, ie.n AS ne, ie.lo_usd AS ie_lo, ie.hi_usd AS ie_hi, pk.period_kind AS pkind, ib.edge AS edge,
           EXISTS (SELECT 1 FROM public.family_price_index x WHERE x.brand = fam.brand AND x.family_key = fam.family_key) AS fitted,
           (st.statement_kind IS DISTINCT FROM 'total' AND pap.papers > 0 AND pap.paper_usd > 0) IS TRUE AS by_papers,
           pap.paper_usd
      FROM st
      LEFT JOIN sp ON sp.sell_event_id = st.sell_event_id AND (st.since_event_id IS NULL OR st.since_event_id = sp.buy_event_id)
      LEFT JOIN pap ON pap.sell_event_id = st.sell_event_id AND sp.sell_event_id IS NOT NULL
      LEFT JOIN fam ON true
      LEFT JOIN LATERAL (SELECT x.period_kind FROM public.family_price_index x
                          WHERE x.brand = fam.brand AND x.family_key = fam.family_key
                          ORDER BY (x.period_kind = 'month') DESC LIMIT 1) pk ON true
      LEFT JOIN LATERAL (SELECT x.*, (sp.bought_on < x.period_start) AS edge FROM public.family_price_index x
                          WHERE x.brand = fam.brand AND x.family_key = fam.family_key AND x.period_kind = pk.period_kind
                            AND x.period_start <= sp.bought_on + CASE pk.period_kind WHEN 'month' THEN 31 ELSE 92 END
                            AND sp.bought_on < (x.period_start + CASE pk.period_kind WHEN 'month' THEN interval '1 month' ELSE interval '3 months' END)::date
                          ORDER BY x.period_start LIMIT 1) ib ON true
      LEFT JOIN LATERAL (SELECT x.* FROM public.family_price_index x
                          WHERE x.brand = fam.brand AND x.family_key = fam.family_key AND x.period_kind = pk.period_kind
                            AND x.period_start <= sp.sold_on
                            AND sp.sold_on < (x.period_start + CASE pk.period_kind WHEN 'month' THEN interval '1 month' ELSE interval '3 months' END)::date
                          ORDER BY x.period_start DESC LIMIT 1) ie ON true
  ), r AS (
    SELECT j.*, CASE WHEN j.by_papers THEN j.paper_usd ELSE j.low_usd END AS spend,
           CASE
        WHEN j.usable IS NOT TRUE THEN 'no_usable_span'
        WHEN j.family_key IS NULL THEN 'no_family'
        WHEN NOT j.fitted THEN 'family_not_fitted'
        WHEN j.ib IS NULL OR j.ie IS NULL OR j.ib <= 0 THEN 'index_period_missing'
        WHEN least(j.nb, j.ne) < 12 THEN 'index_thin'
      END AS reason
      FROM j
  )
  SELECT r.id, r.vehicle_id, r.sell_event_id, r.buy_event_id, r.bought_on, r.sold_on, r.buy_usd, r.sell_usd, r.spend,
         r.statement_kind, CASE WHEN r.by_papers THEN 'invoices_itemised' ELSE r.witness_class END, r.brand, r.family_key,
         ('family_price_index_' || coalesce(r.pkind, 'none') || CASE WHEN r.edge THEN '_first_period' ELSE '' END
            || CASE WHEN r.by_papers THEN '+invoices_itemised' ELSE '' END),
         r.ib, r.ie, r.nb, r.ne,
         CASE WHEN r.reason IS NULL THEN round(r.buy_usd * r.ie / r.ib) END,
         CASE WHEN r.reason IS NULL AND (r.statement_kind = 'total' OR r.by_papers)
              THEN round(100 * (r.sell_usd - r.buy_usd * r.ie / r.ib) / NULLIF(r.spend, 0)) END,
         CASE WHEN r.reason IS NULL AND (r.statement_kind = 'total' OR r.by_papers)
              THEN round(100 * (r.sell_usd - r.buy_usd * r.ie_hi / r.ib) / NULLIF(r.spend, 0)) END,
         CASE WHEN r.reason IS NULL AND (r.statement_kind = 'total' OR r.by_papers)
              THEN round(100 * (r.sell_usd - r.buy_usd * r.ie_lo / r.ib) / NULLIF(r.spend, 0)) END,
         CASE
           WHEN r.reason IS NOT NULL THEN r.reason
           WHEN r.statement_kind IS DISTINCT FROM 'total' AND NOT r.by_papers THEN 'spend_not_a_total'
         END
    FROM r;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_identity_artwork(uuid)', 'a68bc890760ff4afaca1819e667c5d75', 'fbd12d22f539568b3a2239da4e576c69', $live$
CREATE OR REPLACE FUNCTION public.vehicle_identity_artwork(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH subject AS MATERIALIZED (
   SELECT id,make,normalized_model,model,year,series,trim,body_style,canonical_make_id FROM public.vehicles
   WHERE id=p_vehicle_id AND is_public AND deleted_at IS NULL
 ), eligible AS MATERIALIZED (
   SELECT b.*, catalogue.id AS catalogue_id, catalogue.display_label, catalogue.provenance_note,
     catalogue.source_asset_id AS catalogue_source_id, to_jsonb(catalogue) AS catalogue,
     to_jsonb(a) AS image, to_jsonb(original) AS original
   FROM subject v JOIN public.vehicle_identity_artwork_bindings b ON b.vehicle_id=v.id
   JOIN public.vehicle_identity_mark_assets a ON a.id=b.asset_id
   JOIN public.vehicle_identity_marks catalogue ON catalogue.id=a.identity_mark_id
   JOIN public.vehicle_identity_mark_assets original ON original.id=a.source_asset_id
   WHERE b.state='usable' AND catalogue.public_reference IS TRUE AND catalogue.reference_state='reference'
     AND catalogue.canonical_make_id=v.canonical_make_id AND catalogue.source_asset_id=a.source_asset_id
     AND b.role=CASE catalogue.mark_kind WHEN 'year_wordmark' THEN 'year' WHEN 'marque_emblem' THEN 'make' WHEN 'model_wordmark' THEN 'model' END
     AND v.year BETWEEN catalogue.year_start AND catalogue.year_end
     AND lower(btrim(catalogue.brand))=lower(btrim(v.make))
     AND lower(btrim(catalogue.family))=lower(btrim(coalesce(v.normalized_model,v.model)))
     AND lower(btrim(catalogue.display_label))=lower(btrim(CASE b.role
       WHEN 'year' THEN v.year::text WHEN 'make' THEN v.make WHEN 'model' THEN coalesce(v.normalized_model,v.model) END))
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_marks successor WHERE successor.supersedes_id=catalogue.id)
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_artwork_bindings successor WHERE successor.supersedes_id=b.id)
     AND a.asset_kind IN ('raster','vector') AND a.review_state='usable'
     AND original.asset_kind='source' AND original.review_state IN ('reference','usable')
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=a.id)
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=original.id)
 ), slots AS (
   SELECT role, count(e.id) AS n,
     coalesce(jsonb_agg(e.id ORDER BY e.id) FILTER (WHERE e.id IS NOT NULL),'[]'::jsonb) AS binding_ids,
     CASE WHEN count(e.id)=1 THEN (jsonb_agg(jsonb_build_object('binding_id',e.id,'label',e.display_label,
       'asset',e.image,'original',e.original,
       'catalogue',e.catalogue,'basis',jsonb_build_object('kind','catalogue_reference','note',e.provenance_note,'reference_id',e.catalogue_id,'source_asset_id',e.catalogue_source_id),
       'assignment',jsonb_build_object('kind',e.basis_kind,'note',e.basis_note))))->0 END AS selected
   FROM (VALUES ('year'),('make'),('model')) roles(role) LEFT JOIN eligible e USING(role) GROUP BY role
 )
 SELECT jsonb_build_object('vehicle_id',v.id,'marks',coalesce((
   SELECT jsonb_agg(jsonb_build_object('identity_mark_id',m.id,'kind',m.mark_kind,
     'label',m.display_label,'assets',assets.rows) ORDER BY m.mark_kind,m.id)
   FROM public.resolve_vehicle_identity_marks(v.make,coalesce(v.normalized_model,v.model),v.year,v.series,v.trim,v.body_style) m
   CROSS JOIN LATERAL (
     SELECT jsonb_agg(to_jsonb(a) ORDER BY a.asset_kind,a.id) AS rows FROM public.vehicle_identity_mark_assets a
     WHERE a.identity_mark_id=m.id AND a.review_state='usable'
       -- identity_artwork_source_year_bounds_v1: source scope can be narrower than a legacy catalogue era.
       AND CASE
         WHEN NOT (a.method_parameters ? 'applicable_year_start')
          AND NOT (a.method_parameters ? 'applicable_year_end') THEN true
         WHEN a.method_parameters->>'applicable_year_start' ~ '^[1-9][0-9]{3}$'
          AND a.method_parameters->>'applicable_year_end' ~ '^[1-9][0-9]{3}$'
         THEN v.year BETWEEN (a.method_parameters->>'applicable_year_start')::integer
                         AND (a.method_parameters->>'applicable_year_end')::integer
         ELSE false
       END
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=a.id)
       AND (a.asset_kind='source' OR EXISTS (
         SELECT 1 FROM public.vehicle_identity_mark_assets original WHERE original.id=a.source_asset_id
           AND original.review_state<>'withdrawn'
           -- A derivative cannot broaden the original reference's year scope.
           AND CASE
             WHEN NOT (original.method_parameters ? 'applicable_year_start')
              AND NOT (original.method_parameters ? 'applicable_year_end') THEN true
             WHEN original.method_parameters->>'applicable_year_start' ~ '^[1-9][0-9]{3}$'
              AND original.method_parameters->>'applicable_year_end' ~ '^[1-9][0-9]{3}$'
             THEN v.year BETWEEN (original.method_parameters->>'applicable_year_start')::integer
                             AND (original.method_parameters->>'applicable_year_end')::integer
             ELSE false
           END
           AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=original.id)))
   ) assets WHERE assets.rows IS NOT NULL AND v.year IS NOT NULL AND v.make IS NOT NULL AND coalesce(v.normalized_model,v.model) IS NOT NULL
 ),'[]'::jsonb),'presentation',jsonb_build_object('version',1,
   'managed',EXISTS(SELECT 1 FROM public.vehicle_identity_artwork_bindings b WHERE b.vehicle_id=v.id),
   'identity_snapshot',jsonb_build_object('canonical_make_id',v.canonical_make_id,'year',v.year,'make',v.make,'model',coalesce(v.normalized_model,v.model)),
   'roles',(SELECT jsonb_agg(jsonb_build_object('role',role,'status',CASE WHEN n=0 THEN 'missing' WHEN n=1 THEN 'selected' ELSE 'conflict' END,
     'eligible_bindings',n,'binding_ids',binding_ids,'selected',selected) ORDER BY role) FROM slots))) FROM subject v
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_listing_state(uuid)', 'd4708f72d17ce92a60aaf46ef385c417', '922cb4c520d524c170ddca135c576203', $live$
CREATE OR REPLACE FUNCTION public.vehicle_listing_state(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
WITH t AS (SELECT public.vehicle_listing_viewer_tied(p_vehicle_id) AS tied),
  r AS (
    SELECT e.platform, e.status, e.metadata, e.submitted_at, e.activated_at, e.external_listing_url, e.external_listing_id,
           coalesce(e.updated_at, e.created_at) AS as_of, t.tied
    FROM public.listing_exports e CROSS JOIN t
    WHERE e.vehicle_id = p_vehicle_id AND e.status <> 'cancelled'
      AND (t.tied OR e.status IN ('active', 'sold'))
    ORDER BY (e.status IN ('active', 'sold')) DESC, coalesce(e.updated_at, e.created_at) DESC
    LIMIT 1)
  SELECT CASE WHEN r.tied THEN
           jsonb_build_object('platform', r.platform, 'status', r.status, 'stage', r.metadata ->> 'stage',
                              'stage_since', r.metadata ->> 'stage_since', 'submitted_at', r.submitted_at,
                              'activated_at', r.activated_at, 'url', r.external_listing_url,
                              'external_listing_id', r.external_listing_id, 'as_of', r.as_of, 'visibility', 'tied')
         ELSE
           jsonb_build_object('platform', r.platform, 'status', r.status, 'activated_at', r.activated_at,
                              'url', r.external_listing_url, 'as_of', r.as_of, 'visibility', 'public')
         END
  FROM r
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_location_areas(uuid)', '9be7ba9b2c228d9976c1c719990e1dc2', 'ad1540cba90acb8712c453ceb291b62e', $live$
CREATE OR REPLACE FUNCTION public.vehicle_location_areas(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  -- Area grain for every viewer: the fold's areas without the tied viewer's point.
  RETURN (
  select coalesce((select jsonb_agg(a.value - 'point' - 'ingested_at' order by a.ordinality)
    from jsonb_array_elements(coalesce(public.vehicle_location_fold(p_vehicle_id)->'areas', '[]'::jsonb))
      with ordinality a), '[]'::jsonb)
  );
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_price_facts(uuid[])', '6729e899443cf08576d6bff3058b1f07', 'ea41af9fa36fb7398368d1b76be8bec1', $live$
CREATE OR REPLACE FUNCTION public.vehicle_price_facts(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, price_kind text, price_amount numeric, price_as_of timestamp with time zone, price_live boolean, sold_amount numeric, sold_on date, sold_basis text, sold_amount_from text, ask_amount numeric, ask_as_of timestamp with time zone, bid_amount numeric, bid_on date, bid_from text, estimate_amount numeric, estimate_confidence integer, estimate_as_of timestamp with time zone, outcome text, platform text, source_url text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN QUERY
  -- Keep the canonical sale basis once per selected vehicle. The SQL helper
  -- returns all twenty fields, so folding this stage repeats its source rule.
  WITH v_raw AS MATERIALIZED (
    SELECT v.id, v.is_public, v.sale_status, v.auction_outcome, v.reserve_status,
           v.sale_price AS raw_sale_price, v.sale_price_usd, v.bat_sold_price, v.sold_price, v.winning_bid, v.high_bid,
           v.asking_price, v.is_for_sale, v.discovery_url, v.sale_date, v.bat_sale_date, v.listing_updated_at, v.listing_posted_at,
           v.nuke_estimate, v.nuke_estimate_confidence, v.valuation_calculated_at,
           v.canonical_outcome, v.canonical_platform,
           COALESCE(v.listing_url, v.bat_auction_url, v.platform_url) AS source_url,
           vehicle_sale_basis(v.sale_status, v.auction_outcome, v.canonical_platform, v.listing_url,
                              v.discovery_url, v.sale_price::numeric, v.notes, v.import_metadata,
                              v.created_at) AS basis,
           v.auction_end_date
    FROM vehicles v
    WHERE v.id = ANY (p_vehicle_ids)
      AND v.deleted_at IS NULL
  ),
  untrusted AS MATERIALIZED (
    SELECT u.vehicle_id
    FROM public.vehicle_sale_price_untrusted_read_batch(
      coalesce((SELECT array_agg(r.id) FROM v_raw r WHERE r.raw_sale_price IS NOT NULL), '{}'::uuid[])
    ) u
  ),
  v AS MATERIALIZED (
    SELECT r.id, r.is_public, r.sale_status, r.auction_outcome, r.reserve_status,
           CASE WHEN u.vehicle_id IS NOT NULL THEN NULL ELSE coalesce(r.sale_price_usd, r.raw_sale_price) END AS sale_price,
           r.bat_sold_price, r.sold_price, r.winning_bid, r.high_bid,
           r.asking_price, r.is_for_sale, r.discovery_url, r.sale_date, r.bat_sale_date, r.listing_updated_at, r.listing_posted_at,
           r.nuke_estimate, r.nuke_estimate_confidence, r.valuation_calculated_at,
           r.canonical_outcome, r.canonical_platform, r.source_url, r.basis, r.auction_end_date
    FROM v_raw r
    LEFT JOIN untrusted u ON u.vehicle_id = r.id
  ),
  dated AS (
    -- Leave date parsing inline: an unused malformed legacy date must retain
    -- the old lazy CASE behavior rather than becoming a new reader exception.
    SELECT v.*, CASE WHEN v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}'
      THEN left(v.auction_end_date, 10)::date END AS auction_end_on
    FROM v
  ),
  f AS (
    SELECT v.*, coalesce(craigslist.received_at, changed_ask.quoted_at, native_ask.observed_at) AS native_ask_at,
      coalesce(changed_ask.source_url, native_ask.source_url) AS native_ask_url,
      CASE WHEN changed_ask.amount IS NOT NULL THEN 'ebay_motors' ELSE native_ask.platform END AS native_ask_platform,
      changed_ask.current_offer AS ebay_offer, craigslist.removed AS removed_ad,
      CASE WHEN v.basis IS NOT NULL THEN COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.winning_bid, 0)::numeric,
                                                  NULLIF(v.bat_sold_price, 0)::numeric, NULLIF(v.sold_price, 0)::numeric)
      END AS f_sold_amount,
      CASE WHEN v.basis IS NOT NULL THEN
        CASE WHEN v.sale_price > 0 THEN 'sale_price' WHEN v.winning_bid > 0 THEN 'winning_bid'
             WHEN v.bat_sold_price > 0 THEN 'bat_sold_price' WHEN v.sold_price > 0 THEN 'sold_price' END
      END AS f_sold_from,
      CASE WHEN v.basis IS NOT NULL THEN COALESCE(v.sale_date, v.bat_sale_date, v.auction_end_on) END AS f_sold_on,
      CASE WHEN craigslist.removed THEN craigslist.amount
           ELSE COALESCE(changed_ask.amount, NULLIF(v.asking_price, 0)) END AS f_ask,
      COALESCE(NULLIF(v.high_bid, 0), NULLIF(v.winning_bid, 0))::numeric AS f_bid,
      CASE WHEN v.high_bid > 0 THEN 'high_bid' WHEN v.winning_bid > 0 THEN 'winning_bid' END AS f_bid_from,
      NULLIF(v.nuke_estimate, 0) AS f_estimate,
      COALESCE(v.sale_status = 'auction_live', false) AS f_live,
      COALESCE(v.sale_status, '') NOT IN ('sold', 'ended', 'not_sold', 'unsold', 'bid_to', 'auction_live', 'upcoming')
        -- ask_needs_offer_v1: an asking price is the current offer only with a listing behind it (a source URL, the
        -- discovery URL a scraped classified was found at, or a listing clock) or the record marking the car for sale;
        -- an unsourced, undated amount stays ask_amount only.
        AND (v.source_url IS NOT NULL OR v.discovery_url IS NOT NULL
             OR v.listing_posted_at IS NOT NULL OR v.listing_updated_at IS NOT NULL
             OR native_ask.observed_at IS NOT NULL OR COALESCE(v.is_for_sale, false))
        AND changed_ask.current_offer IS NOT FALSE AND craigslist.removed IS NOT TRUE AS f_ask_active
    FROM dated v
    -- native_listing_price_clock_v1: bind an existing scalar to its own retained
    -- seller quote. Amounts and sold/bid/estimate priority remain unchanged.
    LEFT JOIN LATERAL (
      SELECT o.observed_at, o.source_url,
             CASE WHEN o.extraction_method='gateway_jsonld_v1' THEN 'gateway_classics'
                  ELSE o.structured_data->>'platform' END AS platform
      FROM public.vehicle_observations o
      WHERE v.source_url ~ '^https?://(www[.])?(gatewayclassiccars|streetsideclassics|grautogallery)[.]com/'
        AND o.vehicle_id=v.id AND o.kind='listing' AND o.is_superseded=false
        AND o.extraction_method IN ('gateway_jsonld_v1','dealer_microdata_v1','dealer_microdata_v2')
        AND o.structured_data->>'source_claims_only'='true'
        AND o.structured_data->>'price_currency'='USD'
        AND jsonb_typeof(o.structured_data->'asking_price')='number'
        AND (o.structured_data->>'asking_price')::numeric=v.asking_price
        AND o.raw_source_ref='listing_page_snapshots:'||(o.extraction_metadata->>'snapshot_id')
        AND o.extraction_metadata->>'source_capture_sha256' ~ '^[a-f0-9]{64}$'
        AND regexp_replace(rtrim(o.source_url,'/'),'^https?://(www[.])?','')=
            regexp_replace(rtrim(v.source_url,'/'),'^https?://(www[.])?','')
      ORDER BY o.observed_at DESC NULLS LAST,o.ingested_at DESC LIMIT 1
    ) native_ask ON true
    -- ebay_same_item_ask_v1. The item receipt must explain the old scalar.
    -- The episode must also carry a later, independently logged, fixed USD price.
    -- This uses only existing invoker-visible relations. Raw snapshots stay private.
    LEFT JOIN LATERAL (
      SELECT e.current_price AS amount, h.as_of AS quoted_at, e.source_url,
             -- A missing or stale board row must not revive the initial quote.
             coalesce(a.event_id = e.id AND a.source_platform = e.source_platform
               AND a.current_price = e.current_price AND a.observation_id = o.id
               AND a.card->>'url' = e.source_url AND a.card->>'price_kind' = 'buy_it_now'
               AND a.witnessed_at BETWEEN h.as_of AND now()
               AND e.metadata->>'last_checked_at' = to_char(a.witnessed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
               AND a.live_until > now() AND (a.ends_at IS NULL OR a.ends_at > now())
               AND (e.metadata->>'listing_ends_at' IS NULL OR
                 e.metadata->>'listing_ends_at' = to_char(a.ends_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'))
               AND e.event_status = 'active' AND e.ended_at IS NULL, false) AS current_offer
      FROM public.vehicle_events e
      JOIN public.vehicle_price_history h ON h.vehicle_id = e.vehicle_id
        AND h.proof_url = e.source_url AND h.source = e.source_platform
        AND h.price_type = 'asking' AND h.proof_type = 'listing' AND h.value = e.current_price
        AND h.logged_by IS NULL AND h.is_outlier IS FALSE AND h.is_estimate IS FALSE AND h.is_approximate IS FALSE
        AND h.as_of <= now()
      JOIN public.vehicle_observations o ON o.vehicle_id = e.vehicle_id
        AND o.id = CASE WHEN e.metadata->>'observation_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                        THEN (e.metadata->>'observation_id')::uuid END
        AND o.source_url = e.source_url AND o.kind = 'listing' AND o.is_superseded IS FALSE
        AND o.extraction_method = 'ebay_browse_api_v1' AND o.observed_at < h.as_of
      LEFT JOIN public.classified_asks_live a ON a.vehicle_id = e.vehicle_id
      WHERE v.is_public AND v.basis IS NULL AND v.sale_status IN ('available','for_sale')
        AND v.source_url ~ '^https://(www[.])?ebay[.]com/itm/[0-9]{9,15}$'
        AND v.asking_price > 0 AND e.current_price <> v.asking_price
        AND (v.listing_updated_at IS NULL OR v.listing_updated_at < h.as_of)
        AND (v.listing_posted_at IS NULL OR v.listing_posted_at < h.as_of)
        AND e.vehicle_id = v.id AND e.source_platform = 'ebay_motors' AND e.event_type = 'listing'
        AND e.source_listing_id = split_part(v.source_url,'/',5)
        AND e.source_url = 'https://www.ebay.com/itm/' || e.source_listing_id
        AND e.metadata->>'item_id' = 'v1|' || e.source_listing_id || '|0'
        AND NOT EXISTS (SELECT FROM public.vehicle_events other
          WHERE other.source_url IN (e.source_url, 'https://ebay.com/itm/' || e.source_listing_id)
            AND other.source_platform = 'ebay_motors'
            AND other.vehicle_id IS DISTINCT FROM v.id AND other.duplicate_of_event_id IS NULL)
        AND e.identity_check IS DISTINCT FROM 'mismatch' AND coalesce(cardinality(e.source_suspect),0)=0
        AND e.duplicate_of_event_id IS NULL AND e.sold_at IS NULL AND e.final_price IS NULL
        AND e.currency_code = 'USD' AND e.current_price > 0 AND e.current_price < 'Infinity'::numeric
        AND e.metadata->>'currency' = 'USD'
        AND e.metadata->'price_original' @> jsonb_build_object('amount', e.current_price, 'currency', 'USD', 'converted', false)
        AND e.metadata->>'price_kind' = 'buy_it_now' AND (e.price_kind IS NULL OR e.price_kind = 'buy_it_now')
        AND e.metadata->'buying_options' IN ('["FIXED_PRICE"]'::jsonb, '["FIXED_PRICE","BEST_OFFER"]'::jsonb, '["BEST_OFFER","FIXED_PRICE"]'::jsonb)
        AND coalesce(e.bid_count, 0) = 0 AND e.metadata->>'bid_count' IS NULL AND e.metadata->>'auction_observation_id' IS NULL
        AND e.metadata->>'price_snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
        AND h.notes = 'ebay item ' || e.source_listing_id || ' search page ' || (e.metadata->>'price_snapshot_id')
        AND e.metadata->>'price_changed_at' = to_char(h.as_of AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
        -- An unchanged getItem revisit may advance the read clock while retaining
        -- the exact earlier change receipt. It cannot reset the quote date.
        AND (e.metadata->>'source_observed_at' = e.metadata->>'price_changed_at' OR
          (e.metadata->>'last_checked_via' = 'ebay_browse_getItem'
           AND e.metadata->>'source_observed_at' = e.metadata->>'last_checked_at'
           AND e.metadata->>'source_observed_at' > e.metadata->>'price_changed_at'))
        AND EXISTS (
          SELECT FROM public.vehicle_price_history orig
          WHERE orig.vehicle_id = v.id AND orig.proof_url = e.source_url AND orig.source = e.source_platform
            AND orig.price_type = 'asking' AND orig.proof_type = 'listing' AND orig.value = v.asking_price
            AND orig.as_of = o.observed_at AND orig.logged_by IS NULL AND orig.is_outlier IS FALSE
            AND orig.is_estimate IS FALSE AND orig.is_approximate IS FALSE)
        AND NOT EXISTS (
          SELECT FROM public.vehicle_price_history later
          WHERE later.vehicle_id = v.id AND later.proof_url = e.source_url AND later.source = e.source_platform
            AND later.price_type = 'asking' AND later.as_of >= h.as_of AND later.value IS DISTINCT FROM h.value)
      LIMIT 1
    ) changed_ask ON true
    -- craigslist_ask_v2. Only plan the keyed receipt read for a Craigslist
    -- candidate. Keep a removed post's last ask out of the active headline.
    LEFT JOIN LATERAL (
      SELECT receipt.* FROM (
        SELECT v.id AS car
        WHERE v.canonical_platform='craigslist' AND v.is_public AND v.basis IS NULL AND v.is_for_sale
          AND v.asking_price>0 AND v.sale_status IN ('available','for_sale')
          AND v.source_url ~ '^https://craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]+$'
        OFFSET 0
      ) requested
      CROSS JOIN LATERAL (
      WITH ad AS MATERIALIZED (
        SELECT v.id car,e.id appearance,e.source_listing_id post,e.source_url url,e.current_price amount,
          e.metadata->>'snapshot_id' opening_page,e.created_at landed,
          CASE WHEN NOT (e.metadata ?| ARRAY['last_checked_at','last_check_status'])
                 AND isfinite(e.created_at) AND e.created_at<=now()
               THEN e.created_at END AS first_landing,
          e.metadata->>'source_observed_at' source_clock,
          e.event_status status,e.ended_at,e.metadata->>'observation_id' report,
          e.metadata->'removal' gone,src.observation_source_id publisher,
          -- The removal sweep also advances the source and board clocks for
          -- a 403. Only show a later sighting for a successful revisit.
          e.metadata->>'last_checked_at'=e.metadata->>'source_observed_at'
            AND (NOT (e.metadata?'last_check_status') OR e.metadata->'last_check_status'='200'::jsonb) successful_check,
          CASE WHEN e.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
                 AND pg_input_is_valid(e.metadata->>'source_observed_at','timestamptz')
               THEN (e.metadata->>'source_observed_at')::timestamptz END checked
        FROM public.vehicles v
        JOIN public.vehicle_events e ON e.vehicle_id=v.id AND e.source_platform='craigslist' AND e.event_type='listing'
        JOIN public.classified_ask_sources src ON src.source_platform=e.source_platform AND src.admitted
        WHERE v.id=requested.car AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
          AND v.canonical_platform='craigslist' AND v.is_for_sale AND v.sale_status IN ('available','for_sale')
          AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item' AND v.sale_price IS NULL AND v.sold_price IS NULL
          AND v.high_bid IS NULL AND v.winning_bid IS NULL AND v.auction_outcome IS NULL
          AND v.listing_url=replace(e.source_url,'https://www.','https://')
          AND v.asking_price=e.current_price AND e.current_price>0
          AND e.source_listing_id ~ '^[0-9]{6,24}$' AND e.source_url ~ '^https://www[.]craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]+$'
          AND e.metadata->>'source'='ingest' AND e.metadata->>'withdrawn_at' IS NULL
          AND e.metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
          AND e.event_status IN ('active','ended') AND e.duplicate_of_event_id IS NULL
          AND e.merged_from_vehicle_id IS NULL AND e.sold_at IS NULL AND e.final_price IS NULL AND e.high_bid IS NULL
          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND e.currency_code IS NULL AND coalesce(e.bid_count,0)=0
          AND e.identity_check IS NULL AND e.source_suspect IS NULL AND e.price_basis_conflict IS NOT TRUE
          AND e.price_verification IS NULL
          AND (e.event_status='active' OR (
            e.metadata->>'last_checked_at'=e.metadata->>'source_observed_at'
            AND e.metadata#>>'{removal,observed_at}'=e.metadata->>'source_observed_at'
            AND e.metadata#>>'{removal,basis}'='revisit'
            AND e.metadata#>'{removal,http_status}' IN ('404'::jsonb,'410'::jsonb)
            AND e.metadata#>>'{removal,snapshot_id}' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
            AND e.metadata#>>'{removal,snapshot_id}'<>e.metadata->>'snapshot_id'
            AND NOT EXISTS (SELECT FROM public.vehicle_events z WHERE z.vehicle_id=v.id AND z.id<>e.id
                  AND z.duplicate_of_event_id IS NULL)))
          AND (e.event_status<>'active' OR (e.ended_at IS NULL AND NOT (e.metadata?'removal')))
      ),
      -- Compare only literal amounts from this post. A similar car, a seller
      -- edit time and a second URL with the same number never supply a quote.
      reports AS MATERIALIZED (
        SELECT a.appearance,o.id,o.observed_at,o.structured_data->'listing_asking_price' amount,
          -- The ingest writes the captured amount before creating the listing.
          -- Only the opening page of this post can explain that gap.
          o.observed_at=a.checked AND o.ingested_at BETWEEN o.observed_at AND a.first_landing
          AND o.extraction_metadata#>>'{raw,post_id}'=a.post
          AND o.extraction_metadata#>'{raw,asking_price}'=o.structured_data->'listing_asking_price'
          AND o.extraction_metadata#>>'{raw,source_capture,observed_at}'=a.source_clock
          AND o.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=a.opening_page
          AND (o.source_snapshot_id IS NULL OR o.source_snapshot_id::text=a.opening_page) AS opening_receipt,
          -- An unchanged event may be rechecked before the board advances.
          -- Only keep a directly dated capture for this exact post and price.
          o.ingested_at BETWEEN o.observed_at AND a.landed
          AND o.extraction_metadata#>>'{raw,post_id}'=a.post
          AND o.extraction_metadata#>'{raw,asking_price}'=o.structured_data->'listing_asking_price'
          AND o.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=a.opening_page
          AND (o.source_snapshot_id IS NULL OR o.source_snapshot_id::text=a.opening_page)
          AND o.observed_at=CASE
            WHEN o.extraction_metadata#>>'{raw,source_capture,observed_at}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
             AND pg_input_is_valid(o.extraction_metadata#>>'{raw,source_capture,observed_at}','timestamptz')
            THEN (o.extraction_metadata#>>'{raw,source_capture,observed_at}')::timestamptz END AS detail_receipt,
          -- An older capture can fill the gap between the last detail ingest
          -- and a removal. Require the price-only writer's own dated citation.
          o.structured_data=jsonb_build_object('listing_asking_price',o.structured_data->'listing_asking_price')
          AND o.source_snapshot_id::text NOT IN (a.opening_page,a.gone->>'snapshot_id')
          AND o.extraction_metadata#>>'{raw,basis}'='retained_craigslist_ask_v1'
          AND o.extraction_metadata#>>'{raw,post_id}'=a.post
          AND o.extraction_metadata#>'{raw,asking_price}'=o.structured_data->'listing_asking_price'
          AND o.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=o.source_snapshot_id::text
          AND o.extraction_metadata#>>'{raw,source_capture,html_sha256}' ~ '^[0-9a-f]{64}$'
          AND o.observed_at=CASE
            WHEN o.extraction_metadata#>>'{raw,source_capture,observed_at}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
             AND pg_input_is_valid(o.extraction_metadata#>>'{raw,source_capture,observed_at}','timestamptz')
            THEN (o.extraction_metadata#>>'{raw,source_capture,observed_at}')::timestamptz END
          AND o.citation_excerpt=CASE WHEN o.structured_data->>'listing_asking_price' ~ '^[1-9][0-9]{0,8}$'
            THEN '$'||to_char((o.structured_data->>'listing_asking_price')::bigint,'FM999,999,990') END AS cited
        FROM ad a JOIN public.vehicle_observations o ON o.vehicle_id=a.car AND o.source_id=a.publisher
        WHERE o.kind='listing' AND o.source_identifier=a.post AND o.source_url=a.url
          AND o.extraction_method='html_parse' AND o.subject_type='vehicle' AND (o.subject_id IS NULL OR o.subject_id=a.car)
          AND coalesce(o.structured_data->>'subject_type','vehicle')='vehicle'
          AND o.is_superseded IS FALSE AND o.superseded_by IS NULL
          AND o.ingested_at<=now() AND isfinite(o.observed_at) AND o.observed_at<=now()
          AND public.observation_is_public(o.kind,o.structured_data)
          AND jsonb_typeof(o.structured_data->'listing_asking_price')='number'
          AND o.structured_data->>'listing_asking_price' ~ '^[1-9][0-9]{0,8}$'
      ),
      anchored AS MATERIALIZED (
        SELECT a.*,r.id original,r.observed_at first_at,
          -- Do not present an unconfirmed revisit as the board's check time.
          a.successful_check AND q.witnessed_at=a.checked AS revisit_ok
        FROM ad a JOIN reports r ON r.appearance=a.appearance AND r.id::text=a.report
        LEFT JOIN public.classified_asks_live q ON q.vehicle_id=a.car
        WHERE (SELECT count(*) FROM ad)=1 AND r.amount=to_jsonb(a.amount) AND isfinite(a.checked)
          AND r.observed_at<=a.checked AND a.checked<=now()
          AND ((a.status='active' AND q.source_platform='craigslist' AND q.event_id=a.appearance
               AND q.observation_id=r.id AND q.live_until>now() AND q.current_price=a.amount
               AND (q.witnessed_at=a.checked OR (
                 -- Reuse the price receipt only for the same live board row.
                 -- A later visit cannot extend its lifetime. A failed visit,
                 -- a different event or price, or an expired receipt cannot qualify here.
                 a.successful_check AND r.detail_receipt AND isfinite(a.landed)
                 AND q.seen_at=a.landed AND q.ends_at IS NULL
                 AND q.witnessed_at>=q.seen_at AND q.witnessed_at<=q.folded_at
                 AND q.folded_at<a.checked AND isfinite(q.live_until)
                 AND CASE WHEN isfinite(q.live_until) AND isfinite(q.witnessed_at)
                     THEN q.live_until-q.witnessed_at>now()-r.observed_at END
               ) OR (
                 -- On first publication only, the board can have selected the
                 -- event insertion time. Keep the earlier receipt as the sole
                 -- source clock and give it no extra lifetime for that delay.
                 r.opening_receipt AND a.first_landing>a.checked
                 AND q.seen_at=a.first_landing AND q.witnessed_at=a.first_landing
                 AND CASE WHEN isfinite(q.live_until)
                     THEN q.live_until-a.first_landing>now()-a.checked END)))
            OR (a.status='ended' AND q.vehicle_id IS NULL AND a.ended_at=a.checked AND r.observed_at<a.ended_at))
      ),
      matched AS (
        SELECT a.*,r.id observation,r.observed_at,r.amount quote
        FROM anchored a JOIN reports r ON r.appearance=a.appearance
        WHERE (r.id=a.original OR (a.status='ended' AND r.cited AND r.observed_at>a.first_at AND r.observed_at<a.ended_at))
          AND NOT EXISTS (SELECT FROM reports later WHERE later.id<>r.id AND later.observed_at>=r.observed_at)
      )
      SELECT (SELECT status='ended' FROM anchored) AS removed,
        (SELECT (quote#>>'{}')::numeric FROM matched) AS amount,
        (SELECT observed_at FROM matched) AS received_at
      ) receipt
    ) craigslist ON true
  )
  SELECT
    f.id,
    CASE WHEN f.basis IS NOT NULL                     THEN 'sold'
         WHEN f.f_live AND f.f_bid IS NOT NULL        THEN 'bid'
         WHEN f.f_ask_active AND f.f_ask IS NOT NULL  THEN 'ask'
         WHEN f.f_bid IS NOT NULL                     THEN 'bid'
         WHEN f.f_estimate IS NOT NULL                THEN 'estimate'
    END,
    CASE WHEN f.basis IS NOT NULL                     THEN f.f_sold_amount
         WHEN f.f_live AND f.f_bid IS NOT NULL        THEN f.f_bid
         WHEN f.f_ask_active AND f.f_ask IS NOT NULL  THEN f.f_ask
         WHEN f.f_bid IS NOT NULL                     THEN f.f_bid
         ELSE f.f_estimate
    END,
    CASE WHEN f.basis IS NOT NULL                     THEN f.f_sold_on::timestamptz
         WHEN f.f_live AND f.f_bid IS NOT NULL        THEN NULL
         WHEN f.f_ask_active AND f.f_ask IS NOT NULL  THEN COALESCE(f.native_ask_at, f.listing_updated_at, f.listing_posted_at)
         WHEN f.f_bid IS NOT NULL                     THEN f.auction_end_on::timestamptz
         ELSE f.valuation_calculated_at
    END,
    f.f_live,
    f.f_sold_amount, f.f_sold_on, f.basis, f.f_sold_from,
    f.f_ask, CASE WHEN f.f_ask IS NOT NULL THEN COALESCE(f.native_ask_at, f.listing_updated_at, f.listing_posted_at) END,
    f.f_bid, CASE WHEN f.f_bid IS NOT NULL THEN f.auction_end_on END, f.f_bid_from,
    f.f_estimate, CASE WHEN f.f_estimate IS NOT NULL THEN f.nuke_estimate_confidence END,
    CASE WHEN f.f_estimate IS NOT NULL THEN f.valuation_calculated_at END,
    CASE WHEN f.basis IS NOT NULL THEN 'sold'
         WHEN f.sale_status IN ('not_sold', 'unsold', 'bid_to') OR f.reserve_status = 'reserve_not_met'
              OR f.auction_outcome IN ('reserve_not_met', 'no_sale')                          THEN 'reserve_not_met'
         WHEN f.sale_status IN ('auction_live', 'upcoming')                                   THEN 'active'
         WHEN f.removed_ad THEN 'ended'
         WHEN f.ebay_offer IS FALSE THEN 'unknown'
         WHEN f.sale_status = 'for_sale'
              OR (COALESCE(f.asking_price, 0) > 0 AND COALESCE(f.sale_status, 'available') NOT IN ('ended'))
                                                                                              THEN 'for_sale'
         WHEN f.sale_status = 'ended'                                                         THEN 'ended'
         WHEN f.sale_status = 'available' AND (COALESCE(f.high_bid, 0) > 0 OR COALESCE(f.winning_bid, 0) > 0)
                                                                                              THEN 'ended'
         ELSE 'unknown'
    END,
    CASE WHEN f.basis IS NULL AND NOT (f.f_live AND f.f_bid IS NOT NULL) AND f.f_ask_active AND f.f_ask IS NOT NULL THEN coalesce(f.native_ask_platform,f.canonical_platform) ELSE f.canonical_platform END,
    CASE WHEN f.basis IS NULL AND NOT (f.f_live AND f.f_bid IS NOT NULL) AND f.f_ask_active AND f.f_ask IS NOT NULL THEN coalesce(f.native_ask_url,f.source_url)
         -- Only an admitted sale can use the correction journal. Other kinds
         -- keep their original listing, including when a sale was withheld.
         WHEN f.basis IS NOT NULL AND f.f_sold_from='sale_price' AND f.f_sold_amount>0
           AND f.f_sold_on IS NOT NULL AND f.is_public AND f.is_for_sale IS FALSE
           AND f.canonical_platform='barrett-jackson' AND f.canonical_outcome='sold'
           AND f.sale_status='sold' AND f.auction_outcome='sold'
         THEN coalesce((
           SELECT e.source_url
           FROM public.vehicles car
           CROSS JOIN LATERAL (
             -- The writer appends a receipt for each corrected field. Read
             -- the latest price or day change before checking its source.
             SELECT c AS change, c->'source' AS cite
             FROM jsonb_array_elements(CASE
               WHEN jsonb_typeof(car.provenance_metadata->'sale_provenance_corrections')='array'
               THEN car.provenance_metadata->'sale_provenance_corrections'
               ELSE '[]'::jsonb END) WITH ORDINALITY AS j(c,seq)
             WHERE c->>'field' IN ('sale_date','sale_price')
             ORDER BY seq DESC LIMIT 1
           ) last_sale
           JOIN public.vehicle_events e ON e.vehicle_id=car.id AND e.id::text=cite->>'event_id'
           WHERE car.id=f.id AND car.sale_price=f.f_sold_amount AND car.sale_date=f.f_sold_on
             AND car.sale_price_currency IS NULL AND car.sale_price_usd IS NULL
             AND change->>'corrected'=CASE change->>'field'
               WHEN 'sale_date' THEN to_char(car.sale_date,'YYYY-MM-DD') ELSE car.sale_price::text END
             AND cite @> jsonb_build_object(
               'basis','retained_bj_lot_run_day_v1','type','listing_page_snapshot',
               'run_day',car.sale_date,'reported_amount',f.f_sold_amount,'currency','USD',
               'amount_basis','house_published','lot_number',e.lot_number,'ref',e.source_url)
             AND cite->>'html_sha256' ~ '^[0-9a-f]{64}$' AND nullif(cite->>'snapshot_id','') IS NOT NULL
             AND e.event_status='sold' AND e.source_platform='barrettjackson'
             AND e.source_suspect IS NULL AND e.identity_check IS NULL AND e.duplicate_of_event_id IS NULL
             AND e.final_price=f.f_sold_amount AND e.currency_code='USD' AND nullif(e.lot_number,'') IS NOT NULL
             AND e.source_url IS DISTINCT FROM f.source_url
             AND e.source_url ~ '^https://barrett-jackson[.]com/[a-z0-9-]+/docket/vehicle/[a-z0-9-]+-[0-9]+$'
             AND e.source_url=public.vehicle_sold_event_source(f.id,f.f_sold_amount)->>'url'
         ),f.source_url)
         ELSE f.source_url END
  FROM f;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_profile_claim(jsonb,text,text,integer,timestamp with time zone)', '01d00c0e3b9216709a54da3da57a0381', '07fccfa37f5c58c2a42c31bcc1648f87', $live$
CREATE OR REPLACE FUNCTION public.vehicle_profile_claim(p_value jsonb, p_unit text, p_source_type text, p_confidence integer, p_observed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_kind text;
  v_res jsonb;
BEGIN
  IF p_source_type IS NULL THEN
    v_res := jsonb_build_object(
      'value', p_value,
      'source', jsonb_build_object('kind', 'legacy', 'label', 'vehicle record'),
      'observed_at', NULL,
      'trust', 0.3
    );
  ELSE
    v_kind := public.vehicle_profile_source_kind(p_source_type);
    v_res := jsonb_build_object(
      'value', p_value,
      'source', jsonb_build_object('kind', v_kind, 'label', replace(p_source_type, '_', ' '), 'method', p_source_type),
      'observed_at', p_observed_at,
      'trust', CASE
        WHEN p_confidence IS NOT NULL THEN round(least(1, greatest(0, p_confidence / 100.0)), 2)
        ELSE public.vehicle_profile_kind_trust(v_kind)
      END
    );
  END IF;
  IF p_unit IS NOT NULL THEN
    v_res := v_res || jsonb_build_object('unit', p_unit);
  END IF;
  RETURN v_res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_profile_evidence(uuid)', '07a56673a0f3f34d92f51a7a82569fce', 'a91bf571a65b7bd433321bf0682e1815', $live$
CREATE OR REPLACE FUNCTION public.vehicle_profile_evidence(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH img AS (
  SELECT jsonb_build_object(
    'rows', count(*),
    'superseded', count(*) FILTER (WHERE vi.is_superseded),
    'duplicate', count(*) FILTER (WHERE vi.is_duplicate AND NOT coalesce(vi.is_superseded, false)),
    'gallery_eligible', count(*) FILTER (WHERE public.vehicle_image_gallery_eligible(vi))
  ) AS j
  FROM public.vehicle_images_public vi WHERE vi.vehicle_id = p_vehicle_id
), gate AS (
  SELECT coalesce(jsonb_object_agg(k, n), '{}'::jsonb) AS j
  FROM (SELECT coalesce(vision_gate_status::text, 'none') AS k, count(*) AS n
        FROM public.vehicle_images_public WHERE vehicle_id = p_vehicle_id AND NOT coalesce(is_superseded, false)
        GROUP BY 1) q
), pef AS (
  SELECT field_name, lower(btrim(value)) AS vnorm,
         count(DISTINCT image_id) AS n_images,
         max(confidence) AS best_confidence,
         (array_agg(value ORDER BY confidence DESC))[1] AS value,
         (array_agg(quote ORDER BY confidence DESC))[1] AS quote,
         (array_agg(image_id ORDER BY confidence DESC))[1] AS image_id
  FROM public.photo_extracted_fields
  WHERE vehicle_id = p_vehicle_id AND field_name NOT LIKE 'core.%'
  GROUP BY field_name, lower(btrim(value))
), pef_ranked AS (
  SELECT *, row_number() OVER (PARTITION BY field_name ORDER BY n_images DESC, best_confidence DESC) AS rk FROM pef
), ptl AS (
  SELECT lower(btrim(text)) AS tnorm, (array_agg(text ORDER BY confidence DESC))[1] AS text,
         count(DISTINCT image_id) AS n_images, max(confidence) AS best_confidence,
         (array_agg(image_id ORDER BY confidence DESC))[1] AS image_id
  FROM public.photo_text_lines WHERE vehicle_id = p_vehicle_id AND btrim(text) <> ''
  GROUP BY lower(btrim(text))
), ident AS (
  SELECT kind::text AS kind, value, source_kind::text AS source_kind, source_url, source_image_id, quote,
         extractor::text AS extractor, confidence, evidence_class::text AS evidence_class, observed_at
  FROM public.vehicle_identifiers WHERE vehicle_id = p_vehicle_id AND superseded_at IS NULL
  ORDER BY confidence DESC NULLS LAST, observed_at DESC LIMIT 25
), fe AS (
  SELECT field_name, proposed_value AS value, status::text AS status, source_type, source_confidence AS confidence,
         extracted_at, extraction_context,
         row_number() OVER (PARTITION BY field_name, proposed_value ORDER BY extracted_at DESC) AS rn
  FROM public.field_evidence
  WHERE vehicle_id = p_vehicle_id AND status::text IN ('accepted', 'pending', 'conflicted')
), obs AS (
  SELECT coalesce(jsonb_object_agg(k, n), '{}'::jsonb) AS j
  FROM (SELECT kind::text AS k, count(*) AS n FROM public.vehicle_observations WHERE vehicle_id = p_vehicle_id GROUP BY 1) q
), tl AS (
  SELECT jsonb_build_object(
    'events', count(*),
    'pending_analysis', count(*) FILTER (WHERE event_type = 'pending_analysis'),
    'pending_analysis_note', 'event_type pending_analysis is a placeholder written at photo upload; it is not a record of work or an event'
  ) AS j
  FROM public.timeline_events WHERE vehicle_id = p_vehicle_id
)
SELECT jsonb_build_object(
  'version', 1,
  'images', (SELECT j FROM img) || jsonb_build_object('by_gate', (SELECT j FROM gate)),
  'photo_evidence', jsonb_build_object(
    'images_with_fields', (SELECT count(DISTINCT image_id) FROM public.photo_extracted_fields WHERE vehicle_id = p_vehicle_id),
    'images_described', (SELECT count(DISTINCT image_id) FROM public.image_descriptions WHERE vehicle_id = p_vehicle_id),
    'fields', coalesce((SELECT jsonb_agg(jsonb_build_object(
        'field', field_name, 'value', value, 'n_images', n_images, 'best_confidence', best_confidence,
        'quote', quote, 'image_id', image_id) ORDER BY field_name, rk)
      FROM pef_ranked WHERE rk <= 3), '[]'::jsonb),
    'text_lines', jsonb_build_object(
      'distinct', (SELECT count(*) FROM ptl),
      'top', coalesce((SELECT jsonb_agg(jsonb_build_object('text', text, 'n_images', n_images,
          'best_confidence', best_confidence, 'image_id', image_id))
        FROM (SELECT * FROM ptl ORDER BY n_images DESC, best_confidence DESC LIMIT 30) t), '[]'::jsonb))
  ),
  'identifiers', coalesce((SELECT jsonb_agg(to_jsonb(i)) FROM ident i), '[]'::jsonb),
  'field_evidence', coalesce((SELECT jsonb_agg(jsonb_build_object('field', field_name, 'value', value,
        'status', status, 'source_type', source_type, 'confidence', confidence, 'extracted_at', extracted_at)
        ORDER BY field_name, extracted_at DESC)
      FROM (SELECT * FROM fe WHERE rn = 1 ORDER BY field_name, extracted_at DESC LIMIT 80) f), '[]'::jsonb),
  'observations_by_kind', (SELECT j FROM obs),
  'timeline', (SELECT j FROM tl)
)
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_profile_kind_trust(text)', '30908837fe8500a08b63f871c92f2dbb', '2513bf9f35ff1210fddc5c702d6757ab', $live$
CREATE OR REPLACE FUNCTION public.vehicle_profile_kind_trust(p_kind text)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN CASE p_kind
    WHEN 'owner' THEN 0.9
    WHEN 'document' THEN 0.85
    WHEN 'image' THEN 0.8
    WHEN 'listing' THEN 0.6
    WHEN 'agent' THEN 0.5
    WHEN 'model' THEN 0.4
    ELSE 0.3
  END;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_profile_observation_ids(uuid)', '2f51d5bd329010d5a8d8427bd02f724a', '45673e632aa24b3487d69afacfdfe044', $live$
CREATE OR REPLACE FUNCTION public.vehicle_profile_observation_ids(p_vehicle_id uuid)
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_result uuid[];
BEGIN
  WITH candidates AS MATERIALIZED (
    SELECT o.id, o.kind, o.structured_data, o.source_id, o.extraction_method, o.submitted_by_user_id,
           v.is_public, (v_uid IS NOT NULL AND v_uid IN (v.user_id, v.owner_id, v.uploaded_by)) AS party
    FROM public.vehicles v
    JOIN public.vehicle_observations o ON o.vehicle_id = v.id
    WHERE v.id = p_vehicle_id
      AND v.deleted_at IS NULL
      AND (v.is_public IS TRUE OR (v_uid IS NOT NULL AND v_uid IN (v.user_id, v.owner_id, v.uploaded_by)))
      AND o.kind = 'listing'
      AND (o.structured_data->>'description_capture' = 'true'
           OR o.extraction_method IN ('gateway_jsonld_v1', 'dealer_microdata_v1', 'dealer_microdata_v2'))
  )
  SELECT coalesce(array_agg(c.id), '{}'::uuid[])
    INTO v_result
  FROM candidates c
  WHERE (c.party OR (c.is_public IS TRUE AND public.observation_is_public(c.kind, c.structured_data))
         OR c.source_id = 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4'::uuid)
    AND (c.extraction_method IS DISTINCT FROM 'garage_owner_correction_v1' OR c.submitted_by_user_id = v_uid)
    AND (c.extraction_method IS DISTINCT FROM 'work_order_payment_witness_sign_v1' OR c.submitted_by_user_id = v_uid);

  RETURN coalesce(v_result, '{}'::uuid[]);
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_profile_source_kind(text)', '3cb4146805e73ecb923f9ba23287d413', 'cdfb0da79896c5a805144d2695c7144c', $live$
CREATE OR REPLACE FUNCTION public.vehicle_profile_source_kind(p_source_type text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  s text := lower(coalesce(p_source_type, ''));
BEGIN
  RETURN CASE
    WHEN s = '' OR s IN ('vehicle_record', 'system_update') THEN 'legacy'
    WHEN s ~ '(pixel|image|photo|plate|exif)' THEN 'image'
    WHEN s ~ '(listing|trailer|\ybat\y|auction|craigslist|classified|marketplace)' THEN 'listing'
    WHEN s ~ '(manual|documentation|corpus|spid|rpo|title|receipt|document|invoice)' THEN 'document'
    WHEN s ~ '(owner|user)' THEN 'owner'
    WHEN s ~ '(agent|llm|claude|gpt|vision|model)' THEN 'agent'
    ELSE 'legacy'
  END;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_sale_citation(uuid,numeric)', '6d196ce1513577d9fa6a9966faa10b27', 'a4cc5be68407d3003c7103e5fec516da', $live$
CREATE OR REPLACE FUNCTION public.vehicle_sale_citation(p_vehicle_id uuid, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT jsonb_build_object(
           'label', CASE c->'source'->>'type'
                      WHEN 'reconciled_evidence' THEN 'reconciled from ' || coalesce(nullif(c->'source'->'evidence'->>'n_sources', ''), 'several') || ' records'
                                                      || CASE WHEN coalesce((c->'source'->'evidence'->>'n_conflicts')::int, 0) > 0
                                                              THEN ' (' || (c->'source'->'evidence'->>'n_conflicts') || ' disagreeing)' ELSE '' END
                      WHEN 'books_decision' THEN 'owner books record'
                      WHEN 'gmail' THEN 'cited email'
                      WHEN 'books_finding' THEN 'owner books record'
                      ELSE 'cited record' END,
           'asserted_at', c->>'asserted_at')
  FROM vehicles v
  CROSS JOIN LATERAL jsonb_array_elements(coalesce(v.provenance_metadata->'sale_provenance_corrections', '[]'::jsonb)) c
  WHERE v.id = p_vehicle_id AND c->>'field' = 'sale_price' AND c->'source'->>'ref' IS NOT NULL
    AND (c->>'corrected') ~ '^[0-9]+(\.[0-9]+)?$' AND (c->>'corrected')::numeric = p_amount
  ORDER BY c->>'asserted_at' DESC
  LIMIT 1
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_sold_event_source(uuid,numeric)', '390362fe8eb294ba00c90e8c4e41a2a7', 'd428be299ccf4ae6ed7339fa1ef6ed1b', $live$
CREATE OR REPLACE FUNCTION public.vehicle_sold_event_source(p_vehicle_id uuid, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT jsonb_build_object(
           'url', e.source_url,
           'label', CASE lower(e.source_platform) WHEN 'bat' THEN 'Bring a Trailer' WHEN 'cars_and_bids' THEN 'Cars & Bids'
                      ELSE initcap(replace(e.source_platform, '_', ' ')) END,
           'sold_at', e.sold_at)
  FROM public.vehicle_events e
  WHERE e.vehicle_id = p_vehicle_id AND e.event_status = 'sold'
    AND e.duplicate_of_event_id IS NULL
    AND nullif(btrim(e.source_url), '') IS NOT NULL AND e.source_url ~* '^https://'
    AND lower(coalesce(e.source_platform, '')) NOT IN ('user-submission', 'user_submission', 'manual', '')
    AND coalesce(e.final_price, e.current_price) = p_amount
  ORDER BY e.sold_at DESC NULLS LAST, e.created_at DESC
  LIMIT 1
  );
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_tie_first_hand_evidence(uuid[],uuid)', '8747685f28bda6f315b47c9e64f319d7', 'd3eb3ecc50820ae56da0b71438928a1a', $live$
CREATE OR REPLACE FUNCTION public.vehicle_tie_first_hand_evidence(p_vehicle_ids uuid[], p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
SELECT coalesce(jsonb_agg(x.e ORDER BY x.e->>'kind', x.e->>'id'), '[]'::jsonb) FROM (
    SELECT jsonb_build_object('kind', CASE WHEN ov.status = 'approved' THEN 'ownership_verification' ELSE 'title_document_submitted' END,
             'table', 'ownership_verifications', 'id', ov.id, 'vehicle_id', ov.vehicle_id, 'status', ov.status,
             'category', ov.verification_category) AS e
      FROM public.ownership_verifications ov
     WHERE ov.vehicle_id = ANY (p_vehicle_ids) AND ov.user_id = p_user_id
       AND ov.status IN ('approved', 'pending', 'documents_uploaded', 'ai_processing', 'human_review')
    UNION ALL
    SELECT jsonb_build_object('kind', 'ownership_period', 'table', 'vehicle_ownerships', 'id', o.id, 'vehicle_id', o.vehicle_id,
             'role', o.role, 'ownership_type', o.ownership_type, 'is_current', o.is_current)
      FROM public.vehicle_ownerships o
     WHERE o.vehicle_id = ANY (p_vehicle_ids) AND o.owner_profile_id = p_user_id AND o.superseded_at IS NULL
    UNION ALL
    SELECT jsonb_build_object('kind', 'owner_statement', 'table', 'vehicle_observations', 'id', s.id, 'vehicle_id', s.vehicle_id,
             'speaker_role', s.structured_data->>'speaker_role')
      FROM public.vehicle_observations s
     WHERE s.vehicle_id = ANY (p_vehicle_ids) AND s.submitted_by_user_id = p_user_id AND s.is_superseded IS NOT TRUE
       AND s.extraction_method = 'vehicle_statement_v1' AND s.structured_data->>'speaker_role' IN ('owner', 'previous_owner')
    UNION ALL
    SELECT jsonb_build_object('kind', 'owner_correction', 'table', 'vehicle_observations', 'id', s.id, 'vehicle_id', s.vehicle_id,
             'roles', s.structured_data->'correction'->'relationship'->'roles')
      FROM public.vehicle_observations s
     WHERE s.vehicle_id = ANY (p_vehicle_ids) AND s.submitted_by_user_id = p_user_id AND s.is_superseded IS NOT TRUE
       AND s.extraction_method = 'garage_owner_correction_v1'
       AND jsonb_typeof(s.structured_data->'correction'->'relationship'->'roles') = 'array'
       AND s.structured_data->'correction'->'relationship'->'roles' ?| ARRAY['owner_current', 'owner_past', 'transfer_pending', 'consignment']
       AND (s.structured_data->'correction'->'relationship'->>'ownership_denied') IS DISTINCT FROM 'true'
    UNION ALL
    SELECT jsonb_build_object('kind', 'ownership_paper', 'table', 'vehicle_observations', 'id', s.id, 'vehicle_id', s.vehicle_id,
             'method', s.extraction_method, 'document_type', s.structured_data->>'document_type')
      FROM public.vehicle_observations s
     WHERE s.vehicle_id = ANY (p_vehicle_ids) AND s.kind = 'ownership' AND s.is_superseded IS NOT TRUE
       AND (s.submitted_by_user_id = p_user_id OR s.submitted_by_user_id IS NULL)
    UNION ALL
    SELECT jsonb_build_object('kind', 'title_document', 'table', 'vehicle_documents', 'id', d.id, 'vehicle_id', d.vehicle_id,
             'document_type', d.document_type)
      FROM public.vehicle_documents d
     WHERE d.vehicle_id = ANY (p_vehicle_ids) AND d.uploaded_by = p_user_id
       AND lower(d.document_type) IN ('title', 'title_document', 'registration', 'registration_card', 'bill_of_sale')
    UNION ALL
    SELECT jsonb_build_object('kind', 'own_photos', 'table', 'vehicle_images', 'id', min(i.id::text), 'count', count(*),
             'first_taken', min(i.taken_at), 'last_taken', max(i.taken_at), 'sources', jsonb_agg(DISTINCT i.source))
      FROM public.vehicle_images i
     WHERE i.vehicle_id = ANY (p_vehicle_ids) AND i.user_id = p_user_id
       AND i.is_superseded IS NOT TRUE AND i.is_duplicate IS NOT TRUE
       AND (coalesce(i.vision_gate_status::text, '') NOT IN ('rejected_misattributed', 'rejected_personal') OR i.user_confirmed_vehicle IS TRUE)
       AND (i.source IN ('iphoto', 'iphoto_60d', 'ssd_blast', 'capture_relay_ios', 'hd_archive', 'drop-folder', 'dropbox',
                         'dropbox_import', 'library_recovery', 'photo_auto_sync', 'owner_capture')
            OR nullif(btrim(coalesce(i.exif_data->>'Make', i.exif_data->>'make', i.exif_data->>'camera_make',
                                     i.exif_data->'camera'->>'make')), '') IS NOT NULL)
    HAVING count(*) > 0
    UNION ALL
    SELECT jsonb_build_object('kind', 'work_order', 'table', 'work_orders', 'id', w.id, 'vehicle_id', w.vehicle_id,
             'status', w.status, 'as', CASE WHEN w.customer_id = p_user_id THEN 'customer' ELSE 'quoted_by' END)
      FROM public.work_orders w
     WHERE w.vehicle_id = ANY (p_vehicle_ids) AND (w.customer_id = p_user_id OR w.quoted_by = p_user_id)
  ) x
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.vehicle_user_has_access(uuid,uuid)', 'bbb8292084730a1a7d6c56a779769267', '5dcc2640758f8820d21e9c3c6d25b92c', $live$
CREATE OR REPLACE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  -- vehicle_viewer_tie_plpgsql_v1: the reviewed SQL body, unchanged.
  RETURN (
  SELECT p_user_id IS NOT NULL AND p_vehicle_id IS NOT NULL AND (
    EXISTS (SELECT 1 FROM public.vehicles v
      WHERE v.id = p_vehicle_id AND p_user_id IN (v.user_id, v.owner_id, v.uploaded_by))
    OR EXISTS (SELECT 1 FROM public.admin_users au WHERE au.user_id = p_user_id AND au.is_active)
    OR EXISTS (SELECT 1 FROM public.ownership_verifications ov
      WHERE ov.vehicle_id = p_vehicle_id AND ov.user_id = p_user_id AND ov.status = 'approved')
    OR EXISTS (SELECT 1 FROM public.vehicle_user_permissions vup JOIN public.vehicles v ON v.id = vup.vehicle_id
      WHERE vup.vehicle_id = p_vehicle_id AND vup.user_id = p_user_id AND coalesce(vup.is_active, true)
        AND vup.role = ANY (ARRAY['owner', 'co_owner', 'mechanic', 'appraiser', 'moderator', 'contributor', 'photographer',
          'dealer_rep', 'sales_agent', 'restorer', 'consigner', 'board_member'])
        AND vup.granted_by <> vup.user_id AND vup.granted_by IN (v.user_id, v.owner_id, v.uploaded_by))
    OR EXISTS (SELECT 1 FROM public.vehicle_contributors vc
      WHERE vc.vehicle_id = p_vehicle_id AND vc.user_id = p_user_id AND coalesce(vc.status, 'active') = 'active'
        AND vc.role = ANY (ARRAY['owner', 'co_owner', 'restorer', 'moderator', 'consigner', 'mechanic', 'appraiser',
          'photographer', 'sales_agent']))
    OR EXISTS (SELECT 1 FROM public.organization_vehicles ov JOIN public.vehicles v ON v.id = ov.vehicle_id
      JOIN public.organization_contributors oc ON oc.organization_id = ov.organization_id
      WHERE ov.vehicle_id = p_vehicle_id AND ov.relationship_type IN ('owner', 'consigner') AND ov.status = 'active'
        AND (ov.linked_by_user_id IS NULL OR ov.linked_by_user_id IN (v.user_id, v.owner_id))
        AND oc.user_id = p_user_id AND oc.status = 'active'
        AND oc.role IN ('owner', 'co_founder', 'board_member', 'manager', 'employee')))
);
END
$function$
$live$);

SELECT pg_temp.swap_definition('public.verify_vehicle_claim(uuid,text)', 'b098c72d0717fedc91a40f3bc5cc726f', '2314be208154bd3b539b10cd592e86f7', $live$
CREATE OR REPLACE FUNCTION public.verify_vehicle_claim(p_vehicle_id uuid, p_claim text)
 RETURNS TABLE(claim_key text, component text, scope text, verdict text, confidence numeric, support_score numeric, contradict_score numeric, supporting jsonb, contradicting jsonb, excluded jsonb, reference jsonb, note text, logic_version text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET jit TO 'off'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH d AS (
  SELECT x.* FROM public.vehicle_claim_definitions x
   WHERE x.claim_key = p_claim OR p_claim ~* x.alias_pattern OR x.label ILIKE '%' || p_claim || '%'
   ORDER BY (x.claim_key = p_claim) DESC, (x.make ILIKE (SELECT make FROM public.vehicles WHERE id = p_vehicle_id)) DESC NULLS LAST
   LIMIT 1),
comps AS (
  SELECT c.claim_key, c.component, c.scope, c.required, c.set_closed, c.closed_basis, c.ordinal FROM public.vehicle_claim_components c JOIN d USING (claim_key)
  UNION ALL SELECT d.claim_key, 'claim_mention', 'testimony', false, false, NULL, 99 FROM d),
ev AS (SELECT e.* FROM d CROSS JOIN LATERAL public.vehicle_claim_evidence_v1(p_vehicle_id, d.claim_key) e),
keyed AS (  -- one value per independent origin (an image, else the row), per stance
  SELECT e.component, e.stance, e.independence_key, max(e.effective_confidence) AS c,
         bool_or(e.origin_kind IN ('stamped_cast', 'vin_plate', 'record', 'document', 'label')) AS hard
    FROM ev e WHERE e.stance IN ('supports', 'contradicts') AND e.effective_confidence > 0
   GROUP BY 1, 2, 3),
agg AS (
  SELECT c.claim_key, c.component, c.scope, c.required, c.set_closed, c.closed_basis, c.ordinal,
         round(1 - coalesce(exp(sum(ln(1 - least(k.c, 0.999))) FILTER (WHERE k.stance = 'supports')), 1), 3) AS s,
         round(1 - coalesce(exp(sum(ln(1 - least(k.c, 0.999))) FILTER (WHERE k.stance = 'contradicts')), 1), 3) AS x,
         count(*) FILTER (WHERE k.stance = 'supports' AND k.hard) AS n_hard
    FROM comps c LEFT JOIN keyed k ON k.component = c.component
   GROUP BY 1, 2, 3, 4, 5, 6, 7),
comp_v AS (
  SELECT a.*,
         CASE WHEN a.s < 0.05 AND a.x < 0.05 THEN 'unknown'
              WHEN a.s < 0.05 AND a.x >= 0.3 THEN 'contradicts'
              WHEN a.s < 0.05 THEN 'unknown'
              WHEN a.x >= 0.05 THEN 'unknown'
              WHEN a.scope = 'testimony' THEN 'unknown'
              WHEN a.n_hard >= 2 AND a.s >= 0.8 THEN 'proven'
              WHEN a.n_hard >= 1 AND a.s >= 0.5 THEN 'likely'
              ELSE 'unknown' END AS verdict,
         CASE WHEN a.s < 0.05 AND a.x < 0.05 THEN 'no evidence for this component'
              WHEN a.s < 0.05 AND a.x >= 0.3 THEN 'contradicting evidence only'
              WHEN a.s < 0.05 THEN 'only weak contradicting evidence'
              WHEN a.x >= 0.05 THEN 'conflicting evidence'
              WHEN a.scope = 'testimony' THEN 'assertions in text are testimony, not proof'
              WHEN a.n_hard = 0 THEN 'support is narrative only; no stamped, plate, record, label or document origin'
              ELSE NULL END AS why
    FROM agg a),
comp_rows AS (
  SELECT cv.claim_key, cv.component, cv.scope, cv.verdict,
         CASE cv.verdict WHEN 'contradicts' THEN cv.x WHEN 'unknown' THEN greatest(cv.s, cv.x) ELSE cv.s END AS confidence,
         cv.s, cv.x,
         (SELECT jsonb_agg(jsonb_build_object('table', e.evidence_table, 'id', e.evidence_id, 'reading_id', e.reading_id, 'image_id', e.image_id,
                  'identifier', e.identifier, 'origin_kind', e.origin_kind, 'confidence', e.effective_confidence, 'reason', e.stance_reason,
                  'decodes', e.decodes) ORDER BY e.effective_confidence DESC)
            FROM ev e WHERE e.component = cv.component AND e.stance = 'supports') AS sup,
         (SELECT jsonb_agg(jsonb_build_object('table', e.evidence_table, 'id', e.evidence_id, 'reading_id', e.reading_id, 'image_id', e.image_id,
                  'identifier', e.identifier, 'origin_kind', e.origin_kind, 'confidence', e.effective_confidence, 'reason', e.stance_reason,
                  'decodes', e.decodes) ORDER BY e.effective_confidence DESC)
            FROM ev e WHERE e.component = cv.component AND e.stance = 'contradicts') AS con,
         (SELECT jsonb_agg(jsonb_build_object('table', e.evidence_table, 'id', e.evidence_id, 'reading_id', e.reading_id, 'image_id', e.image_id,
                  'identifier', e.identifier, 'polarity', e.polarity, 'origin_kind', e.origin_kind, 'stance', e.stance, 'reason', e.stance_reason))
            FROM ev e WHERE e.component = cv.component AND e.stance IN ('excluded', 'neutral')) AS exc,
         (SELECT jsonb_agg(jsonb_build_object('identifier', s.identifier, 'years', concat_ws('-', s.year_min, s.year_max), 'meaning', s.meaning,
                  'citation_url', s.citation_url, 'citation_title', s.citation_title, 'citation_locator', s.citation_locator,
                  'decode_rule_id', s.decode_rule_id) ORDER BY s.identifier, s.year_min)
            FROM public.spec_reference_identifiers s WHERE s.component = cv.component AND cv.claim_key = ANY (s.claim_keys)) AS ref,
         concat_ws('; ', cv.why, CASE WHEN cv.set_closed AND cv.verdict = 'contradicts' THEN 'closed set: ' || cv.closed_basis END) AS note,
         cv.ordinal, cv.required
    FROM comp_v cv),
overall AS (
  SELECT r.claim_key, 'overall:' || r.scope AS component, r.scope,
         CASE WHEN bool_or(r.verdict = 'contradicts') THEN 'contradicts'
              WHEN bool_and(r.verdict = 'proven') FILTER (WHERE r.required) THEN 'proven'
              WHEN bool_and(r.verdict IN ('proven', 'likely')) FILTER (WHERE r.required) THEN 'likely'
              ELSE 'unknown' END AS verdict,
         CASE WHEN bool_or(r.verdict = 'contradicts') THEN max(r.confidence) FILTER (WHERE r.verdict = 'contradicts')
              ELSE min(r.confidence) FILTER (WHERE r.required) END AS confidence,
         string_agg(r.component || '=' || r.verdict, ', ' ORDER BY r.ordinal) AS note
    FROM comp_rows r WHERE r.scope IN ('factory_origin', 'installed_hardware')
   GROUP BY r.claim_key, r.scope)
SELECT claim_key, component, scope, verdict, round(confidence, 3), s, x, sup, con, exc, ref, note, 'vehicle_claim_verification_v1'
  FROM (SELECT claim_key, component, scope, verdict, confidence, s, x, sup, con, exc, ref, note, ordinal AS o FROM comp_rows
        UNION ALL
        SELECT claim_key, component, scope, verdict, confidence, NULL, NULL, NULL, NULL, NULL, NULL,
               'components: ' || note, CASE scope WHEN 'factory_origin' THEN 100 ELSE 101 END FROM overall) z
 ORDER BY o;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.viewer_identity_bridge(uuid)', '0316fb06a8da5bb2b26e88281172794e', '38882d9eedc706b691d2fd78a41be4fb', $live$
CREATE OR REPLACE FUNCTION public.viewer_identity_bridge(p_user uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT jsonb_build_object(
    'state', CASE WHEN bool_or(c.status = 'approved' AND c.verification_method IN ('work_evidence','co_sign','authenticated_sign')) THEN 'evidenced'
      WHEN bool_or(c.status = 'pending') THEN 'claimed' ELSE 'none' END,
    'evidenced_actor_ids', COALESCE(to_jsonb(array_agg(DISTINCT c.actor_id) FILTER (WHERE c.status = 'approved'
      AND c.verification_method IN ('work_evidence','co_sign','authenticated_sign'))), '[]'::jsonb))
  FROM public.account_link_claims c
  WHERE c.user_id = p_user AND c.actor_id IS NOT NULL
  );
END;
$function$
$live$);

COMMIT;
