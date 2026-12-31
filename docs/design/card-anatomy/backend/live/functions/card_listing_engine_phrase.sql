-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_listing_engine_phrase(p_text text, p_model text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
  WITH m AS (
    SELECT n, btrim(regexp_replace(x[1], '\s+', ' ', 'g')) AS phrase
      FROM regexp_matches(left(p_text, 32000),
             '(?:^|[^0-9.$-])((?:[1-9]\.[0-9])[\s-]?(?:l|liter|litre|ltr)\y(?:\s?v-?(?:6|8|10|12)\y|\s?i-?[46]\y)?|(?:[1-9]\.[0-9])\s?v-?(?:6|8|10|12)\y|[2-4][0-9]{2}\s?(?:ci|cid)\y|[2-4][0-9]{2}\s?v-?8\y)',
             'gi') WITH ORDINALITY AS r(x, n)
  ), l AS (
    SELECT n, phrase,
           CASE WHEN phrase ~ '^[1-9]\.[0-9]' THEN substring(phrase FROM '^([1-9]\.[0-9])')::numeric
                ELSE round(substring(phrase FROM '^([2-4][0-9]{2})')::numeric * 0.016387, 1) END AS liters
      FROM m
     -- A three-digit number that is the model's own ("LS 400", "F-350", "3500") is a model name, not cubic inches.
     WHERE NOT (phrase ~ '^[2-4][0-9]{2}' AND coalesce(p_model, '') LIKE '%' || substring(phrase FROM '^([2-4][0-9]{2})') || '%')
  )
  SELECT CASE WHEN count(*) > 0 AND max(liters) - min(liters) <= 0.15
              THEN jsonb_build_object('phrase', (array_agg(phrase ORDER BY n))[1],
                                      'liters', (array_agg(liters ORDER BY n))[1]) END
    FROM l;
$function$
