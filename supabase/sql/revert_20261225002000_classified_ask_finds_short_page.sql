-- Undo 20261225002000_classified_ask_finds_short_page.sql: the body production had before it (cdc0f102).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
DECLARE
  v_fn constant regprocedure := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       'b23b9ccc0dc4862a34a5f86cfd777549',  -- after the file
       'cdc0f102dfb1b457e85097bcdb41d3fd'   -- before the file
     ) THEN
    RAISE EXCEPTION 'classified_ask_finds is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 = 'b23b9ccc0dc4862a34a5f86cfd777549' THEN
    FOR r IN SELECT * FROM (VALUES
    ($was$                AND (EXISTS (SELECT 1 FROM checked WHERE position_share IS NULL)
                     OR (SELECT count(*) FROM kept) < v_offset + v_limit)))
$was$,
     $now$                AND EXISTS (SELECT 1 FROM checked WHERE position_share IS NULL)))
$now$)
    ) x(was, becomes) LOOP
      IF array_length(string_to_array(v_def, r.was), 1) <> 2 THEN
        RAISE EXCEPTION 'classified_ask_finds: a passage to change is not there once';
      END IF;
      v_def := replace(v_def, r.was, r.becomes);
    END LOOP;
    EXECUTE v_def;
    SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
    IF v_md5 <> 'cdc0f102dfb1b457e85097bcdb41d3fd' THEN
      RAISE EXCEPTION 'classified_ask_finds did not become the reviewed body (md5 %)', v_md5;
    END IF;
  END IF;
END
$undo$;

COMMIT;
