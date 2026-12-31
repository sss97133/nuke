-- Carry explicit seller warnings across omitted punctuation. No title or ownership inference.
-- Test: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target regprocedure := 'public.classified_marketplace_ask_terms(uuid,text,numeric,timestamptz)'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='9513b5daa79237cdba7fc5de3fda385b' THEN RETURN; END IF;
  replacement := replace(src,$was$        WHEN m.description ~* '(^|[.!?,;:[:cntrl:]])[[:space:]]*no[[:space:]]+title([[:space:]]+so\M|[[:space:]]*([.!?,;[:cntrl:]]|$))'$was$,$now$        WHEN (m.description ~* '(^|[.!?,;:[:cntrl:]])[[:space:]]*no[[:space:]]+title([[:space:]]+so\M|[[:space:]]*([.!?,;[:cntrl:]]|$))'
          OR regexp_replace(m.description,'[[:space:]]+',' ','g') ~*
            '\mno title ((will provide )?(a )?bill of sale\M|no title *([.!?,;]|$)|but (i )?have (the )?(guys|previous owners|sellers) (info|number)\M)')$now$);
  IF md5(src)<>'84a9bacdceadd65ebf43a603df7b26c8' OR md5(replacement)<>'9513b5daa79237cdba7fc5de3fda385b' THEN
    RAISE EXCEPTION 'Unexpected Marketplace disclosure reader';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
  -- Same bounded admission and freshness checks as the original fold.
  WITH picked AS MATERIALIZED (
    SELECT f.vehicle_id,f.event_id,f.card,f.witnessed_at,f.current_price
    FROM public.classified_asks_live f
    WHERE f.source_platform='facebook_marketplace' AND f.live_until>now()
      AND f.asked_positioned AND f.sold_positioned AND f.position_share BETWEEN 0 AND 0.1
      AND f.seen_at>=now()-interval '72 hours' AND f.witnessed_at>=now()-interval '72 hours'
      AND f.card->'marketplace_ask_screened'='true'::jsonb
      AND f.card->>'source'=f.source_platform AND f.card->>'event_id'=f.event_id::text
      AND f.card->>'vehicle_id'=f.vehicle_id::text AND f.card->'asking_price'=to_jsonb(f.current_price)
    ORDER BY f.seen_at DESC,f.vehicle_id LIMIT 256
  ), marked AS MATERIALIZED (
    SELECT p.*,public.classified_marketplace_ask_terms(
      p.vehicle_id,p.card->>'url',p.current_price,p.witnessed_at) AS marks FROM picked p
  )
  UPDATE public.classified_asks_live f SET card=f.card||jsonb_build_object('marketplace_title','missing')
    FROM marked s WHERE f.vehicle_id=s.vehicle_id AND f.event_id=s.event_id
     AND f.card=s.card AND f.witnessed_at=s.witnessed_at AND f.current_price=s.current_price
     AND s.marks->>'marketplace_title'='missing' AND NOT (s.card ? 'marketplace_title');
END
$guard$;
COMMIT;
