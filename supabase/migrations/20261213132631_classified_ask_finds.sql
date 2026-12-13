-- Use the same board for ranking candidates and walking all listings.
-- A reader selection only. No grade, estimates, storage, job or access changes.
-- Revert via supabase/rollbacks/20261213132631_classified_ask_finds_down.sql after readers roll back.
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 650 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
BEGIN
  IF EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)')
             AND (md5(prosrc)<>'a5dbc58259f0eb4056af7c65319248bb' OR prosecdef OR NOT proisstrict OR provolatile<>'s')) THEN
    RAISE EXCEPTION 'Reconcile current low ask definition';
  END IF;
END $guard$;
-- Deliberately a price comparison, never a statement about condition or value.
-- A malformed or incomplete card cannot prevent the rest of the board from loading.
CREATE OR REPLACE FUNCTION public.classified_low_ask_until(
  card jsonb, event_id uuid, vehicle_id uuid, family_id uuid, model_year integer,
  ask numeric, as_at timestamptz)
RETURNS timestamptz LANGUAGE plpgsql STABLE STRICT SECURITY INVOKER
SET search_path=pg_catalog AS $low$
DECLARE
  pos jsonb := card->'position';
  a jsonb := pos->'asked';
  s jsonb := pos->'sold';
  sample jsonb;
BEGIN
  IF (card->>'event_id'=event_id::text AND card->>'vehicle_id'=vehicle_id::text
      AND card->'asking_price'=to_jsonb(ask) AND card->'year'=to_jsonb(model_year)
      AND ask>0 AND ask NOT IN (1,123,1234,12345,123456)
      AND card->>'url' ~ '^https://[^/ ]+/' AND nullif(btrim(card->>'image'),'') IS NOT NULL
      AND (card->>'price_kind' IN ('asking','buy_it_now')
           OR (card->>'price_kind' IS NULL AND card->>'source'<>'ebay_motors'))
      AND (card->>'live_until')::timestamptz>as_at
      AND (card->>'witnessed_at')::timestamptz BETWEEN as_at-interval '72 hours' AND as_at
      AND pos->>'basis'='asked' AND pos->>'family_id'=family_id::text
      AND nullif(btrim(pos->>'family'),'') IS NOT NULL
      AND (a->>'n')::int>=10 AND (s->>'n')::int>=5
      AND (a->>'at_or_below')::int BETWEEN 0 AND (a->>'n')::int/10) IS NOT TRUE THEN
    RETURN NULL;
  END IF;
  FOREACH sample IN ARRAY ARRAY[a,s] LOOP
    IF (sample->'thin'='false'::jsonb
        AND sample->'year_from'=to_jsonb(model_year) AND sample->'year_to'=to_jsonb(model_year)
        AND (sample->>'as_of')::timestamptz BETWEEN as_at-interval '168 hours' AND as_at
        AND jsonb_typeof(sample->'p25')='number' AND jsonb_typeof(sample->'p50')='number'
        AND jsonb_typeof(sample->'p75')='number'
        AND ask < (sample->>'p25')::numeric
        AND (sample->>'p25')::numeric <= (sample->>'p50')::numeric
        AND (sample->>'p50')::numeric <= (sample->>'p75')::numeric) IS NOT TRUE THEN
      RETURN NULL;
    END IF;
  END LOOP;
  -- A displayed low ask goes dark as soon as any of its evidence expires.
  RETURN least((card->>'live_until')::timestamptz,
               (card->>'witnessed_at')::timestamptz + interval '72 hours',
               (a->>'as_of')::timestamptz + interval '168 hours',
               (s->>'as_of')::timestamptz + interval '168 hours');
EXCEPTION WHEN data_exception THEN RETURN NULL;
END
$low$;
GRANT EXECUTE ON FUNCTION public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)
  TO anon,authenticated,service_role;

