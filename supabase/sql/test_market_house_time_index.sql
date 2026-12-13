-- Run via scripts/ci/run-db-contracts.sh on a disposable PostgreSQL 17 database.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_events') IS NOT NULL THEN
    RAISE EXCEPTION 'needs a fresh disposable database';
  END IF;
END $$;
CREATE TABLE public.monitored_auctions(is_live boolean, is_in_soft_close boolean, auction_end_time timestamptz);
CREATE TABLE public.vehicles AS
  SELECT md5(i::text)::uuid id, i<>2 is_public, CASE WHEN i=3 THEN now() END deleted_at,
         CASE WHEN i=4 THEN md5('1')::uuid END merged_into_vehicle_id FROM generate_series(1,4) i;
ALTER TABLE public.vehicles ADD PRIMARY KEY(id);
CREATE TABLE public.vehicle_events(vehicle_id uuid REFERENCES public.vehicles(id), source_platform text, event_status text, ended_at timestamptz);
CREATE VIEW public.v_sale_series_coverage AS SELECT 'Mecum'::text house, 'sold'::text capture_basis,
  true passes, 'not_settled'::text status, 1 expected_12m, 1 captured_12m,
  2 expected_prior_12m, 1 captured_prior_12m, now() as_of;
CREATE VIEW public.sale_events AS SELECT 'mecum'::text source_slug, 'x'::text sale_event_key,
  'First sale'::text name, current_date+3 ends_on;
CREATE VIEW public.source_targets AS SELECT 'mecum'::text source_slug, 'x'::text sale_event_key, 'auto'::text lot_kind;

\set labels `sed -n '/^CREATE OR REPLACE FUNCTION public.market_venue_label(p_source text)/,/^[$]function[$];/p' supabase/migrations/20261210043900_market_venue_fb_and_future_sale_guard.sql`
SELECT :'labels' \gexec
\set previous `sed -n '/^CREATE FUNCTION public.market_house_capture()/,/^[$]function[$];/p' supabase/migrations/20261210203300_market_gate_bonhams_and_settling.sql`
SELECT :'previous' \gexec
ALTER FUNCTION public.market_house_capture() RENAME TO house_before;
SELECT :'previous' \gexec
REVOKE ALL ON FUNCTION public.market_house_capture() FROM PUBLIC;
SET statement_timeout='5s';
SET lock_timeout='1s';
\ir ../migrations/20261213074900_market_house_time_index.sql
DO $$ BEGIN
  -- A shorter inherited deadline must not cap the concurrent build (run 49083839496 was cancelled at 60 s).
  ASSERT current_setting('statement_timeout')='30min';
  ASSERT current_setting('lock_timeout')='10min';
END $$;
RESET statement_timeout;
RESET lock_timeout;
\ir ../migrations/20261213074900_market_house_time_index.sql
DO $$ BEGIN
  ASSERT current_setting('statement_timeout')='30min';
  ASSERT current_setting('lock_timeout')='10min';
END $$;

BEGIN;
DO $$ BEGIN
  ASSERT (SELECT jsonb_agg(r) FROM public.market_house_capture() r)
       = (SELECT jsonb_agg(r) FROM public.house_before() r);
  ASSERT (SELECT md5(prosrc)='f48393c601d8b4525cff00d6e525040c' AND proacl IS NOT NULL AND prosecdef
          FROM pg_proc WHERE oid='public.market_house_capture()'::regprocedure);
  ASSERT (SELECT indisvalid AND indnkeyatts=2 AND indnatts=3 FROM pg_index
          WHERE indexrelid='public.idx_vehicle_events_platform_sold_close'::regclass);
END $$;

-- Use the same transaction clock for both the synthetic rows and the reader.
ALTER TABLE public.vehicle_events RENAME TO empty_events;
CREATE TABLE public.vehicle_events AS
SELECT md5(i::text)::uuid vehicle_id, platform source_platform, kind event_status, now() - age::interval ended_at
FROM (VALUES
  (1,'bat','sold','0'), (1,'Bring a Trailer','sold','23 hours 59 minutes'),
  (1,'https://www.bringatrailer','sold','1 minute'), (1,'bat','sold','24 hours'),
  (1,'bat','sold','-1 second'), (1,'bat','live','1 hour'), (1,'bat','sold',null),
  (2,'bat','sold','1 hour'), (3,'bat','sold','2 hours'), (4,'bat','sold','3 hours'),
  (null,'bat','sold','4 hours'), (1,null,'sold','1 hour'), (1,'other','sold','1 hour'),
  (2,'Mecum Auctions','sold','1 hour'), (4,'Mecum Auctions','sold','25 hours'),
  (1,'Mecum Auctions','sold','26 hours'), (1,'mecum','sold','24 hours'),
  (1,'bonhams','sold','45 days'), (2,'bonhams','sold','26 hours')
) e(i,platform,kind,age);
ALTER TABLE public.vehicle_events ADD FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id);
SELECT replace(pg_get_indexdef('public.idx_vehicle_events_platform_sold_close'::regclass),
               'idx_vehicle_events_platform_sold_close ON public.empty_events',
               'test_sold_close ON public.vehicle_events') \gexec
DO $$ BEGIN
  ASSERT (SELECT jsonb_agg(r) FROM public.market_house_capture() r)
       = (SELECT jsonb_agg(r) FROM public.house_before() r);
  ASSERT (SELECT sold_24h=3 AND newest_sale_at=now() FROM public.market_house_capture() WHERE house='Bring a Trailer');
  ASSERT (SELECT sold_24h=0 AND newest_sale_at=now()-interval '24 hours' AND series_settling=1
                 AND next_sale='First sale' FROM public.market_house_capture() WHERE house='Mecum');
  ASSERT (SELECT sold_24h=0 AND newest_sale_at IS NULL FROM public.market_house_capture() WHERE house='Bonhams');
END $$;

ALTER TABLE public.vehicle_events RENAME TO test_events;
CREATE VIEW public.vehicle_events AS SELECT * FROM public.test_events
UNION ALL SELECT md5('1')::uuid,'bonhams','sold',now()-interval '45 days'+interval '1 second';
DO $$ BEGIN
  ASSERT (SELECT jsonb_agg(r) FROM public.market_house_capture() r)
       = (SELECT jsonb_agg(r) FROM public.house_before() r);
  ASSERT (SELECT newest_sale_at=now()-interval '45 days'+interval '1 second'
          FROM public.market_house_capture() WHERE house='Bonhams');
END $$;
ROLLBACK;
