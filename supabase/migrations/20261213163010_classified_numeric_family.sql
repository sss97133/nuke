-- Keep contradictory model families out of passive comparisons. Preserve all inventory.
-- Contract: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target regprocedure := 'public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='72fb6a57bc3ac16a6e9660945119a019' THEN RETURN; END IF;
  replacement := replace(src,$was$  -- A displayed low ask goes dark as soon as any of its evidence expires.$was$,$now$  -- Numeric families can absorb a van by alias, or a different series by
  -- a longer trim phrase. Require model evidence before recommending one.
  -- No second vehicle lookup and no claim that the comparison set is pure.
  IF (CASE
    WHEN lower(btrim(card->>'make'))='porsche' AND btrim(pos->>'family')='911'
      THEN (card->>'model') ~* '^[[:space:]]*(porsche[[:space:]]+)?911\M'
    WHEN lower(btrim(card->>'make'))='ram' AND btrim(pos->>'family')='1500'
      THEN (card->>'model') ~* '^[[:space:]]*(ram[[:space:]-]+)?1500\M'
    WHEN lower(btrim(card->>'make'))='ford' AND btrim(pos->>'family') ~* '^f[ -]?[1-6]50$'
      THEN substring(lower(card->>'model') from '^[[:space:]]*(?:ford[[:space:]]+)?(?:super[[:space:]-]*duty[[:space:]-]+)?f[[:space:]-]*([1-6]50)\M')
        = right(btrim(pos->>'family'),3)
    ELSE true
  END) IS NOT TRUE THEN
    RETURN NULL;
  END IF;
  -- A displayed low ask goes dark as soon as any of its evidence expires.$now$);
  IF md5(src)<>'775791b81f1fea04fe28434d3780b681' OR md5(replacement)<>'72fb6a57bc3ac16a6e9660945119a019' THEN
    RAISE EXCEPTION 'Unexpected definition of %',target;
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
