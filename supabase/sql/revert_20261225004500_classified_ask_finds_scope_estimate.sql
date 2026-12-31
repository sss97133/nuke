-- Undo 20261225004500_classified_ask_finds_scope_estimate.sql: the body 20261225002000 left (b23b9ccc).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
DECLARE
  v_fn constant regprocedure := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  v_was constant text := $was$        -- 'Infinity' and 'NaN' are named, not bounded with "<". Under row security the planner cannot use the price
        -- statistics, takes a lower and an upper bound together for one row, and reads the whole table by price.
        AND f.current_price >= 100 AND f.current_price NOT IN (123,1234,12345,123456,'Infinity','NaN')
$was$;
  v_now constant text := $now$        AND f.current_price >= 100 AND f.current_price < 'Infinity'::numeric AND f.current_price NOT IN (123,1234,12345,123456)
$now$;
  v_md5 text;
  v_def text;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       'b50774f7063fe9b1e4cc58a1348afe8b',  -- after the file
       'b23b9ccc0dc4862a34a5f86cfd777549'   -- before the file
     ) THEN
    RAISE EXCEPTION 'classified_ask_finds is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 = 'b50774f7063fe9b1e4cc58a1348afe8b' THEN
    IF array_length(string_to_array(v_def, v_was), 1) <> 2 THEN
      RAISE EXCEPTION 'classified_ask_finds: the passage to change is not there once';
    END IF;
    EXECUTE replace(v_def, v_was, v_now);
    SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = v_fn;
    IF v_md5 <> 'b23b9ccc0dc4862a34a5f86cfd777549' THEN
      RAISE EXCEPTION 'classified_ask_finds did not become the reviewed body (md5 %)', v_md5;
    END IF;
  END IF;
END
$undo$;

COMMIT;
