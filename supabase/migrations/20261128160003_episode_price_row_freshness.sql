-- A fresh global writer heartbeat does not make every retained lot prediction
-- fresh. Keep an unchanged bid from reviving an older exact-lot estimate.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';

DO $repair$
DECLARE
  reader_oid oid := 'public.live_finish_episode_estimates(jsonb)'::regprocedure;
  body text := pg_get_functiondef(reader_oid);
  before_line text := $old$AND x.predicted_at <= now() + interval '1 minute'$old$;
  after_line text := $new$AND x.predicted_at > now() - interval '2 hours'
          AND x.predicted_at <= now() + interval '1 minute'$new$;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid=reader_oid AND p.prosecdef
                 AND p.provolatile='s' AND p.proconfig @> ARRAY['search_path=public, pg_temp']::text[])
     OR NOT has_function_privilege('anon', reader_oid, 'EXECUTE')
     OR NOT has_function_privilege('authenticated', reader_oid, 'EXECUTE')
     OR NOT has_function_privilege('service_role', reader_oid, 'EXECUTE') THEN
    RAISE EXCEPTION 'episode reader security or grants changed; review before patching';
  END IF;
  IF position(after_line IN body) > 0 THEN RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid=reader_oid
                 AND md5(prosrc)='f94873662af2e3697e69a785fb5bbedb') -- gitleaks:allow (function-body fingerprint)
     OR (length(body)-length(replace(body,before_line,'')))/length(before_line) <> 1 THEN
    RAISE EXCEPTION 'episode reader changed; review lot freshness before patching';
  END IF;
  EXECUTE replace(body, before_line, after_line);
END
$repair$;
COMMIT;
