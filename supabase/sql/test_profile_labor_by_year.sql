-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_labor_by_year -f this-file.sql
-- Contract for 20261231153700_profile_labor_by_year.sql, on top of the contract of the days a person worked. Synthetic rows only.
--   * a row a year in each bucket, oldest first, and the years add up to the bucket's own totals;
--   * a visit over New Year counts once, in the year it ended where the car was; a year whose sessions have no length says so, not zero;
--   * everything else in the answer stays as it was, for a visitor and for the person; a visitor still gets no ids; the same people may call it;
--   * applying twice changes nothing; a reader somebody else changed stops it; the undo gives back the body, the note and the grants.
\ir test_work_days.sql
\ir ../migrations/20261230101517_work_days.sql
SELECT pg_temp.ok('it starts from the live body', (SELECT md5(prosrc) = '88f0f9752a7d6d0e5e09e6ea05475c3e' FROM pg_proc WHERE proname = 'profile_labor_read_v1'));
CREATE TEMP TABLE _as_was AS SELECT md5(p.prosrc) AS body, p.proacl::text AS acl, p.prosecdef, p.provolatile, p.proconfig, obj_description(p.oid, 'pg_proc') AS note FROM pg_proc p WHERE p.proname = 'profile_labor_read_v1';

-- a night over New Year where the car was, and a year with one session nobody timed
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, status)
SELECT pg_temp.k(900 + s.n), pg_temp.k(1), x.vehicle_id, s.a::date, s.a::timestamptz, s.b::timestamptz, s.m, 'derived'
  FROM (VALUES (1, '2023-12-31 20:00+00', '2024-01-02 03:00+00', 90), (2, '2022-05-05 18:00+00', '2022-05-05 18:00+00', 0)) AS s (n, a, b, m),
       (SELECT w.vehicle_id FROM public.work_sessions w WHERE w.id = pg_temp.k(26)) x;

SELECT pg_temp.sign_in(NULL, 'anon'); SET ROLE anon;
SELECT public.profile_labor_read_v1(pg_temp.k(1)) AS seen_before \gset
RESET ROLE; SELECT pg_temp.sign_in(1); SET ROLE authenticated;
SELECT public.profile_labor_read_v1(pg_temp.k(1)) AS own_before \gset
RESET ROLE;

\ir ../migrations/20261231153700_profile_labor_by_year.sql
\ir ../migrations/20261231153700_profile_labor_by_year.sql
SELECT pg_temp.ok('the same people may call it, as before, and it still only reads', (SELECT p.proacl::text = w.acl AND p.prosecdef = w.prosecdef AND p.provolatile = w.provolatile AND p.proconfig = w.proconfig
  FROM pg_proc p, _as_was w WHERE p.proname = 'profile_labor_read_v1'));

SELECT pg_temp.sign_in(NULL, 'anon'); SET ROLE anon;
SELECT public.profile_labor_read_v1(pg_temp.k(1)) AS seen \gset
RESET ROLE; SELECT pg_temp.sign_in(1); SET ROLE authenticated;
SELECT public.profile_labor_read_v1(pg_temp.k(1)) AS own \gset
RESET ROLE;
CREATE TEMP TABLE _years AS SELECT b.basis, (y ->> 'year')::int AS year, (y ->> 'sessions')::int AS sessions, (y ->> 'minutes')::int AS minutes, (y ->> 'vehicles')::int AS vehicles, o.ord
  FROM (VALUES ('inferred'), ('owner_confirmed')) b (basis) CROSS JOIN LATERAL jsonb_array_elements(:'seen'::jsonb -> b.basis -> 'by_year') WITH ORDINALITY o (y, ord);
SELECT pg_temp.ok('nothing else in the answer moved, for a visitor or for the person',
  (:'seen'::jsonb #- '{inferred,by_year}') #- '{owner_confirmed,by_year}' = :'seen_before'::jsonb AND (:'own'::jsonb #- '{inferred,by_year}') #- '{owner_confirmed,by_year}' = :'own_before'::jsonb);
SELECT pg_temp.ok('a visitor gets the years and no ids', :'seen'::jsonb #> '{inferred,by_year}' = :'own'::jsonb #> '{inferred,by_year}' AND :'seen'::jsonb #>> '{inferred,evidence_ids}' IS NULL);
SELECT pg_temp.ok('the years add up to the totals beside them', (SELECT bool_and(t.n = (:'seen'::jsonb -> t.basis ->> 'sessions')::int AND t.mins = (:'seen'::jsonb -> t.basis ->> 'minutes')::int AND t.sorted)
  FROM (SELECT basis, sum(sessions) AS n, sum(minutes) AS mins, array_agg(year ORDER BY ord) = array_agg(year ORDER BY year) AS sorted FROM _years GROUP BY basis) t) AND (SELECT count(DISTINCT basis) = 2 FROM _years));
SELECT pg_temp.ok('a visit over New Year counts once, in the year it ended', (SELECT sessions = 1 AND minutes = 90 AND vehicles = 1 FROM _years WHERE basis = 'inferred' AND year = 2024) AND NOT EXISTS (SELECT 1 FROM _years WHERE year = 2023));
SELECT pg_temp.ok('a year nobody timed says so', (SELECT sessions = 1 AND minutes IS NULL FROM _years WHERE basis = 'inferred' AND year = 2022));

CREATE OR REPLACE FUNCTION public.profile_labor_read_v1(p_user_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS 'SELECT NULL::jsonb';
\set ON_ERROR_STOP off
\ir ../migrations/20261231153700_profile_labor_by_year.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('it stops at a reader somebody else changed', (SELECT prosrc = 'SELECT NULL::jsonb' FROM pg_proc WHERE proname = 'profile_labor_read_v1'));
\ir ../rollbacks/20261231153700_profile_labor_by_year_down.sql
SELECT pg_temp.ok('the undo gives back the body, the note and the grants', (SELECT md5(p.prosrc) = w.body AND obj_description(p.oid, 'pg_proc') IS NOT DISTINCT FROM coalesce(w.note, obj_description(p.oid, 'pg_proc')) AND p.proacl::text = w.acl
  FROM pg_proc p, _as_was w WHERE p.proname = 'profile_labor_read_v1'));
\ir ../migrations/20261231153700_profile_labor_by_year.sql
SELECT pg_temp.ok('done', (SELECT md5(prosrc) = '1c300fa778e727ebbf26f0eaa46c969f' FROM pg_proc WHERE proname = 'profile_labor_read_v1'));
