-- Explicit parts-only Marketplace ads stay in inventory. Keep them out of
-- price recommendations and ordinary whole-vehicle comparison panels.
-- Preserve the existing fold, event keys, seller conditions and reader grants.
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
  target := 'public.classified_marketplace_ask_terms(uuid,text,numeric,timestamptz)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'d42b27c24ed5ebed9b43fdfdc717776d' THEN
    replacement := replace(src,$was$      'marketplace_ask_screened',true,$was$,$now$      'marketplace_ask_screened',true,
      -- An affirmative opening statement. Do not infer this from damage,
      -- a parts truck sold whole, a question or a conditional offer.
      'marketplace_parts_only', CASE
        WHEN m.description ~* '^[[:space:]]*(for[[:blank:]]+)?parts[[:blank:]]+only[[:blank:]]*([.!]([[:space:]]|$)|[[:cntrl:]]|$)'
         AND m.description !~* '\m(not|never|no longer)[[:space:]]+(for[[:blank:]]+)?parts[[:blank:]]+only\M'
        THEN true END,$now$);
    IF md5(src)<>'9513b5daa79237cdba7fc5de3fda385b' OR md5(replacement)<>'d42b27c24ed5ebed9b43fdfdc717776d' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
  target := 'public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'352b3c2c38a0247b08df703e973b9f58' THEN
    replacement := replace(src,$was$      AND (card->>'source'<>'facebook_marketplace' OR card->'marketplace_ask_screened'='true'::jsonb)$was$,$now$      AND (card->>'source'<>'facebook_marketplace' OR (
        card->'marketplace_ask_screened'='true'::jsonb AND card->'marketplace_parts_only' IS DISTINCT FROM 'true'::jsonb))$now$);
    IF md5(src)<>'bc5f89144472edc27142caf03beaf30f' OR md5(replacement)<>'352b3c2c38a0247b08df703e973b9f58' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
  target := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'e135b64a026ddc8c98a31ef77cf67775' THEN
    replacement := replace(src,$was$        f.region_code, f.taste, f.position_share, f.exit7,$was$,$now$        f.region_code, f.taste,
        CASE WHEN v_sort='position' AND f.source_platform='facebook_marketplace'
               AND f.card->'marketplace_parts_only'='true'::jsonb
             THEN NULL ELSE f.position_share END AS position_share, f.exit7,$now$);
    replacement := replace(replacement,$was$      (CASE WHEN jsonb_typeof(c1 #> '{position,asked,miles}') = 'object'$was$,$now$      -- The ask remains in ordinary inventory with its own price, source,
      -- and terms. Every client gets the same absence of a vehicle comparison.
      (CASE WHEN m.source_platform='facebook_marketplace' AND m.card->'marketplace_ask_screened'='true'::jsonb
               AND m.card->'marketplace_parts_only'='true'::jsonb
               AND m.card->>'event_id'=m.event_id::text AND m.card->>'vehicle_id'=m.vehicle_id::text
               AND m.card->>'source'=m.source_platform AND m.card->'asking_price'=to_jsonb(m.current_price)
            THEN c1 || jsonb_build_object('position',NULL,'low_ask_until',NULL,
                    'condition',concat_ws(' · ',nullif(m.condition,''),'for parts only'))
            WHEN jsonb_typeof(c1 #> '{position,asked,miles}') = 'object'$now$);
    IF md5(src)<>'fc974f850a43031858ab5c57eef0eca8' OR md5(replacement)<>'e135b64a026ddc8c98a31ef77cf67775' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
END
$guard$;
COMMIT;
