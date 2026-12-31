-- Disposable PG17. Start with the existing job contract and its synthetic
-- clock, ticket, registry and alarm tables. It ends by rolling the job back.
\ir test_done_checks.sql
\set ON_ERROR_STOP on
\ir ../migrations/20261230091500_done_checks.sql
DELETE FROM public.done_checks;
CREATE TEMP TABLE original AS SELECT relacl, reloptions FROM pg_class WHERE oid = 'public.v_done_checks'::regclass;
SELECT public.t_row('prior-zero','SELECT 1 AS left_n, 1 AS of_n FROM public.missing_fixture',3,ARRAY[0]::bigint[]);
SELECT public.t_ok(public.done_checks_record()->>'status'='passed' AND public.t_state('prior-zero')='done',
  'reproduce the old false pass with just one failed check');
\ir ../migrations/20261230103000_done_check_evidence.sql
\ir ../migrations/20261230103000_done_check_evidence.sql
SELECT public.t_ok((SELECT state='unverified' AND left_n=0 AND of_n=100 AND error IS NOT NULL AND counted_at=
     (SELECT measured_at FROM public.done_check_runs WHERE key='prior-zero' AND left_n=0)
   FROM public.v_done_checks WHERE key='prior-zero'), 'retain the zero with its actual observation time');
SELECT public.t_ok((SELECT r->>'status'='partial' AND r->>'unfinished'='1' AND r->>'ringing'='0'
   FROM (SELECT public.done_checks_record() r) x), 'no fresh pass, no premature alarm');
SELECT public.t_ok(NOT public.t_rings('prior-zero'), 'one failure after zero has grace');
SELECT public.t_row('new-zero','SELECT 0 AS left_n, 50 AS of_n',3,'{}');
SELECT public.t_row('prior-five','SELECT 1 AS left_n, 1 AS of_n FROM public.missing_fixture',3,ARRAY[5]::bigint[]);
SELECT public.done_checks_record();
SELECT public.t_ok(public.t_state('new-zero')='done', 'fresh zero is done');
SELECT public.t_ok((SELECT left_n=5 AND counted_at=(SELECT measured_at FROM public.done_check_runs WHERE key='prior-five' AND left_n=5)
   FROM public.v_done_checks WHERE key='prior-five'), 'positive carryover also keeps its own time');
UPDATE public.done_check_runs SET run_day = run_day - 1, measured_at = measured_at - interval '1 day';
SELECT public.done_checks_record();
SELECT public.t_ok(public.t_state('prior-zero')='not_counted' AND public.t_rings('prior-zero'), 'second failure rings');
UPDATE public.done_check_runs SET run_day = run_day - 1, measured_at = measured_at - interval '1 day';
UPDATE public.done_checks SET count_sql='SELECT 0 AS left_n, 120 AS of_n' WHERE key='prior-zero';
SELECT public.done_checks_record();
SELECT public.t_ok(public.t_state('prior-zero')='done' AND NOT public.t_rings('prior-zero')
  AND (SELECT of_n=120 AND error IS NULL FROM public.v_done_checks WHERE key='prior-zero'), 'successful recount clears the episode');
SELECT public.t_ok((SELECT c.relacl = o.relacl AND c.reloptions = o.reloptions FROM pg_class c CROSS JOIN original o
 WHERE c.oid='public.v_done_checks'::regclass), 'same grants and invoker mode');
SELECT public.t_ok((SELECT count(*)=15 AND bool_and(col_description(attrelid,attnum) IS NOT NULL) FROM pg_attribute
 WHERE attrelid IN ('public.done_checks'::regclass,'public.done_check_runs'::regclass) AND attnum>0 AND NOT attisdropped), 'all 15 fields documented');
COMMENT ON COLUMN public.done_check_runs.ms IS 'Later correction';
\ir ../rollbacks/20261230103000_done_check_evidence_down.sql
\ir ../rollbacks/20261230103000_done_check_evidence_down.sql
\ir ../migrations/20261230103000_done_check_evidence.sql
SELECT public.t_ok((SELECT col_description(attrelid,attnum)='Later correction' FROM pg_attribute
 WHERE attrelid='public.done_check_runs'::regclass AND attname='ms'), 'rollback and reapply preserve later documentation');
SELECT 'done check evidence passed' AS result;
