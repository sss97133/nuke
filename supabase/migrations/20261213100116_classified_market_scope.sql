-- Apply a market selection before the board counts, sorts and pages.
-- One invoker implementation. Original public name, parameter defaults,
-- grants and result shape remain for clients that do not send a selection.
-- No stored inventory changes or extra job. To revert, restore the previous
-- board body, then remove the scoped function once the web client rolls back.
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 650 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');
DO $scope$
DECLARE
  board regprocedure := 'public.classified_ask_board(integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  scoped text := 'public.classified_ask_board_scoped(text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  source_hash text := 'f00dc7bb30d057b97329e2f023d2f58f';
  core_hash text := '4bcc5fadc7dab3eb51b5cfc66ef342a9';
  adapter_hash text := 'b06275264a654ff2160f001b4b8ba7a5';
  prior text;
  src text;
BEGIN
  SELECT md5(prosrc),prosrc INTO prior,src FROM pg_proc WHERE oid=board
    AND NOT prosecdef AND provolatile='s' AND proconfig=ARRAY['search_path=public, pg_temp']
    AND has_function_privilege('anon',oid,'execute') AND has_function_privilege('authenticated',oid,'execute')
    AND has_function_privilege('service_role',oid,'execute');
  IF prior=adapter_hash AND EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure(scoped)
        AND md5(prosrc)=core_hash AND NOT prosecdef AND provolatile='s') THEN RETURN; END IF;
  IF prior IS DISTINCT FROM source_hash OR to_regprocedure(scoped) IS NOT NULL THEN
    RAISE EXCEPTION 'Recheck the current classified board before adding a selection';
  END IF;
  src := replace(src,'v_filtered := p_tier','v_filtered := p_make IS NOT NULL OR p_tier');
  src := replace(src, $old$        AND (p_tier IS NULL OR f.tier = p_tier)$old$,
    $new$        AND (p_tier IS NULL OR f.tier = p_tier)
        AND (p_make IS NULL OR (
          (p_family_id IS NULL OR f.family_id=p_family_id)
          AND (p_year_min IS NULL OR f.year>=p_year_min)
          AND (p_year_max IS NULL OR f.year<=p_year_max)
          AND lower(btrim(f.card->>'make'))=lower(btrim(p_make))
          -- With a family key, names are display labels only. For old
          -- name-only links require the recorded family, never a substring.
          AND (p_family_id IS NOT NULL OR p_family_name IS NULL
               OR lower(btrim(f.card#>>'{position,family}'))=lower(btrim(p_family_name)))
          AND (p_model IS NULL OR lower(btrim(f.card->>'model'))=lower(btrim(p_model))
               OR left(lower(btrim(f.card->>'model')),length(btrim(p_model))+1)
                  IN (lower(btrim(p_model))||' ',lower(btrim(p_model))||'-'))
        ))$new$);
  -- The global population and its age still describe the entire window.
  -- Freshness, new arrivals and matching counts describe the selected rows.
  src := replace(src, $old$      INTO v_page, v_matching, v_new;$old$,
    $new$           , CASE WHEN p_make IS NULL THEN v_newest_at ELSE (SELECT max(listed_at) FROM picked) END
           , CASE WHEN p_make IS NULL THEN v_newest_seen_at ELSE (SELECT max(seen_at) FROM picked) END
      INTO v_page, v_matching, v_new, v_newest_at, v_newest_seen_at;$new$);
  src := replace(src, $old$  IF (p_lat IS NULL)$old$,
    $new$  IF (p_make IS NULL AND (p_family_id IS NOT NULL OR p_model IS NOT NULL OR p_family_name IS NOT NULL
       OR p_year_min IS NOT NULL OR p_year_max IS NOT NULL)) OR btrim(p_make)='' THEN
    RAISE EXCEPTION 'Vehicle filters require a make' USING ERRCODE='22023';
  END IF;
  IF (p_lat IS NULL)$new$);
  EXECUTE format('CREATE FUNCTION public.classified_ask_board_scoped(
    p_make text, p_family_id uuid DEFAULT NULL, p_family_name text DEFAULT NULL, p_model text DEFAULT NULL,
    p_year_min integer DEFAULT NULL, p_year_max integer DEFAULT NULL, %s)
    RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=public, pg_temp
    SET plan_cache_mode=force_custom_plan AS %L',pg_get_function_arguments(board),src);
  -- Only pass through the caller's own existing SELECT permissions and RLS.
  EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon, authenticated, service_role',scoped);
  EXECUTE format('CREATE OR REPLACE FUNCTION public.classified_ask_board(%s)
    RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=public, pg_temp AS %L',
    pg_get_function_arguments(board),$call$
    SELECT public.classified_ask_board_scoped(NULL,NULL,NULL,NULL,NULL,NULL,
      p_hours,p_lat,p_lng,p_radius_mi,p_min_taste,p_tier,p_sort,p_limit,p_offset,
      p_regions,p_sources,p_before_listed_at,p_before_id,p_new_since,p_cabinet)
  $call$);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=to_regprocedure(scoped)) IS DISTINCT FROM core_hash
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid=board) IS DISTINCT FROM adapter_hash THEN
    RAISE EXCEPTION 'Unexpected board revisions % and %',
      (SELECT md5(prosrc) FROM pg_proc WHERE oid=to_regprocedure(scoped)),
      (SELECT md5(prosrc) FROM pg_proc WHERE oid=board);
  END IF;
END $scope$;
NOTIFY pgrst,'reload schema';
COMMIT;
