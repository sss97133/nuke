-- Revert 20261216234700_record_write_receipt_request_ctx: the previous body
-- (nuke-strategy/backup_record_write_receipt_pre_ctx_20261216.sql).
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
        current_setting('application_name', true),
        txid_current()
      );
    END IF;
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;
  RETURN NULL;
END $function$;
