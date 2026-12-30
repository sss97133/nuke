-- Contract for 20261230083500_role_start_is_said.sql: a role's start date is what somebody said, or empty.
-- Fixture rows only, in an empty disposable PG17 database named dm_refinement_*.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.organization_contributors') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
SET timezone = 'America/Los_Angeles';  -- a session's own clock must not decide which day a row was typed
CREATE TABLE public.organization_contributors (id integer PRIMARY KEY, role text, start_date date DEFAULT CURRENT_DATE, created_at timestamptz DEFAULT now());
INSERT INTO public.organization_contributors VALUES
  (1, 'typed that day',              '2025-11-01', '2025-11-01 22:25+00'),
  (2, 'typed in the evening',        '2026-02-04', '2026-02-04 02:58+00'),
  (3, 'said: began in 2024',         '2024-01-01', '2025-11-02 03:39+00'),
  (4, 'said: the day before',        '2026-02-28', '2026-03-01 19:12+00'),
  (5, 'already empty',               NULL,         '2026-03-01 19:12+00');
CREATE TEMP TABLE before AS TABLE public.organization_contributors;

\ir ../migrations/20261230083500_role_start_is_said.sql

SELECT pg_temp.ok('dates that only repeat the entry day are gone, by the clock the default used', (SELECT array_agg(id ORDER BY id) = '{1,2,5}' FROM public.organization_contributors WHERE start_date IS NULL));
SELECT pg_temp.ok('dates somebody gave stay', (SELECT bool_and(o.start_date = b.start_date) AND count(*) = 2 FROM public.organization_contributors o JOIN before b USING (id) WHERE id IN (3, 4)));
SELECT pg_temp.ok('nothing else on any row moved', NOT EXISTS (SELECT to_jsonb(o) - 'start_date' FROM public.organization_contributors o EXCEPT SELECT to_jsonb(b) - 'start_date' FROM before b));
INSERT INTO public.organization_contributors (id, role) VALUES (6, 'typed from now on');
INSERT INTO public.organization_contributors (id, role, start_date) VALUES (7, 'said today, after the fix', (now() AT TIME ZONE 'UTC')::date);
SELECT pg_temp.ok('a new row with no date says so', (SELECT start_date IS NULL FROM public.organization_contributors WHERE id = 6));
SELECT pg_temp.ok('the gauge can see it: statistics are fresh', (SELECT null_frac > 0.5 FROM pg_stats WHERE tablename = 'organization_contributors' AND attname = 'start_date'));
UPDATE public.organization_contributors SET created_at = '2026-12-31 12:00+00', start_date = '2026-12-31' WHERE id = 7;
\ir ../migrations/20261230083500_role_start_is_said.sql
SELECT pg_temp.ok('a second apply leaves a role that did begin on its entry day alone', (SELECT start_date = '2026-12-31' FROM public.organization_contributors WHERE id = 7));

DELETE FROM public.organization_contributors WHERE id > 5;
\ir ../rollbacks/20261230083500_role_start_is_said_down.sql
SELECT pg_temp.ok('the rollback restores the entry days and the default', (SELECT bool_and(o.start_date IS NOT DISTINCT FROM b.start_date) FROM public.organization_contributors o JOIN before b USING (id) WHERE id <= 4)
  AND (SELECT column_default = 'CURRENT_DATE' FROM information_schema.columns WHERE table_name = 'organization_contributors' AND column_name = 'start_date'));
