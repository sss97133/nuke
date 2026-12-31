-- Empty disposable PG17 dm_refinement_* database only. Synthetic rows; never run on production.
-- Contract for 20261230214500_market_slice.sql:
--   * the bars, the boxes, the total and the list of cars are the same sales, for every period, make, family and model;
--   * a period holds exactly its own days: the sale on its first and last day, none before or after;
--   * every house counts; smaller groups and parts are folded and lose no car;
--   * the stored answers are the computed ones, are rebuilt by the job that rebuilds the fold, and one make's answer ends on
--     the same day as the stored answer for every make;
--   * a visitor may ask for a cut and its cars, and nothing else; a private car is counted by the fold and not listed.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.mv_family_sales') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
SET TIME ZONE 'UTC';
CREATE FUNCTION pg_temp.ok(label text, value boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF value IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE TABLE cron.job_run_details (runid bigserial PRIMARY KEY, jobid bigint, status text, end_time timestamptz);
CREATE FUNCTION cron.alter_job(job_id bigint, command text) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job SET command = alter_job.command WHERE jobid = job_id $$;
INSERT INTO cron.job (jobname, schedule, command) VALUES ('refresh-family-sales', '10 10 * * *', 'REFRESH');
INSERT INTO cron.job_run_details (jobid, status, end_time) VALUES (1, 'succeeded', now() - interval '3 days'), (1, 'succeeded', now()), (1, 'failed', now() + interval '3 days');
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL,
  said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 7);

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, model text, title text, primary_image_url text, is_public boolean, deleted_at timestamptz);
CREATE TABLE public.mv_family_sales (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), brand text, family_key text, model text, year int,
  source text, usd bigint, sale_date date);
CREATE TABLE public.mv_family_outcomes (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), model text, model_key text);
CREATE TABLE public.mv_family_market (brand text, family_key text, family text, model_key text);
CREATE TABLE public.model_name_decodes (brand text, family_key text, model_key text, sub_model text, sub_model_key text);
CREATE VIEW public.v_family_sales_by_venue AS SELECT * FROM public.mv_family_sales;
-- 12 makes of 4 families, 4 model names in each (two of them the same model), one sale every nine hours or so back to 2001,
-- at three houses. Plus a run of 400 one-off makes, one cheap car each, so the fold has something to fold.
CREATE TEMP TABLE seed AS
SELECT md5('sale' || n)::uuid AS id, 'Make ' || lpad((n % 12)::text, 2, '0') AS brand,
       CASE WHEN n % 11 = 0 THEN 'other' ELSE 'f' || (n % 12) || '-' || (n / 12 % 4) END AS fk,
       n / 48 % 4 AS m, 5000 + (n * 7919) % 400000 AS usd, current_date - 1 - (n * n / 1500) AS day,
       (ARRAY['House A', 'House B', 'House C'])[n % 3 + 1] AS house
FROM generate_series(0, 3700) n
UNION ALL
SELECT md5('one-off' || n)::uuid, 'One-off ' || n, 'other', 0, 900 + n, current_date - 1 - n, 'House A' FROM generate_series(1, 400) n;
DELETE FROM seed WHERE day < date '1999-01-01';
INSERT INTO public.vehicles SELECT id, 1960 + (usd % 60), 'Model ' || m, 'A car', 'https://example.test/' || id || '.jpg', true, NULL FROM seed;
INSERT INTO public.mv_family_sales SELECT id, brand, fk, 'Model ' || m, 1960, house, usd, day FROM seed;
INSERT INTO public.mv_family_outcomes SELECT id, 'Model ' || m, 'model ' || m FROM seed;
INSERT INTO public.mv_family_market SELECT DISTINCT brand, fk, CASE WHEN fk <> 'other' THEN 'Family ' || fk END, 'model ' || m FROM seed;
-- Models 2 and 3 are one model under two spellings; model 1 is not decoded yet.
INSERT INTO public.model_name_decodes SELECT DISTINCT brand, fk, 'model ' || m, CASE m WHEN 0 THEN 'Zero' ELSE 'Two' END, CASE m WHEN 0 THEN 'zero' ELSE 'two' END FROM seed WHERE m <> 1;

\ir ../migrations/20261230214500_market_slice.sql

-- What a page adds up, from the boxes alone.
CREATE FUNCTION pg_temp.boxes(j jsonb, OUT n bigint, OUT usd numeric) LANGUAGE sql AS $$
  SELECT coalesce(sum((a->>1)::bigint), 0), coalesce(sum((a->>2)::numeric), 0)
  FROM jsonb_array_elements(j->'groups') g, jsonb_array_elements(g->2) p, jsonb_array_elements(p->2) a $$;
