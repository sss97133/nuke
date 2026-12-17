-- record_write_receipt v2: record the watchdog's prod-only change in the repo (2026-12-16 ~19:39 AST).
--
-- WHY. Undeclared PostgREST writes (~16k statements a day) recorded only app_name 'PostgREST 14.5'. v2 appends the
-- request context (jwt role/sub, client header, method and path) to app_name. The writer column keeps its meaning
-- ('undeclared' is still counted by v_schema_atlas). The watchdog applied
-- nuke-strategy/migration_20261216_record_write_receipt_request_ctx.sql on prod by hand, outside the repo.
-- WHAT. The function body as it reads on prod now (pg_get_functiondef md5 ad72ba1932b17e86dc29f379cdb737dc).
-- CREATE OR REPLACE with the same body is idempotent, so applying it on prod changes nothing.
-- Revert: supabase/rollbacks/20261216234700_record_write_receipt_request_ctx_down.sql (the body from
-- nuke-strategy/backup_record_write_receipt_pre_ctx_20261216.sql).
SET lock_timeout = '20s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.record_write_receipt()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE n integer := 0;
BEGIN
  BEGIN
    IF    TG_OP = 'INSERT' THEN SELECT count(*) INTO n FROM new_rows;
    ELSIF TG_OP = 'UPDATE' THEN SELECT count(*) INTO n FROM new_rows;
    ELSIF TG_OP = 'DELETE' THEN SELECT count(*) INTO n FROM old_rows;
    END IF;
    IF n > 0 THEN
      INSERT INTO write_receipts (tbl, op, rows, writer, db_role, app_name, txid)
      VALUES (
        TG_TABLE_NAME, TG_OP, n,
        COALESCE(
          NULLIF(current_setting('app.writer', true), ''),
          NULLIF(current_setting('request.headers', true)::json->>'x-nuke-writer', ''),
          'undeclared'
        ),
        current_user,
        -- v2 20261216: undeclared PostgREST writes (~16k statements/day) carried only 'PostgREST 14.5'; append request context.
        CASE WHEN NULLIF(current_setting('request.method', true), '') IS NULL THEN current_setting('application_name', true)
             ELSE left(concat_ws(' | ', current_setting('application_name', true),
                  coalesce(NULLIF(current_setting('request.jwt.claims', true), '')::json->>'role', 'anon')
                    || coalesce(' sub=' || (NULLIF(current_setting('request.jwt.claims', true), '')::json->>'sub'), ''),
                  'client=' || coalesce(NULLIF(current_setting('request.headers', true), '')::json->>'x-client-info',
                                        NULLIF(current_setting('request.headers', true), '')::json->>'user-agent', '?'),
                  current_setting('request.method', true) || ' ' || coalesce(current_setting('request.path', true), '')), 300) END,
        txid_current()
      );
    END IF;
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;
  RETURN NULL;
END $function$;
