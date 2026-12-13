-- Limit recommendations, never the source price or ordinary inventory.
-- Keep project warnings on the exact listing. Never export ad copy.
-- Test: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

-- Reuse the same checks for item, URL, vehicle, amount, clock and ad type.
-- Only checked candidates need the second lookup on the unique item key.
-- Emit a closed vocabulary, with no transfer of title or ownership claims.
CREATE OR REPLACE FUNCTION public.classified_marketplace_ask_terms(
  car uuid, link text, ask numeric, witness timestamptz)
RETURNS jsonb LANGUAGE sql STABLE STRICT SECURITY INVOKER SET search_path=pg_catalog AS $terms$
  SELECT CASE WHEN public.classified_marketplace_ask_screen(car,link,ask,witness) THEN
    (SELECT jsonb_strip_nulls(jsonb_build_object(
      'marketplace_ask_screened',true,
      'marketplace_title',CASE
        WHEN m.description ~* '(^|[.!?,;:[:cntrl:]])[[:space:]]*no[[:space:]]+title([[:space:]]+so\M|[[:space:]]*([.!?,;[:cntrl:]]|$))'
         AND m.description !~* '\m(clean title|title in hand|have (a |the )?title)\M'
        THEN 'missing' END,
      'marketplace_condition',CASE
        WHEN m.description ~* '(^|[[:cntrl:]])[[:space:]*]*for parts or repair\M' THEN 'for parts or repair'
        WHEN m.description ~* '(^[[:space:]]*([[:alnum:]-]*[0-9][[:alnum:]-]*[[:space:]]+){0,2}|selling (it )?as a )parts truck([.,!]|$)'
          AND m.description !~* '\m(not|no) (a )?parts truck\M' THEN 'parts truck'
        WHEN m.description ~* '^[[:space:]]*([[:alnum:]-]*[0-9][[:alnum:]-]*[[:space:]]+){0,2}parts car([.,!]|$)'
          AND m.description !~* '\m(not|no) (a )?parts car\M' THEN 'parts car'
        WHEN m.description ~* '\mno (engine|motor)( or |, *no )transmission([.,!]|$| no rust\M)' THEN 'no engine or transmission'
        WHEN m.description ~* '(^|[.(;![:cntrl:]])[[:space:]]*does not run[[:space:]]*([.,!);[:cntrl:]]|$)' THEN 'does not run'
      END))
     FROM public.marketplace_listings m
     WHERE m.facebook_id=split_part(link,'/',6) AND m.vehicle_id=car AND m.url=link
       AND m.current_price=ask AND m.status='active')
    ELSE '{"marketplace_ask_screened":false}'::jsonb END
$terms$;
REVOKE ALL ON FUNCTION public.classified_marketplace_ask_terms(uuid,text,numeric,timestamptz)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.classified_marketplace_ask_terms(uuid,text,numeric,timestamptz) TO service_role;

DO $guard$
DECLARE
  target regprocedure;
  src text;
  replacement text;
  seed boolean := false;
