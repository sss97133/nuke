-- PG17 flattens the stale-window subquery and evaluates population_of once
-- per projected JSON member (three times). Keep a single result per request.
-- Patch only this read in the cabinet-aware board. Preserve invoker RLS, page
-- lineage, matching, clocks, filters and the strict 15-minute freshness test.
-- No fold writer or refresh here. Revert with the 20261204203500 board definition.
-- Contract: supabase/sql/test_classified_board_stale_population_once.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $patch$
DECLARE
  board regprocedure := 'public.classified_ask_board(integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  before_hash constant text := '32e3b4acaa59c7eba491127100085032';
  after_hash constant text := 'a09d2596cfa2664f1baea640d668b821';
  prior text;
  original constant text := $old$    SELECT c->'population', now(), (c->>'newest_at')::timestamptz, (c->>'newest_seen_at')::timestamptz
      INTO v_pop, v_pop_as_of, v_newest_at, v_newest_seen_at
    FROM (SELECT public.classified_ask_board_population_of(v_hours) AS c) x;$old$;
  replacement constant text := $new$    WITH snapshot AS MATERIALIZED (
      SELECT public.classified_ask_board_population_of(v_hours) AS c
    )
    SELECT c->'population', now(), (c->>'newest_at')::timestamptz, (c->>'newest_seen_at')::timestamptz
      INTO v_pop, v_pop_as_of, v_newest_at, v_newest_seen_at
    FROM snapshot;$new$;
BEGIN
  SELECT md5(prosrc) INTO prior FROM pg_proc WHERE oid = board AND NOT prosecdef AND provolatile = 's';
  IF prior = after_hash THEN RETURN; END IF;
  IF prior IS DISTINCT FROM before_hash THEN
    RAISE EXCEPTION 'Unexpected classified_ask_board body or execution attributes. Recheck the live reader.';
  END IF;

  EXECUTE replace(pg_get_functiondef(board), original, replacement);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid = board AND md5(prosrc) = after_hash
                   AND NOT prosecdef AND provolatile = 's') THEN
    RAISE EXCEPTION 'Failed to isolate the classified_ask_board population change';
  END IF;
END
$patch$;
COMMIT;
