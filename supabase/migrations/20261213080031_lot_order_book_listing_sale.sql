-- Bounded BaT listing result on the existing public lot reader. Forward.
-- Keep its existing gates, default bid requests, configuration, owner and ACL.
BEGIN;
SET LOCAL lock_timeout='1s';
SET LOCAL statement_timeout='5s';
DO $patch$
DECLARE
 target constant regprocedure:='public.lot_order_book_read(uuid,jsonb)'::regprocedure;
 ddl text; prior text; acl aclitem[]; owner_id oid;
BEGIN
 SELECT pg_get_functiondef(oid),md5(prosrc),proacl,proowner INTO STRICT ddl,prior,acl,owner_id
 FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
   AND proconfig @> ARRAY['search_path=public, pg_temp','TimeZone=UTC'];
 IF prior='09bd5f4d8071327b1ead51293fcbfaf3' THEN RETURN; END IF;
 IF prior<>'46be016b759b6e044820c6e3488788b3' THEN RAISE EXCEPTION 'Unexpected lot reader body %',prior; END IF;
 ddl:=replace(ddl,$a$jsonb_object_keys(p_request) k WHERE k NOT IN$a$,$b$jsonb_object_keys(p_request) k WHERE p_request<>'{"read":"listing_sale"}'::jsonb AND k NOT IN$b$);
 ddl:=replace(ddl,$at$ IF v_mode='recorded_input_reconstruction' THEN$at$,$add$ -- listing_sale_v1: independent current evidence, never a pinned or reconstructed bid input.
 IF p_request='{"read":"listing_sale"}'::jsonb THEN
  DECLARE
   a record; e record; b record; quote text[]; notice text[]; snapshot_day date;
   digits text; amount integer; observed timestamptz; basis text; evidence_id uuid;
   withheld constant jsonb:='{"state":"unavailable","reason":"listing_sale_unconfirmed"}';
  BEGIN
   SELECT l.outcome,l.high_bid INTO a FROM public.auction_events_canonical l
   WHERE l.id=v_lot.id AND l.source='bat' AND l.canonical_listing_url=v_url
     AND l.outcome IN ('bid_to','reserve_not_met') AND l.auction_end_date<v_now
     AND l.high_bid>0 AND l.high_bid<'Infinity'::numeric
     AND l.winning_bid IS NULL AND l.hammer_price IS NULL AND l.price_basis_conflict IS NULL
     AND (l.currency_code IS NULL OR l.currency_code='USD');
   IF NOT FOUND THEN RETURN withheld; END IF;
   -- Refuse even a nonstandard URL alias and preserve the existing 50-lot ceiling.
   IF (SELECT count(*) FROM (SELECT 1 FROM public.auction_events_canonical l
       WHERE l.vehicle_id=v_lot.vehicle_id AND l.source IN ('bat','bringatrailer') LIMIT 50) t)>=50
      OR EXISTS(SELECT FROM public.auction_events_canonical l WHERE l.vehicle_id=v_lot.vehicle_id
       AND l.source IN ('bat','bringatrailer') AND l.canonical_listing_url=v_url AND l.id<>v_lot.id)
   THEN RETURN withheld; END IF;

   -- Check cardinality before admission. Do not select a favorable version.
   SELECT x.*,count(*) OVER () AS n INTO e FROM (
    SELECT id,ended_at,event_type,event_status,currency_code,final_price,sale_outcome,
      sale_outcome_source_url,sale_outcome_evidence,sale_outcome_observed_at,
      sale_truth_role,identity_check,source_suspect,price_basis_conflict
    FROM public.vehicle_events WHERE vehicle_id=v_lot.vehicle_id AND source_platform='bat'
      AND source_url IN (v_url,v_url||'/') LIMIT 2
   ) x;
   IF NOT FOUND OR e.n<>1 OR e.ended_at IS DISTINCT FROM v_lot.auction_end_date
    OR e.event_type IS DISTINCT FROM 'auction' OR coalesce(e.event_status,'') NOT IN ('ended','sold')
    OR e.sale_truth_role='duplicate' OR e.identity_check='mismatch' OR cardinality(e.source_suspect)>0
    OR e.price_basis_conflict IS TRUE OR (e.currency_code IS NOT NULL AND e.currency_code<>'USD')
    OR octet_length(e.sale_outcome_evidence)>160 THEN RETURN withheld; END IF;
   SELECT x.*,count(*) OVER () AS n INTO b FROM (
    SELECT id,vehicle_id,bat_listing_url,listing_status,scraped_at,raw_data
    FROM public.bat_listings WHERE bat_listing_url IN (v_url,v_url||'/') LIMIT 2
   ) x;
   IF b.n>1 OR b.vehicle_id<>v_lot.vehicle_id OR pg_column_size(b.raw_data)>65536 THEN RETURN withheld; END IF;

   -- Match whole publisher notices. Neither price scalar nor high bid supplies an amount.
   quote:=regexp_match(e.sale_outcome_evidence,
    '^Listing page fetched: Sold for USD [$]([1-9][0-9]{0,2}(?:,[0-9]{3}){0,2}) [(]snapshot ([0-9]{4}-[0-9]{2}-[0-9]{2})[)]$');
   IF octet_length(b.raw_data->>'sold_text')<=160 THEN
    notice:=regexp_match(b.raw_data->>'sold_text',
     '^Sold for USD [$]([1-9][0-9]{0,2}(?:,[0-9]{3}){0,2}) <span> on [0-9]{1,2}/[0-9]{1,2}/[0-9]{4} </span>$');
   END IF;
   digits:=coalesce(quote[1],notice[1]);
   IF digits IS NULL THEN RETURN withheld; END IF;
   amount:=replace(digits,',','')::integer;
   IF quote IS NOT NULL THEN
    IF NOT pg_input_is_valid(quote[2],'date') THEN RETURN withheld; END IF;
    snapshot_day:=quote[2]::date;
    IF (snapshot_day::timestamptz>e.ended_at AND e.sale_outcome='sold'
      AND e.sale_outcome_source_url IN (v_url,v_url||'/') AND e.currency_code='USD'
      AND e.final_price=amount AND e.sale_outcome_observed_at>=snapshot_day::timestamptz
      AND e.sale_outcome_observed_at<=v_now) IS NOT TRUE THEN RETURN withheld; END IF;
    basis:='listing_snapshot'; observed:=e.sale_outcome_observed_at; evidence_id:=e.id;
   ELSIF e.sale_outcome IS NOT NULL OR e.sale_outcome_evidence IS NOT NULL OR e.final_price IS NOT NULL
      OR e.event_status<>'ended' THEN RETURN withheld;
   END IF;
   IF notice IS NOT NULL THEN
    IF (notice[1]=digits AND b.listing_status='sold' AND b.raw_data->>'currency'='USD'
      AND b.raw_data->>'active'='false' AND b.raw_data->>'sync'~'^bat-closed-lots-sync:[0-9]+[.][0-9]+[.][0-9]+$'
      AND b.raw_data->>'url'=b.bat_listing_url
      AND b.raw_data->>'timestamp_end'=trim_scale(extract(epoch FROM e.ended_at))::text
      AND b.raw_data->>'current_bid'=trim_scale(a.high_bid)::text
      AND b.scraped_at>e.ended_at AND b.scraped_at<=v_now) IS NOT TRUE THEN RETURN withheld; END IF;
    basis:='catalog'; observed:=b.scraped_at; evidence_id:=b.id;
   ELSIF b.id IS NOT NULL AND (b.raw_data->>'sold_text' IS NOT NULL OR b.listing_status IS DISTINCT FROM 'ended'
     OR (isfinite(b.scraped_at) AND b.scraped_at<snapshot_day::timestamptz) IS NOT TRUE)
   THEN RETURN withheld;
   END IF;

   -- Observation and close are known. Neither dates the agreement.
   RETURN jsonb_build_object('state','reported_sale','method_id','bat_listing_sale_v1',
     'vehicle_id',v_lot.vehicle_id,'auction_event_id',v_lot.id,'vehicle_event_id',e.id,
     'source_url',v_url||'/','auction_outcome',a.outcome,'high_bid',a.high_bid,
     'closed_at',e.ended_at,'amount',amount,'currency','USD','sold_at',NULL,
     'basis',basis,'evidence_id',evidence_id,'observed_at',observed,'snapshot_day',snapshot_day,'read_at',v_now);
  END;
 END IF;
 IF v_mode='recorded_input_reconstruction' THEN$add$);
 EXECUTE ddl;
 IF NOT EXISTS(SELECT FROM pg_proc WHERE oid=target AND md5(prosrc)='09bd5f4d8071327b1ead51293fcbfaf3'
   AND NOT prosecdef AND proacl IS NOT DISTINCT FROM acl AND proowner=owner_id)
 THEN RAISE EXCEPTION 'Lot reader definition or access drift'; END IF;
END $patch$;
COMMIT;
