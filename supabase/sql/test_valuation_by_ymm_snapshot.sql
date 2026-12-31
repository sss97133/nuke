-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_valuation_snapshot -f this-file.sql
-- Proves migration 20261220201500: the stored document is the computed one, served only for the default question, only while
-- fresh and only while every vehicle it cites is public; the refresh takes large year groups only, never answers itself from
-- the stored row, records a failure without losing the last good document, and is closed to visitors.
-- Starts from the fixture and function of test_valuation_by_ymm_public_cohort.sql.
\set ON_ERROR_STOP on
\ir test_valuation_by_ymm_public_cohort.sql
DROP FUNCTION public.valuation_by_ymm(integer,text,text,timestamptz,timestamptz,timestamptz,text,numeric,uuid,text);
\ir helpers/valuation_by_ymm_only_20261220.sql
GRANT EXECUTE ON FUNCTION public.valuation_by_ymm(integer,text,text,timestamptz,timestamptz,timestamptz,text,numeric,uuid,text) TO anon, authenticated, service_role;

CREATE TABLE public.make_model_terminal_snapshot (subject_id uuid PRIMARY KEY REFERENCES public.make_model_profiles(subject_id), payload jsonb);
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid serial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(a text, b text, c text) RETURNS integer LANGUAGE sql AS $$ INSERT INTO cron.job (jobname, schedule, command) VALUES (a, b, c) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(a integer) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = a RETURNING true $$;
CREATE TABLE public.t_registered (jobname text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer,
  p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text,
  p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL)
  RETURNS void LANGUAGE sql AS $$ INSERT INTO public.t_registered VALUES (p_jobname) $$;

\ir ../migrations/20261220201500_valuation_by_ymm_snapshot.sql
\ir ../migrations/20261220201500_valuation_by_ymm_snapshot.sql
SELECT public.t_assert((SELECT count(*) = 1 FROM cron.job WHERE jobname = 'valuation-by-ymm-snapshot'), 'one job after two runs');
SELECT public.t_assert((SELECT count(*) FROM regexp_matches(pg_get_functiondef('public.valuation_by_ymm(integer,text,text,timestamptz,timestamptz,timestamptz,text,numeric,uuid,text)'::regprocedure), 'valuation_snapshot_v1', 'g')) = 1, 'one inserted block after two runs');
SELECT public.t_assert((SELECT prosecdef AND provolatile = 's' AND proconfig::text LIKE '%statement_timeout=10s%' FROM pg_proc
  WHERE oid = 'public.valuation_by_ymm(integer,text,text,timestamptz,timestamptz,timestamptz,text,numeric,uuid,text)'::regprocedure)
  AND has_function_privilege('anon', 'public.valuation_by_ymm(integer,text,text,timestamptz,timestamptz,timestamptz,text,numeric,uuid,text)', 'execute'), 'the reader keeps its attributes and grants');
SELECT public.t_assert(NOT has_table_privilege('anon', 'public.valuation_by_ymm_snapshot', 'select')
  AND NOT has_function_privilege('anon', 'public.valuation_by_ymm_snapshot_refresh(integer,integer)', 'execute'), 'visitors cannot read the table or run the refresh');

