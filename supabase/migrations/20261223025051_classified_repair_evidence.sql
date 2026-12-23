-- Keep the quoted repair attached to the seller who described it.
-- Revert with supabase/rollbacks/20261223025051_classified_repair_evidence_down.sql
-- Reader only. No listing, feed, saved search, access or price changes.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '9s';

DO $patch$
DECLARE
  target regprocedure := 'public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean)'::regprocedure;
  initial constant text := '516ca07eb33c90f0788cef54a59cab36';
  expected constant text := 'f17d6537652bf3a39c703b21aa7e9929';
  original text;
  replacement text;
  previous_acl aclitem[];
  previous_owner oid;
  settings constant text[] := ARRAY['search_path=pg_catalog, public', 'plan_cache_mode=force_custom_plan'];
BEGIN
  SELECT p.prosrc, p.proacl, p.proowner INTO STRICT original, previous_acl, previous_owner
  FROM pg_proc p JOIN pg_language l ON p.prolang = l.oid
  WHERE p.oid = target AND l.lanname = 'plpgsql' AND p.provolatile = 's'
    AND NOT p.prosecdef AND p.prokind = 'f' AND p.proretset AND p.proconfig = settings;
  IF md5(original) = expected THEN RETURN; END IF;
  IF md5(original) IS DISTINCT FROM initial THEN
    RAISE EXCEPTION 'Classified reader has changed. Check its current text before patching.';
  END IF;

  -- Leave seller identity, existing rejection rules, ordering and
  -- prices intact. Both sides of the edit are pinned to the entire body.
  replacement := left(original, strpos(original, ' AS driving,') + length(' AS driving,'))
    || $phrases$      -- A listing can have a different explicit asking price in the prose.
      -- Keep the exact conflicting term. Never substitute it for the live ask
      -- or infer another price from a service bill, a deposit or an option.
      coalesce(CASE WHEN strpos(reported.words, '$') > 0 THEN (
        SELECT hit.parts[1]
        FROM regexp_matches(reported.words,
          '(?i)((?:\y(?:asking(?: price)?|priced at|price is) *:? *'
          '[$] *(?:[0-9]{1,3}(?:,[0-9]{3}){1,2}|[0-9]{3,8})(?:[.]00)?'
          '(?: +(?:firm|o[.]?b[.]?o|or best (?:reasonable )?offer))?|'
          '[$] *(?:[0-9]{1,3}(?:,[0-9]{3}){1,2}|[0-9]{3,8})(?:[.]00)?'
          ' +(?:firm|o[.]?b[.]?o|or best (?:reasonable )?offer)))'
          '\y(?![,.][0-9]| +(?:deposit|down|per month)\y)', 'g')
          WITH ORDINALITY AS hit(parts, n)
        WHERE replace(substring(hit.parts[1] FROM '[$] *([0-9,]+)'), ',', '')::numeric <> ep.ad_ask
        ORDER BY hit.n LIMIT 1
      ) END,
        substring(reported.words FROM '(?i)\y(price (?:is )?firm|firm (?:on price|price)|or best offer|o\.?b\.?o|open to offers|no offers|no haggle|(?:not |non[- ]?)?negotiable)\y')) AS terms,
      -- Preserve a literal, bounded quote. A specific unresolved repair can
      -- exclude an ad. A cosmetic or title warning alone stays on the card.
      substring(reported.words FROM '(?i)\y('
        '(?:needs?|will need)(?: *[:-] *| +)'
        '(?:(?:a|some|a few|a couple) +)?'
        '(?:(?:new|small|minor|extensive|little) +)?'
        '(?:(?:front|rear|parking) +)?'
        '(?:tires?|brakes?|brake (?:adjustment|work|pads|lines?|cable)|master cylinder|'
        'clutch|transmission|engine|motor|battery|jump|struts?|suspension bushings?|'
        'heater core(?: replaced)?|dash gauges(?: wired in)?|bed|'
        'step wells(?: (?:and|-) floor patches)?|repairs?|'
        '(?:(?:emissions|engine|body(?: and interior)?|electrical(?: and cosmetic)?) +)?'
        'work|tlc|towed|to be towed)|'
        '(?:(?:front|rear|parking) +)?(?:brakes?|brake lights?|tires?|(?:windshield )?frame|'
        'transfer case|exhaust|clutch|suspension|battery|engine|transmission|heater core)'
        '(?: are older and)? (?:will )?needs? (?:to be )?'
        '(?:attention|fixing|fixed|repair(?: or replacement)?|replaced|replacement|replacing|work)|'
        '(?:oil|coolant|fuel|fluid|transmission|(?:rear )?differential|exhaust(?: manifold)?|'
        '(?:valve cover )?gasket) leaks?|'
        'leaks? (?:a (?:bit of|little) )?(?:oil|fluids?|coolant|fuel)|'
        '(?:assume the )?(?:(?:heater )?core|radiator|transmission|strut|gasket) is leaking|'
        '(?:valve cover )?gasket seeps oil|brakes are (?:a little (?:bit )?)?soft|'
        '(?:seems to )?loses? fuel pressure|fails emissions|'
        '(?:speedometer|odometer|(?:front |rear )?gas tank) (?:just went out|'
        'stopped working|not working|doesn[''’]?t work|does not work)|'
        '(?:just |currently )removed (?:the )?intake manifold(?! and (?:replaced|reinstalled))|'
        'seat[ -]?belt (?:isn[''’]?t|is not) working(?: right now)?|wipers need re-?installation|'
        'windshield is cracked|cracked windshield|(?:leaf spring|(?:one )?leaflet) is broke(?:n)?(?: on the inside)?|'
        '(?:must|should) be (?:towed|trailered)|(?:bad|worn|slipping) (?:clutch|transmission)|'
        'hard to put in gear|clutch is worn|project (?:truck|car|vehicle)|'
        '(?:isn[''’]?t|not|no longer) (?:currently )?(?:running|driving)(?: project(?: truck| vehicle| car)?)?|'
        'running(?: and driving)? project|(?:not|isn[''’]?t) road[ -]?worthy|'
        'prone to stalling|overheats|no brakes|parts only|for parts|non[ -]?running|'
        'does not (?:drive|run|start)'
        ')\y') AS repair,
      coalesce(substring(reported.words FROM '(?i)\y(odometer (?:shows|reads) [0-9,]+ (?:miles )?\(rolled over\))'),
        substring(reported.words FROM '(?i)\y('
        'no title|salvage title|rebuilt title|bill of sale only|not currently registered|'
        '(?:after sitting )?(?:does )?smoke at start[ -]?up(?: and clears out)?|(?:slight )?idle sway'
        ')\y'),
        substring(reported.words FROM '(?i)\y('
        '(?:body(?: and interior)?|interior|paint) (?:(?:is|are) )?rough|'
        '(?:has |has some |a little )?rust (?:on|in) (?:the )?(?:body|frame|floor|rockers?|(?:front |rear )?fenders?)|'
        'has (?:some )?rust'
        ')\y'),
        substring(reported.words FROM '(?i)\y('
        '(?:very )?(?:little|minimal|some) rust(?: spots)?|rusty(?: in spots)?|'
        'tires are old(?: but in good shape)?|(?:age-related |normal )?cosmetic (?:issues|damage|wear)|'
        'seats are not in good shape|no power steering|'
        'needs? (?:new )?paint'
        ')\y')) AS caution,
