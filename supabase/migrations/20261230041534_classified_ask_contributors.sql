-- Only a contributing source can deduct its own asking price. A possible cross-list
-- still withholds the group because the historical value is not available by ID.
-- No replay. The existing fold keeps the current source, time and admission rules.
-- Undo with supabase/rollbacks/20261230041534_classified_ask_contributors_down.sql
-- Contract: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $guard$
DECLARE
  target constant regprocedure := 'public.classified_asks_live_compute(uuid[])';
  src text;
  settings jsonb;
  definition text;
  dialect name;
  expected text;
  revised text;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc', pg_get_functiondef(p.oid), l.lanname
    INTO STRICT src, settings, definition, dialect
    FROM pg_proc p JOIN pg_language l ON l.oid=p.prolang
    WHERE p.oid=target AND p.provolatile='s' AND NOT p.prosecdef AND p.proretset
      AND p.prorettype='public.classified_asks_live'::regtype AND pg_get_userbyid(p.proowner)='postgres';

  -- The live PL/pgSQL reader detoasts metadata once. The migration chain's SQL
  -- reader has the same calculation. Keep each body and all attributes intact.
  IF dialect='plpgsql' THEN
    IF md5(src)='4b6b70ba0f80feb185ff61d013ad9fb1' THEN RETURN; END IF;
    IF md5(src)='01a80bd709db508be51b5413a0b08087' THEN expected := '4b6b70ba0f80feb185ff61d013ad9fb1'; END IF;
  ELSIF dialect='sql' THEN
    IF md5(src)='2acb54542db41d79cb7210cb262ca507' THEN RETURN; END IF;
    IF md5(src)='aa84707bba09de118a6741dbcd273c00' THEN expected := '2acb54542db41d79cb7210cb262ca507'; END IF;
  END IF;
  IF expected IS NULL THEN RAISE EXCEPTION 'Unexpected definition of %', target; END IF;

  revised := replace(src,
    $old$        -- An eBay listing is never that row. If another source may have included this
        -- vehicle we cannot remove its unknown historical price from the sorted array.
        WHEN fa.as_of IS NOT NULL AND s.source_platform='ebay_motors' THEN$old$,
    $new$        -- A listing outside those sources is never that row. Preserve the full count,
        -- or hold the comparison if this vehicle might be present through another ad.
        WHEN fa.as_of IS NOT NULL
         AND s.source_platform NOT IN ('craigslist','ksl','facebook_marketplace') THEN$new$);
  IF md5(revised)<>expected THEN RAISE EXCEPTION 'Unexpected edit to %', target; END IF;
  EXECUTE replace(definition,src,revised);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=revised
                 AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected result or metadata change on %', target;
  END IF;
END
$guard$;

COMMIT;
