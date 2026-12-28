-- Reuse the anonymous board and its existing cross-record relist. Only the
-- previous URL and the contradictory vehicle summary are new projections.
CREATE TEMP TABLE saved_builder AS SELECT oid,prosrc,proacl,prosecdef,proconfig FROM pg_proc
 WHERE oid='public.market_pulse_live_build()'::regprocedure;
DO $$ BEGIN
 EXECUTE replace(pg_get_functiondef('public.market_pulse_live_build()'::regprocedure),
    'FUNCTION public.market_pulse_live_build()', 'FUNCTION pg_temp.unfiltered_inventory()');
END $$;
\ir ../../migrations/20261228220505_retire_prior_lot.sql
\ir ../../migrations/20261228220505_retire_prior_lot.sql
BEGIN;
ALTER VIEW public.vehicles RENAME TO vehicles_without_prior;
CREATE VIEW prior_lots AS
  SELECT id, right(id::text,3)::int n, 'https://bringatrailer.com/listing/previous-'||right(id::text,3) url,
         now()-interval '2 months' closed
  FROM vehicles_without_prior WHERE right(id::text,6) BETWEEN '000200' AND '000207';
CREATE VIEW public.vehicles AS
  SELECT (jsonb_populate_record(v, CASE WHEN p.id IS NOT NULL THEN jsonb_build_object(
   'listing_url',p.url||'/', 'platform_source','bringatrailer','auction_end_date',now()+interval '3 days',
   'sale_status','auction_live','high_bid',18000) ELSE '{}'::jsonb END)).*
  FROM vehicles_without_prior v LEFT JOIN prior_lots p ON p.id=v.id;
ALTER TABLE public.vehicle_events RENAME TO events_without_prior;
CREATE VIEW public.vehicle_events AS
  SELECT * FROM events_without_prior UNION ALL
  SELECT (jsonb_populate_record(NULL::events_without_prior,jsonb_build_object(
    'id',md5(url||event_status)::uuid,'vehicle_id',p.id,'source_platform','bat','source_url',url,
    'event_type','auction','event_status',event_status,'duplicate_of_event_id',CASE WHEN n=204 THEN p.id END,
    'ended_at',CASE WHEN n=203 THEN closed - interval '1 day' ELSE closed END))).*
  FROM prior_lots p CROSS JOIN (VALUES('ended'),('active')) e(event_status)
  WHERE n<>202 AND (event_status='ended' OR n=205);
CREATE OR REPLACE VIEW public.auction_events_canonical AS
  SELECT * FROM public.auction_events UNION ALL
  SELECT (jsonb_populate_record(NULL::auction_events,jsonb_build_object(
   'id',md5(url||outcome)::uuid,'vehicle_id',p.id,'source','bat',
   'source_url',CASE WHEN n=207 THEN url||'-other' ELSE url END,
   'outcome',outcome,'high_bid',18000,'auction_end_date',closed))).*
  FROM prior_lots p CROSS JOIN (VALUES('reserve_not_met'),('live')) e(outcome)
  WHERE n<>201 AND (outcome='reserve_not_met' OR n=206);
GRANT SELECT ON vehicles,vehicle_events TO anon,authenticated,service_role;
SELECT public.refresh_market_pulse_live_snapshot();
SET LOCAL ROLE anon;
DO $$
DECLARE
  old jsonb:=pg_temp.unfiltered_inventory();
  inventory jsonb:=public.market_pulse_live_build();
  b jsonb:=public.market_pulse_live();
  prior text:='https://bringatrailer.com/listing/previous-200';
  active text:='https://bringatrailer.com/listing/relisted-200';
  car text:='00000000-0000-0000-0000-000000000200';
BEGIN
  ASSERT (SELECT count(*)=8 AND count(*) FILTER(WHERE a->>0=car AND a->>4='18000')=1
    FROM jsonb_array_elements(old->'auctions') a WHERE a->>10 LIKE '%/previous-%'), 'the older inventory repeated the car';
  ASSERT (SELECT count(*)=7 AND count(*) FILTER(WHERE rtrim(a->>10,'/')=prior)=0
    FROM jsonb_array_elements(inventory->'auctions') a WHERE a->>10 LIKE '%/previous-%'),
    'retain one ledger only, contradictory dates, duplicate event, either live record, and other URL';
  ASSERT jsonb_array_length(old->'auctions')=jsonb_array_length(inventory->'auctions')+1,
    'only the exact previous auction left';
  ASSERT NOT (inventory->'bid_units' ? prior) AND NOT (b->'bid_units' ? prior), 'no previous unit';
  ASSERT b->'identity_links'->active->>'applied'='true' AND b->'bid_units'->>active='EUR',
    'prior URL no longer blocks the admitted relist';
  ASSERT (SELECT count(*)=1 AND bool_and(a->>10=active AND a->>4='10000')
    FROM jsonb_array_elements(b->'auctions') a WHERE a->>0=car), 'one canonical live bid';
END $$;
ROLLBACK;
\ir ../../rollbacks/20261228220505_retire_prior_lot_down.sql
\ir ../../rollbacks/20261228220505_retire_prior_lot_down.sql
SELECT assert_contract(EXISTS(SELECT FROM saved_builder b JOIN pg_proc p USING(oid)
 WHERE p.prosrc=b.prosrc AND p.proacl IS NOT DISTINCT FROM b.proacl AND p.proconfig IS NOT DISTINCT FROM b.proconfig
       AND p.prosecdef=b.prosecdef),'the prior builder and caller permissions return exactly');
