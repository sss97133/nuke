-- 20261222222352 made the relisted-lot lookup in ingest_bat_live_events use idx_vehicle_events_bat_lot_slug. A body
-- applied by hand on 2026-12-24 04:05Z brought back the unescaped dot, so each lookup reads every BaT event again.
-- Measured 2026-12-24 18:17Z on production: 130,296 buffers and 8,840 ms, against 10 buffers and 13 ms with the
-- index key, all inside the monitored_auctions row locks that every overlapping worker needs.
-- Restores the two escaped patterns in that exact body. No data, index, permission or lock-order change.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';
SET LOCAL standard_conforming_strings = on;
DO $repair$
DECLARE
  target constant regprocedure := 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
  live constant text := 'c003134636941fe1a95b8753b9e14c3c';
  repaired constant text := '2984020e4ddb4d72864a405d53c43bda';
  wild constant text := $k$'bringatrailer.com/listing/([^/?#]+)'$k$;
  indexed constant text := $k$'bringatrailer\.com/listing/([^/?#]+)'$k$;
  before_fn pg_proc;
BEGIN
  SELECT * INTO STRICT before_fn FROM pg_proc WHERE oid=target;
  -- A fresh install, or a body already repaired, uses the index key throughout.
  IF strpos(before_fn.prosrc,wild)=0
     AND strpos(before_fn.prosrc,'lower(substring(e.source_url FROM '||indexed||'))')>0
     AND strpos(before_fn.prosrc,$k$lower(substring(f->>'source_url' FROM $k$||indexed||'))')>0
  THEN RETURN; END IF;
  IF md5(before_fn.prosrc)<>live THEN
    RAISE EXCEPTION 'ingest_bat_live_events is not the body read on 2026-12-24; recheck it before changing it';
  END IF;
  IF NOT EXISTS (
    SELECT FROM pg_index i
    WHERE i.indexrelid=to_regclass('public.idx_vehicle_events_bat_lot_slug')
      AND i.indrelid='public.vehicle_events'::regclass AND i.indisvalid AND i.indisready AND i.indislive
      AND pg_get_expr(i.indpred,i.indrelid)=$where$(source_platform = 'bat'::text)$where$
      AND pg_get_expr(i.indexprs,i.indrelid)='lower("substring"(source_url, '||indexed||'::text))'
  ) THEN RAISE EXCEPTION 'Recheck the installed BaT lot key'; END IF;

  EXECUTE replace(pg_get_functiondef(target),wild,indexed);

  IF NOT EXISTS (
    SELECT FROM pg_proc p WHERE p.oid=target AND md5(p.prosrc)=repaired
      AND p.proacl IS NOT DISTINCT FROM before_fn.proacl AND p.proconfig IS NOT DISTINCT FROM before_fn.proconfig
      AND p.prosecdef=before_fn.prosecdef AND p.provolatile=before_fn.provolatile AND p.proowner=before_fn.proowner
  ) THEN RAISE EXCEPTION 'The live writer changed outside the lot key'; END IF;
END
$repair$;
COMMIT;
