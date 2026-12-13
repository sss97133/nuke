-- Restore the one pre-selection board body. Reject drift on either function.
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 650 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $finds$
DECLARE
  prior regprocedure := 'public.classified_ask_board_scoped(text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  found text := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  rule text := 'public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)';
  src text;
  previous text;
BEGIN
  SELECT md5(prosrc) INTO STRICT previous FROM pg_proc WHERE oid=prior AND NOT prosecdef;
  IF previous='b7c882292ddf4777c4158e53571814ab' AND to_regprocedure(found) IS NULL AND to_regprocedure(rule) IS NULL THEN RETURN; END IF;
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=to_regprocedure(found) AND NOT prosecdef;
  IF previous<>'477e34c2ec4d247d0320a39527aa2612' OR md5(src)<>'f7719b646b33ef27b24e5cffca517114'
    OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure(rule) AND md5(prosrc)='a5dbc58259f0eb4056af7c65319248bb' AND NOT prosecdef) THEN
    RAISE EXCEPTION 'Reconcile changed board before rollback';
  END IF;
  src := replace(src,$was$IF p_low_ask IS NULL OR p_ebay_private IS NULL THEN
    RAISE EXCEPTION 'Choose true or false for each listing filter' USING ERRCODE='22023';
  END IF;
  v_filtered := p_low_ask OR p_ebay_private OR p_make$was$,$now$v_filtered := p_make$now$);
  src := replace(src,$was$        AND (p_tier IS NULL OR f.tier = p_tier)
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
        )))$was$,$now$        AND (p_tier IS NULL OR f.tier = p_tier)$now$);
  src := replace(src,$was$CASE WHEN NOT (p_low_ask OR p_ebay_private) AND p_make IS NULL THEN v_newest_at$was$,$now$CASE WHEN p_make IS NULL THEN v_newest_at$now$);
  src := replace(src,$was$CASE WHEN NOT (p_low_ask OR p_ebay_private) AND p_make IS NULL THEN v_newest_seen_at$was$,$now$CASE WHEN p_make IS NULL THEN v_newest_seen_at$now$);
  src := replace(src,$was$f.position_share, f.exit7, f.observation_id, f.card, u.ord,
      f.asked_positioned, f.sold_positioned, f.witnessed_at,$was$,$now$f.position_share, f.exit7, f.observation_id, f.card, u.ord,$now$);
  src := replace(src,$was$'source_slug', coalesce(sl.slug, m.source_platform))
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
                END) AS c1$was$,$now$'source_slug', coalesce(sl.slug, m.source_platform)) AS c1$now$);
  IF md5(src)<>'b7c882292ddf4777c4158e53571814ab' THEN RAISE EXCEPTION 'Unexpected rollback'; END IF;
  EXECUTE format('CREATE OR REPLACE FUNCTION public.classified_ask_board_scoped(%s)
    RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=public, pg_temp
    SET plan_cache_mode=force_custom_plan AS %L',pg_get_function_arguments(prior),src);
  EXECUTE format('DROP FUNCTION %s',found);
  EXECUTE format('DROP FUNCTION %s',rule);
END $finds$;
NOTIFY pgrst,'reload schema';
COMMIT;
