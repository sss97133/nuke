-- Contract for 20261213161700_parse_repair_bat_page_title_year in a fresh dm_refinement_* database: the page pass reads
-- the listing body of a stored page (never the comments), queues the title year with its snapshot cited, records every
-- read, and skips rows that are not eligible.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_vehicle_parse_repair_page_title_year: disposable database only'; END IF;
END $guard$;
DO $roles$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $roles$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, sale_price numeric, sale_date date, listing_kind text DEFAULT 'vehicle',
  discovery_url text, listing_url text, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.listing_page_snapshots (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), listing_url text, fetched_at timestamptz DEFAULT now(),
  success boolean DEFAULT true, html text);
CREATE TABLE public.vehicle_parse_repair_queue (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, vehicle_id uuid NOT NULL REFERENCES public.vehicles(id),
  repair text NOT NULL, writer text NOT NULL, corrections jsonb NOT NULL, source jsonb NOT NULL CHECK (source ? 'type' AND source ? 'ref'),
  reason text NOT NULL CHECK (length(btrim(reason)) >= 10), status text NOT NULL DEFAULT 'pending', UNIQUE (vehicle_id, repair));
-- guardrail-allow(center-key-fk): mv_family_outcomes.vehicle_id: fixture stand-in for a materialized view, which cannot carry a foreign key
CREATE TABLE public.mv_family_outcomes (vehicle_id uuid, year integer, outcome text, house text);
CREATE FUNCTION public.auction_close_yield(p_job text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid serial, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING 1::bigint $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;

-- Fixture rows only, in a disposable database. -- ALLOW_RAW_TESTIMONY_WRITE
INSERT INTO public.vehicles (id, year, sale_price, sale_date, discovery_url) VALUES
  ('40000000-0000-0000-0000-0000000000e1', NULL, 58500, '2023-10-20', 'https://bringatrailer.com/listing/fj40'),       -- title line in the body
  ('40000000-0000-0000-0000-0000000000e2', NULL, 40000, '2022-01-01', 'https://bringatrailer.com/listing/replica'),    -- statement only in a comment
  ('40000000-0000-0000-0000-0000000000e3', NULL, 30000, '2022-01-01', 'https://bringatrailer.com/listing/nopage'),     -- no stored page
  ('40000000-0000-0000-0000-0000000000e4', 1965, 30000, '2022-01-01', 'https://bringatrailer.com/listing/hasyear'),    -- year filled meanwhile
  ('40000000-0000-0000-0000-0000000000e5', NULL, NULL,  NULL,         'https://bringatrailer.com/listing/unsold'),     -- not sold
  ('40000000-0000-0000-0000-0000000000e6', NULL, 20000, '2020-01-01', 'https://bringatrailer.com/listing/future');     -- a year after the sale
INSERT INTO public.listing_page_snapshots (listing_url, html) VALUES
  ('https://bringatrailer.com/listing/fj40/', '<html><div class="post-excerpt"><p>This FJ40 was built in 1998.</p><p>It is offered with a clean California title in the seller&#8217;s name referring to the vehicle as a <b>1965</b> Toyota.</p></div><div id="comments">It is registered as a 1978 I think</div></html>'),
  ('https://bringatrailer.com/listing/replica', '<html><div class="post-excerpt"><p>This replica is offered on a bill of sale.</p></div><div id="comments">Seller says it is titled as a 1957 Porsche.</div></html>'),
  ('https://bringatrailer.com/listing/future', '<html><div class="post-excerpt"><p>Titled as a 2031 Special.</p></div><div id="comments"></div></html>'),
  ('https://bringatrailer.com/listing/hasyear', '<html><div class="post-excerpt"><p>Titled as a 1965 Shelby.</p></div><div id="comments"></div></html>');
INSERT INTO public.mv_family_outcomes VALUES
  ('40000000-0000-0000-0000-0000000000e1', NULL, 'sold', 'Bring a Trailer'), ('40000000-0000-0000-0000-0000000000e2', NULL, 'sold', 'Bring a Trailer'),
  ('40000000-0000-0000-0000-0000000000e3', NULL, 'sold', 'Bring a Trailer'), ('40000000-0000-0000-0000-0000000000e4', NULL, 'sold', 'Bring a Trailer'),
  ('40000000-0000-0000-0000-0000000000e5', NULL, 'sold', 'Bring a Trailer'), ('40000000-0000-0000-0000-0000000000e6', NULL, 'sold', 'Bring a Trailer'),
  ('40000000-0000-0000-0000-0000000000e1', NULL, 'sold', 'Mecum');

\i supabase/migrations/20261213161700_parse_repair_bat_page_title_year.sql

DO $t$
DECLARE r record; j jsonb;
BEGIN
  IF (SELECT count(*) FROM public.vehicle_parse_repair_page_reads) <> 6 THEN RAISE EXCEPTION 'worklist seed'; END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'vehicle-parse-repair-pages' AND schedule = '8-59/10 * * * *' AND command LIKE 'SET client_min_messages = error;%') THEN
    RAISE EXCEPTION 'cron job'; END IF;
  j := public.vehicle_parse_repair_page_tick(50);
  IF (j ->> 'read')::integer <> 5 THEN RAISE EXCEPTION 'a call reads at most five pages: %', j; END IF;
  j := public.vehicle_parse_repair_page_tick(5);
  IF (j ->> 'read')::integer <> 1 OR EXISTS (SELECT 1 FROM public.vehicle_parse_repair_page_reads WHERE read_at IS NULL) THEN RAISE EXCEPTION 'second call: %', j; END IF;
  FOR r IN SELECT right(vehicle_id::text, 2) k, outcome, year_found FROM public.vehicle_parse_repair_page_reads LOOP
    IF (r.k, r.outcome) NOT IN (('e1','queued'), ('e2','no_title_statement'), ('e3','no_page'), ('e4','year_already_set'), ('e5','not_eligible'), ('e6','no_title_statement')) THEN
      RAISE EXCEPTION 'outcome %', to_jsonb(r); END IF;
  END LOOP;
  SELECT * INTO r FROM public.vehicle_parse_repair_queue;
  IF (SELECT count(*) FROM public.vehicle_parse_repair_queue) <> 1 OR right(r.vehicle_id::text, 2) <> 'e1' OR r.corrections #>> '{year,value}' <> '1965'
     OR r.corrections #> '{year,expected}' <> 'null'::jsonb OR r.source ->> 'ref' !~ '^listing_page_snapshots/' OR r.source ->> 'quote' !~ 'as a 1965'
     OR r.writer <> 'correct_vehicle_sale_provenance_batch' OR r.repair <> 'sold_year_from_stored_page' THEN RAISE EXCEPTION 'queued row: %', to_jsonb(r); END IF;
  -- a page with no listing body is recorded as such
  IF (SELECT has_body FROM public.listing_page_title_year('<html>Titled as a 1965 Ford.</html>')) THEN RAISE EXCEPTION 'no body'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'vehicle_parse_repair_page_reads_vehicle_id_fkey' AND convalidated) THEN RAISE EXCEPTION 'foreign key'; END IF;
END $t$;
SELECT 'test_vehicle_parse_repair_page_title_year: ok' AS result;
