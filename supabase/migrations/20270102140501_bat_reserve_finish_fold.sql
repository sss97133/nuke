-- Read the native reserve-miss amount when the later reported sale occupied the legacy high/winning bid.
-- Models 32/33 predict the finish, not the later agreement. Model 31 and sold-only evidence are not changed here.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.finish_track_record_compute()'::regprocedure;
  definition text := pg_get_functiondef(target);
  body_prev text;
  body_next text;
  acl_prev aclitem[];
  config_prev text[];
  a0 constant text := $a0$    SELECT ae.id, ae.winning_bid, ae.high_bid
    FROM distinct_lots dl
    JOIN public.auction_events ae ON ae.id = dl.lot
    WHERE ae.winning_bid > 0 OR ae.high_bid > 0$a0$;
  b0 constant text := $b0$    SELECT ae.id, ae.winning_bid, ae.high_bid,
           CASE WHEN ae.source = 'bat' AND ae.outcome = 'sold' AND ae.winning_bid > 0
                  AND ae.duplicate_of IS NULL AND ae.price_basis_conflict IS NOT TRUE
                  AND ae.raw_data->>'extractor' = 'extract-bat-core'
                  AND ae.raw_data->>'listing_url' = ae.source_url
                  AND r.result->>'reported' = 'reserve_not_met'
                  AND jsonb_typeof(r.result->'amount') = 'number'
                  AND r.result->>'amount' ~ '^[1-9][0-9]{0,11}$'
                  AND CASE WHEN pg_input_is_valid(r.result->>'at', 'timestamptz')
                           AND pg_input_is_valid(r.result->>'sale_recorded_at', 'timestamptz')
                       THEN (r.result->>'at')::timestamptz = ae.auction_end_date
                        AND (r.result->>'sale_recorded_at')::timestamptz > ae.auction_end_date
                        AND (r.result->>'sale_recorded_at')::timestamptz <= now() END
                THEN (r.result->>'amount')::numeric END AS reserve_close
    FROM distinct_lots dl
    JOIN public.auction_events ae ON ae.id = dl.lot
    CROSS JOIN LATERAL (SELECT ae.raw_data->'reserve_result' AS result) r
    WHERE ae.winning_bid > 0 OR ae.high_bid > 0$b0$;
  a1 constant text := $a1$      o.model, o.lot, o.predicted_at, o.close_at, o.lot_outcome, o.lo, o.est, o.hi,
      CASE WHEN o.lot_outcome = 'sold' AND ae.winning_bid > 0 THEN ae.winning_bid$a1$;
  b1 constant text := $b1$      o.model, o.lot, o.predicted_at, o.close_at,
      CASE WHEN ae.reserve_close IS NOT NULL THEN 'reserve_not_met' ELSE o.lot_outcome END AS lot_outcome,
      o.lo, o.est, o.hi,
      CASE WHEN ae.reserve_close IS NOT NULL THEN ae.reserve_close
           WHEN o.lot_outcome = 'sold' AND ae.winning_bid > 0 THEN ae.winning_bid$b1$;
  a2 constant text := $a2$WHERE (o.lot_outcome = 'sold' AND ae.winning_bid > 0)$a2$;
  b2 constant text := $b2$WHERE ae.reserve_close IS NOT NULL OR (o.lot_outcome = 'sold' AND ae.winning_bid > 0)$b2$;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT body_prev,acl_prev,config_prev
    FROM pg_proc WHERE oid=target AND prosecdef IS TRUE AND provolatile='s' AND prorettype='jsonb'::regtype;
  IF strpos(body_prev,'p_one_by_outcome AS MATERIALIZED')=0 THEN RAISE EXCEPTION 'Missing expected reader branch'; END IF;
  body_next:=body_prev;
  IF strpos(body_next, a0)=0 THEN
    IF strpos(body_next,b0)=0 THEN RAISE EXCEPTION 'Missing 0 anchor for finish_track_record_compute()'; END IF;
  ELSE
    IF length(body_next)-length(replace(body_next,a0,''))<>length(a0) THEN RAISE EXCEPTION 'Ambiguous 0 anchor for finish_track_record_compute()'; END IF;
    body_next:=replace(body_next,a0,b0);
  END IF;
  IF strpos(body_next, a1)=0 THEN
    IF strpos(body_next,b1)=0 THEN RAISE EXCEPTION 'Missing 1 anchor for finish_track_record_compute()'; END IF;
  ELSE
    IF length(body_next)-length(replace(body_next,a1,''))<>length(a1) THEN RAISE EXCEPTION 'Ambiguous 1 anchor for finish_track_record_compute()'; END IF;
    body_next:=replace(body_next,a1,b1);
  END IF;
  IF strpos(body_next, a2)=0 THEN
    IF strpos(body_next,b2)=0 THEN RAISE EXCEPTION 'Missing 2 anchor for finish_track_record_compute()'; END IF;
  ELSE
    IF length(body_next)-length(replace(body_next,a2,''))<>length(a2) THEN RAISE EXCEPTION 'Ambiguous 2 anchor for finish_track_record_compute()'; END IF;
    body_next:=replace(body_next,a2,b2);
  END IF;
  IF body_next=body_prev THEN RETURN; END IF;
  IF length(definition)-length(replace(definition,body_prev,''))<>length(body_prev) THEN RAISE EXCEPTION 'Unexpected function definition'; END IF;
  EXECUTE replace(definition,body_prev,body_next);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND prosecdef IS TRUE AND provolatile='s'
      AND proacl IS NOT DISTINCT FROM acl_prev AND proconfig IS NOT DISTINCT FROM config_prev AND prosrc=body_next) THEN
    RAISE EXCEPTION 'Unexpected reader contract change';
  END IF;
