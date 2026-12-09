-- assay_private_row_exposure: each probe samples at most 10 private rows (was its own sample_size, 50 for most).
--
-- WHY. private-row-exposure-watch ran 21.6 s against its 20 s budget at 08:41 AST (and 22.1 s at 10:41 on 12-08), so the probes at the
-- end of its rotation never ran and 7 tables were reported not assessed (ai_scan_sessions, vehicle_views, image_angle_observations,
-- ai_angle_classifications_audit, image_question_answers, image_spatial_metadata, image_tags); the run failed and named them. A full run
-- is 16.9 s warm, 51 probes, 0.3-2.8 s each, so a slow hour tips it over. The time is the sample: a probe collects up to 50 private
-- rows with a per-row eligibility test (image_condition_observations: 574 rows tested to find 50, 2.1 s, EXPLAIN ANALYZE), then reads
-- those rows once per audience under RLS. The exposure verdict is "any sampled private row visible", so a cap of 10 keeps every table
-- and every audience probed and cuts both phases by up to five times. The cap is platform_config private_row_watch.sample_cap (default 10)
-- and is returned in the result. Nothing is skipped silently: when the budget still runs out, private_row_exposure_watch() raises and
-- names every table not assessed, as it already does. Same signature, same probes, same budget.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.assay_private_row_exposure()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  p record; aud text; keys text[]; ktype text; seen bigint; per jsonb := '[]'::jsonb; exposed text[] := '{}'; hit boolean;
  priv text; sub text; t0 timestamptz := clock_timestamp(); err text; aud_out jsonb; label text; ids jsonb; returned int;
  -- private_row_watch_budget_v1
  skipped text[] := '{}';
  timed_out text[] := '{}'; stop boolean := false; tp timestamptz;
  budget_ms int := coalesce((SELECT CASE WHEN c.config_value->>'budget_ms' ~ '^\d{1,6}$' THEN (c.config_value->>'budget_ms')::int END
                               FROM public.platform_config c WHERE c.config_key = 'private_row_watch'), 20000);
  -- private_row_probe_sample_cap_v1: how many private rows a probe samples, at most (its own sample_size when smaller)
  sample_cap int := greatest(1, coalesce((SELECT CASE WHEN c.config_value->>'sample_cap' ~ '^\d{1,3}$' THEN (c.config_value->>'sample_cap')::int END
                               FROM public.platform_config c WHERE c.config_key = 'private_row_watch'), 10));