DO $finds$
DECLARE
  prior regprocedure := 'public.classified_ask_board_scoped(text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  found text := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  src text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=prior AND NOT prosecdef
    AND provolatile='s' AND proconfig=ARRAY['search_path=public, pg_temp','plan_cache_mode=force_custom_plan'];
  IF md5(src)='477e34c2ec4d247d0320a39527aa2612' AND EXISTS (SELECT FROM pg_proc
      WHERE oid=to_regprocedure(found) AND md5(prosrc)='f7719b646b33ef27b24e5cffca517114' AND NOT prosecdef) THEN RETURN; END IF;
  IF md5(src)<>'b7c882292ddf4777c4158e53571814ab' OR to_regprocedure(found) IS NOT NULL THEN
    RAISE EXCEPTION 'Reconcile current board before changing its selections';
  END IF;
  src := replace(src,$was$v_filtered := p_make$was$,$now$IF p_low_ask IS NULL OR p_ebay_private IS NULL THEN
    RAISE EXCEPTION 'Choose true or false for each listing filter' USING ERRCODE='22023';
  END IF;
  v_filtered := p_low_ask OR p_ebay_private OR p_make$now$);
  src := replace(src,$was$        AND (p_tier IS NULL OR f.tier = p_tier)$was$,$now$        AND (p_tier IS NULL OR f.tier = p_tier)
        -- Examine detailed JSON only after the folded, narrow columns qualify.
        AND (NOT p_low_ask OR (
          f.asked_positioned AND f.sold_positioned AND f.position_share BETWEEN 0 AND 0.1
          AND f.witnessed_at BETWEEN now()-interval '72 hours' AND now()
          AND f.current_price>0 AND f.current_price NOT IN (1,123,1234,12345,123456)
          AND public.classified_low_ask_until(f.card,f.event_id,f.vehicle_id,f.family_id,f.year,f.current_price,now()) > now()
        ))
        -- For Sale By is an item-specific declaration. A heuristic, seller
        -- name, other listing on this vehicle or another capture cannot fill it.
        AND (NOT p_ebay_private OR (f.source_platform='ebay_motors' AND EXISTS (
          SELECT FROM public.vehicle_card_claims q
          WHERE q.vehicle_id=f.vehicle_id AND q.seller_type='private seller'
            AND q.observation_id=f.observation_id AND q.source_url=f.card->>'url'
            AND q.source_url ~ '^https://(www[.])?ebay[.]com/itm/[0-9]+$'
            AND f.card->>'source'=f.source_platform
            AND f.card->>'event_id'=f.event_id::text AND f.card->>'vehicle_id'=f.vehicle_id::text
            AND f.card->>'observation_id'=f.observation_id::text
        )))$now$);
  src := replace(src,$was$CASE WHEN p_make IS NULL THEN v_newest_at$was$,$now$CASE WHEN NOT (p_low_ask OR p_ebay_private) AND p_make IS NULL THEN v_newest_at$now$);
  src := replace(src,$was$CASE WHEN p_make IS NULL THEN v_newest_seen_at$was$,$now$CASE WHEN NOT (p_low_ask OR p_ebay_private) AND p_make IS NULL THEN v_newest_seen_at$now$);
  src := replace(src,$was$f.position_share, f.exit7, f.observation_id, f.card, u.ord,$was$,$now$f.position_share, f.exit7, f.observation_id, f.card, u.ord,
      f.asked_positioned, f.sold_positioned, f.witnessed_at,$now$);
  src := replace(src,$was$'source_slug', coalesce(sl.slug, m.source_platform)) AS c1$was$,$now$'source_slug', coalesce(sl.slug, m.source_platform))
             || CASE WHEN p_low_ask OR p_ebay_private THEN (
               SELECT jsonb_build_object('seller_type', max(q.seller_type),
                 'title_status', coalesce(m.title_status,max(q.title_status)))
               FROM public.vehicle_card_claims q
               WHERE m.source_platform='ebay_motors' AND q.vehicle_id=m.vehicle_id
                 AND q.source_url=m.card->>'url' AND q.observation_id=m.observation_id
                 AND m.card->>'observation_id'=m.observation_id::text
                 AND q.seller_type IN ('private seller','dealer')
             ) ELSE '{}'::jsonb END
             -- Every page, including ordinary Browse, receives exactly
             -- the same qualification bound to its two price populations.
             || jsonb_build_object('low_ask_until', CASE
                  WHEN m.position_share BETWEEN 0 AND 0.1 AND m.asked_positioned AND m.sold_positioned
                   AND m.witnessed_at BETWEEN now()-interval '72 hours' AND now()
                  THEN public.classified_low_ask_until(m.card,m.event_id,m.vehicle_id,m.family_id,m.year,m.current_price,now())
                END) AS c1$now$);
  IF md5(src)<>'f7719b646b33ef27b24e5cffca517114' THEN RAISE EXCEPTION 'Unexpected board transform'; END IF;
  EXECUTE format('CREATE FUNCTION public.classified_ask_finds(
    p_low_ask boolean, p_ebay_private boolean, %s)
    RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=public, pg_temp
    SET plan_cache_mode=force_custom_plan AS %L',
    replace(pg_get_function_arguments(prior),'p_make text,','p_make text DEFAULT NULL,'),src);
  EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon,authenticated,service_role',found);
  EXECUTE format('CREATE OR REPLACE FUNCTION public.classified_ask_board_scoped(%s)
    RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=public, pg_temp
    SET plan_cache_mode=force_custom_plan AS %L',pg_get_function_arguments(prior),$call$
    SELECT public.classified_ask_finds(false,false,
      p_make,p_family_id,p_family_name,p_model,p_year_min,p_year_max,
      p_hours,p_lat,p_lng,p_radius_mi,p_min_taste,p_tier,p_sort,p_limit,p_offset,
      p_regions,p_sources,p_before_listed_at,p_before_id,p_new_since,p_cabinet)
  $call$);
END $finds$;
NOTIFY pgrst,'reload schema';
COMMIT;
