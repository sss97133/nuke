-- Disposable PG17: same public contract before/after, preserving privacy and caller budgets.
\set ON_ERROR_STOP on
\ir test_auction_source_delivery_lag.sql
\ir ../migrations/20261109024500_auction_queue_reader_cost.sql
\ir ../migrations/20261109024500_auction_queue_reader_cost.sql
INSERT INTO system_state VALUES ('ebay_auction_snapshot_replay_v1',jsonb_build_object('version',1,'entries',jsonb_build_array(pg_temp.entry())),now()-interval '1 minute');
DO $$ DECLARE r jsonb:=live_bid_tape(5); q jsonb:=pg_temp.queue(); BEGIN
 IF q->>'queued_receipts'<>'1' OR q->>'state'<>'recorded' OR (q->>'oldest_source_read_at')::timestamptz NOT BETWEEN now()-interval '121 minutes' AND now()-interval '119 minutes' THEN RAISE EXCEPTION 'Queue receipt measurement lost: %',q; END IF;
 IF q->>'measured_at'=q->>'state_updated_at' THEN RAISE EXCEPTION 'Measurement and state clocks conflated'; END IF;
 IF r::text LIKE '%SECRET%' OR r::text LIKE '%123456789012%' OR r::text LIKE '%snapshotId%' THEN RAISE EXCEPTION 'Raw queue/config leaked'; END IF;
 IF NOT EXISTS(SELECT FROM jsonb_array_elements(r->'source_status') s WHERE s->>'house'='purplewave' AND s->>'native_poll_minutes'='120') THEN RAISE EXCEPTION 'Native feed cadence missing'; END IF;
 IF NOT EXISTS(SELECT FROM jsonb_array_elements(r->'source_status') s WHERE s->>'house'='ebay-motors' AND s->>'collection_state'='scheduled') THEN RAISE EXCEPTION 'Native scheduled path missing'; END IF;
 IF current_setting('statement_timeout')<>'3s' OR current_setting('lock_timeout')<>'1s' THEN RAISE EXCEPTION 'Caller budgets changed'; END IF;
END $$;
DO $$ DECLARE bad jsonb; BEGIN
 FOR bad IN SELECT x FROM jsonb_array_elements(jsonb_build_array(
   jsonb_build_object('version',1,'entries','bad'),
   jsonb_build_object('version','1','entries',jsonb_build_array(pg_temp.entry())),
   jsonb_build_object('version',1,'entries',jsonb_build_array(pg_temp.entry()||'{"readAt":"garbage"}')),
   jsonb_build_object('version',1,'entries',jsonb_build_array(pg_temp.entry()||'{"readAt":"yesterday"}')),
   jsonb_build_object('version',1,'entries',jsonb_build_array(pg_temp.entry()||jsonb_build_object('readAt',now()+interval '1 hour'))),
   jsonb_build_object('version',1,'entries',jsonb_build_array(pg_temp.entry(),pg_temp.entry()))
 )) x LOOP
  UPDATE system_state SET value=bad;
  IF pg_temp.queue()->>'state'<>'invalid' OR pg_temp.queue() ? 'queued_receipts' THEN RAISE EXCEPTION 'Malformed queue became measured zero/count'; END IF;
 END LOOP;
 UPDATE system_state SET value=jsonb_build_object('version',1,'entries',(
   SELECT jsonb_agg(pg_temp.entry()||jsonb_build_object('key',(100000000000+g)::text,
     'url','https://ebay.com/itm/'||(100000000000+g)::text)) FROM generate_series(1,1000) g));
 IF pg_temp.queue()->>'queued_receipts'<>'1000' OR pg_temp.queue()->>'state'<>'recorded' THEN RAISE EXCEPTION 'Valid queue ceiling lost'; END IF;
 UPDATE system_state SET value=jsonb_set(value,'{entries}',(value->'entries')||jsonb_build_array(pg_temp.entry()));
 IF pg_temp.queue()->>'state'<>'invalid' OR pg_temp.queue() ? 'queued_receipts' THEN RAISE EXCEPTION 'Oversized queue became a partial count'; END IF;
 UPDATE system_state SET value=jsonb_build_object('version',1,'entries','[]'::jsonb),updated_at=now()+interval '1 minute';
 IF pg_temp.queue()->>'state'<>'invalid' THEN RAISE EXCEPTION 'Future queue clock admitted'; END IF;
 UPDATE system_state SET updated_at=now()-interval '1 minute';
 IF pg_temp.queue()->>'queued_receipts'<>'0' THEN RAISE EXCEPTION 'Measured empty queue lost'; END IF;
 DELETE FROM system_state;
 IF pg_temp.queue()->>'state'<>'unrecorded' OR pg_temp.queue() ? 'queued_receipts' THEN RAISE EXCEPTION 'Absent queue became zero'; END IF;
