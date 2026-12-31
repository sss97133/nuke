-- Emergency rollback only for the exact Dec 22 live version. The old
-- fallback is slow. Do not remove the lot index or replay any observations.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';
SET LOCAL standard_conforming_strings = on;
DO $restore$
DECLARE
  target constant regprocedure := 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
  previous constant text := '4ebb8b79da33133fb466186ef6f517fd';
  repaired constant text := '1bb320877e41cda83a4f4e54f4dc6962';
  current_body text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
BEGIN
  IF current_body=previous THEN RETURN; END IF;
  IF current_body IS DISTINCT FROM repaired THEN
    RAISE EXCEPTION 'The writer differs from the Dec 22 change. Preserve it.';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),$literal$'bringatrailer\.com/listing/([^/?#]+)'$literal$,
                                            $prior$'bringatrailer.com/listing/([^/?#]+)'$prior$);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND md5(prosrc)=previous)
  THEN RAISE EXCEPTION 'Could not reconstruct original writer'; END IF;
END
$restore$;
COMMIT;