$phrases$
    || substring(original FROM strpos(original, '      ad.words ~*')
        FOR strpos(original, '    WHERE ep.page_id IS NOT NULL') - strpos(original, '      ad.words ~*'))
    || $mask$    CROSS JOIN LATERAL (
      -- Mask just the denied or completed item, never a whole sentence.
      -- The separator keeps text on opposite sides from forming a quote.
      SELECT regexp_replace(ad.words, '(?i)\y(?:'
        '(?:was|previously|originally|not) (?:(?:asking(?: price)?|priced at|price is) *:? *)?'
        '[$] *[0-9][0-9,.]{1,14}(?: +(?:firm|o[.]?b[.]?o|or best (?:reasonable )?offer))?|'
        '(?:do(?:es)?n[''’]?t|does not|do not|will not|won[''’]?t|no longer|never|not|no)'
        ' (?:(?:currently|really|even) )?(?:needs?|overheats?|leaks?|fails? emissions|lose fuel pressure)|'
        'not (?:a )?(?:bad|slipping|worn) (?:clutch|transmission)|'
        '(?:no|without) (?:(?:visible|known) )?'
        '(?:(?:oil|coolant|transmission|fluid|fuel)(?: leaks?)?|rust(?: on (?:the )?frame)?) (?:or|and) '
        '(?:(?:oil|coolant|transmission|fluid|fuel) leaks?|rust)|'
        '(?:not|isn[''’]?t) a running (?:and driving )?project|'
        '(?:no|never had|without|does not have|doesn[''’]?t have|no longer has|never has|'
        'not|isn[''’]?t|(?<!not |never |n[''’]t )(?:fixed|repaired|resolved|addressed))'
        ' (?:(?:the|a|an|any) )?(?:(?:prior )?(?:signs?|evidence) of )?'
        '(?:(?:visible|known|major|body|frame|surface|small|bad|minor) )?'
        '(?:rust|(?:oil|transmission|fluid|coolant|fuel|exhaust(?: manifold)?|'
        '(?:rear )?differential|(?:valve cover )?gasket) leaks?|'
        'cracked windshield|smoke at start[ -]?up|leaks?|cosmetic (?:damage|wear|issues)|'
        'project|for parts|parts only|salvage title|rebuilt title|'
        'hard to put in gear|prone to stalling)|'
        '(?:oil|transmission|fluid|coolant|fuel|exhaust(?: manifold)?|'
        '(?:rear )?differential|(?:valve cover )?gasket) leaks? '
        '(?:(?:was|were|(?:has|have) (?:already )?been|is) )?(?:(?:now|fully|already) )?'
        '(?:fixed|repaired|resolved|addressed)|'
        '(?<!not |never |n[''’]t )replaced (?:a |the )?cracked windshield|'
        'cracked windshield (?:(?:was|has (?:already )?been|is) )?(?:(?:now|fully|already) )?'
        '(?:fixed|repaired|replaced)|'
        'no (?:title|power steering) (?:issues?|problems?|leaks?)|no brakes (?:needed|issues?)|has (?:a )?rust[ -]free'
        ')\y', '|', 'g') AS words OFFSET 0
    ) reported
