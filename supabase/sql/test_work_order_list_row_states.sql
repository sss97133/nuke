-- Disposable PG17 only. work_order_job_path_states gives the same state, gaps and inconsistencies as read_work_order_job_path, and
-- work_order_list_row the same row as before, on the golden-path job with its Signs and payments removed in combinations.
\ir test_work_order_invoice_stripe_payments.sql
\ir ../migrations/20261020003000_work_order_retained_testimony.sql
\ir ../migrations/20261030061000_work_order_retained_sources.sql
ALTER TABLE public.work_orders ADD COLUMN IF NOT EXISTS updated_at timestamptz, ADD COLUMN IF NOT EXISTS currency text,
  ADD COLUMN IF NOT EXISTS estimated_hours numeric, ADD COLUMN IF NOT EXISTS actual_hours numeric;
\ir ../migrations/20261030192441_work_order_workload_read.sql

-- What each viewer gets from the two list readers, and the functions' settings.
CREATE TABLE public.t_seen(stage text, viewer text, body jsonb);
CREATE FUNCTION public.t_shape() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(p.oid::regprocedure::text, jsonb_build_object('md5', md5(p.prosrc), 'acl', p.proacl::text, 'owner', p.proowner::regrole::text,
    'secdef', p.prosecdef, 'config', p.proconfig, 'volatile', p.provolatile, 'comment', obj_description(p.oid)))
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
    AND p.proname IN ('my_work_orders','vehicle_work_orders_read','work_order_list_row','read_work_order_job_path','work_order_job_path_states') $$;
CREATE FUNCTION public.t_strip(j jsonb) RETURNS jsonb LANGUAGE sql AS $$
  SELECT regexp_replace(j::text, '"as_of": "[^"]*"', '"as_of": "-"', 'g')::jsonb $$;
