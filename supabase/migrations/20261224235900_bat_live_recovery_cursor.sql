-- BaT live recovery asked the source for comments after stream_state.last_comment_id, which every saved comment moves,
-- live ones included. When older comments were still unsaved, one newer live comment moved it past them and recovery never
-- asked for them again. Measured 2026-12-24 on four ended lots against their saved final pages: 64 comments missing, 54
-- of them at or below last_comment_id.
-- Adds stream_state.recovered_comment_id: set with a lot's first saved frame to the last_comment_id before it (0 for a new
-- lot), then moved once per call and only by recovered comments saved with no older comment refused. last_comment_id keeps its
-- meaning (the vehicle page refreshes on it). Nothing else the writer lands changes.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';
SET LOCAL standard_conforming_strings = on;
DO $cursor$
DECLARE
  target constant regprocedure := 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
  previous constant text := '2984020e4ddb4d72864a405d53c43bda';
  wanted constant text := '53c996994733b2edeffff610be1d3bf6';
  per_call constant text := $k$  -- Where recovery reads on from. Workers ask the source for comments after recovered_comment_id, so only recovered
  -- comments, which arrive in order after it, may move it. last_comment_id is the newest comment by any route: it proves
  -- nothing about the ones before it. A recovered comment that already landed live is a duplicate above and counts here.
  -- after_refused marks one saved while an older comment is refused: the cursor waits, so recovery asks for that again.
  UPDATE public.monitored_auctions ma
  SET stream_state=ma.stream_state||jsonb_build_object('recovered_comment_id',r.last_id)
  FROM (SELECT (x->>'monitored_auction_id')::uuid AS id,max((x->>'native_comment_id')::bigint) AS last_id
        FROM jsonb_array_elements(p_frames) x
        WHERE x->>'transport'='missed_comments' AND x->>'native_comment_id' IS NOT NULL
          AND x->>'after_refused' IS DISTINCT FROM 'true' GROUP BY 1) r
  WHERE ma.id=r.id AND r.last_id>coalesce((ma.stream_state->>'recovered_comment_id')::bigint,0);

$k$;
  heartbeats constant text := $k$  IF jsonb_array_length(p_heartbeats) > 0 THEN
    IF EXISTS ($k$;
  loaded constant text := $k$    stream:=m.stream_state;
$k$;
  seeded constant text := $k$    stream:=m.stream_state;
    -- Set before any comment moves last_comment_id, so a live comment can never stand in for what recovery proved.
    IF NOT stream ? 'recovered_comment_id' THEN
      stream:=stream||jsonb_build_object('recovered_comment_id',coalesce((stream->>'last_comment_id')::bigint,0));
    END IF;
$k$;
  before_fn pg_proc;
BEGIN
  SELECT * INTO STRICT before_fn FROM pg_proc WHERE oid=target;
  IF md5(before_fn.prosrc)=wanted THEN RETURN; END IF;
  IF md5(before_fn.prosrc)<>previous THEN
    RAISE EXCEPTION 'ingest_bat_live_events is not the body this change was written for; recheck it';
  END IF;

  EXECUTE replace(replace(pg_get_functiondef(target),loaded,seeded),heartbeats,per_call||heartbeats);

  IF NOT EXISTS (
    SELECT FROM pg_proc p WHERE p.oid=target AND md5(p.prosrc)=wanted
      AND p.proacl IS NOT DISTINCT FROM before_fn.proacl AND p.proconfig IS NOT DISTINCT FROM before_fn.proconfig
      AND p.prosecdef=before_fn.prosecdef AND p.provolatile=before_fn.provolatile AND p.proowner=before_fn.proowner
  ) THEN RAISE EXCEPTION 'The live writer changed outside the recovery cursor'; END IF;
END
$cursor$;
COMMIT;
