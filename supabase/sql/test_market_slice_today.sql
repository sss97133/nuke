-- Empty disposable PG17 dm_refinement_* database only. Synthetic rows; never run on production.
-- Contract for 20261231071500_market_slice_today.sql:
--   * the running day's hours, boxes, total and cars are the same sales, for every make, family and model;
--   * it is the day after the last one the fold holds, and a sale is in it exactly when the fold would hold it for that day;
--   * a sale without a time is counted and is in no hour; a house's date is not a time;
--   * before the first sale it is the last finished day, equal to that day's bar of the other periods;
--   * a listed car carries the house that sold it; a visitor reads the day and none of the functions behind it.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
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

-- What the two migrations before this one stand on.
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE TABLE cron.job_run_details (runid bigserial PRIMARY KEY, jobid bigint, status text, end_time timestamptz);
CREATE FUNCTION cron.alter_job(job_id bigint, command text) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job SET command = alter_job.command WHERE jobid = job_id $$;
INSERT INTO cron.job (jobname, schedule, command) VALUES ('refresh-family-sales', '10 10 * * *', 'REFRESH');
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL,
  said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 7);
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY, canonical_name text, display_name text);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, title text, primary_image_url text, canonical_make_id uuid,
  is_public boolean DEFAULT true, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id), listing_kind text, reserve_status text, origin_metadata jsonb,
  sale_date date, bat_sale_date date, sale_price int, sale_price_currency text, sale_price_usd numeric, winning_bid int, bat_sold_price numeric, sold_price int,
  sale_status text, auction_outcome text, canonical_platform text, listing_url text, discovery_url text, notes text, import_metadata jsonb, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), event_type text DEFAULT 'auction',
  event_status text, source_platform text, ended_at timestamptz, sold_at timestamptz, duplicate_of_event_id uuid);
CREATE TABLE public.vehicle_sale_price_untrusted_ids (vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.auction_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source text, auction_end_date timestamptz, outcome text,
  high_bid numeric, winning_bid numeric, currency_code text, duplicate_of uuid);
CREATE VIEW public.auction_events_canonical AS SELECT * FROM public.auction_events WHERE duplicate_of IS NULL;
CREATE FUNCTION public.fx_to_usd(p_amount numeric, p_currency text, p_on date) RETURNS numeric LANGUAGE sql STABLE AS $$ SELECT p_amount $$;
CREATE TABLE public.mv_family_sales (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), brand text, family_key text, model text, year int, source text, usd bigint, sale_date date);
CREATE TABLE public.mv_family_outcomes (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), model text, model_key text);
CREATE TABLE public.mv_family_market (brand text, family_key text, family text, model_key text);
CREATE TABLE public.mv_model_family_names (make_l text, model_l text, make text, family_id uuid, family text, year_start int, year_end int, vehicles int);
CREATE TABLE public.model_name_decodes (brand text, family_key text, model_key text, sub_model text, sub_model_key text);
-- The car's house, whatever it is: here always the wrong one, so a list that still uses it shows.
CREATE VIEW public.v_family_sales_by_venue AS SELECT vehicle_id, 'The car''s house'::text AS source FROM public.mv_family_sales;
CREATE FUNCTION public.market_venue_label(p_source text) RETURNS text LANGUAGE sql IMMUTABLE AS
$$ SELECT CASE p_source WHEN 'a' THEN 'House A' WHEN 'b' THEN 'House B' WHEN 'hall' THEN 'The Hall' END $$;
CREATE FUNCTION public.vehicle_sale_basis(p_sale_status text, p_auction_outcome text, p_canonical_platform text, p_listing_url text, p_discovery_url text,
  p_sale_price numeric, p_notes text, p_import_metadata jsonb, p_created_at timestamptz) RETURNS text LANGUAGE sql STABLE AS
$$ SELECT CASE WHEN p_auction_outcome = 'no_sale' THEN NULL WHEN p_sale_status = 'sold' OR p_auction_outcome = 'sold' THEN 'status' END $$;

