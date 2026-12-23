-- Restore the checked search reader, including its custom plan.
-- Reader only. No listing, feed, saved search, access or price changes.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '9s';

DO $patch$
DECLARE
  target regprocedure := 'public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean)'::regprocedure;
  initial constant text := 'f17d6537652bf3a39c703b21aa7e9929';
  expected constant text := '516ca07eb33c90f0788cef54a59cab36';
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
    || $phrases$      substring(ad.words FROM '(?i)\y(price (?:is )?firm|firm (?:on price|price)|or best offer|o\.?b\.?o|open to offers|no offers|no haggle|(?:not |non[- ]?)?negotiable)\y') AS terms,
      -- Strip the negation with the verb so a later positive "needs" still wins.
      substring(regexp_replace(ad.words,
        '\y(?:do(?:es)?n[''’]?t|does not|do not|will not|won[''’]?t|no longer|never) (?:currently )?needs?\y',
        '', 'gi') FROM '(?i)\y((?:needs?|will need) (?:some |a |new |front |rear |a new )?(?:tires?|brakes?|brake (?:adjustment|work|pads)|master cylinder|clutch|transmission|engine|motor|battery|work|tlc|towed|to be towed)|(?:must|should) be (?:towed|trailered)|(?:bad|worn|slipping) (?:clutch|transmission)|hard to put in gear|clutch is worn|project (?:truck|car|vehicle)|(?:not |isn[''’]?t )road[ -]?worthy|prone to stalling|overheats|no brakes|parts only|for parts|non[ -]?running|does not (?:drive|run|start))\y') AS repair,
      substring(ad.words FROM '(?i)\y((?:body|interior|paint) (?:is )?rough|has (?:some )?rust|rust (?:on|in) (?:the )?(?:body|frame|floor|rockers?|fenders?)|no title|salvage title|rebuilt title|bill of sale only|needs paint)\y') AS caution,
$phrases$
    || substring(original FROM strpos(original, '      ad.words ~*')
        FOR strpos(original, '    CROSS JOIN LATERAL (
      -- Mask just') - strpos(original, '      ad.words ~*'))
    || substring(original FROM strpos(original, '    WHERE ep.page_id IS NOT NULL'));
  replacement := replace(replacement,
    '      s.display_price AS ad_ask, v.listing_title AS headline,',
    '      v.listing_title AS headline,');
  -- Denying current operation cannot qualify a driving claim.
  replacement := replace(replacement,
    $from$        OR ad.words ~* '\yisn[''’]?t (?:currently )?(?:running|driving)\y'
        AS contradicted$from$,
    $to$        AS contradicted$to$);
  -- Retain the frequency attached to a first-person driving claim.
  replacement := replace(replacement, '(?: to work)?(?: daily| every day| occasionally| every once in a while)?',
    '(?: to work| daily| every day)?');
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
