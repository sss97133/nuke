-- Existing marker bits are inert under the prior reader. Ordinary rechecks retire them.
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');


DO $guard$
DECLARE
  target regprocedure;
  src text;
  replacement text;
BEGIN
  target := 'public.classified_asks_live_compute(uuid[])'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'d5b9d0bf9ed733c21f216aae8b58716f' THEN
    replacement := replace(src,$was$'model_version', (SELECT version FROM model)) END)
      || CASE WHEN s.source_platform='facebook_marketplace' AND s.asked_below IS NOT NULL
              AND s.sold_below IS NOT NULL AND s.position_share BETWEEN 0 AND 0.1
              AND s.witnessed_at>=now()-interval '72 hours' THEN
          jsonb_build_object('marketplace_ask_screened', public.classified_marketplace_ask_screen(
            s.vehicle_id,s.source_url,s.current_price,s.witnessed_at))
         ELSE '{}'::jsonb END,$was$,$now$'model_version', (SELECT version FROM model)) END),$now$);
    IF md5(src)<>'3b501312ba6921e6f1422dcc40b28b90' OR md5(replacement)<>'d5b9d0bf9ed733c21f216aae8b58716f' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
  target := 'public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'a5dbc58259f0eb4056af7c65319248bb' THEN
    replacement := replace(src,$was$AND ask>0 AND ask NOT IN (1,123,1234,12345,123456)
      AND (card->>'source'<>'facebook_marketplace' OR card->'marketplace_ask_screened'='true'::jsonb)$was$,$now$AND ask>0 AND ask NOT IN (1,123,1234,12345,123456)$now$);
    IF md5(src)<>'775791b81f1fea04fe28434d3780b681' OR md5(replacement)<>'a5dbc58259f0eb4056af7c65319248bb' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
END
$guard$;
DROP FUNCTION IF EXISTS public.classified_marketplace_ask_screen(uuid,text,numeric,timestamptz);
COMMIT;
