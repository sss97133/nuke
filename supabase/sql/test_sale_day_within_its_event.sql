-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_sale_day -f this-file.sql
-- Contract for 20261225080000_sale_day_within_its_event.sql: a lot's sale day must fall in the event its URL names.
-- An insert with a load day keeps the sale and holds the day; an upsert keeps the stored day; an update to such a day
-- is refused, while other updates of an old wrong row still work; a true sale day that is also the load day passes;
-- a house without a rule row is untouched; the writer corrects a ruled house with its precision and keeps its BaT
-- behaviour; a docket event reaches sale_events; the rollback restores the old writer.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in a disposable database.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%'
   OR current_setting('server_version_num')::int / 10000 <> 17
   OR EXISTS(SELECT 1 FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
 RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database'; END IF;
END $$;
SET statement_timeout='30s';
SET lock_timeout='3s';
SET TimeZone='UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
-- guardrail-allow(center-key-fk): auction_events.vehicle_id: disposable test fixture
CREATE TABLE public.auction_events(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, source text, source_url text, lot_number text, outcome text,
  auction_end_date timestamptz, raw_data jsonb, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE UNIQUE INDEX idx_auction_events_vehicle_source_url ON public.auction_events (vehicle_id, source_url);
CREATE TABLE public.auction_event_end_date_provenance(
  id serial PRIMARY KEY, auction_event_id uuid NOT NULL, old_end_date timestamptz, new_end_date timestamptz NOT NULL,
  precision text NOT NULL, source text NOT NULL, run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(), superseded_at timestamptz,
  CONSTRAINT auction_event_end_date_provenance_precision_check CHECK (precision IN ('exact', 'day')));
CREATE TABLE public.bj_docket_sync_state(slug text, mode text, event_name text, event_start date, event_end date, PRIMARY KEY (slug, mode));
-- sale_events and the arm of its writer used here, as 20261210071100 defines them (that file needs the whole market schema).
CREATE TABLE public.sale_events(
  source_slug text NOT NULL, sale_event_key text NOT NULL, name text NOT NULL, series_key text NOT NULL, starts_on date,
  ends_on date NOT NULL, stated_lots integer, roster_method text NOT NULL, first_read_at timestamptz NOT NULL DEFAULT now(),
  read_at timestamptz NOT NULL, PRIMARY KEY (source_slug, sale_event_key), CHECK (starts_on IS NULL OR starts_on <= ends_on));
CREATE FUNCTION public.record_sale_event_roster(p_source_slug text, p_method text, p_events jsonb, p_lots jsonb) RETURNS jsonb
LANGUAGE sql AS $$
  INSERT INTO public.sale_events AS s (source_slug, sale_event_key, name, series_key, starts_on, ends_on, roster_method, read_at)
  SELECT p_source_slug, x.sale_event_key, x.name, x.name, x.starts_on, x.ends_on, p_method, clock_timestamp()
  FROM jsonb_to_recordset(p_events) x(sale_event_key text, name text, starts_on date, ends_on date)
  ON CONFLICT (source_slug, sale_event_key) DO UPDATE SET name = EXCLUDED.name, starts_on = EXCLUDED.starts_on,
    ends_on = EXCLUDED.ends_on, read_at = EXCLUDED.read_at WHERE EXCLUDED.read_at > s.read_at;
  SELECT '{}'::jsonb $$;
INSERT INTO public.bj_docket_sync_state VALUES
  ('2027-scottsdale', 'docket', '2027 Scottsdale', '2027-01-23', '2027-01-31'), ('2027-scottsdale', 'results', '2027 Scottsdale', '2027-01-23', '2027-01-31');
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
 IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.u(slug text, n int) RETURNS text LANGUAGE sql AS $$
  SELECT 'https://www.barrett-jackson.com/' || slug || '/docket/vehicle/car-' || n $$;
CREATE FUNCTION pg_temp.v(n int) RETURNS uuid LANGUAGE sql AS $$ SELECT lpad(n::text, 32, '0')::uuid $$;
CREATE FUNCTION pg_temp.ae(n int) RETURNS public.auction_events LANGUAGE sql AS $$ SELECT a FROM public.auction_events a WHERE id = pg_temp.v(n) $$;

\ir ../migrations/20261215204500_reference_citations.sql
\ir ../migrations/20261017010000_correct_auction_event_dates.sql
\ir ../migrations/20261017020000_correct_auction_event_dates_verify.sql

-- An old wrong row, loaded in February 2026 before the guard existed.
INSERT INTO public.auction_events (id, vehicle_id, source, source_url, outcome, auction_end_date, created_at, raw_data) VALUES
  (pg_temp.v(1), pg_temp.v(101), 'barrett-jackson', pg_temp.u('scottsdale-2015', 1), 'sold', '2026-02-10', '2026-02-10', NULL),
  (pg_temp.v(2), pg_temp.v(102), 'barrett-jackson', pg_temp.u('scottsdale-2015', 2), 'sold', '2015-01-15', '2026-02-10', NULL),
  (pg_temp.v(3), pg_temp.v(103), 'bat', 'https://bringatrailer.com/listing/x/', 'sold', '2024-05-01', '2026-02-10', NULL),
  (pg_temp.v(4), pg_temp.v(104), 'mecum', 'https://www.mecum.com/lots/1/', 'sold', '2024-05-01', '2026-02-10', NULL);

\ir ../migrations/20261225080000_sale_day_within_its_event.sql

DO $$ DECLARE p text := 'barrett-jackson'; BEGIN
  PERFORM pg_temp.ok('the day inside the event stands', sale_event_day_problem(p, pg_temp.u('scottsdale-2015', 1), '2015-01-15', '2026-02-10') IS NULL);
  PERFORM pg_temp.ok('a load day is outside the event', sale_event_day_problem(p, pg_temp.u('scottsdale-2015', 1), '2026-02-10', '2026-02-10') = 'outside_sale_event');
  PERFORM pg_temp.ok('right year, wrong month is outside too', sale_event_day_problem(p, pg_temp.u('scottsdale-2015', 1), '2015-06-15', '2026-02-10') = 'outside_sale_event');
  PERFORM pg_temp.ok('a year-first event is read', sale_event_day_problem(p, pg_temp.u('2026-scottsdale', 1), '2026-02-10', '2026-02-10') = 'outside_sale_event');
  PERFORM pg_temp.ok('a sale seen on its own day stands', sale_event_day_problem(p, pg_temp.u('2026-scottsdale', 1), '2026-01-22', '2026-01-22') IS NULL);
  PERFORM pg_temp.ok('an unlisted event is checked by year', sale_event_day_problem(p, pg_temp.u('scottsdale-2003', 1), '2026-02-10', '2026-02-10') = 'year_not_in_url_event');
  PERFORM pg_temp.ok('an unlisted event in its year stands', sale_event_day_problem(p, pg_temp.u('scottsdale-2003', 1), '2003-01-05', '2026-02-10') IS NULL);
  PERFORM pg_temp.ok('a URL without an event cannot take the load day', sale_event_day_problem(p, pg_temp.u('showroom', 1), '2026-02-10', '2026-02-10') = 'equals_load_day');
  PERFORM pg_temp.ok('a house without a rule is not checked', sale_event_day_problem('mecum', 'https://www.mecum.com/lots/1/', '2026-02-10', '2026-02-10') IS NULL);
  PERFORM pg_temp.ok('one docket event with two modes lands once', (SELECT count(*) = 1 FROM sale_events WHERE sale_event_key = '2027-scottsdale' AND ends_on = '2027-01-31'));
  PERFORM pg_temp.ok('every event this house lists names its year', NOT EXISTS (SELECT 1 FROM sale_events WHERE source_slug = p
    AND (substring(sale_event_key FROM '(?:19|20)[0-9]{2}')::int NOT IN (extract(year FROM starts_on), extract(year FROM ends_on)) OR ends_on - starts_on > 14)));
END $$;

-- Inserts
INSERT INTO public.auction_events (id, vehicle_id, source, source_url, outcome, auction_end_date, raw_data) VALUES
  (pg_temp.v(11), pg_temp.v(111), 'barrett-jackson', pg_temp.u('scottsdale-2015', 11), 'sold', now(), '{"k":1}'),
  (pg_temp.v(12), pg_temp.v(112), 'barrett-jackson', pg_temp.u('scottsdale-2015', 12), 'sold', '2015-01-16', NULL),
  (pg_temp.v(13), pg_temp.v(113), 'mecum', 'https://www.mecum.com/lots/2/', 'sold', now(), NULL);
INSERT INTO public.auction_events (vehicle_id, source, source_url, outcome, auction_end_date)
  VALUES (pg_temp.v(112), 'barrett-jackson', pg_temp.u('scottsdale-2015', 12), 'sold', now())
  ON CONFLICT (vehicle_id, source_url) DO UPDATE SET auction_end_date = EXCLUDED.auction_end_date;
DO $$ BEGIN
  PERFORM pg_temp.ok('a load day on insert is held and the sale kept', (pg_temp.ae(11)).auction_end_date IS NULL AND (pg_temp.ae(11)).outcome = 'sold'
    AND (pg_temp.ae(11)).raw_data ->> 'k' = '1' AND (pg_temp.ae(11)).raw_data #>> '{date_held,0,reason}' = 'outside_sale_event'
    AND (pg_temp.ae(11)).raw_data #>> '{date_held,0,value}' IS NOT NULL);
  PERFORM pg_temp.ok('an upsert with a load day keeps the stored day', (pg_temp.ae(12)).auction_end_date = '2015-01-16');
  PERFORM pg_temp.ok('another house inserts as before', (pg_temp.ae(13)).auction_end_date IS NOT NULL AND (pg_temp.ae(13)).raw_data IS NULL);
END $$;

-- Updates
UPDATE public.auction_events SET lot_number = '7', vehicle_id = pg_temp.v(201) WHERE id = pg_temp.v(1);
UPDATE public.auction_events SET auction_end_date = auction_end_date, lot_number = '8' WHERE id = pg_temp.v(1);
DO $$ BEGIN
  PERFORM pg_temp.ok('an old wrong row can still move and change', (pg_temp.ae(1)).lot_number = '8' AND (pg_temp.ae(1)).vehicle_id = pg_temp.v(201));
  BEGIN
    UPDATE public.auction_events SET auction_end_date = '2026-03-01' WHERE id = pg_temp.v(2);
    RAISE EXCEPTION 'Contract failed: a load day was written by an update';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS an update to a load day is refused'; END;
END $$;

-- The writer
CREATE FUNCTION pg_temp.fix(n int, veh int, expected text, value text, extra jsonb DEFAULT '{"precision":"day"}') RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.correct_auction_event_dates(jsonb_build_array(jsonb_build_object('event_id', pg_temp.v(n), 'expected_vehicle_id', pg_temp.v(veh),
    'source', jsonb_build_object('type', 'house_docket', 'ref', 'item 1'), 'reason', 'the lot ran on this day',
    'corrections', jsonb_build_object('auction_end_date', jsonb_build_object('value', value, 'expected', expected))) || extra), 'contract') $$;
DO $$ DECLARE r jsonb; b text := '2026-02-10T00:00:00+00:00'; BEGIN
  r := pg_temp.fix(1, 201, b, '2015-01-15T00:00:00+00:00', '{}');
  PERFORM pg_temp.ok('a ruled house needs a precision', jsonb_array_length(r -> 'refused') = 1 AND (pg_temp.ae(1)).auction_end_date = b::timestamptz);
  r := pg_temp.fix(1, 201, b, '2026-03-05T00:00:00+00:00');
  PERFORM pg_temp.ok('the writer cannot write a load day either', jsonb_array_length(r -> 'refused') = 1 AND NOT EXISTS (SELECT 1 FROM auction_event_end_date_provenance));
  r := pg_temp.fix(1, 201, b, '2015-01-15T00:00:00+00:00');
  PERFORM pg_temp.ok('a run day is written with its history', (pg_temp.ae(1)).auction_end_date = '2015-01-15' AND (pg_temp.ae(1)).raw_data ? 'date_corrections');
  PERFORM pg_temp.ok('and its precision', (SELECT count(*) = 1 AND bool_and(precision = 'day' AND old_end_date = b::timestamptz AND run_id = 'contract') FROM auction_event_end_date_provenance));
  r := pg_temp.fix(1, 201, b, '2015-01-15T00:00:00+00:00');
  PERFORM pg_temp.ok('a replay writes nothing', r ->> 'noop' = '1' AND (SELECT count(*) = 1 FROM auction_event_end_date_provenance));
  r := pg_temp.fix(1, 201, '2015-01-15T00:00:00+00:00', '2015-01-14T00:00:00+00:00', '{"precision":"event"}');
  PERFORM pg_temp.ok('a second correction supersedes the first', (SELECT count(*) = 1 AND bool_and(precision = 'event') FROM auction_event_end_date_provenance WHERE superseded_at IS NULL)
    AND (SELECT count(*) = 2 FROM auction_event_end_date_provenance));
  r := pg_temp.fix(1, 201, '2015-01-14T00:00:00+00:00', NULL, '{}');
  PERFORM pg_temp.ok('a day can be set to unknown, and its history closes', (pg_temp.ae(1)).auction_end_date IS NULL
    AND NOT EXISTS (SELECT 1 FROM auction_event_end_date_provenance WHERE superseded_at IS NULL));
  r := pg_temp.fix(3, 103, '2024-05-01T00:00:00+00:00', '2024-05-02T19:00:00+00:00', '{}');
  PERFORM pg_temp.ok('BaT is corrected as before, without a precision', (pg_temp.ae(3)).auction_end_date = '2024-05-02T19:00:00Z' AND (SELECT count(*) = 2 FROM auction_event_end_date_provenance));
  r := pg_temp.fix(4, 104, '2024-05-01T00:00:00+00:00', '2024-05-02T00:00:00+00:00');
  PERFORM pg_temp.ok('a house with no rule row is refused', r #>> '{refused,0,why}' LIKE 'no sale_event_url_rules row%');
  BEGIN
    PERFORM pg_temp.fix(1, 201, NULL, '2015-01-15T00:00:00+00:00', '{"precision":"guess"}');
    RAISE EXCEPTION 'Contract failed: an unknown precision was accepted';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM LIKE 'Contract failed%' THEN RAISE; END IF; RAISE NOTICE 'PASS an unknown precision is refused'; END;
END $$;

-- The docket feed
INSERT INTO public.bj_docket_sync_state VALUES ('2027-las-vegas', 'docket', '2027 Las Vegas', '2027-09-09', '2027-09-11'),
  ('2027-broken', 'docket', 'Broken', '2027-09-11', '2027-09-09'), ('2027-undated', 'docket', 'Undated', NULL, NULL);
UPDATE public.bj_docket_sync_state SET event_end = '2027-09-12' WHERE slug = '2027-las-vegas';
DO $$ BEGIN
  PERFORM pg_temp.ok('a new docket event and its change reach sale_events', (SELECT ends_on = '2027-09-12' FROM sale_events WHERE sale_event_key = '2027-las-vegas'));
  PERFORM pg_temp.ok('a docket name keeps its place first, so its yearly series joins the past sales', (SELECT array_agg(name ORDER BY name) = ARRAY['Las Vegas 2027', 'Scottsdale 2027'] FROM sale_events WHERE sale_event_key IN ('2027-las-vegas', '2027-scottsdale')));
  PERFORM pg_temp.ok('a backwards or undated event does not stop the docket job', (SELECT count(*) = 2 FROM bj_docket_sync_state WHERE slug IN ('2027-broken', '2027-undated'))
    AND NOT EXISTS (SELECT 1 FROM sale_events WHERE sale_event_key IN ('2027-broken', '2027-undated')));
  ALTER FUNCTION public.record_sale_event_roster(text, text, jsonb, jsonb) RENAME TO roster_away;
  INSERT INTO bj_docket_sync_state VALUES ('2028-scottsdale', 'docket', 'Scottsdale 2028', '2028-01-22', '2028-01-30');
  ALTER FUNCTION public.roster_away(text, text, jsonb, jsonb) RENAME TO record_sale_event_roster;
  PERFORM pg_temp.ok('a failing roster writer does not stop the docket job', EXISTS (SELECT 1 FROM bj_docket_sync_state WHERE slug = '2028-scottsdale'));
  PERFORM pg_temp.ok('only the service role runs the writer and the check', has_function_privilege('service_role', 'public.correct_auction_event_dates(jsonb,text)', 'EXECUTE')
    AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon', 'authenticated']) x, unnest(ARRAY['public.correct_auction_event_dates(jsonb,text)', 'public.sale_event_day_problem(text,text,date,date)',
      'public.guard_auction_event_day()', 'public.docket_event_to_sale_events()']) f WHERE has_function_privilege(x, f, 'EXECUTE')));
  PERFORM pg_temp.ok('the rule table is registered with an enforced citation', NOT EXISTS (SELECT 1 FROM reference_table_registry_violations() WHERE table_name = 'sale_event_url_rules')
    AND EXISTS (SELECT 1 FROM reference_table_registry WHERE table_name = 'sale_event_url_rules' AND status = 'enforced'));
  PERFORM pg_temp.ok('visitors cannot read the rules', NOT has_table_privilege('anon', 'public.sale_event_url_rules', 'SELECT'));
END $$;

\ir ../rollbacks/20261225080000_sale_day_within_its_event_down.sql
DO $$ BEGIN
  PERFORM pg_temp.ok('the rollback restores the writer and removes the guard',
    (SELECT md5(prosrc) = '7f00be16ccd718b6e540860ecd7b127d' FROM pg_proc WHERE oid = 'public.correct_auction_event_dates(jsonb,text)'::regprocedure) -- gitleaks:allow (fingerprint)
    AND to_regclass('public.sale_event_url_rules') IS NULL AND NOT EXISTS (SELECT 1 FROM reference_table_registry WHERE table_name = 'sale_event_url_rules') AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname LIKE 'trg_guard_auction_event_day%'));
END $$;
