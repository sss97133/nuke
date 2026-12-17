-- Only shorten a clipped Craigslist name where the exact listing
-- explains the number. Preserve every vehicle, price and source claim.
-- Revert via supabase/rollbacks/20261216054800_classified_display_names_down.sql
-- Test via python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target constant regprocedure :=
    'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres'
    AND proconfig=ARRAY['search_path=public, pg_temp','plan_cache_mode=force_custom_plan'];
  IF md5(src)='e97f0dee6d0e0414f82cf44e5deb19f1' THEN RETURN; END IF;
  IF md5(src)<>'e527aa1b5e4d0030cfcf23de542b6054' THEN
    RAISE EXCEPTION 'Unexpected classifieds reader before display name change';
  END IF;
  replacement := replace(src,$previous$      LIMIT v_limit OFFSET v_offset
    )
    SELECT jsonb_build_object(
      'as_of',now(),'since',$previous$,$next$      LIMIT v_limit OFFSET v_offset
    ), named AS MATERIALIZED (
      -- A title-only card can end partway through "2 Door", "$2,500" or
      -- "4 x 4". Keep that last number unless this same ad explains it.
      -- Use the label on both halves of a reviewed offer. Never change
      -- the identity, the price family or the ranking to get a nicer name.
      SELECT f.event_id,f.vehicle_id,f.url,f.current_price,parts.raw_model,
             CASE WHEN suffix.words ~ '^4 x 4( |$)' THEN parts.short_model||' 4x4' ELSE parts.short_model END AS label
      FROM offers f
      CROSS JOIN LATERAL (
        SELECT f.card->>'model' AS raw_model,left(f.card->>'model',-2) AS short_model,
               right(f.card->>'model',1) AS digit
      ) parts
      CROSS JOIN LATERAL (
        SELECT lower(v.normalized_model) AS standard
        FROM public.vehicles v
        WHERE v.id=f.vehicle_id AND v.is_public AND v.deleted_at IS NULL
          AND v.merged_into_vehicle_id IS NULL AND coalesce(v.listing_kind,'')<>'non_vehicle_item'
          AND v.model_source='title_only_card' AND v.model=parts.raw_model
          AND v.make=f.card->>'make' AND to_jsonb(v.year)=f.card->'year'
        LIMIT 1
      ) car
      CROSS JOIN LATERAL (
        SELECT lower(regexp_replace(btrim(e.metadata->>'card_title'),'[[:space:]]+',' ','g')) AS title,
               count(*) OVER () AS titles
        FROM public.vehicle_events e
        WHERE e.vehicle_id=f.vehicle_id AND e.event_type='listing' AND e.source_platform=f.platform
          AND e.source_url=f.url AND e.source_listing_id='card:'||substring(f.url FROM '/([A-Za-z0-9]+)/?$')
          AND length(e.metadata->>'card_title') BETWEEN 6 AND 220
          AND e.current_price=f.current_price AND e.ended_at IS NULL
          AND coalesce(e.event_status,'unknown') IN ('unknown','active')
          AND coalesce(e.metadata->>'price_kind','asking')='asking'
        LIMIT 1
      ) card
      CROSS JOIN LATERAL (
        SELECT ' '||lower(parts.short_model)||' ' AS stem,
               ' '||replace(replace(card.title,'-door',' door'),'. $',' $')||' ' AS words
      ) t
      CROSS JOIN LATERAL (
        SELECT substr(t.words,strpos(t.words,t.stem)+length(t.stem)) AS words,
               regexp_replace(left(t.words,strpos(t.words,t.stem)-1),'^[^a-z0-9]*','') AS heading
      ) suffix
      WHERE f.platform='craigslist' AND parts.raw_model ~ '^[[:alnum:]][[:alnum:] -]* [1-9]$'
        AND card.titles=1 AND strpos(t.words,t.stem)>0
        AND (v_sort='discovery' OR EXISTS (SELECT FROM selected s WHERE s.event_id=f.event_id))
        AND (suffix.heading=(f.card->>'year')||' '||lower(f.card->>'make')
          OR EXISTS (
            SELECT FROM public.canonical_makes m WHERE m.canonical_name=upper(f.card->>'make')
              AND suffix.heading=(f.card->>'year')||' '||lower(m.short_name)
          ))
        AND EXISTS (
          SELECT FROM public.vehicle_events a WHERE a.id=f.event_id AND a.vehicle_id=f.vehicle_id
            AND a.source_platform=f.platform AND a.source_url=f.url AND a.event_type='listing'
            AND a.current_price=f.current_price AND a.ended_at IS NULL
            AND coalesce(a.metadata->>'price_kind','asking')='asking'
            AND a.metadata->>'observation_id' IS NOT DISTINCT FROM f.observation_id::text
            AND coalesce(a.event_status,'unknown') IN ('unknown','active')
        )
        AND (
          (car.standard=lower(parts.short_model) AND parts.digit IN ('2','4')
            AND left(suffix.words,1)=parts.digit
            AND suffix.words ~ '^[24] door (coupe|sedan|convertible|project|hatchback|4x4|suv|pickup|truck|wagon|hardtop|$)( |$)')
          OR (f.current_price BETWEEN 1000 AND 9999 AND trunc(f.current_price)=f.current_price
            AND left(f.current_price::text,1)=parts.digit
            AND left(suffix.words,7)='$'||to_char(f.current_price,'FM9,999')||' ')
          OR (parts.digit='4' AND car.standard=lower(split_part(parts.short_model,' ',1))
            AND suffix.words ~ '^4 x 4 ')
        )
    )
    SELECT jsonb_build_object(
      'as_of',now(),'since',$next$);
  replacement := replace(replacement,$previous$'model',c.card->>'model','image',c.card->>'image',$previous$,$next$'model',
        coalesce((SELECT n.label FROM named n WHERE n.event_id=c.event_id AND n.vehicle_id=c.vehicle_id),
                 c.card->>'model'),'image',c.card->>'image',$next$);
  replacement := replace(replacement,$previous$        SELECT jsonb_agg(x.row_json ORDER BY x.ord)
        FROM jsonb_array_elements(v_out->'rows') WITH ORDINALITY AS x(row_json,ord)$previous$,$next$        SELECT jsonb_agg(CASE WHEN n.label IS NULL THEN x.row_json
                              ELSE jsonb_set(x.row_json,'{model}',to_jsonb(n.label)) END ORDER BY x.ord)
        FROM jsonb_array_elements(v_out->'rows') WITH ORDINALITY AS x(row_json,ord)
        LEFT JOIN named n ON n.event_id::text=x.row_json->>'event_id'
          AND n.vehicle_id::text=x.row_json->>'vehicle_id' AND x.row_json->>'source'='craigslist'
          AND n.url=x.row_json->>'url' AND n.raw_model=x.row_json->>'model'
          AND to_jsonb(n.current_price)=x.row_json->'asking_price'$next$);
  IF md5(replacement)<>'e97f0dee6d0e0414f82cf44e5deb19f1' THEN
    RAISE EXCEPTION 'Unexpected display name replacement';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