$mask$
    || substring(original FROM strpos(original, '    WHERE ep.page_id IS NOT NULL'));
  replacement := replace(replacement,
    '      v.listing_title AS headline,',
    '      s.display_price AS ad_ask, v.listing_title AS headline,');
  -- Denying current operation cannot qualify a driving claim.
  replacement := replace(replacement,
    $from$        AS contradicted$from$,
    $to$        OR ad.words ~* '\yisn[''’]?t (?:currently )?(?:running|driving)\y'
        AS contradicted$to$);
  -- Retain the frequency attached to a first-person driving claim.
  replacement := replace(replacement, '(?: to work| daily| every day)?',
    '(?: to work)?(?: daily| every day| occasionally| every once in a while)?');
  IF md5(replacement) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected repair evidence body';
  END IF;

  EXECUTE replace(pg_get_functiondef(target), original, replacement);
  IF NOT EXISTS (
    SELECT FROM pg_proc p WHERE p.oid = target AND p.prosrc = replacement
      AND p.proconfig = settings AND p.provolatile = 's' AND NOT p.prosecdef
      AND p.proowner = previous_owner AND p.proacl IS NOT DISTINCT FROM previous_acl
  ) THEN RAISE EXCEPTION 'Reader or access changed unexpectedly'; END IF;
END
$patch$;
COMMIT;
