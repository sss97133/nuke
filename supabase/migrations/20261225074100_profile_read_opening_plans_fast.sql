-- vehicle_profile_read: the statement every car runs first plans in a little over half the time.
--
-- WHY. A connection plans each statement of this function on first use. For a car with no auction header that is nearly
-- all of the first call. The opening statement planned in about 280 ms on a warmed connection; two parts of it are fixed here.
-- FIX. 1. cab_sale (Cars & Bids repeat sales): two OR conditions go inside CASE WHEN (...) THEN true ELSE false END, as
-- 20261225011700 did for the direct close. WHERE drops false and unknown alike, so the rows are the same (about 90 ms).
-- Both arms need old.source_listing_id, and that fact is what lets the planner use the vehicle's own partial index, so it is
-- now stated beside the CASE; without it the lookup goes by URL across all vehicles.
-- 2. The timeline read timeline_events three times, and each scan plans all of that table's row policies. It now reads the
-- viewer's rows once, under the same policies, and counts those (about 35 ms).
-- Needs 20261225011700 first: any other body is refused. Settings, volatility and grants stay as they are.
-- Undo: supabase/sql/revert_20261225074100_profile_read_opening_plans_fast.sql
-- Contracts: supabase/sql/test_profile_read_opening_plans_fast.sql (same profiles), test_replay_reader_gaps.sql (body, undo)
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $profile$
DECLARE
  v_fn constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  v_md5 text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn);
  v_def text := pg_get_functiondef(v_fn);
  v_edit record;
BEGIN
  IF v_md5 = '80354a11a669cc884282d948d9b0d830' THEN RETURN; END IF;
  IF v_md5 <> '79805aee7d6266ddd0d691e68ab92873' THEN
    RAISE EXCEPTION 'vehicle_profile_read is not the body this file edits (md5 %)', v_md5;
  END IF;
  FOR v_edit IN SELECT * FROM (VALUES
    ($t$    AND ((old.source_platform='cars_and_bids' AND old.source_listing_id=sale.source_listing_id
$t$,
     $t$    -- cab_sale_or_opaque_v1. Two ORs over old's many partial indexes took half of this statement's planning; CASE keeps the rows.
    -- Both arms need a listing id; saying so keeps old on the vehicle's own index (partial on that id), not on the URL index.
    AND old.source_listing_id IS NOT NULL
    AND CASE WHEN ((old.source_platform='cars_and_bids' AND old.source_listing_id=sale.source_listing_id
$t$),
    ($t$          AND old.source_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$'))
    AND coalesce(old.currency_code,'USD')='USD' AND coalesce(sale.currency_code,'USD')='USD'
    AND ((old.event_status='sold'$t$,
     $t$          AND old.source_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$')) THEN true ELSE false END
    AND coalesce(old.currency_code,'USD')='USD' AND coalesce(sale.currency_code,'USD')='USD'
    AND CASE WHEN ((old.event_status='sold'$t$),
    ($t$OR p.source_url IS DISTINCT FROM old.source_url OR p.price_amount<>sale.high_bid)))
),$t$,
     $t$OR p.source_url IS DISTINCT FROM old.source_url OR p.price_amount<>sale.high_bid))) THEN true ELSE false END
),$t$),
    ($t$timeline_days AS (
$t$,
     $t$-- timeline_read_once_v1: the viewer's rows, read once; each scan of this table plans fourteen row policies.
timeline_rows AS MATERIALIZED (
  SELECT event_date, event_type, created_at FROM public.timeline_events WHERE vehicle_id = p_vehicle_id
),
timeline_days AS (
$t$),
    ($t$          FROM public.timeline_events
          WHERE vehicle_id = p_vehicle_id AND event_date IS NOT NULL
$t$,
     $t$          FROM timeline_rows
          WHERE event_date IS NOT NULL
$t$),
    ($t$  SELECT (SELECT count(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id) AS total,
         (SELECT max(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id) AS as_of,
$t$,
     $t$  SELECT (SELECT count(*) FROM timeline_rows) AS total,
         (SELECT max(created_at) FROM timeline_rows) AS as_of,
$t$)) e(was, now_is)
  LOOP
    IF array_length(string_to_array(v_def, v_edit.was), 1) <> 2 THEN
      RAISE EXCEPTION 'vehicle_profile_read: an edited line is not there exactly once';
    END IF;
    v_def := replace(v_def, v_edit.was, v_edit.now_is);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '80354a11a669cc884282d948d9b0d830' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not become the expected body';
  END IF;
END
$profile$;

COMMIT;
