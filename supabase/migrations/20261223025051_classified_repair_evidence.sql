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
  expected constant text := '2c66e9ce263e603aef5929ef0c4e90e3';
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

  -- Leave seller identity, contradictory driving evidence, ordering and
  -- prices intact. Both sides of the edit are pinned to the entire body.
  replacement := left(original, strpos(original, '      -- Strip the negation') - 1)
    || $phrases$      -- Preserve a literal, bounded quote. A specific unresolved repair can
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
        '(?:must|should) be (?:towed|trailered)|(?:bad|worn|slipping) (?:clutch|transmission)|'
        'hard to put in gear|clutch is worn|project (?:truck|car|vehicle)|'
        'running(?: and driving)? project|(?:not|isn[''’]?t) road[ -]?worthy|'
        'prone to stalling|overheats|no brakes|parts only|for parts|non[ -]?running|'
        'does not (?:drive|run|start)'
        ')\y') AS repair,
      substring(reported.words FROM '(?i)\y('
        '(?:body(?: and interior)?|interior|paint) (?:(?:is|are) )?rough|'
        '(?:has (?:some )?)?rust (?:on|in) (?:the )?(?:body|frame|floor|rockers?|fenders?)|'
        'has (?:some )?rust|no title|salvage title|rebuilt title|bill of sale only|'
        'needs? (?:new )?paint'
        ')\y') AS caution,
$phrases$
    || substring(original FROM strpos(original, '      ad.words ~*')
        FOR strpos(original, '    WHERE ep.page_id IS NOT NULL') - strpos(original, '      ad.words ~*'))
    || $mask$    CROSS JOIN LATERAL (
      -- Mask just the denied or completed item, never a whole sentence.
      -- The separator keeps text on opposite sides from forming a quote.
      SELECT regexp_replace(ad.words, '(?i)\y(?:'
        '(?:do(?:es)?n[''’]?t|does not|do not|will not|won[''’]?t|no longer|never|not|no)'
        ' (?:(?:currently|really|even) )?(?:needs?|overheats?|leaks?|fails? emissions|lose fuel pressure)|'
        'not (?:a )?(?:bad|slipping|worn) (?:clutch|transmission)|'
        '(?:no|without) (?:(?:visible|known) )?'
        '(?:(?:oil|coolant|transmission|fluid|fuel)(?: leaks?)?|rust(?: on (?:the )?frame)?) (?:or|and) '
        '(?:(?:oil|coolant|transmission|fluid|fuel) leaks?|rust)|'
        '(?:no|never had|without|does not have|doesn[''’]?t have|no longer has|never has|'
        'not|isn[''’]?t|(?<!not |never |n[''’]t )(?:fixed|repaired|resolved|addressed))'
        ' (?:(?:the|a|an|any) )?(?:(?:prior )?(?:signs?|evidence) of )?'
        '(?:(?:visible|known|major|body|frame|surface|small|bad|minor) )?'
        '(?:rust|(?:oil|transmission|fluid|coolant|fuel|exhaust(?: manifold)?|'
        '(?:rear )?differential|(?:valve cover )?gasket) leaks?|'
        'leaks?|(?:running (?:and driving )?)?project|for parts|parts only|salvage title|rebuilt title|'
        'hard to put in gear|prone to stalling)|'
        '(?:oil|transmission|fluid|coolant|fuel|exhaust(?: manifold)?|'
        '(?:rear )?differential|(?:valve cover )?gasket) leaks? '
        '(?:(?:was|were|(?:has|have) (?:already )?been|is) )?(?:(?:now|fully|already) )?'
        '(?:fixed|repaired|resolved|addressed)|'
        'no title (?:issues?|problems?)|no brakes (?:needed|issues?)|has (?:a )?rust[ -]free'
        ')\y', '|', 'g') AS words OFFSET 0
    ) reported
$mask$
    || substring(original FROM strpos(original, '    WHERE ep.page_id IS NOT NULL'));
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