CREATE FUNCTION pg_temp.boxes_by_bar(j jsonb) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_agg(jsonb_build_array(coalesce(x.n, 0), coalesce(x.usd, 0)) ORDER BY b.i)
  FROM generate_series(0, jsonb_array_length(j->'bars') - 1) b(i) LEFT JOIN (
    SELECT (a->>0)::int AS i, sum((a->>1)::bigint) AS n, sum((a->>2)::numeric) AS usd
    FROM jsonb_array_elements(j->'groups') g, jsonb_array_elements(g->2) p, jsonb_array_elements(p->2) a GROUP BY 1) x USING (i) $$;
CREATE FUNCTION pg_temp.agrees(p text, b text DEFAULT NULL, f text DEFAULT NULL, m text DEFAULT NULL) RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE j jsonb := public.market_slice(p, b, f, m); c jsonb; x record; facts record;
BEGIN
  c := public.market_slice_cars((j#>>'{bars,0,0}')::date, (j#>>'{bars,-1,1}')::date, b, f, m, 1, 0);
  SELECT * INTO x FROM pg_temp.boxes(j);
  SELECT count(*) AS n, coalesce(sum(s.usd), 0) AS usd INTO facts FROM public.mv_family_sales s JOIN public.mv_family_outcomes o USING (vehicle_id)
  LEFT JOIN public.model_name_decodes d ON d.brand = s.brand AND d.family_key = s.family_key AND d.model_key = o.model_key
  WHERE s.sale_date BETWEEN (j#>>'{bars,0,0}')::date AND current_date - 1 AND (b IS NULL OR s.brand = b) AND (f IS NULL OR s.family_key = f)
    AND (m IS NULL OR coalesce(d.sub_model_key, o.model_key) = m);
  RETURN facts.n = (j->>'n')::bigint AND facts.usd = (j->>'usd')::numeric AND x.n = facts.n AND x.usd = facts.usd
    AND (c->>'n')::bigint = facts.n AND (c->>'usd')::numeric = facts.usd
    AND pg_temp.boxes_by_bar(j) = (SELECT jsonb_agg(jsonb_build_array(r->2, r->3)) FROM jsonb_array_elements(j->'bars') r)
    AND (j#>>'{bars,-1,1}')::date = current_date - 1;
END $$;

SELECT pg_temp.ok(p || ': the bars, the boxes, the total and the cars are the same sales', pg_temp.agrees(p)) FROM unnest(ARRAY['1w', '1m', '3m', '1y', '5y', 'all']) p;
SELECT pg_temp.ok(p || ': also inside a make, a family and a model',
  pg_temp.agrees(p, 'Make 01') AND pg_temp.agrees(p, 'Make 01', 'f1-0') AND pg_temp.agrees(p, 'Make 01', 'f1-0', 'two') AND pg_temp.agrees(p, 'Make 01', 'f1-0', 'model 1')
  AND pg_temp.agrees(p, 'Make 00', 'other')) FROM unnest(ARRAY['1w', '1m', '3m', '1y', '5y', 'all']) p;
SELECT pg_temp.ok('the periods differ: a longer one holds more cars', (SELECT array_agg((public.market_slice(p)->>'n')::int ORDER BY o) = array_agg((public.market_slice(p)->>'n')::int ORDER BY (public.market_slice(p)->>'n')::int)
  AND count(DISTINCT public.market_slice(p)->>'n') = 6 FROM unnest(ARRAY['1w', '1m', '3m', '1y', '5y', 'all']) WITH ORDINALITY t(p, o)));

-- The bars of a period meet without a gap or an overlap, and the edges count.
SELECT pg_temp.ok(p || ': one bar starts the day after the last one ended', (
  SELECT bool_and(first_day = last_before + 1) AND count(*) = jsonb_array_length(public.market_slice(p)->'bars') - 1 FROM (
    SELECT (r->>0)::date AS first_day, lag((r->>1)::date) OVER (ORDER BY o) AS last_before
    FROM jsonb_array_elements(public.market_slice(p)->'bars') WITH ORDINALITY t(r, o)) x WHERE last_before IS NOT NULL)) FROM unnest(ARRAY['1w', '1m', '3m', '1y', '5y', 'all']) p;
SELECT pg_temp.ok('bars per period', (SELECT array_agg(jsonb_array_length(public.market_slice(p)->'bars') ORDER BY o) = ARRAY[7, 30, 13, 52, 60, extract(year FROM current_date - 1)::int - 1998]
  FROM unnest(ARRAY['1w', '1m', '3m', '1y', '5y', 'all']) WITH ORDINALITY t(p, o)));

-- Folding: no more than the largest are named, the rest are one group, and the count of makes is told.
SELECT pg_temp.ok('the smaller makes are one group without a name', (
  SELECT jsonb_array_length(j->'groups') BETWEEN 101 AND 201 AND j#>>'{groups,-1,0}' IS NULL AND jsonb_array_length(j#>'{groups,-1,2}') = 1
     AND (j->>'unnamed_groups')::int + jsonb_array_length(j->'groups') - 1 = (SELECT count(DISTINCT brand) FROM public.mv_family_sales) FROM (SELECT public.market_slice('all') j) q));
SELECT pg_temp.ok('names: a make by its name, a family by its family, a car without a family as other', (
  SELECT j @> '{"groups": [["Make 01", "Make 01", [["f1-0", "Family f1-0"], ["other", null]]]]}' FROM (SELECT public.market_slice('all') j) q));
SELECT pg_temp.ok('two spellings of one model are one box', (
  SELECT count(*) FILTER (WHERE g->>0 = 'two' AND g->>1 = 'Two') = 1 AND count(*) FILTER (WHERE g->>0 IN ('model 2', 'model 3')) = 0 AND count(*) FILTER (WHERE g->>0 = 'model 1' AND g->>1 = 'Model 1') = 1
  FROM jsonb_array_elements(public.market_slice('all', 'Make 01', 'f1-0')->'groups') g));
SELECT pg_temp.ok('every house counts', (SELECT count(DISTINCT c->>'house') = 3 FROM jsonb_array_elements(public.market_slice_cars(current_date - 31, current_date - 1)->'cars') c));

-- The cars: highest first, in pages that do not repeat, and none that is private.
SELECT pg_temp.ok('pages follow each other', (
  SELECT count(*) = 40 AND count(DISTINCT c->>'id') = 40 AND bool_and((c->>'usd')::int <= coalesce(before, 2147483647)) FROM (
    SELECT c, lag((c->>'usd')::int) OVER (ORDER BY o, i) AS before FROM (VALUES (0), (20)) p(o)
    CROSS JOIN LATERAL jsonb_array_elements(public.market_slice_cars(current_date - 366, current_date - 1, p_limit => 20, p_offset => p.o)->'cars') WITH ORDINALITY t(c, i)) x));
SELECT pg_temp.ok('the middle prices are real sales of the cut', (
  SELECT (j->'middle') = (SELECT jsonb_build_array(percentile_disc(0.25) WITHIN GROUP (ORDER BY usd), percentile_disc(0.5) WITHIN GROUP (ORDER BY usd), percentile_disc(0.75) WITHIN GROUP (ORDER BY usd))
                          FROM public.mv_family_sales WHERE brand = 'Make 01' AND family_key = 'f1-0' AND sale_date BETWEEN current_date - 366 AND current_date - 1)
  FROM (SELECT public.market_slice_cars(current_date - 366, current_date - 1, 'Make 01', 'f1-0') j) q)
  AND public.market_slice_cars(current_date - 7, current_date - 1, 'Nobody') @> '{"n": 0, "cars": []}');
UPDATE public.vehicles SET is_public = false WHERE id = (SELECT (public.market_slice_cars(current_date - 366, current_date - 1)#>>'{cars,0,id}')::uuid);
SELECT pg_temp.ok('a car made private is not listed and is still counted', (
  SELECT jsonb_array_length(j->'cars') = 23 AND (j->>'n')::int = (public.market_slice('1y')->>'n')::int FROM (SELECT public.market_slice_cars((public.market_slice('1y')#>>'{bars,0,0}')::date, current_date - 1) j) q));

-- Stored answers.
SELECT pg_temp.ok('the first answers come from the last good run of the fold''s job',
  (SELECT count(*) = 6 AND bool_and(through = current_date - 1 AND fold_as_of <= now()) FROM public.market_slice_snapshot));
CREATE TEMP TABLE computed AS SELECT p, public.market_slice_build(current_date - 1, now(), p) AS j FROM unnest(ARRAY['1w', '1m', '3m', '1y', '5y', 'all']) p;
SELECT pg_temp.ok('a stored answer is the computed one', bool_and(s.payload - 'as_of' = c.j - 'as_of') AND count(*) = 6) FROM computed c JOIN public.market_slice_snapshot s ON s.period = c.p;
UPDATE public.market_slice_snapshot SET payload = '{"n": -1}' WHERE period = '1w';
SELECT pg_temp.ok('the stored answer is the one given', public.market_slice('1w') = '{"n": -1}');
CREATE FUNCTION pg_temp.left_n() RETURNS text LANGUAGE plpgsql AS $$
DECLARE q text := (SELECT count_sql FROM public.done_checks WHERE key = 'market-periods-are-their-sales'); v text; BEGIN
  EXECUTE 'SELECT left_n || '' of '' || of_n FROM (' || q || ') t' INTO v; RETURN v; END $$;
SELECT pg_temp.ok('and the standing check sees that it is not its sales', pg_temp.left_n() = '1 of 6');
SELECT pg_temp.ok('the job builds all six again', jsonb_array_length(public.market_slice_refresh()->'cars') = 6);
SELECT pg_temp.ok('and the standing check is content', pg_temp.left_n() = '0 of 6');

-- A day later: a sale of the new day. Until the job runs, every make and one make both still end the day before.
INSERT INTO public.vehicles SELECT md5('new')::uuid, 1970, 'Model 0', NULL, NULL, true, NULL;
INSERT INTO public.mv_family_sales SELECT md5('new')::uuid, 'Make 01', 'f1-0', 'Model 0', 1970, 'House A', 7000000, current_date;
INSERT INTO public.mv_family_outcomes SELECT md5('new')::uuid, 'Model 0', 'model 0';
SELECT pg_temp.ok('before the job neither shows it', public.market_slice('1w')->>'through' = (current_date - 1)::text AND public.market_slice('1w', 'Make 01')->>'through' = (current_date - 1)::text
  AND (public.market_slice('1w', 'Make 01')->>'usd')::numeric < 7000000);
SELECT pg_temp.ok('the job of the next day ends a day later', public.market_slice_refresh(now() + interval '1 day')->>'through' = current_date::text);
SELECT pg_temp.ok('after it both do', public.market_slice('1w')->>'through' = current_date::text
  AND public.market_slice('1w', 'Make 01')->>'through' = current_date::text AND (public.market_slice('1w', 'Make 01')->>'usd')::numeric > 7000000 AND (public.market_slice('1w')->>'usd')::numeric > 7000000);
SELECT pg_temp.ok('and still agree with the sales', pg_temp.left_n() = '0 of 6');
UPDATE public.market_slice_snapshot SET through = current_date - 5 WHERE period = '3m';
SELECT pg_temp.ok('an answer that stays behind is seen', pg_temp.left_n() = '1 of 6');

-- What is refused, and to whom.
SET ROLE anon;
SELECT pg_temp.ok('a visitor reads a cut and its cars', (public.market_slice('1m')->>'n')::int > 0 AND (public.market_slice_cars(current_date - 7, current_date - 1)->>'n')::int > 0);
SELECT pg_temp.ok('not a selection', public.market_slice('2w') IS NULL AND public.market_slice(NULL) IS NULL AND public.market_slice('1w', NULL, 'f1-0') IS NULL
  AND public.market_slice('1w', 'Make 01', NULL, 'two') IS NULL AND public.market_slice('1w', repeat('x', 193)) IS NULL
  AND public.market_slice_cars(NULL, current_date) IS NULL AND public.market_slice_cars(current_date, current_date - 1) IS NULL
  AND public.market_slice_cars('-infinity', current_date) IS NULL AND public.market_slice_cars(current_date - 7, current_date, p_limit => 61) IS NULL
  AND public.market_slice_cars(current_date - 7, current_date, p_offset => -1) IS NULL AND public.market_slice_cars(current_date - 7, current_date + 1) IS NULL);
SELECT pg_temp.ok('a make nobody sold is an empty cut, not an error', (SELECT (j->>'n')::int = 0 AND jsonb_array_length(j->'bars') = 7 AND j->'groups' = '[]' FROM (SELECT public.market_slice('1w', 'Nobody') j) q));
RESET ROLE;
SELECT pg_temp.ok('the stored answers, the builder and the refresh are not a visitor''s',
  NOT has_table_privilege('anon', 'public.market_slice_snapshot', 'select') AND NOT has_table_privilege('authenticated', 'public.market_slice_snapshot', 'insert')
  AND NOT has_function_privilege('anon', 'public.market_slice_build(date,timestamptz,text,text,text,text)', 'execute')
  AND NOT has_function_privilege('authenticated', 'public.market_slice_refresh(timestamptz)', 'execute')
  AND (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.market_slice_snapshot'::regclass));
SELECT pg_temp.ok('the fold''s job stores the answers after the fold is kept',
  (SELECT command ~ 'REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_family_sales; COMMIT; .*SELECT public.market_slice_refresh\(\);$' FROM cron.job WHERE jobid = 1));
DELETE FROM public.market_slice_snapshot;
SELECT pg_temp.ok('with nothing stored there is no answer rather than a wrong one', public.market_slice('1w') IS NULL AND public.market_slice('1w', 'Make 01') IS NULL);