END $patch$;
-- Restore the already supported reserve_result field for one corroborated historic lot.
-- The existing public profile reader requires the exact native close, accepted report and html_match witnesses.
-- No price, sale date, prediction, source receipt or canonical auction outcome is overwritten.
DO $receipt$
DECLARE
  a public.auction_events%ROWTYPE;
  h jsonb;
  marker jsonb;
BEGIN
  SELECT * INTO a FROM public.auction_events WHERE id='c6d79cd2-b2d3-41e7-a840-d8e2b4c67b0d' FOR UPDATE;
  IF NOT FOUND THEN RETURN; END IF;
  IF a.raw_data ? 'reserve_result' THEN RETURN; END IF;
  IF NOT coalesce(a.vehicle_id='0d054715-e07a-46ff-89c9-9a4f8620f3b2' AND a.source='bat'
    AND a.source_url='https://bringatrailer.com/listing/1977-porsche-911s-targa-83'
    AND a.outcome='sold' AND a.winning_bid=55000 AND a.high_bid=55000
    AND a.auction_end_date=timestamptz '2026-12-03 18:39:55+00'
    AND a.duplicate_of IS NULL AND a.price_basis_conflict IS NOT TRUE
    AND a.raw_data->>'extractor'='extract-bat-core' AND a.raw_data->>'listing_url'=a.source_url,false) THEN
    RAISE NOTICE 'Reviewed lot changed; leaving reserve receipt untouched'; RETURN;
  END IF;
  h:=public.vehicle_profile_read(a.vehicle_id)#>'{sections,0,header_form}';
  IF NOT coalesce(h#>>'{evidence,binding}'='bat_after_reserve_v1'
    AND h#>>'{evidence,auction_event_id}'=a.id::text
    AND h#>>'{evidence,source_url}'=a.source_url
    AND h#>>'{evidence,vehicle_id}'=a.vehicle_id::text
    AND h#>>'{evidence,observation_id}'='8d6abd66-dd15-4aed-b6d9-53b7b4c1d575'
    AND h#>>'{evidence,page_observation_id}'='ae8e344c-fb8e-4472-b59f-fb19d7b86393'
    AND h#>>'{reserve_result,observation_id}'='5f1f15d9-a41c-4878-b6a0-b783269bb020'
    AND h#>>'{reserve_result,amount}'='45000' AND h#>>'{reserve_result,currency}'='USD'
    AND h#>>'{reserve_result,reported}'='reserve_not_met'
    AND h#>>'{items,0,value,amount}'='55000' AND h#>>'{items,0,value,result_kind}'='reported_sale',false) THEN
    RAISE NOTICE 'Three reviewed native receipts not admitted; leaving reserve receipt untouched'; RETURN;
  END IF;
  IF (h#>>'{reserve_result,at}')::timestamptz IS DISTINCT FROM a.auction_end_date
    OR (h#>>'{items,0,value,at}')::timestamptz IS DISTINCT FROM timestamptz '2026-12-03 19:49:18+00' THEN
    RAISE NOTICE 'Reviewed native clocks changed; leaving reserve receipt untouched'; RETURN;
  END IF;
  marker:=jsonb_build_object('reported','reserve_not_met','amount',45000,'at',h#>>'{reserve_result,at}',
    'sale_recorded_at',h#>>'{items,0,value,at}',
    'receipt',jsonb_build_object('basis','bat_after_reserve_v1','close_observation_id',h#>>'{reserve_result,observation_id}',
      'acceptance_observation_id',h#>>'{evidence,observation_id}','page_observation_id',h#>>'{evidence,page_observation_id}'));
  UPDATE public.auction_events SET raw_data=jsonb_set(raw_data,'{reserve_result}',marker)
    WHERE id=a.id AND NOT (raw_data ? 'reserve_result');
  IF NOT FOUND THEN RAISE EXCEPTION 'Reviewed reserve receipt changed concurrently'; END IF;
END $receipt$;
COMMIT;