END $$;
SET ROLE anon;
DO $$ DECLARE r jsonb:=public.live_bid_tape(5); BEGIN
 IF NOT r->'sources' ? 'purplewave' THEN RAISE EXCEPTION 'Anonymous public contract lost'; END IF;
 BEGIN PERFORM value FROM public.system_state; RAISE EXCEPTION 'Raw queue became public'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

DO $$ DECLARE body text:=pg_get_functiondef('public.live_bid_tape(integer)'::regprocedure); BEGIN
 IF body LIKE '%GROUP BY s.updated_at,s.value%' OR body NOT LIKE '%CROSS JOIN LATERAL (%' THEN
  RAISE EXCEPTION 'Wide queue grouping regression';
 END IF;
 IF NOT EXISTS(SELECT FROM pg_proc WHERE oid='public.live_bid_tape(integer)'::regprocedure
   AND prosecdef AND 'statement_timeout=5s'=ANY(proconfig)) THEN RAISE EXCEPTION 'Reader security/budget changed'; END IF;
END $$;

-- This contract isolates the live receipt projection. The production parser
-- handles the three currency symbols plus the supported leading ISO codes.
CREATE FUNCTION public.external_auction_bid_currency(text,text) RETURNS text LANGUAGE sql
IMMUTABLE AS $$ SELECT CASE left($2,1) WHEN '£' THEN 'GBP' WHEN '€' THEN 'EUR' WHEN '$' THEN 'USD' END $$;
SELECT pg_temp.add_receipt(1,'public-live:1:comment:501:a','bid',
  '{"public_live_frame":{"data":{"comment":{"id":501,"content":"£26,250 bid","bidAmount":26250}}}}');
SELECT pg_temp.add_receipt(1,'public-live:1:comment:502:a','bid',
  '{"public_live_frame":{"data":{"comment":{"id":502,"content":"€169,000 bid","bidAmount":169000}}}}');
SELECT pg_temp.add_receipt(1,'public-live:1:comment:503:a','bid',
  '{"public_live_frame":{"data":{"comment":{"id":503,"content":"$17,000 bid","bidAmount":17000}}}}');
SELECT pg_temp.add_receipt(1,'public-live:1:comment:504:a','bid',
  '{"public_live_frame":{"data":{"comment":{"id":504,"content":"no unit","bidAmount":18000}}}}');
SELECT pg_temp.add_receipt(1,'collecting-cars-bid:5:44:4300','bid',
  '{"amount":4300,"currency":"EUR","bid_count":44,"clock":"board_read","public_live_frame":null}');
\ir ../migrations/20261228170326_live_bid_receipt_units.sql
\ir ../migrations/20261228170326_live_bid_receipt_units.sql
DO $$
DECLARE b jsonb:=public.live_bid_tape(10)->'bids';
BEGIN
 ASSERT b @> '[{"amount":26250,"currency":"GBP","event_kind":"bid"},{"amount":169000,"currency":"EUR"},{"amount":17000,"currency":"USD"}]'::jsonb;
 ASSERT b @> '[{"currency":"EUR","amount":4300}]'::jsonb,'independently reported unit survives';
 ASSERT NOT b @> '[{"amount":18000}]'::jsonb, 'unknown unit cannot act as a dollar bid';
 ASSERT NOT b::text LIKE '%26,250 bid%', 'original comment is not added to the receipt';
END $$;
\ir ../rollbacks/20261228170326_live_bid_receipt_units_down.sql
DO $$ BEGIN ASSERT (public.live_bid_tape(10)->'bids') @> '[{"amount":26250,"currency":"USD"}]'::jsonb; END $$;