BEGIN
  target := 'public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'bc5f89144472edc27142caf03beaf30f' THEN
    replacement := replace(src,$was$AND ask>0 AND ask NOT IN (1,123,1234,12345,123456)$was$,$now$AND ask>=100 AND ask NOT IN (123,1234,12345,123456)$now$);
    replacement := replace(replacement,$was$  -- A displayed low ask goes dark as soon as any of its evidence expires.$was$,$now$  -- A Craigslist search hit has no linked detail. When there is one,
  -- consult just that visible observation by PK, after price qualification.
  -- "Parts truck" and "no engine" can describe a whole vehicle.
  IF card->>'source'='craigslist' AND card->>'observation_id' IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT FROM public.vehicle_observations vo
      WHERE vo.id=(card->>'observation_id')::uuid AND vo.vehicle_id=$3
        AND vo.kind='listing' AND vo.is_superseded IS FALSE
        AND vo.source_url=card->>'url'
        AND vo.structured_data->>'listing_asking_price'=ask::text
        AND octet_length(vo.content_text) BETWEEN 1 AND 32768
        AND vo.content_text !~* '\mnot (the )?(car|vehicle|truck)[[:space:]]*([.!)]|$)'
        AND vo.content_text !~* '^[[:space:]]*((this )?add? (is )?for[[:space:]]+)?(motor|engine|transmission|wheels) only\M'
        AND vo.content_text !~* '^[[:space:]]*(parting out|part[ -]?out)\M'
        AND vo.content_text !~* '[$][[:space:]]*[0-9.,]+[[:space:]]*(pr |per |/)(hr|hour)\M'
    ) THEN RETURN NULL; END IF;
  END IF;
  -- A displayed low ask goes dark as soon as any of its evidence expires.$now$);
    IF md5(src)<>'72fb6a57bc3ac16a6e9660945119a019' OR md5(replacement)<>'bc5f89144472edc27142caf03beaf30f' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
  target := 'public.classified_asks_live_compute(uuid[])'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'b52575b835e3186fecac4eb8fb53fa1f' THEN
    replacement := replace(src,$was$jsonb_build_object('marketplace_ask_screened', public.classified_marketplace_ask_screen(
            s.vehicle_id,s.source_url,s.current_price,s.witnessed_at))$was$,$now$coalesce(public.classified_marketplace_ask_terms(
            s.vehicle_id,s.source_url,s.current_price,s.witnessed_at),'{}'::jsonb)$now$);
    IF md5(src)<>'3b501312ba6921e6f1422dcc40b28b90' OR md5(replacement)<>'b52575b835e3186fecac4eb8fb53fa1f' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
    seed := true;
  END IF;
  target := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)<>'ba1ba23cd42a174c9b95fa43630d7f46' THEN
    replacement := replace(src,$was$SELECT page.*, o.listing_mileage, o.odometer, o.title_status, o.condition,$was$,$now$SELECT page.*, o.listing_mileage, o.odometer,
      coalesce(o.title_status, CASE WHEN page.source_platform='facebook_marketplace'
         AND page.card->'marketplace_ask_screened'='true'::jsonb
         AND page.card->>'marketplace_title'='missing' THEN 'missing' END) AS title_status,
      CASE WHEN o.warning IS NOT NULL THEN concat_ws(' · ',o.condition,o.warning)
           ELSE coalesce(o.condition, CASE WHEN page.source_platform='facebook_marketplace'
             AND page.card->'marketplace_ask_screened'='true'::jsonb
             THEN page.card->>'marketplace_condition' END) END AS condition,$now$);
    replacement := replace(replacement,$was$nullif(lower(btrim(vo.structured_data->>'condition')), '') AS condition$was$,$now$nullif(lower(btrim(vo.structured_data->>'condition')), '') AS condition,
             -- Read under the same caller policy and only for this displayed
             -- observation. A vehicle description can belong to another ad.
             CASE WHEN page.source_platform='craigslist' AND vo.kind='listing'
                  AND vo.is_superseded IS FALSE AND vo.source_url=page.card->>'url'
                  AND vo.id::text=page.card->>'observation_id'
                  AND vo.structured_data->>'listing_asking_price'=page.current_price::text
                  AND octet_length(vo.content_text)<=32768
               THEN CASE WHEN vo.content_text ~* '(^|[.(;![:cntrl:]])[[:space:]]*does not run[[:space:]]*([.,!);[:cntrl:]]|$)'
                         THEN 'ad says “does not run”'
                       WHEN vo.content_text ~* '\mframe is shot[[:space:]]*([.,!);[:cntrl:]]|$)'
                         THEN 'ad says “frame is shot”' END
             END AS warning$now$);
    IF md5(src)<>'5949f5b20a80ee7c5dd0c54ae9135800' OR md5(replacement)<>'ba1ba23cd42a174c9b95fa43630d7f46' THEN
      RAISE EXCEPTION 'Unexpected definition of %',target;
    END IF;
    EXECUTE replace(pg_get_functiondef(target),src,replacement);
  END IF;
  -- Explicitly revisit only recent, previously admitted Marketplace ads.
  -- No requalification, recency bump or overwrite of a concurrent fold.
  IF seed THEN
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
    UPDATE public.classified_asks_live f SET card=f.card||s.marks
      FROM marked s WHERE f.vehicle_id=s.vehicle_id AND f.event_id=s.event_id
       AND f.card=s.card AND f.witnessed_at=s.witnessed_at AND f.current_price=s.current_price
       AND s.marks ?| ARRAY['marketplace_title','marketplace_condition'];
  END IF;
END
$guard$;
COMMIT;
