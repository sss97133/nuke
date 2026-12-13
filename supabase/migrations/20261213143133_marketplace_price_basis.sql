-- A Marketplace model label can describe the car a part fits. The asking
-- amount can also be a deposit. Only the passive comparison needs this
-- extra check. Keep all ads, events, photos, price history and board counts.
-- Test: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

-- Read from the fold under the existing caller. Never return seller text.
-- A stale, changed, unkeyed or summary-only price cannot qualify on its own.
CREATE OR REPLACE FUNCTION public.classified_marketplace_ask_screen(
  car uuid, link text, ask numeric, witness timestamptz)
RETURNS boolean LANGUAGE sql STABLE STRICT SECURITY INVOKER SET search_path=pg_catalog AS $screen$
  SELECT EXISTS (
    SELECT FROM public.marketplace_listings m
    WHERE m.facebook_id=split_part(link,'/',6)
      AND link ~ '^https://www[.]facebook[.]com/marketplace/item/[0-9]+/?$'
      AND m.vehicle_id=car AND m.url=link AND m.status='active'
      AND m.current_price=ask AND ask>0
      AND m.last_seen_at BETWEEN witness-interval '5 minutes' AND witness+interval '5 minutes'
      AND m.last_seen_at<=now() AND m.description ~ '[[:alpha:]]'
      AND octet_length(m.description)<=32768
      -- Exclude payment terms and part offers, even if an ordinary vehicle
      -- title was supplied. "Parts truck" and "no engine" can be whole projects.
      AND m.description !~* '\m(down[[:space:]-]*payments?|monthly payments?|per month|financing only|enganche|pago inicial|de inicial|al mes)\M'
      AND m.description !~* '[$0-9][0-9., ]{0,14}([[:space:]]*down\M|/[[:space:]]*(mo|month)\M)'
      AND NOT (m.description ~* '^[[:space:]]*([[:alnum:].-]+[[:space:]]+){0,4}(wheels?|rims?) (and|&|with) (tires?|tyres?)\M'
               AND m.description ~* '\m(lug pattern|bolt pattern|tread|center caps|wheel size)\M')
      AND m.description !~* '^[[:space:]]*([[:alnum:].-]+[[:space:]]+){0,2}(cat[ -]?back|exhaust (kit|system))\M'
      AND m.description !~* '^[[:space:]]*(parting (out|this)|part[ -]?out)\M'
      AND m.description !~* '^[[:space:]]*[0-9]{2}x[0-9]{1,2}[[:space:]]+on[[:space:]]+[0-9]{2}s\M'
  )
$screen$;
REVOKE ALL ON FUNCTION public.classified_marketplace_ask_screen(uuid,text,numeric,timestamptz)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.classified_marketplace_ask_screen(uuid,text,numeric,timestamptz) TO service_role;

DO $guard$
DECLARE
  target regprocedure;
  src text;
  replacement text;
  seed boolean := false;
BEGIN
  target := 'public.classified_asks_live_compute(uuid[])'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'3b501312ba6921e6f1422dcc40b28b90' THEN
    replacement := replace(src,$was$'model_version', (SELECT version FROM model)) END),$was$,$now$'model_version', (SELECT version FROM model)) END)
      || CASE WHEN s.source_platform='facebook_marketplace' AND s.asked_below IS NOT NULL
              AND s.sold_below IS NOT NULL AND s.position_share BETWEEN 0 AND 0.1
              AND s.witnessed_at>=now()-interval '72 hours' THEN
          jsonb_build_object('marketplace_ask_screened', public.classified_marketplace_ask_screen(
            s.vehicle_id,s.source_url,s.current_price,s.witnessed_at))
         ELSE '{}'::jsonb END,$now$);
    IF md5(src)<>'d5b9d0bf9ed733c21f216aae8b58716f' OR md5(replacement)<>'3b501312ba6921e6f1422dcc40b28b90' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
    seed := true;
  END IF;
  target := 'public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'775791b81f1fea04fe28434d3780b681' THEN
    replacement := replace(src,$was$AND ask>0 AND ask NOT IN (1,123,1234,12345,123456)$was$,$now$AND ask>0 AND ask NOT IN (1,123,1234,12345,123456)
      AND (card->>'source'<>'facebook_marketplace' OR card->'marketplace_ask_screened'='true'::jsonb)$now$);
    IF md5(src)<>'a5dbc58259f0eb4056af7c65319248bb' OR md5(replacement)<>'775791b81f1fea04fe28434d3780b681' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
  -- Seed only already-folded, recent candidates. Use the very same check
  -- as the fold. A changed row waits for the next normal recheck. Neither
  -- the source clock nor folded_at moves as a result of this migration.
  IF seed THEN
    WITH picked AS MATERIALIZED (
      SELECT f.vehicle_id,f.event_id,f.card,f.witnessed_at,f.current_price
      FROM public.classified_asks_live f
      WHERE f.source_platform='facebook_marketplace' AND f.live_until>now()
        AND f.asked_positioned AND f.sold_positioned AND f.position_share BETWEEN 0 AND 0.1
        AND f.seen_at>=now()-interval '72 hours' AND f.witnessed_at>=now()-interval '72 hours'
        AND f.card->>'source'=f.source_platform AND f.card->>'event_id'=f.event_id::text
        AND f.card->>'vehicle_id'=f.vehicle_id::text AND f.card->'asking_price'=to_jsonb(f.current_price)
        AND NOT (f.card ? 'marketplace_ask_screened')
      ORDER BY f.seen_at DESC,f.vehicle_id LIMIT 256
    ), screened AS MATERIALIZED (
      SELECT p.* FROM picked p WHERE public.classified_marketplace_ask_screen(
        p.vehicle_id,p.card->>'url',p.current_price,p.witnessed_at)
    )
    UPDATE public.classified_asks_live f
       SET card=f.card||'{"marketplace_ask_screened":true}'::jsonb
      FROM screened s WHERE f.vehicle_id=s.vehicle_id AND f.event_id=s.event_id
       AND f.card=s.card AND f.witnessed_at=s.witnessed_at AND f.current_price=s.current_price;
  END IF;
END
$guard$;
COMMIT;