BEGIN
  -- private_row_reader_probes_v1
  FOR p IN SELECT q.* FROM (SELECT x.*, row_number() OVER (ORDER BY x.rank, x.relation, x.reader) AS rot_n,
                                     count(*) OVER () AS rot_count
                                FROM public.private_row_probes x WHERE x.active) q
            ORDER BY (q.rot_n + extract(hour FROM now())::int) % q.rot_count, q.rank, q.relation, q.reader LOOP
    -- private_row_private_column_v1: a column probe is labelled relation.column
    label := CASE WHEN p.subject_kind = 'private_column' THEN p.relation || '.' || p.subject_column
                  WHEN p.reader = '' THEN p.relation ELSE p.reader || '()' END;
    IF stop OR clock_timestamp() - t0 > make_interval(secs => budget_ms / 1000.0) THEN
      IF NOT label = ANY (skipped) THEN skipped := skipped || label; END IF;
      per := per || jsonb_build_object('relation', label, 'kind', p.subject_kind, 'owner', p.owner_lane, 'not_assessed', true);
      CONTINUE;
    END IF;
    priv := CASE p.subject_kind
      WHEN 'image' THEN format('x.%1$I IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.vehicle_images vi JOIN public.vehicles v ON v.id = vi.vehicle_id
                                 WHERE vi.id = x.%1$I AND v.is_public AND v.deleted_at IS NULL AND public.vehicle_image_gallery_eligible(vi))', p.subject_column)
      WHEN 'vehicle' THEN format('x.%1$I IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.%1$I AND v.is_public AND v.deleted_at IS NULL)', p.subject_column)
      WHEN 'user' THEN format('x.%I IS NOT NULL', p.subject_column)
      WHEN 'flag' THEN format('coalesce(x.%I, false)', p.subject_column)
      WHEN 'visibility' THEN format('coalesce(x.%I, ''public'') <> ''public''', p.subject_column)
      WHEN 'private_column' THEN format('x.%I IS NOT NULL', p.subject_column)
      WHEN 'withheld_column' THEN format('x.%1$I IS NOT NULL AND NOT has_column_privilege(''anon'', %2$L, %3$L, ''SELECT'')',
                                         p.subject_column, 'public.' || p.relation, p.subject_column)
    END;
    ktype := NULL;
    SELECT format_type(a.atttypid, a.atttypmod) INTO ktype FROM pg_attribute a
     WHERE a.attrelid = to_regclass(format('public.%I', p.relation)) AND a.attname = p.row_key AND NOT a.attisdropped;
    IF ktype IS NULL
       OR (p.subject_kind = 'private_column' AND NOT EXISTS (
             SELECT 1 FROM pg_attribute a WHERE a.attrelid = to_regclass(format('public.%I', p.relation))
                                            AND a.attname = p.subject_column AND NOT a.attisdropped))
       OR (p.reader <> '' AND NOT EXISTS (
        SELECT 1 FROM pg_proc f WHERE f.pronamespace = 'public'::regnamespace AND f.proname = p.reader)) THEN
      per := per || jsonb_build_object('relation', label, 'kind', p.subject_kind, 'owner', p.owner_lane, 'missing', true);
      CONTINUE;
    END IF;
    BEGIN  -- probe guard: the job's statement_timeout firing here ends this probe and the probing
    tp := clock_timestamp();
    keys := NULL;
    IF p.reader_args IS NULL THEN
      EXECUTE format('SELECT array_agg(k) FROM (SELECT x.%I::text AS k FROM public.%I x WHERE %s AND (%s) LIMIT %s) s',
                     p.row_key, p.relation, priv, coalesce(p.sample_filter, 'true'), least(p.sample_size, sample_cap)) INTO keys;
    END IF;
    aud_out := '{}'::jsonb; hit := false; returned := NULL;
    FOREACH aud IN ARRAY p.audiences LOOP
      seen := NULL; err := NULL; ids := NULL;
      IF p.reader_args IS NOT NULL OR coalesce(cardinality(keys), 0) > 0 THEN
        sub := CASE aud WHEN 'authenticated' THEN gen_random_uuid()::text END;
        BEGIN
          PERFORM set_config('request.jwt.claims', jsonb_build_object('role', aud, 'sub', sub)::text, true);
          PERFORM set_config('role', aud, true);
          IF p.reader = '' THEN
            EXECUTE format('SELECT count(%s) FROM public.%I x WHERE x.%I = ANY ($1::%s[])',
                           CASE WHEN p.subject_kind = 'private_column' THEN format('x.%I', p.subject_column) ELSE '*' END,
                           p.relation, p.row_key, ktype)
               INTO seen USING keys;
          ELSIF p.reader_args IS NULL THEN
            EXECUTE format('SELECT count(*) FROM unnest($1::%s[]) k, LATERAL public.%I(k%s) r %s', ktype, p.reader,
                           coalesce(p.reader_tail, ''),
                           CASE WHEN p.reader_ids IS NULL THEN ''
                                ELSE format('WHERE coalesce(jsonb_path_query_first(to_jsonb(r), %L::jsonpath), ''null''::jsonb) <> ''null''::jsonb',
                                            p.reader_ids) END)
               INTO seen USING keys;
          ELSE
            EXECUTE format('SELECT jsonb_path_query_array(coalesce(jsonb_agg(t), ''[]''), %L::jsonpath) FROM public.%I(%s) t',
                           p.reader_ids, p.reader, p.reader_args) INTO ids;
          END IF;
          PERFORM set_config('role', 'none', true);
        EXCEPTION WHEN insufficient_privilege THEN
          seen := 0; ids := NULL; err := 'denied';  -- the subtransaction's rollback also restores the role
        END;
        PERFORM set_config('role', 'none', true);
        PERFORM set_config('request.jwt.claims', '', true);
        IF ids IS NOT NULL THEN                      -- feed reader: judge what it returned, as postgres
          returned := greatest(coalesce(returned, 0), jsonb_array_length(ids));
          EXECUTE format('SELECT count(*) FROM jsonb_array_elements_text($1) e(k) JOIN public.%I x ON x.%I::text = e.k WHERE %s',
                         p.relation, p.row_key, priv) INTO seen USING ids;
        END IF;
      END IF;
      hit := hit OR coalesce(seen, 0) > 0;
      aud_out := aud_out || jsonb_build_object(aud, coalesce(seen, 0));
    END LOOP;
    EXCEPTION WHEN query_canceled THEN
      stop := true;
      IF NOT label = ANY (timed_out) THEN timed_out := timed_out || label; END IF;
      IF NOT label = ANY (skipped) THEN skipped := skipped || label; END IF;
      per := per || jsonb_build_object('relation', label, 'kind', p.subject_kind, 'owner', p.owner_lane,
                                       'not_assessed', true, 'timed_out', true,
                                       'ms', (extract(epoch FROM clock_timestamp() - tp) * 1000)::int);
      CONTINUE;
    END;
    IF hit AND NOT label = ANY (exposed) THEN exposed := exposed || label; END IF;
    per := per || jsonb_build_object('relation', label, 'kind', p.subject_kind, 'owner', p.owner_lane,
                                     'private_sampled', coalesce(returned, cardinality(keys), 0), 'visible', aud_out, 'exposed', hit,
                                     'ms', (extract(epoch FROM clock_timestamp() - tp) * 1000)::int);
  END LOOP;

  -- private_row_policy_copy_drift_v1
  DECLARE c record; h text; n int;
  BEGIN
    FOR c IN SELECT * FROM public.private_row_policy_copies WHERE active ORDER BY reader, relation LOOP
      label := c.reader || ' policy copy of ' || c.relation;
      IF to_regprocedure('public.' || c.reader) IS NULL THEN
        per := per || jsonb_build_object('relation', label, 'kind', 'policy_copy', 'owner', c.owner_lane, 'missing', true, 'exposed', false);
        CONTINUE;
      END IF;
      SELECT policy_hash, policies INTO h, n FROM public.private_row_policy_hash(c.relation, c.policy_filter);
      hit := h IS DISTINCT FROM c.recorded_hash;
      per := per || jsonb_build_object('relation', label, 'kind', 'policy_copy', 'owner', c.owner_lane, 'exposed', hit,
                                       'recorded', c.recorded_hash, 'live', h, 'policies', n, 'recorded_at', c.recorded_at);
      IF hit THEN exposed := exposed || label; END IF;
    END LOOP;
  END;
  RETURN jsonb_build_object('exposed_relations', cardinality(exposed), 'exposed', to_jsonb(exposed),
                            'probed_relations', (SELECT count(DISTINCT CASE WHEN reader = '' THEN relation ELSE reader || '()' END)
                                                   FROM public.private_row_probes WHERE active),
                            'probes', jsonb_array_length(per), 'relations', per, 'not_assessed', to_jsonb(skipped),
                            'timed_out', to_jsonb(timed_out), 'budget_ms', budget_ms, 'sample_cap', sample_cap,
                            'ms', (extract(epoch FROM clock_timestamp() - t0) * 1000)::int, 'assayed_at', now());
END $function$;
COMMIT;
