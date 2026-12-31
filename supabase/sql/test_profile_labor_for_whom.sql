-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_labor_for_whom -f this-file.sql
-- Contract for 20261231164500_profile_labor_for_whom.sql, on top of the contract of the years. Synthetic rows only.
--   * own, other and open add up to the bucket's own totals; a bucket names only the kinds it has;
--   * one settled session speaks for its visit; two that disagree leave it open;
--   * a visitor and the person get the same three counts, and no car or id with them; everything else in the answer stays as it was;
--   * applying twice changes nothing; a reader somebody else changed stops it; the undo gives back the body, the note and the grants.
\ir test_profile_labor_by_year.sql
CREATE TEMP TABLE _as_was_2 AS SELECT md5(p.prosrc) AS body, p.proacl::text AS acl, p.prosecdef, p.provolatile, p.proconfig, obj_description(p.oid, 'pg_proc') AS note FROM pg_proc p WHERE p.proname = 'profile_labor_read_v1';

-- The column 20261231031500 gives a session: whose car it was that day.
ALTER TABLE public.work_sessions ADD COLUMN own_car boolean;
CREATE TEMP TABLE _v AS SELECT row_number() OVER (ORDER BY v.confirmed, v.start_time, v.vehicle_id) AS n, v.* FROM public.work_visits(pg_temp.k(1)) v;
CREATE TEMP TABLE _pairs AS SELECT v.n, v.session_ids FROM _v v WHERE NOT v.confirmed AND cardinality(v.session_ids) = 2 ORDER BY v.n LIMIT 2;
CREATE TEMP TABLE _single AS SELECT v.n, v.session_ids FROM _v v WHERE NOT v.confirmed AND cardinality(v.session_ids) = 1 AND v.minutes IS NOT NULL ORDER BY v.n LIMIT 2;
-- one visit theirs by one of its two sessions, one visit whose two sessions disagree, one theirs and one somebody else's by their only session
UPDATE public.work_sessions w SET own_car = true  FROM (SELECT session_ids FROM _pairs ORDER BY n LIMIT 1) p WHERE w.id = p.session_ids[1];
UPDATE public.work_sessions w SET own_car = (w.id = p.session_ids[1]) FROM (SELECT session_ids FROM _pairs ORDER BY n DESC LIMIT 1) p WHERE w.id = ANY (p.session_ids);
UPDATE public.work_sessions w SET own_car = true  FROM (SELECT session_ids FROM _single ORDER BY n LIMIT 1) p WHERE w.id = p.session_ids[1];
UPDATE public.work_sessions w SET own_car = false FROM (SELECT session_ids FROM _single ORDER BY n DESC LIMIT 1) p WHERE w.id = p.session_ids[1];
SELECT pg_temp.ok('the made-up work has what this asks about', (SELECT count(*) = 2 FROM _pairs) AND (SELECT count(*) = 2 FROM _single) AND (SELECT count(*) = 5 FROM public.work_sessions WHERE own_car IS NOT NULL));

SELECT pg_temp.sign_in(NULL, 'anon'); SET ROLE anon;
SELECT public.profile_labor_read_v1(pg_temp.k(1)) AS seen_before \gset
RESET ROLE; SELECT pg_temp.sign_in(1); SET ROLE authenticated;
SELECT public.profile_labor_read_v1(pg_temp.k(1)) AS own_before \gset
RESET ROLE;

\ir ../migrations/20261231164500_profile_labor_for_whom.sql
\ir ../migrations/20261231164500_profile_labor_for_whom.sql
SELECT pg_temp.ok('the same people may call it, as before, and it still only reads', (SELECT p.proacl::text = w.acl AND p.prosecdef = w.prosecdef AND p.provolatile = w.provolatile AND p.proconfig = w.proconfig
  FROM pg_proc p, _as_was_2 w WHERE p.proname = 'profile_labor_read_v1'));

