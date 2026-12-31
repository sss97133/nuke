-- Undo of 20261225074100_profile_read_opening_plans_fast.sql: two bare ORs and three timeline reads again.
-- Runs only on the body that file set; the earlier body is left alone. Run it before the undo of 20261225011700.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
DECLARE
  v_fn constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  v_md5 text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn);
  v_def text := pg_get_functiondef(v_fn);
  v_edit record;
BEGIN
  IF v_md5 = '79805aee7d6266ddd0d691e68ab92873' THEN RETURN; END IF;
  IF v_md5 <> '80354a11a669cc884282d948d9b0d830' THEN
    RAISE EXCEPTION 'vehicle_profile_read is not the body this file edits (md5 %)', v_md5;
  END IF;
  FOR v_edit IN SELECT * FROM (VALUES
    ($t$  SELECT (SELECT count(*) FROM timeline_rows) AS total,
         (SELECT max(created_at) FROM timeline_rows) AS as_of,
$t$,
     $t$  SELECT (SELECT count(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id) AS total,
         (SELECT max(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id) AS as_of,
$t$),
    ($t$          FROM timeline_rows
          WHERE event_date IS NOT NULL
$t$,
     $t$          FROM public.timeline_events
          WHERE vehicle_id = p_vehicle_id AND event_date IS NOT NULL
$t$),
    ($t$-- timeline_read_once_v1: the viewer's rows, read once; each scan of this table plans fourteen row policies.
timeline_rows AS MATERIALIZED (
  SELECT event_date, event_type, created_at FROM public.timeline_events WHERE vehicle_id = p_vehicle_id
),
timeline_days AS (
$t$,
     $t$timeline_days AS (
$t$),
    ($t$OR p.source_url IS DISTINCT FROM old.source_url OR p.price_amount<>sale.high_bid))) THEN true ELSE false END
),$t$,
     $t$OR p.source_url IS DISTINCT FROM old.source_url OR p.price_amount<>sale.high_bid)))
),$t$),
    ($t$          AND old.source_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$')) THEN true ELSE false END
    AND coalesce(old.currency_code,'USD')='USD' AND coalesce(sale.currency_code,'USD')='USD'
    AND CASE WHEN ((old.event_status='sold'$t$,
     $t$          AND old.source_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$'))
    AND coalesce(old.currency_code,'USD')='USD' AND coalesce(sale.currency_code,'USD')='USD'
    AND ((old.event_status='sold'$t$),
    ($t$    -- cab_sale_or_opaque_v1. Two ORs over old's many partial indexes took half of this statement's planning; CASE keeps the rows.
    -- Both arms need a listing id; saying so keeps old on the vehicle's own index (partial on that id), not on the URL index.
    AND old.source_listing_id IS NOT NULL
    AND CASE WHEN ((old.source_platform='cars_and_bids' AND old.source_listing_id=sale.source_listing_id
$t$,
     $t$    AND ((old.source_platform='cars_and_bids' AND old.source_listing_id=sale.source_listing_id
$t$)) e(was, now_is)
  LOOP
    IF array_length(string_to_array(v_def, v_edit.was), 1) <> 2 THEN
      RAISE EXCEPTION 'vehicle_profile_read: an edited line is not there exactly once';
    END IF;
    v_def := replace(v_def, v_edit.was, v_edit.now_is);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '79805aee7d6266ddd0d691e68ab92873' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not go back to the earlier body';
  END IF;
END
$undo$;

COMMIT;
