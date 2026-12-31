-- Undo of 20261224191500, only from the exact body it installs. The body it returns to is slow (8.8 s per relisted lot).
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';
SET LOCAL standard_conforming_strings = on;
DO $restore$
DECLARE
  target constant regprocedure := 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
  previous constant text := 'c003134636941fe1a95b8753b9e14c3c';
  repaired constant text := '2984020e4ddb4d72864a405d53c43bda';
  current_body text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
BEGIN
  IF current_body=previous THEN RETURN; END IF;
  IF current_body IS DISTINCT FROM repaired THEN
    RAISE EXCEPTION 'The writer differs from the Dec 24 change. Preserve it.';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),$k$'bringatrailer\.com/listing/([^/?#]+)'$k$,
                                             $k$'bringatrailer.com/listing/([^/?#]+)'$k$);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND md5(prosrc)=previous)
  THEN RAISE EXCEPTION 'Could not reconstruct the previous writer'; END IF;
END
$restore$;
COMMIT;
