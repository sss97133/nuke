-- Include recent public low asks missed by the state sample. The existing
-- 'projects' sort retains its original sample and wire format. Keep each
-- ad tied to its public observation. A missing drivetrain and missing
-- papers can support a donor lead without assuming any specific part is gone.
-- 'project_leads' adds the first 160 low asks with overlaps counted once.
-- 'discovery' reuses the ordinary newest price page and returns same-offer
-- assessments alongside it. Hold back disqualified offers on this page.
-- No stored card changes, new grants, jobs or changes to ordinary sorts.
-- Revert via supabase/rollbacks/20261216014600_classified_project_leads_down.sql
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
  IF md5(src)='79f1e651fe913fd2fc4b34f076515c09' THEN RETURN; END IF;
  IF md5(src)<>'c6e0930829e4370c851d45a2f9fbfdbd' THEN
    RAISE EXCEPTION 'Unexpected classifieds reader before project leads change';
  END IF;
  replacement := src;
  replacement := replace(replacement,
$was$  IF v_sort='projects' THEN
    IF v_hours<>72 OR p_low_ask IS NOT FALSE OR p_ebay_private IS NOT FALSE OR
$was$,
$now$  IF v_sort IN ('projects','project_leads','discovery') THEN
    IF v_hours<>72 OR p_low_ask IS DISTINCT FROM (v_sort='discovery') OR p_ebay_private IS NOT FALSE OR
       (v_sort='discovery' AND (v_limit<>160 OR v_offset<>0)) OR
$now$);
  replacement := replace(replacement,
$was$      RAISE EXCEPTION 'Projects uses the national 72-hour sample without filters' USING ERRCODE='22023';
$was$,
$now$      RAISE EXCEPTION 'Projects uses the national 72-hour sample without filters' USING ERRCODE='22023';
    END IF;
    IF v_sort='discovery' THEN
      -- Qualify the original page once with the canonical newest reader.
      -- The argument is a literal. This call cannot enter the current branch.
      v_out := public.classified_ask_finds(true,false,p_sort=>'newest',p_hours=>72,
        p_min_taste=>NULL,p_limit=>160,p_offset=>0);
      SELECT ARRAY(SELECT (x->>'vehicle_id')::uuid FROM jsonb_array_elements(v_out->'rows') x) INTO v_page;
$now$);
  replacement := replace(replacement,
$was$      WHERE f.seen_at BETWEEN now()-interval '72 hours' AND now() AND f.live_until>now()
$was$,
$now$      WHERE (v_sort<>'discovery' OR f.vehicle_id=ANY(v_page))
        AND f.seen_at BETWEEN now()-interval '72 hours' AND now() AND f.live_until>now()
$now$);
  replacement := replace(replacement,
$was$    ), sample AS MATERIALIZED (
      SELECT * FROM choices WHERE cheap<=6 OR (low<=10 AND share BETWEEN 0 AND 0.1)
      LIMIT 816 -- 51 * (6 + 10), with overlaps counted once
    ), narrow AS MATERIALIZED (
      SELECT x.*,k.cheap<=6 AS by_price,coalesce(k.low<=10 AND k.share BETWEEN 0 AND 0.1,false) AS by_share
$was$,
$now$    ), visible_asks AS MATERIALIZED (
      -- Same 72-hour, newest-first window as the public price shelf. The
      -- additional offers still have to qualify in scope and pass every
      -- source, admissibility and availability check below.
      SELECT f.event_id
      FROM public.classified_asks_live f
      WHERE v_sort='project_leads' AND f.seen_at >= now()-interval '72 hours' AND f.live_until>now()
        AND f.asked_positioned AND f.sold_positioned AND f.position_share BETWEEN 0 AND 0.1
        AND f.witnessed_at BETWEEN now()-interval '72 hours' AND now()
        AND f.current_price>0 AND f.current_price NOT IN (1,123,1234,12345,123456)
        AND public.classified_low_ask_until(f.card,f.event_id,f.vehicle_id,f.family_id,f.year,f.current_price,now()) > now()
      ORDER BY f.listed_at DESC,f.event_id DESC
      LIMIT 160
    ), sample AS MATERIALIZED (
      SELECT * FROM choices WHERE v_sort='discovery' OR cheap<=6 OR (low<=10 AND share BETWEEN 0 AND 0.1)
        OR event_id=ANY(ARRAY(SELECT event_id FROM visible_asks))
      LIMIT 976 -- 51 * (6 + 10) + 160, with overlaps counted only once
    ), narrow AS MATERIALIZED (
      SELECT x.*,v_sort<>'discovery' AND k.cheap<=6 AS by_price,
        v_sort<>'discovery' AND coalesce(k.low<=10 AND k.share BETWEEN 0 AND 0.1,false) AS by_share
$now$);
  replacement := replace(replacement,
$was$          FROM public.vehicle_observations x
$was$,
$now$          FROM (
            -- A known observation can use the primary key alone. The fallback
            -- does not need to touch the per-vehicle time index in that case.
            SELECT p.id,p.observed_at,p.ingested_at,p.extraction_method,p.structured_data,p.content_text,
                   p.vehicle_id,p.source_id,p.source_url,p.kind,p.is_superseded,p.subject_type
            FROM public.vehicle_observations p WHERE p.id=f.observation_id
            UNION ALL
            SELECT h.id,h.observed_at,h.ingested_at,h.extraction_method,h.structured_data,h.content_text,
                   h.vehicle_id,h.source_id,h.source_url,h.kind,h.is_superseded,h.subject_type
            FROM public.vehicle_observations h
            WHERE f.observation_id IS NULL AND f.platform='facebook_marketplace'
              AND h.vehicle_id=f.vehicle_id
              AND h.observed_at BETWEEN f.witnessed_at-interval '5 minutes' AND f.witnessed_at+interval '5 minutes'
          ) x
$now$);
  replacement := replace(replacement,
$was$            AND x.observed_at<=now() AND x.ingested_at<=now()
            -- A recheck can advance the event witness while keeping the exact
            -- ad pointer. Only an unkeyed item match needs a time window.
            AND (x.id=f.observation_id OR (f.observation_id IS NULL AND f.platform='facebook_marketplace'
                 AND x.observed_at BETWEEN f.witnessed_at-interval '5 minutes' AND f.witnessed_at+interval '5 minutes'))
$was$,
$now$            AND x.observed_at<=now() AND x.ingested_at<=now()
$now$);
  replacement := replace(replacement,
$was$    ), ads AS MATERIALIZED (
$was$,
$now$    ), eligible AS MATERIALIZED (
$now$);
  replacement := replace(replacement,
$was$      WHERE txt ~ '\m(parts|donor|project|special|rust|frame|rot|engine|motor|runs?|start|nonrunning|transmission|trans'
                  '|radiator|brake|rear|collision|flood|salvage|wrecked|head gasket|fuel pump)\M'
        AND txt !~ '\m(down[ -]*payments?|monthly payments?|per month|financing only|enganche|pago inicial|de inicial|al mes'
$was$,
$now$      WHERE txt !~ '\m(down[ -]*payments?|monthly payments?|per month|financing only|enganche|pago inicial|de inicial|al mes'
$now$);
  replacement := replace(replacement,
$was$        AND txt !~ '\m(part[ -]?out only|full part[ -]?out|parting (out|this)|selling (only )?(individual |the )?parts (off|from'
$was$,
$now$        AND CASE WHEN v_sort='projects' THEN txt ELSE
              regexp_replace(txt,'\m(suitable for|not|never|no|without) parting out\M','','g') END
          !~ '\m(part[ -]?out only|full part[ -]?out|parting (out|this)|selling (only )?(individual |the )?parts (off|from'
$now$);
  replacement := replace(replacement,
$was$        AND txt !~ '\m(not (the )?(car|vehicle|truck)[ .!)]|scale (car|model)|completed project|parts only available'
                   '|wanted to buy|looking to buy|no longer for sale|has been sold|sale pending|pending sale|pending pickup'
                   '|pickup pending|sold pending|on hold|deposit taken|also selling a|selling both|for parts price'
$was$,
$now$        AND CASE WHEN v_sort='projects' THEN txt ELSE
              regexp_replace(txt,'(^|[.!;]) *non[- ]refundable deposit due at (the )?time of purchase *([.!;]|$)','','g') END
          !~ '\m(not (the )?(car|vehicle|truck)[ .!)]|scale (car|model)|parts only available'
                   '|wanted to buy|looking to buy|no longer for sale|has been sold|sale pending|pending sale|pending pickup'
                   '|pickup pending|sold pending|on hold|deposit taken|selling both|for parts price'
$now$);
  replacement := replace(replacement,
$was$        AND txt !~ '(@font-face|<script|<style)'
    ), testimony AS MATERIALIZED (
$was$,
$now$        AND (v_sort='projects' OR (
          txt !~ '\m(prices (on|for) everything|strip the part|take (whatever|what) you need for ([$] *[0-9]+|[0-9]+ dollars?)'
                 '|(everything on (the|this) (car|truck|vehicle) is )?up for grabs (from|by) the (part|body))\M'
          -- A price per piece and a different price for the whole car
          -- cannot be promoted as the price for a complete vehicle.
          AND NOT EXISTS (
            SELECT FROM regexp_matches(txt,
              '\mwhole (?:car|truck|vehicle)(?: for| is)? *[:=-]? *'
              '(?:[$] *([0-9][0-9,]{0,10}(?:[.][0-9]{1,2})?)|([0-9][0-9,]{0,10}(?:[.][0-9]{1,2})?) *[$])'
              '(?![0-9,]|[.][0-9])','g') AS cost(amount)
            WHERE replace(coalesce(amount[1],amount[2]),',','')::numeric<>a.current_price
          )
        ))
    ), ads AS MATERIALIZED (
      SELECT a.* FROM eligible a
      WHERE (txt ~ '\m(parts|donor|project|special|rust|frame|rot|engine|motor|runs?|start|nonrunning|transmission|trans'
                  '|radiator|brake|rear|collision|flood|salvage|wrecked|head gasket|fuel pump)\M'
             OR (v_sort<>'projects' AND txt ~ '\m(drive[ -]?train|suitable for parting out)\M'))
        -- A completed project or a mention of another car prevents a
        -- repair judgment. Neither rules out a price for this vehicle.
        AND txt !~ '\m(completed project|also selling a)\M'
        AND txt !~ '(@font-face|<script|<style)'
      -- Sort between passes so the next set of patterns is evaluated
      -- only after the previous pass. Keep each set small enough to reuse
      -- compiled expressions across the whole sample.
      ORDER BY a.vehicle_id
    ), language AS MATERIALIZED (
$now$);
  replacement := replace(replacement,
$was$          WHEN txt ~ '\mparts only([.,!;-]|$| (parts only|no|motor|must|take|vehicle|for|runs|clean)\M)' THEN 'parts_only'
$was$,
$now$          WHEN txt ~ '\mparts only([.,!;-]|$| (parts only|no|motor|must|take|vehicle|for|runs|clean)\M)' THEN 'parts_only'
          WHEN v_sort<>'projects' AND txt ~ '\msuitable for parting out\M'
            AND txt !~ '\m(not|never|no longer) suitable for parting out\M' THEN 'options'
$now$);
  replacement := replace(replacement,
$was$        (fields->>'title_status' IN ('missing','salvage','rebuilt','parts only','junk')
$was$,
$now$        (fields->>'title_status' IN ('missing','salvage','rebuilt','parts only','junk')
          OR (v_sort<>'projects' AND txt ~ '(^|[.!;,]) *rebuilt title( in hand)? *([.!;,]|$)')
$now$);
  replacement := replace(replacement,
$was$          AND txt !~ '\m(no engine|no motor).{0,35}[?]|\m(engine|motor) (is )?(running|runs|included|installed|in it)\M' AS absent,
$was$,
$now$          AND txt !~ '\m(no engine|no motor).{0,35}[?]|\m(engine|motor) (is )?(running|runs|included|installed|in it)\M' AS absent,
        -- A missing drivetrain does not specify which components are gone.
        -- Require a complete present-tense clause, not "no drivetrain issues".
        v_sort<>'projects'
          AND txt ~ '(^|[.!;,]) *no (title (or |and |no ))?drive[ -]?train *([.!;,]|$)'
          AND txt !~ '\m(drive[ -]?train (was |is |has been )?(now |already )?(in|included|installed|replaced|present)'
                     '|new drive[ -]?train|replaced (the )?drive[ -]?train|it now runs|now drives|ran when parked)\M'
          AND txt !~ '\mdrive[ -]?train *([,;-] *(no |any )?(issues?|leaks?|problems?|faults?|noise|trouble)|[?])'
          AS no_drive,
        (fields->>'title_status'='missing'
          OR txt ~ '(^|[.!;,]) *no title( (or |and |no )drive[ -]?train)? *([.!;,]|$)') IS TRUE AS no_papers
      FROM ads a ORDER BY a.event_id
    ), condition AS MATERIALIZED (
      SELECT a.*,
$now$);
  replacement := replace(replacement,
$was$                     '([?]|(fixed|repaired|none|denied)\M)' AS impact,
        (txt ~ '\m(needs (a |an )?(new )?(engine|motor)([.!;,]|$| locked up)|engine is bad\M|blown (motor|engine'
              '|head gasket)|engine (is )?knocking|bad (engine|motor)([.!;,]|$)|engine has no oil pressure and is knocking)'
          OR txt ~ '(^|[.,(;!:-]) *(the )?([0-9]{1,3}([.][0-9]+)?l? |v[0-9]+ )?(motor|engine) needs '
              '(work|replacement|a rebuild|to be replaced) *([.,!);]|$)')
$was$,
$now$                     '([?]|(fixed|repaired|none|denied)\M)' AS impact
      FROM language a ORDER BY a.vehicle_id
    ), testimony AS MATERIALIZED (
      SELECT a.*,
        (txt ~ '\m(needs (a |an )?(new )?(engine|motor)([.!;,]|$| locked up)|engine is bad\M|blown (motor|engine'
              '|head gasket)|engine (is )?knocking|bad (engine|motor)([.!;,]|$)|engine has no oil pressure and is knocking)'
          OR (v_sort<>'projects' AND txt ~ '\mneeds (motor|engine) work *([.!;,]|$)')
          OR txt ~ '(^|[.,(;!:-]) *(the )?([0-9]{1,3}([.][0-9]+)?l? |v[0-9]+ )?(motor|engine) needs '
              '(work|replacement|a rebuild|to be replaced) *([.,!);]|$)')
          AND (v_sort='projects' OR txt !~ '\m(no longer|if it|if (the )?(car|truck)|probably|maybe) needs (engine|motor) work\M')
$now$);
  replacement := replace(replacement,
$was$        txt ~ '\mneeds (a )?(new )?(high[- ]pressure )?fuel pump\M'
          AND txt !~ '\m(no longer|maybe|might|if it|probably) needs|fuel pump (was |has been )?(fixed|replaced)\M' AS fuel,
$was$,
$now$        (txt ~ '\mneeds (a )?(new )?(high[- ]pressure )?fuel pump\M'
          OR (v_sort<>'projects' AND txt ~ '(^|[.!;,]) *bad fuel pump *([.,!;]|$)'))
          AND txt !~ '\m(no longer|maybe|might|if it|probably) needs|fuel pump (was |has been )?(fixed|replaced)\M'
          AND (v_sort='projects' OR txt !~ '\m((replaced|fixed) (the )?fuel pump|fuel pump (is )?(good|works|new))\M') AS fuel,
$now$);
  replacement := replace(replacement,
$was$      FROM ads a
$was$,
$now$      FROM condition a
$now$);
  replacement := replace(replacement,
$was$          runs AND NOT (no_run OR absent) AS power,
          no_run AND NOT (runs OR absent OR by_hand) AS stopped,
          clean AND NOT title_issue AS clean_title,
          (motor OR rear OR gearbox OR reverse_only OR brakes OR radiator OR fuel) AND NOT absent AS repair
$was$,
$now$          runs AND NOT (no_run OR absent OR no_drive) AS power,
          no_drive AND NOT (absent OR runs OR reverse_only) AS missing_drive,
          no_run AND NOT (runs OR absent OR by_hand) AS stopped,
          clean AND NOT title_issue AS clean_title,
          (motor OR rear OR gearbox OR reverse_only OR brakes OR radiator OR fuel)
            AND NOT (absent OR no_drive) AS repair
$now$);
  replacement := replace(replacement,
$was$          WHEN structure OR absent OR ((impact OR inspection) AND power) THEN 'donor'
$was$,
$now$          WHEN structure OR absent OR (missing_drive AND no_papers AND NOT clean)
            OR ((impact OR inspection) AND power) THEN 'donor'
$now$);
  replacement := replace(replacement,
$was$          CASE WHEN rebuilt AND NOT (absent OR gearbox) THEN 'rebuilt_gearbox' END,
$was$,
$now$          CASE WHEN rebuilt AND NOT (absent OR no_drive OR gearbox) THEN 'rebuilt_gearbox' END,
$now$);
  replacement := replace(replacement,
$was$          CASE WHEN (motor OR engine_concern) AND NOT absent THEN 'engine' END,
          CASE WHEN rear THEN 'rear' END,
          CASE WHEN gearbox AND NOT absent THEN 'gearbox' END,
$was$,
$now$          CASE WHEN missing_drive THEN 'missing_drivetrain' END,
          CASE WHEN (motor OR engine_concern) AND NOT absent THEN 'engine' END,
          CASE WHEN rear THEN 'rear' END,
          CASE WHEN gearbox AND NOT (absent OR no_drive) THEN 'gearbox' END,
$now$);
  replacement := replace(replacement,
$was$      WHERE seller IS NOT NULL OR structure OR absent OR impact OR repair OR stopped OR inspection
$was$,
$now$      WHERE seller IS NOT NULL OR structure OR absent OR missing_drive OR impact OR repair OR stopped OR inspection
$now$);
  replacement := replace(replacement,
$was$      'as_of',now(),'since',now()-interval '72 hours','window_hours',72,'method','classified_projects_v1',
      'coverage',jsonb_build_object(
$was$,
$now$      'as_of',now(),'since',now()-interval '72 hours','window_hours',72,
      'method',CASE WHEN v_sort='projects' THEN 'classified_projects_v1' ELSE 'classified_projects_v2' END,
      'coverage',CASE WHEN v_sort='project_leads' THEN jsonb_build_object(
        'added',(SELECT count(*) FROM sample WHERE cheap>6 AND (low>10 OR (share BETWEEN 0 AND 0.1) IS NOT TRUE)),
        'added_matching',(SELECT count(*) FROM verified WHERE NOT (by_price OR by_share))
      ) ELSE '{}'::jsonb END || jsonb_build_object(
$now$);
  replacement := replace(replacement,
$was$      'rows',coalesce(jsonb_agg(jsonb_build_object(
$was$,
$now$      'rows',coalesce(jsonb_agg(CASE WHEN v_sort<>'projects' AND c.platform='ebay_motors' THEN
        -- Only a declared seller on this exact item and observation.
        jsonb_build_object('seller_type',(
          SELECT q.seller_type FROM public.vehicle_card_claims q
          WHERE q.vehicle_id=c.vehicle_id AND q.observation_id=c.origin AND q.source_url=c.url
            AND q.seller_type IN ('private seller','dealer')
        )) ELSE '{}'::jsonb END || jsonb_build_object(
$now$);
  replacement := replace(replacement,
$was$        'project',jsonb_build_object('call',c.call,'priority',c.priority,'facts',c.facts,'seller',c.seller,
$was$,
$now$        'project',CASE WHEN v_sort<>'projects' THEN jsonb_build_object(
          'by_board',NOT (c.by_price OR c.by_share)
        ) ELSE '{}'::jsonb END || jsonb_build_object('call',c.call,'priority',c.priority,'facts',c.facts,'seller',c.seller,
$now$);
  replacement := replace(replacement,
$was$    ) INTO v_out FROM selected c;
$was$,
$now$    ) || CASE WHEN v_sort='discovery' THEN jsonb_build_object(
      -- No extra price records, no new price, no shift in listing order.
      -- Withhold a matched part-out, price conflict or stale assessment
      -- candidate. A missing assessment alone cannot disqualify the price.
      'offers',coalesce((
        SELECT jsonb_agg(x.row_json ORDER BY x.ord)
        FROM jsonb_array_elements(v_out->'rows') WITH ORDINALITY AS x(row_json,ord)
        WHERE NOT EXISTS (
          SELECT FROM accounts a WHERE a.event_id::text=x.row_json->>'event_id'
            AND (NOT EXISTS (SELECT FROM eligible e WHERE e.event_id=a.event_id)
              OR (EXISTS (SELECT FROM ordered o WHERE o.event_id=a.event_id)
                AND NOT EXISTS (SELECT FROM verified v WHERE v.event_id=a.event_id)))
        )
      ),'[]'::jsonb)
    ) ELSE '{}'::jsonb END INTO v_out FROM selected c;
    IF v_sort='discovery' THEN
      RETURN jsonb_build_object('method','classified_discovery_v1','as_of',now(),'scanned',cardinality(v_page),
                                'rows',v_out->'offers','reviews',v_out->'rows');
    END IF;
$now$);
  IF md5(replacement)<>'79f1e651fe913fd2fc4b34f076515c09' THEN
    RAISE EXCEPTION 'Unexpected classifieds project leads branch';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
