-- The amount on a financing ad can be a down payment or a monthly amount.
-- Keep it in ordinary inventory. Withhold the automated low-ask comparison.
-- Test: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target regprocedure := 'public.classified_marketplace_ask_screen(uuid,text,numeric,timestamptz)'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='47c05f602f0b8754e7138fbf243c3bdc' THEN RETURN; END IF;
  replacement := replace(src,'de inicial|al mes','de inicial|al mes|por[[:space:]]+mes|pagos?[[:space:]]+(desde|mensual(es)?|semanal(es)?|quincenal(es)?)|down[[:space:]]+(desde|as[[:space:]]+low[[:space:]]+as)');
  IF md5(src)<>'82da3d23b6543677328adcc0dc081a07' OR md5(replacement)<>'47c05f602f0b8754e7138fbf243c3bdc' THEN
    RAISE EXCEPTION 'Unexpected definition of %',target;
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);

  -- Recheck only previously screened, recent Marketplace candidates. Keep the
  -- original source clocks and evidence. A concurrent change wins over this pass.
  WITH picked AS MATERIALIZED (
    SELECT f.vehicle_id,f.event_id,f.card,f.witnessed_at,f.current_price
    FROM public.classified_asks_live f
    WHERE f.source_platform='facebook_marketplace' AND f.live_until>now()
      AND f.asked_positioned AND f.sold_positioned AND f.position_share BETWEEN 0 AND 0.1
      AND f.seen_at>=now()-interval '72 hours' AND f.witnessed_at>=now()-interval '72 hours'
      AND f.card->'marketplace_ask_screened'='true'::jsonb
    ORDER BY f.seen_at DESC,f.vehicle_id LIMIT 256
  ), held AS MATERIALIZED (
    SELECT p.* FROM picked p WHERE NOT public.classified_marketplace_ask_screen(
      p.vehicle_id,p.card->>'url',p.current_price,p.witnessed_at)
  )
  UPDATE public.classified_asks_live f
     SET card=f.card||'{"marketplace_ask_screened":false}'::jsonb
    FROM held s WHERE f.vehicle_id=s.vehicle_id AND f.event_id=s.event_id
     AND f.card=s.card AND f.witnessed_at=s.witnessed_at AND f.current_price=s.current_price;
END
$guard$;
COMMIT;