-- The clocks inside a document differ between two readings; everything else must not.
CREATE FUNCTION public.t_same(d jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT d #- '{receipt,computed_at}' #- '{receipt,event_from}' #- '{receipt,event_before}' #- '{receipt,evidence_as_of}' #- '{source_context,observed_at}' $$;
CREATE TABLE public.t_live AS SELECT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe') doc;
SELECT public.t_assert((SELECT (doc #>> '{stats,sold_count}')::int > 0 AND doc #>> '{receipt,cohort,basis}' = 'registered_same_year_model_context' FROM public.t_live), 'the fixture has sales in the default window');

-- A small group is not stored, a large one is.
INSERT INTO public.make_model_terminal_snapshot SELECT subject_id, '{"cohort_count": {"value": 799}}' FROM public.make_model_profiles WHERE grain = 'year' AND canonical_model = 'Coupe' AND year = 1970;
SELECT public.t_assert((public.valuation_by_ymm_snapshot_refresh(5, 20) ->> 'built')::int = 0, 'under 800 cars: not stored');
UPDATE public.make_model_terminal_snapshot SET payload = '{"cohort_count": {"value": 800}}';
SELECT public.t_assert((public.valuation_by_ymm_snapshot_refresh(5, 20) ->> 'built')::int = 1, '800 cars: stored');
SELECT set_config('app.valuation_recompute', '', false);
SELECT public.t_assert((SELECT public.t_same(public.valuation_by_ymm(1970, 'Synthetic', 'Coupe')) = public.t_same(l.doc)
  AND public.valuation_by_ymm(1970, 'Synthetic', 'Coupe') #> '{receipt,computed_at}' = s.payload #> '{receipt,computed_at}'
  FROM public.valuation_by_ymm_snapshot s, public.t_live l), 'the served document is the stored one and equals the computed one, its clocks aside');
SELECT public.t_assert((SELECT cardinality(cited_vehicle_ids) > 0 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(payload #> '{receipt,eligible}') e WHERE (e ->> 'vehicleId')::uuid <> ALL (cited_vehicle_ids)) FROM public.valuation_by_ymm_snapshot), 'every sale''s vehicle is cited');
SELECT public.t_assert((public.valuation_by_ymm_snapshot_refresh(5, 20) ->> 'built')::int = 0, 'a fresh row is left alone');

-- Marked, so a stored answer can be told from a computed one.
UPDATE public.valuation_by_ymm_snapshot SET payload = payload || '{"t_stored": true}';
SET ROLE anon;
SELECT set_config('app.valuation_recompute', '', false);
SELECT public.valuation_by_ymm(1970, 'synthetic', 'COUPE') ? 't_stored' AS visitor_stored \gset
RESET ROLE;
SELECT public.t_assert(:'visitor_stored'::boolean, 'a signed-out visitor gets the stored document');
SELECT public.t_assert(public.valuation_by_ymm(1970, 'synthetic', 'COUPE') -> 'query' = '{"year": 1970, "make": "synthetic", "model": "COUPE"}'
  AND public.valuation_by_ymm(1970, 'synthetic', 'COUPE') #>> '{receipt,cohort,label}' = '1970 synthetic COUPE', 'the answer names what was asked');
SELECT public.t_assert(NOT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe', p_price => 5000) ? 't_stored', 'a price is computed');
SELECT public.t_assert(NOT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe', p_currency => 'EUR') ? 't_stored', 'another currency is computed');
SELECT public.t_assert(NOT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe', p_event_from => now() - interval '1 year') ? 't_stored', 'another window is computed');
SELECT public.t_assert(NOT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe', p_event_before => now()) ? 't_stored', 'an end date is computed');
SELECT public.t_assert(NOT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe', p_evidence_as_of => now()) ? 't_stored', 'an evidence date is computed');
SELECT public.t_assert(NOT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe', p_subject_vehicle_id => (SELECT cited_vehicle_ids[1] FROM public.valuation_by_ymm_snapshot)) ? 't_stored', 'a subject car is computed');

-- A cited vehicle that leaves public view takes the stored document with it, each of the three ways.
UPDATE public.vehicles SET is_public = false WHERE id = (SELECT cited_vehicle_ids[1] FROM public.valuation_by_ymm_snapshot);
SELECT public.t_assert(NOT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe') ? 't_stored', 'a cited vehicle made private: computed');
UPDATE public.vehicles SET is_public = true, deleted_at = now() WHERE id = (SELECT cited_vehicle_ids[1] FROM public.valuation_by_ymm_snapshot);
SELECT public.t_assert(NOT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe') ? 't_stored', 'a cited vehicle deleted: computed');
UPDATE public.vehicles SET deleted_at = NULL, listing_kind = 'non_vehicle_item' WHERE id = (SELECT cited_vehicle_ids[1] FROM public.valuation_by_ymm_snapshot);
SELECT public.t_assert(NOT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe') ? 't_stored', 'a cited vehicle ruled a part: computed');
UPDATE public.vehicles SET listing_kind = NULL WHERE id = (SELECT cited_vehicle_ids[1] FROM public.valuation_by_ymm_snapshot);
SELECT public.t_assert(public.valuation_by_ymm(1970, 'Synthetic', 'Coupe') ? 't_stored', 'public again: stored');

-- Age.
UPDATE public.valuation_by_ymm_snapshot SET computed_at = now() - interval '49 hours', attempted_at = now() - interval '21 hours';
SELECT public.t_assert(NOT public.valuation_by_ymm(1970, 'Synthetic', 'Coupe') ? 't_stored', 'over 48 hours old: computed');
SELECT public.t_assert((public.valuation_by_ymm_snapshot_refresh(5, 20) ->> 'built')::int = 1, 'over 20 hours since the last try: rebuilt');
SELECT set_config('app.valuation_recompute', '', false);
SELECT public.t_assert((SELECT NOT payload ? 't_stored' AND computed_at > now() - interval '1 minute' FROM public.valuation_by_ymm_snapshot), 'rebuilt from the ledger, not from the stored row');

-- A failed rebuild keeps the last good document.
UPDATE public.valuation_by_ymm_snapshot SET attempted_at = now() - interval '21 hours';
ALTER FUNCTION public.cohort_members_public(uuid) RENAME TO cohort_members_public_away;
SELECT public.t_assert((public.valuation_by_ymm_snapshot_refresh(5, 20) ->> 'failed')::int = 1, 'a broken read is counted');
SELECT public.t_assert((SELECT payload IS NOT NULL AND last_error LIKE '%cohort_members_public%' FROM public.valuation_by_ymm_snapshot), 'the error is kept beside the last good document');
SELECT public.t_assert((public.valuation_by_ymm_snapshot_refresh(5, 20) ->> 'failed')::int = 0, 'a failure is not retried at once');
ALTER FUNCTION public.cohort_members_public_away(uuid) RENAME TO cohort_members_public;
SELECT 'valuation_by_ymm snapshot contract: PASS' AS result;
