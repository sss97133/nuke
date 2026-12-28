-- Disposable PostgreSQL. Match the deployed wrappers and exercise both
-- public readers without letting either role run the compute functions.
\set ON_ERROR_STOP on
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END;
$roles$;

CREATE TABLE public.fixture_market_rows (
  reader text, key text, computed_at timestamptz, result jsonb, PRIMARY KEY(reader,key)
);
CREATE VIEW public.market_stats_cache AS SELECT * FROM public.fixture_market_rows;
GRANT SELECT ON public.market_stats_cache TO anon, authenticated;
CREATE FUNCTION public.get_make_market_stats_compute(text) RETURNS jsonb
  LANGUAGE sql STABLE AS $$SELECT jsonb_build_object('calculated_make',$1)$$;
CREATE FUNCTION public.get_year_market_stats_compute(integer) RETURNS jsonb
  LANGUAGE sql STABLE AS $$SELECT jsonb_build_object('calculated_year',$1)$$;
REVOKE EXECUTE ON FUNCTION public.get_make_market_stats_compute(text),
  public.get_year_market_stats_compute(integer) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_make_market_stats(p_make text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_cached jsonb;
BEGIN
  SELECT c.result INTO v_cached
  FROM public.market_stats_cache c
  WHERE c.reader = 'make'
    AND c.key = lower(p_make)
    AND c.computed_at > now() - interval '2 days';
  IF v_cached IS NOT NULL THEN
    RETURN v_cached;
  END IF;
  RETURN public.get_make_market_stats_compute(p_make);
END;
$function$;
CREATE OR REPLACE FUNCTION public.get_year_market_stats(p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_cached jsonb;
BEGIN
  SELECT c.result INTO v_cached
  FROM public.market_stats_cache c
  WHERE c.reader = 'year'
    AND c.key = p_year::text
    AND c.computed_at > now() - interval '2 days';
  IF v_cached IS NOT NULL THEN
    RETURN v_cached;
  END IF;
  RETURN public.get_year_market_stats_compute(p_year);
END;
$function$;
GRANT EXECUTE ON FUNCTION public.get_make_market_stats(text), public.get_year_market_stats(integer)
  TO anon, authenticated;

CREATE TEMP TABLE saved_readers AS
  SELECT oid,proowner,proacl,proconfig,provolatile,prosecdef,prosrc FROM pg_proc WHERE oid IN (
    'public.get_make_market_stats(text)'::regprocedure,'public.get_year_market_stats(integer)'::regprocedure);

-- Include a real zero, unknown time, future data, wrong key and malformed count.
INSERT INTO public.fixture_market_rows VALUES
  ('make','example',now()-interval '10 minutes','{"make":"Example","total_listings":12,"sell_through_pct":0.83}'),
  ('make','former',now()-interval '10 days','{"make":"former","total_listings":7,"top_models":[{"model":"Alpha","count":1}]}'),
  ('make','empty',now()-interval '5 days','{"make":"empty","total_listings":0}'),
  ('make','undated',NULL,'{"make":"undated","total_listings":20}'),
  ('make','future',now()+interval '1 day','{"make":"future","total_listings":6}'),
  ('make','different',now()-interval '6 days','{"make":"wrong","total_listings":10}'),
  ('make','bad',now()-interval '6 days','{"make":"bad","total_listings":"7"}'),
  ('year','1997',now()-interval '1 hour','{"year":1997,"total_listings":73,"sell_through_pct":1}'),
  ('year','1988',now()-interval '3 days','{"year":1988,"total_listings":83,"sell_through_pct":0.07}'),
  ('year','2003',now()-interval '1 hour','{"year":2004,"total_listings":7}'),
  ('year','2005',now()-interval '3 days','{"year":2005,"total_listings":-1}'),
  ('year','2006',now()-interval '3 days','{"year":2006,"total_listings":1.5}'),
  ('year','2007',now()-interval '3 days',NULL);

\ir ../migrations/20261228190116_classified_market_read_times.sql
\ir ../migrations/20261228190116_classified_market_read_times.sql
BEGIN;
INSERT INTO public.fixture_market_rows VALUES
  ('year','1999',now()-interval '2 days','{"year":1999,"total_listings":3}'),
  ('year','2000',now()-interval '2 days'+interval '1 second','{"year":2000,"total_listings":4}');
CREATE FUNCTION pg_temp.test_market_read() RETURNS void LANGUAGE plpgsql AS $test$
DECLARE
  x jsonb;
  r record;
  expected jsonb;
BEGIN
  IF has_function_privilege(current_user,'public.get_make_market_stats_compute(text)','execute')
    OR has_function_privilege(current_user,'public.get_year_market_stats_compute(integer)','execute') THEN
    RAISE EXCEPTION 'fixture exposed a computation';
  END IF;
  FOR r IN SELECT * FROM public.market_stats_cache LOOP
    x := CASE WHEN r.reader='make' THEN public.get_make_market_stats(upper(r.key))
              ELSE public.get_year_market_stats(r.key::int) END;
    expected := CASE
      WHEN r.key IN ('example','1997','2000') THEN r.result || jsonb_build_object('computed_at',r.computed_at)
      WHEN r.key IN ('former','empty','1988','1999') THEN jsonb_build_object('last_measured',r.result,'computed_at',r.computed_at)
    END;
    IF x IS DISTINCT FROM expected THEN RAISE EXCEPTION 'unexpected fields for %: %',r.key,x; END IF;
  END LOOP;
  IF public.get_make_market_stats('unknown') IS NOT NULL OR public.get_make_market_stats(NULL) IS NOT NULL
     OR public.get_year_market_stats(1905) IS NOT NULL OR public.get_year_market_stats(NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'a missing row produced a figure';
  END IF;
END;
$test$;
SET LOCAL ROLE anon;
SELECT pg_temp.test_market_read();
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT pg_temp.test_market_read();
RESET ROLE;
DO $privileged$
BEGIN
  IF public.get_make_market_stats('former') IS DISTINCT FROM '{"calculated_make":"former"}'::jsonb
    OR public.get_year_market_stats(1988) IS DISTINCT FROM '{"calculated_year":1988}'::jsonb
    OR public.get_make_market_stats('unlisted') IS DISTINCT FROM '{"calculated_make":"unlisted"}'::jsonb
    OR public.get_year_market_stats(1997)->>'total_listings' IS DISTINCT FROM '73' THEN
    RAISE EXCEPTION 'existing compute callers changed';
  END IF;
  IF EXISTS (SELECT FROM saved_readers s LEFT JOIN pg_proc p ON s.oid=p.oid WHERE
    ROW(s.proowner,s.proacl,s.proconfig,s.provolatile,s.prosecdef)
    IS DISTINCT FROM ROW(p.proowner,p.proacl,p.proconfig,p.provolatile,p.prosecdef)) THEN
    RAISE EXCEPTION 'public reader attributes changed';
  END IF;
END;
$privileged$;
ROLLBACK;

\ir ../rollbacks/20261228190116_classified_market_read_times_down.sql
\ir ../rollbacks/20261228190116_classified_market_read_times_down.sql
DO $verify$
BEGIN
  IF EXISTS (SELECT FROM saved_readers s LEFT JOIN pg_proc p ON s.oid=p.oid WHERE
    ROW(s.prosrc,s.proowner,s.proacl,s.proconfig,s.provolatile,s.prosecdef)
    IS DISTINCT FROM ROW(p.prosrc,p.proowner,p.proacl,p.proconfig,p.provolatile,p.prosecdef)) THEN
    RAISE EXCEPTION 'rollback did not restore original readers';
  END IF;
END;
$verify$;
