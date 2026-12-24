-- Undo of 20261224235900, only from the exact body it installs. A live comment moves the recovery cursor again.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';
SET LOCAL standard_conforming_strings = on;
DO $cursor$
DECLARE
  target constant regprocedure := 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
  previous constant text := 'a5cb9c7b89ef9854fec73bbcace05872';
  wanted constant text := '2984020e4ddb4d72864a405d53c43bda';
  per_frame constant text := $k$      stream:=stream||jsonb_build_object('last_comment_id',greatest(coalesce((stream->>'last_comment_id')::bigint,0),(f->>'native_comment_id')::bigint));
$k$;
  per_call constant text := $k$  -- The recovery cursor. Workers ask the source only for comments after last_comment_id, so only recovered comments,
  -- which arrive in order from the last proven cursor, may move it. A live comment proves nothing about the ones before it.
  -- A recovered comment that already landed live is a duplicate above and still counts here.
  UPDATE public.monitored_auctions ma
  SET stream_state=ma.stream_state||jsonb_build_object('last_comment_id',r.last_id)
  FROM (SELECT (x->>'monitored_auction_id')::uuid AS id,max((x->>'native_comment_id')::bigint) AS last_id
        FROM jsonb_array_elements(p_frames) x
        WHERE x->>'transport'='missed_comments' AND x->>'native_comment_id' IS NOT NULL GROUP BY 1) r
  WHERE ma.id=r.id AND r.last_id>coalesce((ma.stream_state->>'last_comment_id')::bigint,0);

$k$;
  comment_clock constant text := $k$      stream:=stream||jsonb_build_object('last_comment_at',$k$;
  before_fn pg_proc;
BEGIN
  SELECT * INTO STRICT before_fn FROM pg_proc WHERE oid=target;
  IF md5(before_fn.prosrc)=wanted THEN RETURN; END IF;
  IF md5(before_fn.prosrc)<>previous THEN
    RAISE EXCEPTION 'ingest_bat_live_events is not the body this change was written for; recheck it';
  END IF;

  EXECUTE replace(replace(pg_get_functiondef(target),per_call,''),comment_clock,per_frame||comment_clock);

  IF NOT EXISTS (
    SELECT FROM pg_proc p WHERE p.oid=target AND md5(p.prosrc)=wanted
      AND p.proacl IS NOT DISTINCT FROM before_fn.proacl AND p.proconfig IS NOT DISTINCT FROM before_fn.proconfig
      AND p.prosecdef=before_fn.prosecdef AND p.provolatile=before_fn.provolatile AND p.proowner=before_fn.proowner
  ) THEN RAISE EXCEPTION 'The live writer changed outside the recovery cursor'; END IF;
END
$cursor$;
COMMIT;
