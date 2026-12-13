-- market_pulse_live: the reader serves the snapshot; the per-lot identity work moves into the snapshot build.
--
-- WHY. POST /rest/v1/rpc/market_pulse_live returned 500 after ~10.3 s twice at 2026-12-13 02:25Z (57014, the
-- function's 10 s statement_timeout) while refresh-market-pulse-live succeeded. Two causes, measured on prod
-- 2026-12-13 as anon (EXPLAIN (ANALYZE, BUFFERS) of the body, 1,056 lots):
--   1. base took the snapshot only when built_at > now() - 5 min, else called market_pulse_live_build() in the
--      reader. The refresh runs */5 and stamps built_at = now() at its start, so from xx:x5:00 until the new
--      build commits (build_ms 4-17 s) every anon call ran the whole build under the 10 s limit.
--   2. stable_episodes + stable_candidates probe vehicle_events, vehicles, auction_events and
--      vehicle_observations once per lot: 16,650 buffers. Warm 389 ms; with 2,218-3,275 of those buffers read
--      from disk (the instance is I/O bound) 8.6 s and 14.2 s. recent_native/native/native_rows are 1,190 buffers.
--
-- WHAT.
--   1. market_pulse_live_identity_candidates(payload): the reader's stable_inventory, stable_episodes and
--      stable_candidates CTEs, moved verbatim from the installed reader, plus the two clocks the reader
--      re-checks (episode ended_at, auction_end_date).
--   2. market_pulse_live_snapshot.identity_candidates: refresh_market_pulse_live_snapshot stores that result
--      beside the payload it was computed from.
--   3. market_pulse_live reads the last snapshot row whatever its age (lots whose ends_at passed still drop;
--      a missing refresh is refresh-market-pulse-live's failure in v_job_health, not a 500 on the home page),
--      takes stable_candidates from the stored column joined to the lots still open, and keeps the native
--      overlay, stable_links refusals and output shape unchanged. With no snapshot row it builds as before;
--      with a row from before this migration (identity_candidates NULL) it computes the candidates itself.
-- The build runs as the refresh's owner, not as anon: the predicates anon's row policies add are already in
-- the CTEs (is_public, deleted_at, observation_is_public); the private-shape policy on vehicle_observations
-- is carried as an explicit predicate on the witness. On prod the candidate set is the same 114 rows
-- (locator, lot, canonical vehicle, episode, auction event) as postgres and as anon.
-- CONTRACT: supabase/sql/test_market_pulse_live_snapshot_identity.sql.
-- Touches: market_pulse_live_snapshot (one row; new nullable column), three functions. No index, no cron change.
-- Reversal: restore market_pulse_live and refresh_market_pulse_live_snapshot from their previous bodies; the
-- column and the candidates function can stay.

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

ALTER TABLE public.market_pulse_live_snapshot ADD COLUMN IF NOT EXISTS identity_candidates jsonb;
COMMENT ON COLUMN public.market_pulse_live_snapshot.identity_candidates IS
  'market_pulse_live_identity_candidates(payload) at build time: one array per lot whose current BaT episode sits on '
  'another vehicle: [locator_id, lot_url, canonical_vehicle_id, episode_id, auction_event_id, observation_id, '
  'episode_ended_at, auction_end_date]. market_pulse_live reads it instead of probing per lot. NULL on a row built '
  'before 20261213040100.';

DO $patch$
DECLARE def text; frag text; a int; a2 int; b int; change record; shapes text:='';
BEGIN
 def:=pg_get_functiondef('public.market_pulse_live()'::regprocedure);
 IF strpos(def,'market_pulse_live_identity_candidates')>0 THEN RETURN; END IF;
 a:=strpos(def,'stable_inventory AS MATERIALIZED (');
 a2:=strpos(def,'), stable_episodes AS MATERIALIZED (');
 b:=strpos(def,') , stable_links AS MATERIALIZED (');
 IF a=0 OR a2<=a OR b<=a2 THEN RAISE EXCEPTION 'market_pulse_live anchor drifted: identity CTEs'; END IF;

 -- 1. The candidates function: the three CTEs as installed, carrying the two clocks.
 frag:=substr(def,a,b-a);
 IF to_regclass('public.vehicle_observation_private_shapes') IS NOT NULL THEN
  shapes:=$s$
   AND NOT (coalesce(o.structured_data,'{}'::jsonb) @> ANY(ARRAY(SELECT s.structured_match
     FROM public.vehicle_observation_private_shapes s WHERE s.active)))$s$;
 END IF;
 FOR change IN SELECT * FROM (VALUES
  ($old$ SELECT i.locator_id,i.lot_url,ep.id episode_id,ep.vehicle_id episode_vehicle_id
$old$,$new$ SELECT i.locator_id,i.lot_url,ep.id episode_id,ep.vehicle_id episode_vehicle_id,ep.ended_at episode_ended_at
$new$),
  ($old$  SELECT ep.id,ep.vehicle_id FROM public.vehicle_events ep
$old$,$new$  SELECT ep.id,ep.vehicle_id,ep.ended_at FROM public.vehicle_events ep
$new$),
  ($old$ SELECT i.locator_id,i.lot_url,c.id canonical_vehicle_id,i.episode_id,e.id auction_event_id,witness.id observation_id
$old$,$new$ SELECT i.locator_id,i.lot_url,c.id canonical_vehicle_id,i.episode_id,e.id auction_event_id,witness.id observation_id,
  i.episode_ended_at,e.auction_end_date
$new$),
  ($old$  SELECT e.id FROM public.auction_events_canonical e
$old$,$new$  SELECT e.id,e.auction_end_date FROM public.auction_events_canonical e
$new$),
  ($old$ AND public.observation_is_public(o.kind,o.structured_data)
$old$,$new$ AND public.observation_is_public(o.kind,o.structured_data)$new$||shapes||E'\n')
 ) changes(old_text,new_text) LOOP
  IF (length(frag)-length(replace(frag,change.old_text,'')))/length(change.old_text)<>1 THEN
   RAISE EXCEPTION 'market_pulse_live anchor drifted: %',left(change.old_text,80);
  END IF;
  frag:=replace(frag,change.old_text,change.new_text);
 END LOOP;
 EXECUTE $head$CREATE OR REPLACE FUNCTION public.market_pulse_live_identity_candidates(p_payload jsonb)
 RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'public','pg_temp' AS $fn$
WITH base AS MATERIALIZED (SELECT p_payload p), $head$||frag||$tail$)
SELECT coalesce(jsonb_agg(jsonb_build_array(c.locator_id,c.lot_url,c.canonical_vehicle_id,c.episode_id,
   c.auction_event_id,c.observation_id,c.episode_ended_at,c.auction_end_date) ORDER BY c.lot_url,c.locator_id),'[]'::jsonb)
FROM stable_candidates c
$fn$$tail$;

 -- 2. The reader: stable_candidates from the stored column; the snapshot whatever its age.
 def:=substr(def,1,a2-1)||$new$), stable_candidates AS MATERIALIZED (
 -- Found per lot by market_pulse_live_identity_candidates when the snapshot was built; read here, with the two
 -- clocks re-checked, for the lots still open.
 SELECT i.locator_id,i.lot_url,(x->>2)::uuid canonical_vehicle_id,(x->>3)::uuid episode_id,
  (x->>4)::uuid auction_event_id,(x->>5)::uuid observation_id
 FROM base CROSS JOIN LATERAL jsonb_array_elements(base.c) x
 JOIN stable_inventory i ON i.locator_id=(x->>0)::uuid AND i.lot_url=x->>1
 WHERE (x->>6)::timestamptz>now() AND (x->>7)::timestamptz>now()
$new$||substr(def,b);
 FOR change IN SELECT * FROM (VALUES
  ($old$   SELECT coalesce((SELECT payload FROM public.market_pulse_live_snapshot
     WHERE id=1 AND built_at>now()-interval '5 minutes'),public.market_pulse_live_build()) p
$old$,$new$   -- The last snapshot whatever its age: the refresh replaces it every five minutes and lots that ended since
   -- drop below. The reader builds only when no snapshot row exists.
   SELECT b.p,coalesce(b.c0,public.market_pulse_live_identity_candidates(b.p)) c
   FROM (SELECT coalesce(s.payload,public.market_pulse_live_build()) p,s.identity_candidates c0
     FROM (SELECT 1) one LEFT JOIN public.market_pulse_live_snapshot s ON s.id=1 OFFSET 0) b
$new$)
 ) changes(old_text,new_text) LOOP
  IF (length(def)-length(replace(def,change.old_text,'')))/length(change.old_text)<>1 THEN
   RAISE EXCEPTION 'market_pulse_live anchor drifted: %',left(change.old_text,80);
  END IF;
  def:=replace(def,change.old_text,change.new_text);
 END LOOP;
 EXECUTE def;
END $patch$;

REVOKE ALL ON FUNCTION public.market_pulse_live_identity_candidates(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_pulse_live_identity_candidates(jsonb) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.market_pulse_live_identity_candidates(jsonb) IS
  'For a live-board payload, the lots whose single current BaT episode sits on another public vehicle, with the '
  'auction event and witness observation that prove it. refresh_market_pulse_live_snapshot stores the result in '
  'market_pulse_live_snapshot.identity_candidates; market_pulse_live calls it only when that column is NULL.';

CREATE OR REPLACE FUNCTION public.refresh_market_pulse_live_snapshot()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  t0 timestamptz := clock_timestamp();
  p jsonb;
  c jsonb;
  ms integer;
BEGIN
  p := public.market_pulse_live_build();
  c := public.market_pulse_live_identity_candidates(p);
  ms := round(extract(epoch FROM clock_timestamp() - t0) * 1000)::integer;
  INSERT INTO public.market_pulse_live_snapshot AS s (id, payload, identity_candidates, built_at, build_ms)
  VALUES (1, p, c, now(), ms)
  ON CONFLICT (id) DO UPDATE SET payload = EXCLUDED.payload, identity_candidates = EXCLUDED.identity_candidates,
    built_at = EXCLUDED.built_at, build_ms = EXCLUDED.build_ms;
  RETURN jsonb_build_object('built_at', now(), 'build_ms', ms,
                            'auctions', jsonb_array_length(coalesce(p->'auctions', '[]'::jsonb)),
                            'identity_candidates', jsonb_array_length(c));
END
$function$;

NOTIFY pgrst,'reload schema';
COMMIT;
