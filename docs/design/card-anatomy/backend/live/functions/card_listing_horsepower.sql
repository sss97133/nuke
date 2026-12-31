-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_listing_horsepower(p_text text)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- Only horsepower the listing itself states as the engine's rating. No inference from displacement, no estimates.
  --  (a) "... was factory rated at 278 horsepower", "was rated at 305 horsepower and 410 lb-ft" (auction write-up wording)
  --  (b) a spec line "Engine: 454-450 HP", "Engine: 389/360 hp Tri-Power", "Engine: 3.2, in line 6 cylinder, 240hp"
  --  (c) a tank-sticker style "427CI/400HP"
  -- A figure counts only when every statement of these forms in the text names the same number (30..1500);
  -- "estimated", "reported", "approximately", "about", "claimed" and "~" before the number disqualify that statement.
  -- Fast-path guard: skip 3 full-text regexp_matches when p_text is NULL or contains neither hp nor horsepower.
  WITH inp AS (
    SELECT p_text AS txt
    WHERE p_text IS NOT NULL AND p_text ~* '(?:hp|horsepower)'
  ), s AS (
    SELECT m[1] AS pre, m[2]::int AS hp FROM inp, regexp_matches(inp.txt,
      '(.{0,40}?)\mrated (?:at|to|output of) (?:approximately |about |roughly )?([0-9]{2,4}) ?(?:hp|bhp|horsepower)\M', 'gi') AS m
    UNION ALL
    SELECT m[1], m[2]::int FROM inp, regexp_matches(inp.txt,
      '(.{0,0})\mEngine: ?[^\n:]{0,40}?[^0-9.]([0-9]{2,4}) ?(?:hp|bhp)\M', 'gi') AS m
    UNION ALL
    SELECT m[1], m[2]::int FROM inp, regexp_matches(inp.txt,
      '(.{0,0})\m[0-9]{3} ?(?:ci|cid|cu\.? ?in)/([0-9]{2,4}) ?hp\M', 'gi') AS m
  ), ok AS (
    SELECT hp FROM s WHERE hp BETWEEN 30 AND 1500 AND pre !~* '(estimat|report|approx|about|claim|roughly|~)'
  ), n AS (SELECT count(DISTINCT hp) AS d, min(hp) AS hp FROM ok), bad AS (
    SELECT count(*) AS b FROM s WHERE NOT (hp BETWEEN 30 AND 1500 AND pre !~* '(estimat|report|approx|about|claim|roughly|~)')
  )
  SELECT CASE WHEN n.d = 1 AND bad.b = 0 THEN n.hp END FROM n, bad
$function$