SELECT pg_temp.sign_in(NULL, 'anon'); SET ROLE anon;
SELECT public.profile_labor_read_v1(pg_temp.k(1)) AS seen \gset
RESET ROLE; SELECT pg_temp.sign_in(1); SET ROLE authenticated;
SELECT public.profile_labor_read_v1(pg_temp.k(1)) AS own \gset
RESET ROLE;
SELECT pg_temp.ok('nothing else in the answer moved, for a visitor or for the person',
  (:'seen'::jsonb #- '{inferred,for_whom}') #- '{owner_confirmed,for_whom}' = :'seen_before'::jsonb AND (:'own'::jsonb #- '{inferred,for_whom}') #- '{owner_confirmed,for_whom}' = :'own_before'::jsonb);

CREATE TEMP TABLE _whom AS SELECT b.basis, w.whose, (w.j ->> 'sessions')::int AS sessions, (w.j ->> 'minutes')::int AS minutes, (w.j ->> 'vehicles')::int AS vehicles, w.j
  FROM (VALUES ('inferred'), ('owner_confirmed')) b (basis) CROSS JOIN LATERAL jsonb_each(:'seen'::jsonb -> b.basis -> 'for_whom') w (whose, j);
SELECT pg_temp.ok('the three add up to the totals beside them', (SELECT bool_and(t.n = (:'seen'::jsonb -> t.basis ->> 'sessions')::int AND t.mins = (:'seen'::jsonb -> t.basis ->> 'minutes')::int)
  FROM (SELECT basis, sum(sessions) AS n, sum(minutes) AS mins FROM _whom GROUP BY basis) t) AND (SELECT count(DISTINCT basis) = 2 FROM _whom));
SELECT pg_temp.ok('one settled session speaks for its visit, and each kind counts its own',
  (SELECT sessions = 2 FROM _whom WHERE basis = 'inferred' AND whose = 'own') AND (SELECT sessions = 1 AND vehicles = 1 FROM _whom WHERE basis = 'inferred' AND whose = 'other'));
SELECT pg_temp.ok('two sessions that disagree leave their visit open', (SELECT w.sessions = (SELECT count(*) FROM _v WHERE NOT confirmed) - 3 FROM _whom w WHERE w.basis = 'inferred' AND w.whose = 'open'));
SELECT pg_temp.ok('a bucket names only the kinds it has', (SELECT array_agg(whose) = ARRAY['open'] FROM _whom WHERE basis = 'owner_confirmed'));
SELECT pg_temp.ok('a visitor gets the same counts as the person, and nothing beside them', :'seen'::jsonb #> '{inferred,for_whom}' = :'own'::jsonb #> '{inferred,for_whom}'
  AND (SELECT bool_and((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(j) k) = ARRAY['minutes', 'sessions', 'vehicles']) FROM _whom));

CREATE OR REPLACE FUNCTION public.profile_labor_read_v1(p_user_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS 'SELECT NULL::jsonb';
\set ON_ERROR_STOP off
\ir ../migrations/20261231164500_profile_labor_for_whom.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('it stops at a reader somebody else changed', (SELECT prosrc = 'SELECT NULL::jsonb' FROM pg_proc WHERE proname = 'profile_labor_read_v1'));
\ir ../rollbacks/20261231164500_profile_labor_for_whom_down.sql
SELECT pg_temp.ok('the undo gives back the body, the note and the grants', (SELECT md5(p.prosrc) = w.body AND obj_description(p.oid, 'pg_proc') = w.note AND p.proacl::text = w.acl
  FROM pg_proc p, _as_was_2 w WHERE p.proname = 'profile_labor_read_v1'));
\ir ../migrations/20261231164500_profile_labor_for_whom.sql
SELECT pg_temp.ok('done', (SELECT md5(prosrc) = 'dd7219af3161901baf258c12a8f07a4f' FROM pg_proc WHERE proname = 'profile_labor_read_v1'));
