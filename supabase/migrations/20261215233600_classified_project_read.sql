-- Add an opt-in sort on the public classifieds reader. Each assessment
-- derives from current public evidence. No card updates, new grants,
-- new jobs, new pricing model or change to the default board.
-- Revert via supabase/rollbacks/20261215233600_classified_project_read_down.sql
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
  anchor constant text := $anchor$  IF v_sort NOT IN ('newest', 'nearest', 'band', 'price', 'position', 'merit')$anchor$;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres'
    AND proconfig=ARRAY['search_path=public, pg_temp','plan_cache_mode=force_custom_plan'];
  IF md5(src)='c6e0930829e4370c851d45a2f9fbfdbd' THEN RETURN; END IF;
  IF md5(src)<>'e135b64a026ddc8c98a31ef77cf67775' OR strpos(src,anchor)=0 THEN
    RAISE EXCEPTION 'Unexpected classifieds reader before project change';
  END IF;
  replacement := replace(src,anchor,$project$  -- National project sample. Never let a whole-car price recommendation,
  -- a seller label or the viewer's taste determine the condition reading.
  IF v_sort='projects' THEN
    IF v_hours<>72 OR p_low_ask IS NOT FALSE OR p_ebay_private IS NOT FALSE OR
       num_nonnulls(p_make,p_family_id,p_family_name,p_model,p_year_min,p_year_max,p_lat,
         p_lng,p_radius_mi,p_min_taste,p_tier,p_regions,p_sources,p_before_listed_at,
         p_before_id,p_new_since,p_cabinet)>0 THEN
      RAISE EXCEPTION 'Projects uses the national 72-hour sample without filters' USING ERRCODE='22023';
    END IF;
    WITH scope AS MATERIALIZED (
      -- One current card per vehicle. Keep the wide card and ad text out of
      -- these window functions so the national read uses the covering index.
      SELECT f.vehicle_id, f.event_id, f.current_price, f.region_code, f.seen_at,
             CASE WHEN f.asked_positioned THEN f.position_share END AS share
      FROM public.classified_asks_live f
      WHERE f.seen_at BETWEEN now()-interval '72 hours' AND now() AND f.live_until>now()
        AND f.source_platform IN ('facebook_marketplace','craigslist','ebay_motors')
        AND f.region_code IN ('AL','AK','AZ','AR','CA','CO','CT','DE','DC','FL','GA','HI','ID',
          'IL','IN','IA','KS','KY','LA','ME','MD','MA','MI','MN','MS','MO','MT','NE','NV','NH',
          'NJ','NM','NY','NC','ND','OH','OK','OR','PA','RI','SC','SD','TN','TX','UT','VT','VA','WA','WV','WI','WY')
        AND f.current_price >= 100 AND f.current_price < 'Infinity'::numeric AND f.current_price NOT IN (123,1234,12345,123456)
    ), choices AS (
      SELECT *,
        row_number() OVER (PARTITION BY region_code ORDER BY current_price,seen_at DESC,event_id DESC) cheap,
        row_number() OVER (PARTITION BY region_code ORDER BY share NULLS LAST,current_price,seen_at DESC,event_id DESC) low
      FROM scope
    ), sample AS MATERIALIZED (
      SELECT * FROM choices WHERE cheap<=6 OR (low<=10 AND share BETWEEN 0 AND 0.1)
      LIMIT 816 -- 51 * (6 + 10), with overlaps counted once
    ), narrow AS MATERIALIZED (
      SELECT x.*,k.cheap<=6 AS by_price,coalesce(k.low<=10 AND k.share BETWEEN 0 AND 0.1,false) AS by_share
      FROM sample k
      CROSS JOIN LATERAL (
        SELECT b.vehicle_id,b.event_id,b.source_platform,b.observation_id,b.current_price,b.region_code,
               b.live_until,b.witnessed_at,b.seen_at,b.year,b.card - '{position,merit}'::text[] AS card
        FROM public.classified_asks_live b
        WHERE b.vehicle_id=k.vehicle_id AND b.event_id=k.event_id AND b.card->>'image' LIKE 'https://%'
        LIMIT 1
      ) x
    ), offers AS MATERIALIZED (
      SELECT f.vehicle_id,f.event_id,f.source_platform AS platform,f.observation_id,
        f.card->>'url' AS url,f.witnessed_at,f.seen_at,f.current_price,f.region_code,f.live_until,
        f.card,s.observation_source_id,f.by_price,f.by_share
      FROM narrow f
      JOIN public.classified_ask_sources s ON s.source_platform=f.source_platform AND s.admitted
      WHERE f.witnessed_at BETWEEN f.seen_at AND now()
        -- A pending/sold marker can survive only in the listing slug.
        -- Use it as a veto, never as positive mechanical evidence.
        AND f.card->>'url' !~* '(^|[-/])(pending|sold|deposit-taken|on-hold)([-/]|$)'
        AND f.card->>'vehicle_id'=f.vehicle_id::text AND f.card->>'event_id'=f.event_id::text
        AND f.card->>'source'=f.source_platform AND f.card->'asking_price'=to_jsonb(f.current_price)
        AND f.card->>'observation_id' IS NOT DISTINCT FROM f.observation_id::text
        AND f.card->'year'=to_jsonb(f.year) AND f.year BETWEEN 1886 AND extract(year FROM now())+1
        AND nullif(btrim(f.card->>'make'),'') IS NOT NULL AND nullif(btrim(f.card->>'model'),'') IS NOT NULL
        AND (CASE f.source_platform
          WHEN 'facebook_marketplace' THEN f.card->>'url' ~ '^https://www[.]facebook[.]com/marketplace/item/[0-9]+/?$'
          WHEN 'craigslist' THEN f.card->>'url' ~ '^https://[a-z0-9.-]+[.]craigslist[.]org/(view/d/[\w-]+/[A-Za-z0-9]+|\w+/d/[\w-]+/[0-9]+[.]html)/?$'
          WHEN 'ebay_motors' THEN f.card->>'url' ~ '^https://(www[.])?ebay[.]com/itm/[0-9]{9,15}/?$'
        END)
        AND CASE WHEN f.source_platform='ebay_motors' THEN f.card->>'price_kind'='buy_it_now'
                 ELSE coalesce(f.card->>'price_kind','asking')='asking' END
    ), accounts AS MATERIALIZED (
      -- The only fallback for a missing pointer is a unique Marketplace
      -- capture of that same item in the witness interval. Never use a
      -- description from the vehicle, a different listing or private intake.
      SELECT f.*,o.id AS origin,o.observed_at,o.ingested_at,o.extraction_method,o.structured_data AS fields,
             lower(regexp_replace(translate(o.content_text,'’–—','''--'),'[[:space:]]+',' ','g')) AS txt
      FROM offers f
      CROSS JOIN LATERAL (
        SELECT m.*,count(*) OVER () AS captures
        FROM (
          SELECT x.id,x.observed_at,x.ingested_at,x.extraction_method,x.structured_data,x.content_text
          FROM public.vehicle_observations x
          WHERE x.vehicle_id=f.vehicle_id AND x.source_id=f.observation_source_id AND x.source_url=f.url
            AND x.kind='listing' AND x.is_superseded IS FALSE AND x.subject_type='vehicle'
            AND coalesce(x.structured_data->>'subject_type','vehicle')='vehicle'
            AND x.observed_at<=now() AND x.ingested_at<=now()
            -- A recheck can advance the event witness while keeping the exact
            -- ad pointer. Only an unkeyed item match needs a time window.
            AND (x.id=f.observation_id OR (f.observation_id IS NULL AND f.platform='facebook_marketplace'
                 AND x.observed_at BETWEEN f.witnessed_at-interval '5 minutes' AND f.witnessed_at+interval '5 minutes'))
            AND public.observation_is_public(x.kind,x.structured_data)
          LIMIT 2
        ) m
      ) o
      WHERE o.captures=1 AND octet_length(o.content_text) BETWEEN 8 AND 32000
        AND CASE f.platform
          WHEN 'facebook_marketplace' THEN o.extraction_method='fb_direct_input'
            AND o.structured_data->>'listing_asking_price'=f.current_price::text
            AND coalesce(o.structured_data->>'asking_price',f.current_price::text)=f.current_price::text
          WHEN 'craigslist' THEN o.extraction_method='html_parse'
            AND o.structured_data->>'listing_asking_price'=f.current_price::text
          WHEN 'ebay_motors' THEN o.extraction_method='ebay_browse_api_v1'
            AND o.id=f.observation_id
        END
    ), ads AS MATERIALIZED (
      -- A component-only ask, a payment or a service fee is not a vehicle ask.
      -- "Parts only" is a characterization. It does not answer what is included.
      SELECT a.* FROM accounts a
      WHERE txt ~ '\m(parts|donor|project|special|rust|frame|rot|engine|motor|runs?|start|nonrunning|transmission|trans'
                  '|radiator|brake|rear|collision|flood|salvage|wrecked|head gasket|fuel pump)\M'
        AND txt !~ '\m(down[ -]*payments?|monthly payments?|per month|financing only|enganche|pago inicial|de inicial|al mes'
                   '|por mes|pagos? (desde|mensual(es)?|semanal(es)?|quincenal(es)?)|price per|each part|per hour|monthly'
                   '|per week|per day|per tire|part prices|price is for (the )?(parts|wheels?|seats?|tires?|doors?|engine|motor)'
                   '|parts sold separately)\M'
        AND txt !~ '[$0-9][0-9., ]{0,14}( *down\M|/ *(mo|month|hr|hour)\M)'
        AND txt !~ '\m(part[ -]?out only|full part[ -]?out|parting (out|this)|selling (only )?(individual |the )?parts (off|from'
                   '|separately)|will not sell whole|everything else (currently )?available|body only|frame only|shell only'
                   '|not selling (the )?(car|truck|vehicle)|call for (prices|pricing))\M'
        AND txt !~ '^[^a-z0-9]*((this )?add? (is )?for )?(part[ -]?out|wanted|looking (to buy|for)|buying|we (buy|pay)|((engine'
                   '|motor|wheels|transmission|hood|doors?|tires?|seats?) only))\M'
        AND txt !~ '\m(not (the )?(car|vehicle|truck)[ .!)]|scale (car|model)|completed project|parts only available'
                   '|wanted to buy|looking to buy|no longer for sale|has been sold|sale pending|pending sale|pending pickup'
                   '|pickup pending|sold pending|on hold|deposit taken|also selling a|selling both|for parts price'
                   '|non[- ]refundable deposit|deposit received|currently pending|already sold)\M'
        AND concat_ws(' ',card->>'make',card->>'model') !~* '\m(part[ -]?out|wheels? and tires?|engine only|hardtop only|component|wanted|manual only|replica sign'
                         '|repair service|trailer only|scale model|pedal car|parts and automobilia)\M'
        AND txt !~ '(@font-face|<script|<style)'
    ), testimony AS MATERIALIZED (
      -- Keep the seller's verdict on its own axis. None of these labels
      -- contributes to the mechanical assessment or the usefulness order.
      SELECT a.*,
        CASE
          WHEN txt ~ '\mparts( only| (car|truck|vehicle))? *[?]'
            OR txt ~ '\m(not|never|no longer|isn''?t|was|used to be) (selling (this |it )?)?(a |for )?(parts|donor|project)\M'
            OR txt ~ '\m(parts only (if|for now|unless|when|as a last resort)|no parts|if it does not sell)\M'
            OR txt ~ '\m(bought .{0,25}as a parts|spare (motor|engine) for parts|spare parts only|includes? a parts (car|truck))\M'
            THEN NULL
          WHEN txt ~ '\mparts only([.,!;-]|$| (parts only|no|motor|must|take|vehicle|for|runs|clean)\M)' THEN 'parts_only'
          WHEN txt ~ '\m(parts or (repair|project|restore|rebuild|throw|put)|project (car|truck|vehicle),? .{0,80}(for parts'
                     '|parts (car|truck|vehicle))|project (car|truck|vehicle), parts|or someone looking for a parts'
                     '|could be used for parts|or (a |as a |use it for )?parts|or for parts|project .{0,35}or parts|parts (car'
                     '|truck) or|also great for parts)\M' THEN 'options'
          WHEN txt ~ '\m(parts (car|truck|vehicle|donor)|donor (car|truck|vehicle)|best for parts|selling (as is )?for parts'
                     '|for parts([.,! -]|$)|parts as is)' THEN 'parts'
          WHEN txt ~ '\mproject (car|truck|vehicle|van|suv)\M' THEN 'project'
          WHEN txt ~ '\mmechanic''?s? special\M' THEN 'mechanic'
        END AS seller,
        txt ~ '\m(must take (the )?(entire|whole) (car|truck|vehicle)|take (it )?whole|buy whole'
              '|sell(ing)? (it )?(as a )?whole|sold (as a )?whole|whole (vehicle|truck|car) only)\M'
          AND txt !~ '\m(not|never|won''?t) (sell|selling|take|buy)\M' AS whole,
        (fields->>'title_status' IN ('missing','salvage','rebuilt','parts only','junk')
          OR txt ~ '\m(no (paper )?title|missing title|lost title|salvage title|title (is )?(missing|lost|salvage))\M') IS TRUE AS title_issue,
        (fields->>'title_status'='clean' OR txt ~ '\mclean ([a-z]{2} )?title\M') IS TRUE
          AND txt !~ '\m(not|without|no) (a )?clean\M' AS clean,
        txt ~ '\m(no (engine|motor) (or |and |no )(transmission|trans)|no (motor|engine), *(no |or )?(transmission|trans))\M'
          AND txt !~ '\m(transmission|trans) (problems?|issues?|lights?|codes?|leaks?|trouble|damage|work|needed|repairs?|probs?'
                     '|parts(?! (car|truck|vehicle))|faults?|noise|malfunctions?)\M'
          AND txt !~ '\m(no engine|no motor).{0,35}[?]|\m(engine|motor) (is )?(running|runs|included|installed|in it)\M' AS absent,
        txt ~ '\m(does not (run|start)|doesn''?t (run|start)|non[- ]?running|not running|won''?t (start|run)'
              '|will not (start|run)|can''?t (start|run)|turns over by hand|hasn''?t (run|started)|engine doesn''?t turn'
              '|would not crank|stopped running|no (motor|engine)([.!]|$))' AS no_run,
        txt ~ '\m(starts (right )?up(, runs| and runs)|starts and runs|runs and drives|runs [&/] drives|runs (well|great'
              '|strong|and starts)|does run and move|engine runs|running, driving|runs, and drives|[a-z]+ still runs)\M'
          AND txt !~ '\m((if|when|used to|until|previously|no longer|wish|once|not sure if|until it|told it) (it |the truck '
                     '|the car |engine )?(starts|runs|running)|ran great|hard to start|does not drive|doesn''?t drive|won''?t move'
                     '|ran when (last )?parked|not tried to start|engine runs (rough|bad|poorly))\M'
          AND txt !~ '\m(runs|running|starts|drives)( (strong|great|well))? *[?]' AS runs,
        -- Require a complete chassis clause. A window frame, a convertible
        -- top or a question about rust cannot decide the use of the car.
        (txt ~ '(^|[.,(;!:-]) *(the )?(frame rot( repair)?|rotted (out )?frame|frame (is )?(shot|rotted|rusted out)'
               '|significant frame (and body )?rust|frame rust) *([.,!);:]|$)'
          OR txt ~ '\mand (the )?frame is shot *([.,!);]|$)'
          OR txt ~ '(^|[.,(;!:-]) *((it )?needs (some )?frame (work|repairs?|welding)'
                   '|(the )?frame needs (some )?(work|repairs?|welding))'
                   '( for (a )?(sticker|inspection)| to pass (state )?inspection)? *([.,!);]|$)'
          OR txt ~ '(^|[.,(;!:-]|[)] ) *under car rusted out\M')
          AND txt !~ '\m(no|without|never|fixed|repaired|minor|light|surface|little|no signs? of|no significant|no major'
                     '|no visible|no known|free of|check for|looking for|without any|no evidence of) (frame|rust|rot|rotted)\M'
                     '|\m(frame( work| repairs?)?|rot|rust) (was |is |has been )?(already |now )?'
                     '(fixed|repaired|treated|surface only|not bad|removed|done|completed)\M'
                     '|\m(frame (is )?(solid|rust free)|no longer needs frame (work|repairs?|welding))\M'
          AND txt !~ '\m(frame rot|frame rust|frame is shot|rotted frame) *(is |was )?([?]|none|not present|repaired|addressed)' AS structure,
        -- The inspection has to be about rust in the same affirmative clause.
        -- A failed emissions test followed by a denial of rust is unrelated.
        txt ~ '\m(cannot be road worthy|can''?t pass inspection|won''?t pass inspection|will not pass inspection'
              '|failed inspection)( after [a-z]+ [0-9]{4})? (for|due to|because of) (the )?'
              '(frame |underbody |significant |inspection/)?rust *([.,!);:-]|$)'
          AND txt !~ '\m(no|without|never|not|formerly|if it|previously|hasn''?t|has not) (failed|rust|frame rust)\M'
                     '|\m(rust (was |is |has been )?(fixed|repaired|treated|removed)|now passes inspection|passed reinspection)\M' AS inspection,
        txt ~ '\m(airbags? deployed|collision damage|flood (damage|car)|caught in (the |a )?flood)\M'
          AND txt !~ '\m(no|not|no signs? of|no evidence of|without|never|repaired|suspect(ed)?|possible|if|check for)'
                     ' (any |a |in a |the )?(airbags?|collision|flood|caught in)\M'
                     '|\m(airbags? deployed|collision damage|flood damage|flood car|caught in (the |a )?flood) *(was |has been |is )?'
                     '([?]|(fixed|repaired|none|denied)\M)' AS impact,
        (txt ~ '\m(needs (a |an )?(new )?(engine|motor)([.!;,]|$| locked up)|engine is bad\M|blown (motor|engine'
              '|head gasket)|engine (is )?knocking|bad (engine|motor)([.!;,]|$)|engine has no oil pressure and is knocking)'
          OR txt ~ '(^|[.,(;!:-]) *(the )?([0-9]{1,3}([.][0-9]+)?l? |v[0-9]+ )?(motor|engine) needs '
              '(work|replacement|a rebuild|to be replaced) *([.,!);]|$)')
          AND txt !~ '\m(no|not|doesn''?t|never|if (it|the)|might|maybe|think (the car has|it)|apparently|probably) (a '
                     '|an )?(blown|bad|needs|engine|motor)\M|\m(engine|motor) (was |has been |already )?(replaced|repaired|fixed)\M'
          AND txt !~ '\m(think|suspect|maybe|might be|could be|possibly|probably)\M.{0,30}\m(bad (engine|motor)|needs (a '
                     '|an )?(new )?(engine|motor)|blown (head gasket|motor|engine))\M' AS motor,
        txt ~ '\mengine not good\M' AS engine_concern,
        txt ~ '\m(needs (a |an )?(new )?rear end|rear end needs (work|replaced|replacement))\M'
          AND txt !~ '\m(no longer|if it|if the truck|suspect it|may|maybe|think it|probably) needs|rear end (was '
                     '|has been )?(fixed|replaced)\M|rear end *[?]' AS rear,
        txt ~ '\m(bad (transmission|trans)\M|transmission ((is )?(shot|slips|stuck)|is bad|bad([.,!]|$))'
              '|needs (a )?(new )?(transmission|trans)([.,!;]|$)|transmission appears (to be )?stuck)'
          AND txt !~ '\m(no|not|never|without) (a )?(bad|transmission|trans)\M|\m(transmission|trans) (was |has been )?(fixed'
                     '|replaced|rebuilt)\M'
          AND txt !~ '\m(think|probably|suspect|might|maybe|if it)\M.{0,30}\m(trans|transmission)\M' AS gearbox,
        txt ~ '\m(currently )?only moves in reverse\M' AND txt !~ '\m(used to|previously|no longer) only\M' AS reverse_only,
        txt ~ '\mbrake pedal is soft\M' AND txt !~ 'brake pedal is soft *[?]' AS brakes,
        txt ~ '\mneeds (a )?(new )?(high[- ]pressure )?fuel pump\M'
          AND txt !~ '\m(no longer|maybe|might|if it|probably) needs|fuel pump (was |has been )?(fixed|replaced)\M' AS fuel,
        txt ~ '\m(good (usable )?(body )?panels|good strut towers|solid body|body is solid)\M'
          AND txt !~ '\m(no|not|without) (a )?(good|solid)\M|\m(panels|towers|solid body) *[?]' AS body,
        txt ~ '\m(rebuilt ([0-9] speed )?transmission|transmission (was )?rebuilt)\M'
          AND txt !~ '\m(no|not|needs) (a )?rebuilt\M|\mrebuilt transmission *[?]' AS rebuilt,
        txt ~ '\mturns over by hand\M' AS by_hand,
        txt ~ '\mno radiator([.,!;]|$)|radiator needs to be replaced' AS radiator,
        txt ~ '\m(some rust|very rusty|has rust|does have rust|rust on (the )?(body|rockers|doors))\M'
          AND txt !~ '\m(no|without) (body )?rust\M' AS rusty
      FROM ads a
    ), findings AS MATERIALIZED (
      -- A mention of rotation by hand is not evidence that an engine runs.
      -- Withhold a positive in the presence of conflicting evidence.
      SELECT t.*,
          runs AND NOT (no_run OR absent) AS power,
          no_run AND NOT (runs OR absent OR by_hand) AS stopped,
          clean AND NOT title_issue AS clean_title,
          (motor OR rear OR gearbox OR reverse_only OR brakes OR radiator OR fuel) AND NOT absent AS repair
      FROM testimony t
    ), assessed AS MATERIALIZED (
      SELECT b.*,
        CASE
          WHEN structure OR absent OR ((impact OR inspection) AND power) THEN 'donor'
          WHEN repair AND NOT impact THEN 'project'
          ELSE 'open'
        END AS call,
        array_remove(ARRAY[
          CASE WHEN power THEN 'running' END,
          CASE WHEN body THEN 'body' END,
          CASE WHEN rebuilt AND NOT (absent OR gearbox) THEN 'rebuilt_gearbox' END,
          CASE WHEN clean_title THEN 'clean_title' END,
          CASE WHEN structure THEN 'frame' END,
          CASE WHEN impact THEN 'impact' END,
          CASE WHEN inspection THEN 'inspection_rust' END,
          CASE WHEN absent THEN 'missing_pair' END,
          CASE WHEN (motor OR engine_concern) AND NOT absent THEN 'engine' END,
          CASE WHEN rear THEN 'rear' END,
          CASE WHEN gearbox AND NOT absent THEN 'gearbox' END,
          CASE WHEN reverse_only THEN 'reverse_only' END,
          CASE WHEN brakes THEN 'brakes' END,
          CASE WHEN fuel THEN 'fuel' END,
          CASE WHEN by_hand THEN 'by_hand' END,
          CASE WHEN radiator THEN 'radiator' END,
          CASE WHEN stopped THEN 'no_run' END,
          CASE WHEN rusty AND NOT structure THEN 'rust' END,
          CASE WHEN title_issue THEN 'title_issue' END
        ],NULL) AS facts
      FROM findings b
      WHERE seller IS NOT NULL OR structure OR absent OR impact OR repair OR stopped OR inspection
    ), ordered AS MATERIALIZED (
      -- The order is investigative priority for the specific use. Favour
      -- evidence of something useful. An asking price only breaks ties.
      SELECT r.*,
        CASE call
          WHEN 'donor' THEN CASE
            WHEN power AND ('rebuilt_gearbox'=ANY(facts) OR body) THEN 3
            WHEN power OR body OR 'rebuilt_gearbox'=ANY(facts) THEN 2
            WHEN whole THEN 1 ELSE 0 END
          WHEN 'project' THEN CASE
            WHEN power AND clean_title THEN 3 WHEN power THEN 2
            WHEN NOT title_issue THEN 1 ELSE 0 END
          ELSE 0
        END AS priority
      FROM assessed r
    ), verified AS MATERIALIZED (
      -- A stale card cannot keep a removed ask, withdrawn vehicle or
      -- previous price in the project results while the fold catches up.
      SELECT r.*
      FROM ordered r
      CROSS JOIN LATERAL (
        SELECT 1 FROM public.vehicle_events e
        WHERE e.id=r.event_id AND e.vehicle_id=r.vehicle_id AND e.event_type='listing'
          AND e.source_url=r.url AND e.source_platform=r.platform AND e.current_price=r.current_price
          AND e.ended_at IS NULL AND coalesce(e.event_status,'unknown') NOT IN ('ended','sold','removed','expired','withdrawn','pending','cancelled')
          AND coalesce(e.metadata->>'price_kind','asking')=coalesce(r.card->>'price_kind','asking')
          AND e.metadata->>'observation_id' IS NOT DISTINCT FROM r.observation_id::text
        LIMIT 1
      ) ev
      CROSS JOIN LATERAL (
        SELECT 1 FROM public.vehicles v
        WHERE v.id=r.vehicle_id AND v.is_public=true AND v.deleted_at IS NULL
          AND v.merged_into_vehicle_id IS NULL AND coalesce(v.listing_kind,'')<>'non_vehicle_item'
        LIMIT 1
      ) visible
    ), selected AS (
      SELECT u.*,row_number() OVER (ORDER BY priority DESC,current_price,seen_at DESC,event_id DESC) AS ord
      FROM verified u
      ORDER BY priority DESC,current_price,seen_at DESC,event_id DESC
      LIMIT v_limit OFFSET v_offset
    )
    SELECT jsonb_build_object(
      'as_of',now(),'since',now()-interval '72 hours','window_hours',72,'method','classified_projects_v1',
      'coverage',jsonb_build_object(
        'priced',(SELECT count(*) FROM scope),'sampled',(SELECT count(*) FROM sample),
        'regions',(SELECT count(DISTINCT region_code) FROM sample),'with_photo',(SELECT count(*) FROM offers),
        'with_account',(SELECT count(*) FROM accounts),'matching',(SELECT count(*) FROM verified),
        'with_signal',(SELECT count(*) FROM ads),'assessed',(SELECT count(*) FROM assessed),
        'by_source',(SELECT jsonb_object_agg(platform,n) FROM (
          SELECT platform,count(*) AS n FROM verified GROUP BY platform
        ) totals),'by_call',(SELECT jsonb_object_agg(call,n) FROM (
          SELECT call,count(*) AS n FROM verified GROUP BY call
        ) totals)),
      'rows',coalesce(jsonb_agg(jsonb_build_object(
        'event_id',c.event_id,'vehicle_id',c.vehicle_id,'source',c.platform,'url',c.url,
        'asking_price',c.current_price,'price_kind',c.card->>'price_kind',
        'first_seen_at',c.seen_at,'posted_at',c.card->'posted_at','witnessed_at',c.witnessed_at,
        'live_until',least(c.live_until,c.seen_at+interval '72 hours'),
        'year',c.card->'year','make',c.card->>'make','model',c.card->>'model','image',c.card->>'image',
        'city',c.card->>'city','region',c.region_code,'observation_id',c.origin,
        'project',jsonb_build_object('call',c.call,'priority',c.priority,'facts',c.facts,'seller',c.seller,
          'whole',c.whole,'recorded_at',c.observed_at,'ingested_at',c.ingested_at,'method',c.extraction_method,
          'matched_by',CASE WHEN c.observation_id IS NULL THEN 'item' ELSE 'pointer' END,
          'by_price',c.by_price,'by_share',c.by_share)
      ) ORDER BY c.ord),'[]'::jsonb)
    ) INTO v_out FROM selected c;
    RETURN v_out;
  END IF;
$project$ || anchor);
  IF md5(replacement)<>'c6e0930829e4370c851d45a2f9fbfdbd' THEN
    RAISE EXCEPTION 'Unexpected classifieds project branch';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
