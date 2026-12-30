-- Contract: vehicle_sale_read names the house and page of the sale event it cites, not of the vehicle's first listing.
-- Builds on the reader's own contract (its fixture and stubs), then applies 20261230230500 twice and undoes it.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
\set ON_ERROR_STOP on
\ir test_vehicle_sale_read.sql
RESET ROLE;
ALTER TABLE public.vehicle_events ADD COLUMN IF NOT EXISTS source_platform text;
CREATE OR REPLACE FUNCTION public.market_venue_label(p_source text) RETURNS text LANGUAGE sql IMMUTABLE AS $f$
  SELECT CASE p_source WHEN 'bat' THEN 'Bring a Trailer' WHEN 'mecum' THEN 'Mecum' END $f$;
CREATE OR REPLACE FUNCTION public.feed_source_label(p_source text) RETURNS text LANGUAGE sql IMMUTABLE AS $f$
  SELECT CASE p_source WHEN 'ebay_motors' THEN 'eBay Motors' END $f$;

CREATE TEMP TABLE was AS SELECT prosrc, public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000001') AS r
  FROM pg_proc WHERE oid = 'public.vehicle_sale_read(uuid)'::regprocedure;
GRANT SELECT ON was TO anon;
\ir ../migrations/20261230230500_sale_read_venue_from_event.sql
\ir ../migrations/20261230230500_sale_read_venue_from_event.sql

DO $t$
DECLARE r jsonb; b jsonb; k constant uuid := 'aaaaaaaa-0000-4000-8000-000000000001'; e constant uuid := 'bbbbbbbb-0000-4000-8000-000000000002';
BEGIN
  SELECT w.r INTO b FROM was w;
  IF b #>> '{sale,event_id}' <> e::text THEN RAISE EXCEPTION 'fixture: the sale cites %', b #>> '{sale,event_id}'; END IF;

  -- no platform on the event: the vehicle row's venue stays
  SET LOCAL ROLE anon; r := public.vehicle_sale_read(k); RESET ROLE;
  IF r #>> '{sale,venue_slug}' IS DISTINCT FROM b #>> '{sale,venue_slug}' OR r #>> '{sale,venue}' IS DISTINCT FROM b #>> '{sale,venue}' THEN
    RAISE EXCEPTION 'an event with no platform moved the venue: %', r->'sale'; END IF;

  -- sold again at another house: the event's house and page
  UPDATE public.vehicle_events SET source_platform = 'bat', source_url = 'https://bringatrailer.com/listing/test-car-2' WHERE id = e;
  SET LOCAL ROLE anon; r := public.vehicle_sale_read(k); RESET ROLE;
  IF r #>> '{sale,venue}' <> 'Bring a Trailer' OR r #>> '{sale,venue_slug}' <> 'bat'
     OR r #>> '{sale,page}' <> 'https://bringatrailer.com/listing/test-car-2' OR r #>> '{sale,event_id}' <> e::text THEN
    RAISE EXCEPTION 'the sale does not name its own event''s house: %', r->'sale'; END IF;
  IF (r->'sale') - 'venue' - 'venue_slug' - 'page' IS DISTINCT FROM (b->'sale') - 'venue' - 'venue_slug' - 'page'
     OR r->'verdict_then' IS DISTINCT FROM b->'verdict_then' OR r->'rungs' IS DISTINCT FROM b->'rungs'
     OR (r->'worth_now') - 'as_of' IS DISTINCT FROM (b->'worth_now') - 'as_of' THEN
    RAISE EXCEPTION 'the amount, date, verdict, rungs or worth moved'; END IF;

  -- a second label source, then a house neither knows: no name rather than the first listing's
  UPDATE public.vehicle_events SET source_platform = 'ebay_motors' WHERE id = e;
  IF public.vehicle_sale_read(k) #>> '{sale,venue}' <> 'eBay Motors' THEN RAISE EXCEPTION 'feed_source_label not used'; END IF;
  UPDATE public.vehicle_events SET source_platform = 'newhouse' WHERE id = e;
  r := public.vehicle_sale_read(k);
  IF r #>> '{sale,venue}' IS NOT NULL OR r #>> '{sale,venue_slug}' <> 'newhouse' THEN
    RAISE EXCEPTION 'an unknown house took the first listing''s name: %', r->'sale'; END IF;
END
$t$;

\ir ../rollbacks/20261230230500_sale_read_venue_from_event_down.sql
\ir ../rollbacks/20261230230500_sale_read_venue_from_event_down.sql
DO $t$ BEGIN
  IF (SELECT prosrc FROM was) IS DISTINCT FROM (SELECT prosrc FROM pg_proc WHERE oid = 'public.vehicle_sale_read(uuid)'::regprocedure) THEN
    RAISE EXCEPTION 'the undo did not restore the reader'; END IF;
END $t$;
SELECT 'ok' AS sale_read_venue_from_event;
