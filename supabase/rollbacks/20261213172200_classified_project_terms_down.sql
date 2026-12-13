-- Limit recommendations, never the source price or ordinary inventory.
-- Keep project warnings on the exact listing. Never export ad copy.
-- Test: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target regprocedure;
  src text;
  replacement text;
BEGIN
  target := 'public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'72fb6a57bc3ac16a6e9660945119a019' THEN
    replacement := replace(src,$was$AND ask>=100 AND ask NOT IN (123,1234,12345,123456)$was$,$now$AND ask>0 AND ask NOT IN (1,123,1234,12345,123456)$now$);
    IF md5(src)<>'3898db1c6e490921693d7602d8f30058' OR md5(replacement)<>'72fb6a57bc3ac16a6e9660945119a019' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
  target := 'public.classified_asks_live_compute(uuid[])'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'3b501312ba6921e6f1422dcc40b28b90' THEN
    replacement := replace(src,$was$coalesce(public.classified_marketplace_ask_terms(
            s.vehicle_id,s.source_url,s.current_price,s.witnessed_at),'{}'::jsonb)$was$,$now$jsonb_build_object('marketplace_ask_screened', public.classified_marketplace_ask_screen(
            s.vehicle_id,s.source_url,s.current_price,s.witnessed_at))$now$);
    IF md5(src)<>'b52575b835e3186fecac4eb8fb53fa1f' OR md5(replacement)<>'3b501312ba6921e6f1422dcc40b28b90' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
  target := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'5949f5b20a80ee7c5dd0c54ae9135800' THEN
    replacement := replace(src,$was$SELECT page.*, o.listing_mileage, o.odometer,
      coalesce(o.title_status, CASE WHEN page.source_platform='facebook_marketplace'
         AND page.card->'marketplace_ask_screened'='true'::jsonb
         AND page.card->>'marketplace_title'='missing' THEN 'missing' END) AS title_status,
      CASE WHEN o.run_warning THEN concat_ws(' · ',o.condition,'ad says “does not run”')
           ELSE coalesce(o.condition, CASE WHEN page.source_platform='facebook_marketplace'
             AND page.card->'marketplace_ask_screened'='true'::jsonb
             THEN page.card->>'marketplace_condition' END) END AS condition,$was$,$now$SELECT page.*, o.listing_mileage, o.odometer, o.title_status, o.condition,$now$);
    replacement := replace(replacement,$was$nullif(lower(btrim(vo.structured_data->>'condition')), '') AS condition,
             -- Read under the same caller policy and only for this displayed
             -- observation. A vehicle description can belong to another ad.
             CASE WHEN page.source_platform='craigslist' AND vo.kind='listing'
                  AND vo.is_superseded IS FALSE AND vo.source_url=page.card->>'url'
                  AND vo.id::text=page.card->>'observation_id'
                  AND vo.structured_data->>'listing_asking_price'=page.current_price::text
                  AND octet_length(vo.content_text)<=32768
               THEN vo.content_text ~* '(^|[.(;![:cntrl:]])[[:space:]]*does not run[[:space:]]*([.,!);[:cntrl:]]|$)'
             END AS run_warning$was$,$now$nullif(lower(btrim(vo.structured_data->>'condition')), '') AS condition$now$);
    IF md5(src)<>'56a077aefcc361f27da41ae13e3aca5d' OR md5(replacement)<>'5949f5b20a80ee7c5dd0c54ae9135800' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
END
$guard$;
-- The bounded derived labels become inert and disappear on the next fold.
DROP FUNCTION IF EXISTS public.classified_marketplace_ask_terms(uuid,text,numeric,timestamptz);
COMMIT;