CREATE FUNCTION public.t_record(p_stage text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE u record; b jsonb;
BEGIN
  INSERT INTO public.t_seen VALUES (p_stage, 'shape', public.t_shape());
  FOR u IN SELECT * FROM (VALUES ('customer','authenticated','e7000000-0000-0000-0000-0000000000c1'::uuid),
      ('provider','authenticated','e7000000-0000-0000-0000-0000000000a1'), ('stranger','authenticated','e7000000-0000-0000-0000-000000000099'),
      ('anon','anon',NULL)) x(viewer, role, id) LOOP
    PERFORM public.t_as(u.id);
    BEGIN
      EXECUTE format('SET LOCAL ROLE %I', u.role); b := public.my_work_orders(); RESET ROLE;
    EXCEPTION WHEN insufficient_privilege THEN b := to_jsonb(SQLSTATE || ' ' || SQLERRM); END;
    RESET ROLE; INSERT INTO public.t_seen VALUES (p_stage, 'mine ' || u.viewer, public.t_strip(b));
    BEGIN
      EXECUTE format('SET LOCAL ROLE %I', u.role);
      b := public.vehicle_work_orders_read((SELECT 'e7300000-0000-0000-0000-000000000001'::uuid)); RESET ROLE;
    EXCEPTION WHEN insufficient_privilege THEN b := to_jsonb(SQLSTATE || ' ' || SQLERRM); END;
    RESET ROLE; INSERT INTO public.t_seen VALUES (p_stage, 'vehicle ' || u.viewer, public.t_strip(b));
  END LOOP;
END $$;
SELECT public.t_record('before');

-- The row reader as it was, kept under another name.
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.work_order_list_row(uuid,text[])'::regprocedure), 'public.work_order_list_row(', 'public.t_list_row_before(');
END $$;

\ir ../migrations/20261224235000_work_order_list_row_states.sql
SELECT public.t_record('after');
\ir ../migrations/20261224235000_work_order_list_row_states.sql
SELECT public.t_record('replay');

SELECT t_assert(NOT EXISTS (SELECT 1 FROM t_seen a JOIN t_seen b USING (viewer) WHERE a.stage = 'before' AND b.stage IN ('after','replay')
  AND viewer <> 'shape' AND a.body IS DISTINCT FROM b.body) AND (SELECT count(*) = 27 FROM t_seen), 'customer, provider, stranger and anon get the same lists as before');
SELECT t_assert((SELECT body#>>'{rows,0,money_visible}' = 'true' AND body#>>'{rows,0,workload,money,visibility}' = 'party'
  FROM t_seen WHERE stage = 'after' AND viewer = 'mine customer'), 'the customer sees the job, with money');
SELECT t_assert((SELECT body->'rows' = '[]' FROM t_seen WHERE stage = 'after' AND viewer = 'mine stranger'), 'a stranger has no jobs');
SELECT t_assert((SELECT body#>>'{}' LIKE '42501%' FROM t_seen WHERE stage = 'after' AND viewer = 'mine anon'), 'a visitor cannot call my_work_orders');
SELECT t_assert((SELECT bool_and(r#>>'{stage_states,accounting}' = 'withheld' AND r->'workload' = 'null') AND count(*) >= 2
  FROM t_seen, jsonb_array_elements(body->'rows') r WHERE stage = 'after' AND viewer IN ('vehicle stranger','vehicle anon')),
  'a stranger and a visitor see accounting and workload withheld on a public car');
SELECT t_assert((SELECT bool_and((a.body->k) - 'md5' = (b.body->k) - 'md5' AND ((k LIKE 'work_order_list_row%') = (a.body->k->'md5' <> b.body->k->'md5'))) AND count(*) = 4
  FROM t_seen a, t_seen b, jsonb_object_keys(a.body) k WHERE a.stage = 'before' AND a.viewer = 'shape' AND b.stage = 'after' AND b.viewer = 'shape'),
  'grants, owner, security mode and settings are unchanged, and only the list row body differs');
SELECT t_assert(NOT has_function_privilege('anon', 'public.work_order_job_path_states(uuid)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.work_order_job_path_states(uuid)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.work_order_job_path_states(uuid)', 'EXECUTE')
  AND NOT (SELECT prosecdef FROM pg_proc WHERE oid = 'public.work_order_job_path_states(uuid)'::regprocedure), 'the states reader is internal and runs as its caller');

CREATE FUNCTION public.t_core(p jsonb) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('id', p->'work_order_id', 'vehicle', p->'vehicle_id', 'as_of', p->'as_of', 'stages', (SELECT jsonb_object_agg(key,
    jsonb_build_object('state', value->'state', 'gaps', value->'gaps', 'inconsistencies', value->'inconsistencies')) FROM jsonb_each(p->'stages'))) $$;
CREATE TABLE public.t_marks(mark text PRIMARY KEY, n integer);

-- The job starts with a row of every kind, so each removal below removes something.
DO $$
DECLARE t text; k integer;
BEGIN
  FOREACH t IN ARRAY ARRAY['quotes','quote_acceptances','work_starts','evidence_attachments','completion_attestations','completion_acceptances','invoices',
    'payment_witnesses','processor_payments','resource_requirements','assignments'] LOOP
    EXECUTE format('SELECT count(*) FROM public.work_order_%s WHERE work_order_id = $1', t) INTO k USING 'e7400000-0000-0000-0000-000000000001'::uuid;
    IF k = 0 THEN RAISE EXCEPTION 'the fixture job has no %', t; END IF;
  END LOOP;
END $$;

-- The loop also builds jobs the assignment checks forbid (a Sign without its companions).
DO $$ DECLARE c text; BEGIN
  FOR c IN SELECT conname FROM pg_constraint WHERE conrelid = 'public.work_order_assignments'::regclass AND contype = 'c' LOOP
    EXECUTE format('ALTER TABLE public.work_order_assignments DROP CONSTRAINT %I', c);
  END LOOP;
END $$;

-- 11 kinds of row, each kept or removed, times 6 versions of the job itself. This runs the
-- cases with at most two kinds removed or at most two kept; all 12,288 passed once on 2026-12-24 (376 s). Each case is undone.
DO $$
DECLARE jid uuid := 'e7400000-0000-0000-0000-000000000001'; i integer; job integer; a jsonb; b jsonb; same boolean; marks text[]; n integer := 0;
BEGIN
  SET LOCAL session_replication_role = replica;
  FOR job IN 0..5 LOOP FOR i IN SELECT g FROM generate_series(0, 2047) g WHERE bit_count(g::bit(11)) NOT BETWEEN 3 AND 8 LOOP
    BEGIN
      IF i & 1 > 0 THEN DELETE FROM work_order_quotes WHERE work_order_id = jid; END IF;
      IF i & 2 > 0 THEN DELETE FROM work_order_quote_acceptances WHERE work_order_id = jid; END IF;
      IF i & 4 > 0 THEN UPDATE work_order_assignments SET acceptance_observation_id = NULL WHERE work_order_id = jid; END IF;
      IF i & 8 > 0 THEN UPDATE work_order_assignments SET cosign_observation_id = NULL WHERE work_order_id = jid; END IF;
      IF i & 16 > 0 THEN DELETE FROM work_order_work_starts WHERE work_order_id = jid; END IF;
      IF i & 32 > 0 THEN DELETE FROM work_order_evidence_attachments WHERE work_order_id = jid; END IF;
      IF i & 64 > 0 THEN DELETE FROM work_order_completion_attestations WHERE work_order_id = jid; END IF;
      IF i & 128 > 0 THEN DELETE FROM work_order_completion_acceptances WHERE work_order_id = jid; END IF;
      IF i & 256 > 0 THEN DELETE FROM work_order_invoices WHERE work_order_id = jid; END IF;
      IF i & 512 > 0 THEN DELETE FROM work_order_payment_witnesses WHERE work_order_id = jid; END IF;
      IF i & 1024 > 0 THEN DELETE FROM work_order_processor_payments WHERE work_order_id = jid; END IF;
      IF job = 1 THEN DELETE FROM work_order_resource_requirements WHERE work_order_id = jid; DELETE FROM work_order_resource_specifications WHERE work_order_id = jid;
      ELSIF job = 2 THEN UPDATE work_orders SET status = 'paid', completed_at = NULL, actual_end = NULL, started_at = NULL, actual_start = NULL WHERE id = jid;
      ELSIF job = 3 THEN UPDATE work_orders SET completed_at = now(), started_at = now() WHERE id = jid;
        INSERT INTO work_order_payments(id, work_order_id, status) VALUES (gen_random_uuid(), jid, 'completed');
      ELSIF job = 4 THEN DELETE FROM work_order_assignments WHERE work_order_id = jid; DELETE FROM work_order_line_items WHERE work_order_id = jid;
        UPDATE work_orders SET approved_at = NULL, quoted_at = NULL WHERE id = jid;
      ELSIF job = 5 THEN UPDATE work_orders SET vehicle_id = NULL WHERE id = jid;
      END IF;
      SELECT t_core(read_work_order_job_path(jid)), t_core(work_order_job_path_states(jid)),
        work_order_list_row(jid, ARRAY['customer']) = t_list_row_before(jid, ARRAY['customer']) AND work_order_list_row(jid, '{}') = t_list_row_before(jid, '{}')
        INTO a, b, same;
      SELECT array_agg(DISTINCT s.key || ' ' || m) INTO marks FROM jsonb_each(a->'stages') s,
        LATERAL (SELECT s.value->>'state' m UNION ALL SELECT jsonb_array_elements_text(s.value->'gaps') UNION ALL SELECT jsonb_array_elements_text(s.value->'inconsistencies')) y;
      RAISE EXCEPTION USING ERRCODE = 'ZZ001';
    EXCEPTION WHEN SQLSTATE 'ZZ001' THEN NULL;
    END;
    IF a IS NULL OR a IS DISTINCT FROM b OR same IS NOT TRUE THEN RAISE EXCEPTION 'case % job % differs: % / %', i, job, a, b; END IF;
    n := n + 1;
    INSERT INTO t_marks AS t SELECT unnest(marks), 1 ON CONFLICT (mark) DO UPDATE SET n = t.n + 1;
  END LOOP; END LOOP;
  PERFORM t_assert(n = 804, '804 versions of the job give the same stages and the same list rows');
END $$;
SELECT t_assert((SELECT count(*) FROM t_marks) >= 40, 'the cases reach at least 40 different states, gaps and inconsistencies');

CREATE TABLE public.t_def AS SELECT pg_get_functiondef('public.read_work_order_job_path(uuid)'::regprocedure) job_path;
\ir revert_20261224235000_work_order_list_row_states.sql
\ir revert_20261224235000_work_order_list_row_states.sql
SELECT public.t_record('undone');
SELECT t_assert(NOT EXISTS (SELECT 1 FROM t_seen a JOIN t_seen b USING (viewer) WHERE a.stage = 'before' AND b.stage = 'undone' AND a.body IS DISTINCT FROM b.body),
  'the undo restores the function, its grants and every list');

-- The errors printed below are expected. With a changed job path the refused run leaves nothing behind, and an unknown list row body is refused too.
DO $$ BEGIN EXECUTE replace((SELECT job_path FROM t_def), 'no_schedule_window', 'no_window'); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261224235000_work_order_list_row_states.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT t_assert(to_regprocedure('public.work_order_job_path_states(uuid)') IS NULL, 'a changed job path is refused and nothing is created');
DO $$ BEGIN EXECUTE (SELECT job_path FROM t_def); END $$;
CREATE OR REPLACE FUNCTION public.work_order_list_row(p_work_order_id uuid, p_slots text[]) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT NULL::jsonb $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261224235000_work_order_list_row_states.sql
ROLLBACK;
\ir revert_20261224235000_work_order_list_row_states.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT t_assert(to_regprocedure('public.work_order_job_path_states(uuid)') IS NULL AND (SELECT prosrc = ' SELECT NULL::jsonb ' FROM pg_proc WHERE proname = 'work_order_list_row'),
  'an unknown list row body is refused by the migration and the undo');
\echo 'work order list row states: pass'
