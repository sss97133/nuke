-- resolve-marketplace-listing-vehicle: one listing per committed statement, and the listing key is looked up on
-- discovery_url and on merged holders before a vehicle is created.
--
-- WHY. Measured on prod 2026-12-13 after 20261213043300:
--   (a) Of 939 vehicles the resolver created 04:59Z-07:30Z, 10 already had a vehicle holding the same listing
--       key that no step looked at: 7 by vehicles.discovery_url, 3 by vehicles.listing_url equal to the listing's
--       raw url (step 4 compares the canonical url only; two of the three holders are archived, which step 4
--       accepts). A holder that was merged away was skipped by every step instead of followed.
--   (b) A unit of 20 listings ran in one statement: 15 of 20 runs 05:25Z-06:40Z were cancelled at 30 s inside one
--       listing's vehicle create (image_count trigger, quality UPDATE) while 16-20 sessions waited on
--       IO:DataFileRead. The cancel rolled back every listing of the unit and their attempt counts
--       (queue.attempts was 0 on all 195 rows), so a slow listing never moved behind the others.
-- WHAT.
--   1. resolve_marketplace_listing_vehicle, step 4b (patched in place, drift-guarded): a vehicle whose
--      discovery_url or listing_url is the listing's raw or canonical url, taken through vehicle_merge_terminal
--      The key list includes the form the ingest edge function writes for the same facebook listing
--      (https://facebook.com/marketplace/item/<id>, no www, no slash): 2 pairs on 12-13 were the two writers
--      5-8 s apart (14,577 ingest-written facebook vehicles in 7 days; 1 live twin, 1 already merged).
--      (so a merged holder leads to the vehicle that holds the record now, and a deleted one to nothing). Logged
--      as matched_listing_url with a detail, so revert_resolve_marketplace_listing_vehicles unlinks it as before.
--   2. resolve_marketplace_listing_vehicle_claim() takes the next listing (fewest attempts, oldest), counts the
--      attempt and remembers the listing for the session; resolve_marketplace_listing_vehicle_run() resolves it.
--      The cron command is 24 claim/run pairs with COMMIT after each statement: the attempt is committed before
--      the work, each listing commits alone, and a cancel loses one listing. No claim is made after 150 s.
--      Same cadence (*/5), same statement_timeout (30 s) and lock_timeout (5 s). No new job.
--   resolve_marketplace_listing_vehicles_queue stays for callers by hand.
-- Reversal: cron.alter_job back to the four resolve_marketplace_listing_vehicles_queue(NULL, 20) calls; remove the
-- step 4b block; DROP the two functions.
-- guardrail-allow(testimony-write): resolve_marketplace_listing_vehicle: the sanctioned marketplace listing resolver (20261201161210); this patch adds a lookup step and changes no write

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $patch$
DECLARE def text; old_text text; new_text text;
BEGIN
 def := pg_get_functiondef('public.resolve_marketplace_listing_vehicle(uuid,text,boolean)'::regprocedure);
 IF strpos(def, 'listing_key_holder_v1') > 0 THEN RETURN; END IF;
 old_text := $old$  IF v_id IS NULL THEN
    SELECT ve.vehicle_id INTO v_id
$old$;
 new_text := $new$  -- 4b (listing_key_holder_v1). The same listing key on a vehicle the steps above do not read: discovery_url, the
  -- raw url on listing_url, or a holder that was merged away (followed to the vehicle that holds the record now).
  IF v_id IS NULL AND v_url IS NOT NULL THEN
    SELECT t.id INTO v_id
    FROM (SELECT public.vehicle_merge_terminal(v.id) AS id, v.created_at
            FROM public.vehicles v WHERE v.discovery_url IN (m.url, v_url, 'https://facebook.com/marketplace/item/' || nullif(btrim(m.facebook_id), ''))
          UNION ALL
          SELECT public.vehicle_merge_terminal(v.id), v.created_at
            FROM public.vehicles v WHERE v.listing_url IN (m.url, v_url, 'https://facebook.com/marketplace/item/' || nullif(btrim(m.facebook_id), ''))) t
    WHERE t.id IS NOT NULL
    ORDER BY t.created_at
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      v_action := 'matched_listing_url';
      v_detail := 'listing key on discovery_url, raw listing_url or a merged holder';
    END IF;
  END IF;

$new$ || old_text;
 IF (length(def) - length(replace(def, old_text, ''))) / length(old_text) <> 1 THEN
  RAISE EXCEPTION 'resolve_marketplace_listing_vehicle anchor drifted: the listing event step';
 END IF;
 EXECUTE replace(def, old_text, new_text);
END
$patch$;

CREATE OR REPLACE FUNCTION public.resolve_marketplace_listing_vehicle_claim()
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $fn$
DECLARE v_t0 timestamptz; v_listing uuid;
BEGIN
  -- the session's first claim starts the clock; a stale clock (a reused session) starts over
  v_t0 := nullif(current_setting('app.mlv_drain_t0', true), '')::timestamptz;
  IF v_t0 IS NULL OR v_t0 < clock_timestamp() - interval '10 minutes' THEN
    v_t0 := clock_timestamp();
    PERFORM set_config('app.mlv_drain_t0', v_t0::text, false);
  END IF;
  PERFORM set_config('app.mlv_claim', '', false);
  IF clock_timestamp() - v_t0 > interval '150 seconds' THEN
    RETURN NULL;
  END IF;
  -- the attempt is counted here and committed by the caller before the work, so a listing whose resolve is
  -- cancelled still moves behind the ones not yet tried
  UPDATE public.marketplace_listing_vehicle_queue q
     SET attempts = q.attempts + 1, last_attempt_at = now()
   WHERE q.listing_id = (SELECT x.listing_id FROM public.marketplace_listing_vehicle_queue x
                          -- five cancelled or failed tries and the listing stays in the queue untried: the residue
                          -- is the rows with attempts >= 5, and it cannot fail every run from then on
                          WHERE x.attempts < 5
                          ORDER BY x.attempts, x.enqueued_at LIMIT 1 FOR UPDATE SKIP LOCKED)
  RETURNING q.listing_id INTO v_listing;
  PERFORM set_config('app.mlv_claim', coalesce(v_listing::text, ''), false);
  RETURN v_listing;
END
$fn$;

CREATE OR REPLACE FUNCTION public.resolve_marketplace_listing_vehicle_run()
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $fn$
DECLARE v_listing uuid; v_run text; v_action text; v_new uuid;
BEGIN
  v_listing := nullif(current_setting('app.mlv_claim', true), '')::uuid;
  IF v_listing IS NULL THEN RETURN NULL; END IF;
  PERFORM set_config('app.mlv_claim', '', false);
  v_run := 'resolve_marketplace_listing_vehicle:' || to_char(timezone('UTC', now()), 'YYYY-MM-DD"T"HH24MI') || ':drain';
  PERFORM set_config('app.run_id', v_run, true);
  -- as in resolve_marketplace_listing_vehicles_queue: a new vehicle's organization link is not recounted across the
  -- whole organization; the total is stepped once here
  PERFORM set_config('app.skip_org_stats_trigger', 'on', true);
  v_action := public.resolve_marketplace_listing_vehicle(v_listing, v_run, false);
  PERFORM set_config('app.skip_org_stats_trigger', '', true);
  IF v_action = 'created_vehicle' THEN
    SELECT l.vehicle_id INTO v_new FROM public.marketplace_listing_vehicle_log l
     WHERE l.listing_id = v_listing AND l.run_id = v_run AND l.created_vehicle ORDER BY l.id DESC LIMIT 1;
    UPDATE public.businesses b SET total_vehicles = coalesce(b.total_vehicles, 0) + 1, updated_at = now()
     WHERE b.id IN (SELECT ov.organization_id FROM public.organization_vehicles ov WHERE ov.vehicle_id = v_new);
  END IF;
  RETURN v_action;
END
$fn$;

REVOKE ALL ON FUNCTION public.resolve_marketplace_listing_vehicle_claim() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.resolve_marketplace_listing_vehicle_run() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_marketplace_listing_vehicle_claim() TO service_role;
GRANT EXECUTE ON FUNCTION public.resolve_marketplace_listing_vehicle_run() TO service_role;

DO $job$
DECLARE j bigint; pair text := ' SELECT public.resolve_marketplace_listing_vehicle_claim(); COMMIT; SELECT public.resolve_marketplace_listing_vehicle_run(); COMMIT;';
BEGIN
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'resolve-marketplace-listing-vehicle';
  IF j IS NULL THEN RAISE EXCEPTION 'resolve-marketplace-listing-vehicle is not scheduled'; END IF;
  PERFORM cron.alter_job(j, command :=
    'SET client_min_messages = error; SET statement_timeout = ''30s''; SET lock_timeout = ''5s'';' || repeat(pair, 24));
END
$job$;

COMMIT;