INSERT INTO public.canonical_makes VALUES ('00000000-0000-0000-0000-000000000001', 'FORD', 'Ford');
INSERT INTO public.mv_model_family_names VALUES ('ford', 'mustang gt', 'FORD', md5('mustang')::uuid, 'Mustang', 1964, 2030, 9), ('ford', 'mustang', 'FORD', md5('mustang')::uuid, 'Mustang', 1964, 2030, 9),
  ('ford', 'f-100', 'FORD', md5('f100')::uuid, 'F-100', 1953, 1983, 9);
INSERT INTO public.mv_family_market VALUES ('Ford', md5('mustang')::uuid::text, 'Mustang', 'mustang gt'), ('Ford', md5('f100')::uuid::text, 'F-100', 'f-100'), ('Ford', 'other', NULL, 'x');
-- Two spellings of one model.
INSERT INTO public.model_name_decodes VALUES ('Ford', md5('mustang')::uuid::text, 'mustang gt', 'GT', 'gt'), ('Ford', md5('mustang')::uuid::text, 'mustang', 'GT', 'gt');

-- An hour of a day counted from today.
CREATE FUNCTION pg_temp.at(d int, h numeric) RETURNS timestamptz LANGUAGE sql AS $$ SELECT ((current_date + d)::timestamp AT TIME ZONE 'UTC') + h * interval '1 hour' $$;
-- A car and the sale it had: sold on its sale date, at its house, closed at one time and confirmed at another.
CREATE FUNCTION pg_temp.sale(k text, model text, usd int, ended timestamptz, confirmed timestamptz DEFAULT NULL, house text DEFAULT 'a', dated date DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicles (id, year, make, model, title, primary_image_url, canonical_make_id, sale_date, sale_price, sale_status)
  VALUES (md5(k)::uuid, 1970, 'ford', model, 'Title ' || k, 'https://example.test/' || k || '.jpg', '00000000-0000-0000-0000-000000000001', coalesce(dated, (ended AT TIME ZONE 'UTC')::date), usd, 'sold');
  INSERT INTO public.vehicle_events (vehicle_id, event_status, source_platform, ended_at, sold_at) VALUES (md5(k)::uuid, 'sold', house, ended, coalesce(confirmed, ended)) $$;
-- What the nightly fold makes of a car, written out by hand.
CREATE FUNCTION pg_temp.folded(k text, family text, usd int, d int) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.mv_family_sales SELECT id, 'Ford', coalesce(md5(family)::uuid::text, 'other'), model, year, 'x', usd, current_date + d FROM public.vehicles WHERE id = md5(k)::uuid;
  INSERT INTO public.mv_family_outcomes SELECT id, model, lower(model) FROM public.vehicles WHERE id = md5(k)::uuid $$;

-- Yesterday, folded. "late" sold after the fold ran, so the fold does not hold it.
SELECT pg_temp.sale('y1', 'Mustang GT', 10000, pg_temp.at(-1, 17.5)), pg_temp.sale('y2', 'F-100', 20000, pg_temp.at(-1, 18.1), NULL, 'b'),
       pg_temp.sale('late', 'F-100', 99000, pg_temp.at(-1, 18.2), pg_temp.at(0, 14), 'a', current_date - 1);
SELECT pg_temp.folded('y1', 'mustang', 10000, -1), pg_temp.folded('y2', 'f100', 20000, -1);
-- Last month, folded: sold at House B, offered at House A since, and one sale with no event of its own.
SELECT pg_temp.sale('resold', 'F-100', 30000, pg_temp.at(-20, 18), NULL, 'b'), pg_temp.sale('bare', 'F-100', 40000, pg_temp.at(-20, 19));
SELECT pg_temp.folded('resold', 'f100', 30000, -20), pg_temp.folded('bare', 'f100', 40000, -20);
INSERT INTO public.vehicle_events (vehicle_id, event_status, source_platform, ended_at, sold_at) VALUES (md5('resold')::uuid, 'sold', 'a', pg_temp.at(-300, 18), pg_temp.at(-300, 18)), (md5('resold')::uuid, 'ended', 'a', pg_temp.at(-2, 18), NULL);
DELETE FROM public.vehicle_events WHERE vehicle_id = md5('bare')::uuid;
INSERT INTO cron.job_run_details (jobid, status, end_time) VALUES (1, 'succeeded', now());

\ir ../migrations/20261230214500_market_slice.sql
\ir ../migrations/20261231060500_market_day_cars_map_keys.sql
\ir ../migrations/20261231071500_market_slice_today.sql

CREATE FUNCTION pg_temp.left_n() RETURNS text LANGUAGE plpgsql AS $$
DECLARE q text := (SELECT count_sql FROM public.done_checks WHERE key = 'market-today-is-the-folds-rule'); v text; BEGIN
  EXECUTE 'SELECT left_n || '' of '' || of_n FROM (' || q || ') t' INTO v; RETURN v; END $$;

SELECT pg_temp.ok('today is the day after the last folded one', public.market_slice_running_day() = current_date AND (public.market_slice('1w')->>'through')::date = current_date - 1);

-- Before the first sale of the day.
SELECT pg_temp.ok('nothing sold yet: the last finished day, and it says so', (j->>'through')::date = current_date - 1 AND j->>'running' = 'false') FROM (SELECT public.market_slice('1d') j) q;
SELECT pg_temp.ok('it is that day''s bar of the week, without the sale that came after the fold',
  (j->>'n')::int = 2 AND (j->>'usd')::int = 30000 AND w#>>'{bars,-1,2}' = j->>'n' AND w#>>'{bars,-1,3}' = j->>'usd') FROM (SELECT public.market_slice('1d') j, public.market_slice('1w') w) q;
SELECT pg_temp.ok('and has its hours', j#>'{bars,18}' = jsonb_build_array(pg_temp.at(-1, 17), pg_temp.at(-1, 18), 1, 10000) AND (j#>>'{bars,19,3}')::int = 20000) FROM (SELECT public.market_slice('1d') j) q;
SELECT pg_temp.ok('the live rule finds the fold''s cars', pg_temp.left_n() = '0 of 2');
UPDATE public.mv_family_sales SET usd = 20001 WHERE vehicle_id = md5('y2')::uuid;
SELECT pg_temp.ok('and the check sees one it does not', pg_temp.left_n() = '1 of 2');
UPDATE public.mv_family_sales SET usd = 20000 WHERE vehicle_id = md5('y2')::uuid;

-- The day itself.
SELECT pg_temp.sale('gt', 'Mustang GT', 50000, pg_temp.at(0, 17.2)), pg_temp.sale('gt2', 'mustang', 7000, pg_temp.at(0, 17.9), NULL, 'b'), pg_temp.sale('truck', 'F-100', 9000, pg_temp.at(0, 0.01)), pg_temp.sale('dateonly', 'F-100', 600, pg_temp.at(0, 0)),
       pg_temp.sale('odd', 'Special', 1500, pg_temp.at(0, 23.99));
-- Closed two days ago, the seller agreed today: today's sale, at the time it was confirmed.
SELECT pg_temp.sale('agreed', 'F-100', 8000, pg_temp.at(-2, 19), pg_temp.at(0, 9.5), 'b', current_date);
-- The same, confirmed "today" without a time.
SELECT pg_temp.sale('agreed2', 'F-100', 8100, pg_temp.at(-2, 19), pg_temp.at(0, 0), 'b', current_date);
-- A hall gives the day of a session and no time: one sold, five not, all on one second. Five lots share a real closing second. "dateonly" is
-- one lot stamped with midnight.
SELECT pg_temp.sale('hall', 'F-100', 60000, pg_temp.at(0, 6), pg_temp.at(0, 0), 'hall');
INSERT INTO public.vehicles (id) SELECT md5('unsold' || n)::uuid FROM generate_series(1, 5) n;
INSERT INTO public.vehicle_events (vehicle_id, event_status, source_platform, ended_at) SELECT md5('unsold' || n)::uuid, 'ended', 'hall', pg_temp.at(0, 6) FROM generate_series(1, 5) n;
INSERT INTO public.vehicle_events (vehicle_id, event_status, source_platform, ended_at) SELECT md5('unsold' || n)::uuid, 'ended', 'a', pg_temp.at(0, 17.2) FROM generate_series(1, 4) n;
-- In pounds, and by the high bid when there is no price.
SELECT pg_temp.sale('pounds', 'F-100', 4000, pg_temp.at(0, 17.3)), pg_temp.sale('bid', 'F-100', NULL, pg_temp.at(0, 17.4));
UPDATE public.vehicles SET sale_price_currency = 'GBP', sale_price_usd = 5000.4 WHERE id = md5('pounds')::uuid;
UPDATE public.vehicles SET winning_bid = 300 WHERE id = md5('bid')::uuid;
-- What the fold leaves out.
SELECT pg_temp.sale(k, 'F-100', 1000000, pg_temp.at(0, 17.6)) FROM unnest(ARRAY['private', 'deleted', 'merged', 'sign', 'nomake', 'untrusted', 'noprice', 'notsold', 'twin', 'tomorrow', 'yesterday', 'junkmake']) k;
UPDATE public.vehicles SET is_public = false WHERE id = md5('private')::uuid;
UPDATE public.vehicles SET deleted_at = now() WHERE id = md5('deleted')::uuid;
UPDATE public.vehicles SET merged_into_vehicle_id = md5('gt')::uuid WHERE id = md5('merged')::uuid;
UPDATE public.vehicles SET listing_kind = 'non_vehicle_item' WHERE id = md5('sign')::uuid;
UPDATE public.vehicles SET make = NULL WHERE id = md5('nomake')::uuid;
UPDATE public.vehicles SET make = '12k mile', canonical_make_id = NULL WHERE id = md5('junkmake')::uuid;
UPDATE public.vehicles SET sale_price = NULL WHERE id = md5('noprice')::uuid;
UPDATE public.vehicles SET auction_outcome = 'no_sale' WHERE id = md5('notsold')::uuid;
UPDATE public.vehicles SET sale_date = current_date + 1 WHERE id = md5('tomorrow')::uuid;
UPDATE public.vehicles SET sale_date = current_date - 1 WHERE id = md5('yesterday')::uuid;
INSERT INTO public.vehicle_sale_price_untrusted_ids VALUES (md5('untrusted')::uuid);
UPDATE public.vehicle_events SET duplicate_of_event_id = gen_random_uuid() WHERE vehicle_id = md5('twin')::uuid;

SELECT pg_temp.ok('the day''s sales are exactly these, each at its hour and in its box', (
  SELECT array_agg(v.title || ' ' || coalesce(extract(hour FROM s.at)::text, '-') || ' ' || s.brand || '/' || coalesce(s.family, s.family_key) || '/' || s.model_key || ' ' || s.usd || ' ' || s.house ORDER BY v.title COLLATE "C")
         = ARRAY['Title agreed 9 Ford/F-100/f-100 8000 House B', 'Title agreed2 - Ford/F-100/f-100 8100 House B', 'Title bid 17 Ford/F-100/f-100 300 House A', 'Title dateonly - Ford/F-100/f-100 600 House A', 'Title gt 17 Ford/Mustang/gt 50000 House A',
                 'Title gt2 17 Ford/Mustang/gt 7000 House B', 'Title hall - Ford/F-100/f-100 60000 The Hall', 'Title odd 23 Ford/other/special 1500 House A', 'Title pounds 17 Ford/F-100/f-100 5000 House A',
                 'Title truck 0 Ford/F-100/f-100 9000 House A']
  FROM public.market_slice_day_sales(current_date) s JOIN public.vehicles v ON v.id = s.vehicle_id));

-- The bars, the boxes, the total and the cars of a cut, hour by hour.
CREATE FUNCTION pg_temp.agrees(b text DEFAULT NULL, f text DEFAULT NULL, m text DEFAULT NULL) RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE j jsonb := public.market_slice('1d', b, f, m); d date := (j->>'through')::date; c jsonb; bar jsonb; i int := 0; boxes record;
BEGIN
  IF jsonb_array_length(j->'bars') <> 25 THEN RETURN false; END IF;
  FOR bar IN SELECT * FROM jsonb_array_elements(j->'bars') LOOP
    SELECT coalesce(sum((a->>1)::int), 0) AS n, coalesce(sum((a->>2)::bigint), 0) AS usd INTO boxes
    FROM jsonb_array_elements(j->'groups') g, jsonb_array_elements(g->2) p, jsonb_array_elements(p->2) a WHERE (a->>0)::int = i;
    c := public.market_slice_cars(p_from => d, p_to => d, p_brand => b, p_family_key => f, p_model_key => m, p_hour => coalesce((bar->>0)::timestamptz, '-infinity'));
    IF (bar->>2)::int <> boxes.n OR (bar->>3)::bigint <> boxes.usd OR (c->>'n')::int <> boxes.n OR (c->>'usd')::bigint <> boxes.usd OR jsonb_array_length(c->'cars') <> boxes.n THEN
      RAISE NOTICE 'bar % % / % % / %', i, bar, boxes.n, boxes.usd, c; RETURN false;
    END IF;
    i := i + 1;
  END LOOP;
  c := public.market_slice_cars(p_from => d, p_to => d, p_brand => b, p_family_key => f, p_model_key => m);
  RETURN (c->>'n') = (j->>'n') AND (c->>'usd') = (j->>'usd') AND (j->>'n')::int = (SELECT sum((r->>2)::int) FROM jsonb_array_elements(j->'bars') r) AND (j->>'usd')::bigint = (SELECT sum((r->>3)::bigint) FROM jsonb_array_elements(j->'bars') r);
END $$;
SELECT pg_temp.ok('the hours, the boxes, the total and the cars are the same sales', pg_temp.agrees());
SELECT pg_temp.ok('also inside a make, a family and a model', pg_temp.agrees('Ford') AND pg_temp.agrees('Ford', md5('f100')::uuid::text) AND pg_temp.agrees('Ford', md5('mustang')::uuid::text, 'gt') AND pg_temp.agrees('Ford', 'other'));
SELECT pg_temp.ok('the running day: its date, its total, the hours in order, what has no time before them',
  (j->>'through')::date = current_date AND j->>'running' = 'true' AND (j->>'n')::int = 10 AND (j->>'usd')::int = 149500 AND j->>'unit' = 'hour'
  AND j#>'{bars,0}' = '[null, null, 3, 68700]' AND j#>'{bars,1}' = jsonb_build_array(pg_temp.at(0, 0), pg_temp.at(0, 1), 1, 9000) AND j#>'{bars,24}' = jsonb_build_array(pg_temp.at(0, 23), pg_temp.at(1, 0), 1, 1500)
  AND j#>'{bars,18}' = jsonb_build_array(pg_temp.at(0, 17), pg_temp.at(0, 18), 4, 62300)) FROM (SELECT public.market_slice('1d') j) q;
SELECT pg_temp.ok('a make by its families, a family by its models, two spellings one box',
  j->'groups' @> jsonb_build_array(jsonb_build_array(md5('f100')::uuid::text, 'F-100')) AND j#>>'{groups,0,1}' = 'F-100' AND j#>>'{groups,-1,0}' = 'other'
  AND f->'groups' = jsonb_build_array(jsonb_build_array('gt', 'GT', jsonb_build_array(jsonb_build_array(NULL, NULL, jsonb_build_array(jsonb_build_array(18, 2, 57000)))))) AND f->>'family' = 'Mustang')
  FROM (SELECT public.market_slice('1d', 'Ford') j, public.market_slice('1d', 'Ford', md5('mustang')::uuid::text) f) q;
SELECT pg_temp.ok('a make that sold nothing today is empty, not yesterday', (j->>'n')::int = 0 AND (j->>'through')::date = current_date AND j->'groups' = '[]' AND jsonb_array_length(j->'bars') = 25) FROM (SELECT public.market_slice('1d', 'Nobody') j) q;
SELECT pg_temp.ok('a car of today carries its time and its house', c->>'house' = 'House B' AND (c->>'at')::timestamptz = pg_temp.at(0, 17.9) AND c->>'on' = current_date::text AND c->>'make' = 'Ford')
  FROM (SELECT public.market_slice_cars(current_date, current_date, p_hour => pg_temp.at(0, 17))#>'{cars,1}' c) q;
SELECT pg_temp.ok('and none when the house gave none', NOT c ? 'at' AND c->>'house' = 'The Hall') FROM (SELECT public.market_slice_cars(current_date, current_date)#>'{cars,0}' c) q;
SELECT pg_temp.ok('the other periods do not hold today', (public.market_slice('1w')->>'n')::int = 2);

-- The house of an older sale: the one that sold it then, not where the car was before or has been since. Without a sale of its own on file, the car's.
SELECT pg_temp.ok('an older sale names the house that sold it', (SELECT array_agg(c->>'house' ORDER BY (c->>'usd')::int) = ARRAY['House B', 'The car''s house'] FROM jsonb_array_elements(public.market_slice_cars(current_date - 20, current_date - 20)->'cars') c));

-- A night without a fold: the clock moves the day on at noon.
UPDATE public.market_slice_snapshot SET through = current_date - 4;
SELECT pg_temp.ok('an old fold does not hold today back', public.market_slice_running_day() = current_date - CASE WHEN extract(hour FROM now()) < 12 THEN 1 ELSE 0 END);
UPDATE public.market_slice_snapshot SET through = current_date;
SELECT pg_temp.ok('a day is not today once the other periods hold it', public.market_slice_running_day() = current_date + 1);
UPDATE public.market_slice_snapshot SET through = current_date - 1;

SET ROLE anon;
SELECT pg_temp.ok('a visitor reads the day and its cars', (public.market_slice('1d')->>'n')::int = 10 AND (public.market_slice('1d', 'Ford')->>'n')::int = 10 AND (public.market_slice_cars(p_from => current_date, p_to => current_date, p_limit => 24, p_offset => 0)->>'n')::int = 10);
SELECT pg_temp.ok('not an hour of the day asked for', public.market_slice_cars(current_date - 1, current_date, p_hour => pg_temp.at(0, 1)) IS NULL
  AND public.market_slice_cars(current_date, current_date, p_hour => pg_temp.at(1, 0)) IS NULL AND public.market_slice_cars(current_date, current_date, p_hour => pg_temp.at(-1, 23)) IS NULL
  AND public.market_slice_cars(current_date, current_date, p_hour => 'infinity') IS NULL AND public.market_slice('1d', NULL, 'x') IS NULL);
RESET ROLE;
SELECT pg_temp.ok('what stands behind them is not a visitor''s', bool_and(NOT has_function_privilege(r, f, 'execute')))
  FROM unnest(ARRAY['anon', 'authenticated']) r, unnest(ARRAY['public.market_slice_running_day()', 'public.market_slice_day_sales(date)', 'public.market_slice_day(text,text,text)', 'public.market_slice_box(text,text,text,integer)']) f;
SELECT pg_temp.ok('one function of that name, and visitors may call it', count(*) = 1 AND bool_and(has_function_privilege('anon', p.oid, 'execute') AND has_function_privilege('authenticated', p.oid, 'execute')))
  FROM pg_proc p WHERE p.proname = 'market_slice_cars';
