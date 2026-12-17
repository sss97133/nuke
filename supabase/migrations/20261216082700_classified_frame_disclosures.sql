-- Keep a seller's frame and battery warnings alongside reported donor evidence.
-- Read-time v2 assessment only. No price, permission or stored card changes.
-- Revert via supabase/rollbacks/20261216082700_classified_frame_disclosures_down.sql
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
  IF md5(src)='e742f3be9f7bc8537a4b35372fac1087' THEN RETURN; END IF;
  IF md5(src)<>'1dd93684aef552ad859cf34427cfb186' THEN
    RAISE EXCEPTION 'Unexpected classifieds reader before frame disclosure change';
  END IF;
  replacement := replace(src,$previous$        -- A missing drivetrain does not specify which components are gone.$previous$,$next$        -- Preserve the seller's present warning even when this same ad
        -- describes useful parts. A window frame is not the chassis.
        v_sort<>'projects'
          AND txt ~ '(^|[.!;,]| (and|but|as|because) ) *(the |its )?frame is (unsafe|too dangerous) to drive( on)? *([.!;,]|$)'
          AND txt !~ '\m(if|think|maybe|suspect|previously|once|not|never|before|when)\M[^.!?;]{0,48}\mframe is\M'
          AND txt !~ '\m(frame (is |was |has been )?(now |already )?(replaced|repaired|safe|fixed|welded)'
                     '|replaced (the )?frame|installed (a )?new frame|new frame installed)\M' AS unsafe_frame,
        v_sort<>'projects'
          AND txt ~ '(^|[.!;,]| (and|but|as|because) ) *(the )?battery is dead *([.!;,]|$| (and|but|so) )'
          AND txt !~ '\m(if|think|maybe|suspect|not|never|before|when)\M[^.!?;]{0,48}\mbattery is dead\M'
          AND txt !~ '\m(battery (is |was |has been )?(now |already )?(replaced|charged|fixed|new)'
                     '|replaced (the )?battery|new battery installed|installed (a )?new battery)\M' AS dead_battery,
        -- A missing drivetrain does not specify which components are gone.$next$);
  replacement := replace(replacement,$previous$        txt ~ '\m(starts (right )?up(, runs| and runs)|starts and runs|runs and drives|runs [&/] drives|runs (well|great'
              '|strong|and starts)|does run and move|engine runs|running, driving|runs, and drives|[a-z]+ still runs)\M'$previous$,$next$        (txt ~ '\m(starts (right )?up(, runs| and runs)|starts and runs|runs and drives|runs [&/] drives|runs (well|great'
              '|strong|and starts)|does run and move|engine runs|running, driving|runs, and drives|[a-z]+ still runs)\M'
          OR (v_sort<>'projects'
            AND (txt ~ '(^|[.!;]) *(the )?(truck|car|vehicle|it) runs *([.!;]|$)'
              OR (unsafe_frame AND txt ~ '(^|[.!;]) *(the )?(truck|car|vehicle|it) runs but (is |it is |it''s )?'
                                        '(unsafe|too dangerous) to drive *([.!;]|$)'))
            AND txt !~ '\m((engine|motor) (is |has )?(seized|blown|bad|shot|locked|gone)|'
                       '(blown|bad|seized) (engine|motor)|stalls|overheats)\M'))$next$);
  replacement := replace(replacement,$previous$          OR txt ~ '(^|[.,(;!:-]|[)] ) *under car rusted out\M')$previous$,$next$          OR txt ~ '(^|[.,(;!:-]|[)] ) *under car rusted out\M'
          OR unsafe_frame)$next$);
  replacement := replace(replacement,$previous$        txt ~ '\m(good (usable )?(body )?panels|good strut towers|solid body|body is solid)\M'$previous$,$next$        (txt ~ '\m(good (usable )?(body )?panels|good strut towers|solid body|body is solid)\M'
          OR (v_sort<>'projects'
            AND txt ~ '(^|[.!;,]) *(the )?body (and (the )?(bed|box|cab) are|is) (still )?in good condition( with | *[.!;]|$)'
            AND txt !~ '\m(body|bed|box|cab|panels?) (needs?|damage|damaged|rust|dents?|rot|rusty|rotted|is rough)\M'
                       '|\m(body|bed|box|cab|panels?) (has|have|is|are) (some )?(rust|dents?|rot|holes?|damage|damaged)\M'
                       '|\mgood condition with [^.!?;]{0,60}\m(holes?|damage|rust|rot|dents?|except|but)\M'
                       '|\m(rust|damage|dents?) (on|to|in) (the )?(body|bed|cab|panels?)\M'
                       '|\m(body|bed|cab) (is |are )?(in )?good condition[^.!;]{0,50}[?]'))$next$);
  replacement := replace(replacement,$previous$          'by_board',NOT (c.by_price OR c.by_share)
        ) ELSE '{}'::jsonb END || jsonb_build_object('call',c.call,'priority',c.priority,'facts',c.facts,'seller',c.seller,$previous$,$next$          'by_board',NOT (c.by_price OR c.by_share)
        ) || CASE WHEN c.unsafe_frame AND c.structure THEN jsonb_build_object('unsafe_frame',true) ELSE '{}'::jsonb END
          || CASE WHEN c.dead_battery THEN jsonb_build_object('dead_battery',true) ELSE '{}'::jsonb END
        ELSE '{}'::jsonb END || jsonb_build_object('call',c.call,'priority',c.priority,'facts',c.facts,'seller',c.seller,$next$);
  IF md5(replacement)<>'e742f3be9f7bc8537a4b35372fac1087' THEN
    RAISE EXCEPTION 'Unexpected frame disclosure replacement';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
