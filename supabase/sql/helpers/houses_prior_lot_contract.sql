-- Reuse two existing houses. Both vehicle records have a future clock
-- and a reserve miss. One has the corroborating episode on a different URL.
ALTER TABLE public.vehicles RENAME TO vehicles_at_close;
CREATE VIEW public.vehicles AS
  SELECT *,CASE WHEN right(id::text,2) IN ('01','02') THEN 'reserve_not_met' END AS auction_outcome
  FROM public.vehicles_at_close;
CREATE VIEW public.auction_events_canonical AS
  SELECT id vehicle_id, 'source_'||right(id::text,2) AS source,listing_url||'/' source_url,
    auction_outcome outcome,now()-interval '2 months' auction_end_date
  FROM public.vehicles WHERE auction_outcome IS NOT NULL;
CREATE VIEW public.vehicle_events AS
  SELECT vehicle_id,source AS source_platform,'auction'::text event_type,NULL::uuid duplicate_of_event_id,
     'reserve_not_met'::text event_status,auction_end_date ended_at,
     CASE WHEN right(vehicle_id::text,2)='01' THEN source_url||'different' ELSE source_url END source_url
  FROM public.auction_events_canonical;
GRANT SELECT ON vehicles,auction_events_canonical,vehicle_events TO anon,authenticated,service_role;
-- Model the two existing readable source columns in the disposable fixture.
GRANT SELECT(slug,last_successful_sync) ON live_auction_sources TO anon;
CREATE TEMP TABLE earlier_houses AS SELECT oid,prosrc,proacl,prosecdef,proconfig FROM pg_proc
 WHERE oid='public.market_pulse_live_houses()'::regprocedure;
SELECT pg_temp.ok('old lot still on board before the change', EXISTS(
  SELECT FROM jsonb_array_elements(public.market_pulse_live_houses()->'auctions') a
  WHERE a->>0='cccccccc-0000-0000-0000-000000000002'));
\ir ../../migrations/20261228221512_retire_prior_lot_houses.sql
\ir ../../migrations/20261228221512_retire_prior_lot_houses.sql
SET ROLE anon;
DO $$
DECLARE b jsonb:=public.market_pulse_live_houses();
BEGIN
  ASSERT NOT EXISTS (SELECT FROM jsonb_array_elements(b->'auctions') a
    WHERE a->>0='cccccccc-0000-0000-0000-000000000002'), 'confirmed previous auction left';
  ASSERT NOT EXISTS (SELECT FROM jsonb_array_elements(b->'houses') h
    WHERE h->>'house'='pcarmarket'), 'retired lot contributes no count';
  ASSERT EXISTS (SELECT FROM jsonb_array_elements(b->'auctions') a
    WHERE a->>0='cccccccc-0000-0000-0000-000000000001' AND a->>13='GBP'), 'other URL does not retire this lot';
END $$;
RESET ROLE;
\ir ../../rollbacks/20261228221512_retire_prior_lot_houses_down.sql
\ir ../../rollbacks/20261228221512_retire_prior_lot_houses_down.sql
SELECT pg_temp.ok('houses and permissions restored',EXISTS(
  SELECT FROM earlier_houses b JOIN pg_proc p USING(oid)
  WHERE p.prosrc=b.prosrc AND p.proacl IS NOT DISTINCT FROM b.proacl AND p.proconfig IS NOT DISTINCT FROM b.proconfig
    AND p.prosecdef=b.prosecdef));
