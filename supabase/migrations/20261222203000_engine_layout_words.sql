-- The profile's engine line compares layouts through vehicle_facet_norm('configuration', ...), which read digits only:
-- "V8" and "Inline-6" had a key, "Flat-Six", "Inline-Four" and "W12" had none, so the line said missing. On 2026-12-22,
-- 510 of 2,387 public cars that state an engine (0.5% sample) were in that state. Built on the live definition of
-- 20261222190000; only the configuration arm changes, and every value that had a key keeps it.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_facet_norm(p_kind text, p_value text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  SELECT CASE
    WHEN s IS NULL OR s = '' THEN NULL
    WHEN p_kind = 'text' THEN s
    WHEN p_kind = 'year' THEN substring(s FROM '(?:^|[^0-9])((?:18|19|20)[0-9]{2})(?:$|[^0-9])')
    WHEN p_kind = 'number' THEN to_char(round(substring(s FROM '([0-9]+(?:\.[0-9]+)?)')::numeric, 2), 'FM9999990.00')
    WHEN p_kind = 'displacement' THEN (
      SELECT to_char(round(l, 1), 'FM990.0')
      -- displacement_units_v1. u is s with thousands commas removed and a decimal comma as a point.
      FROM (SELECT CASE
        WHEN u ~ '(^|[^0-9])[1-9]/[1-9][\s-]*(l|liters?|litres?)\y' THEN NULL
        WHEN u ~ '([0-9]\s*|\.[0-9]+-)l\y|[0-9][\s-]*(liters?|litres?)\y'
          THEN substring(u FROM '([0-9]+(?:\.[0-9]+)?)[\s-]*(?:l|liters?|litres?)\y')::numeric
        WHEN u ~ '[0-9]{3,5}[\s-]*(cc|ccm|cm3)\y' THEN substring(u FROM '([0-9]{3,5})[\s-]*(?:cc|ccm|cm3)\y')::numeric / 1000
        WHEN u ~ '(^|[^0-9.])[1-9][0-9]{2}[\s-]*(ci|cid|cui|cubic)\y'
          THEN substring(u FROM '(?:^|[^0-9.])([1-9][0-9]{2})[\s-]*(?:ci|cid|cui|cubic)\y')::numeric * 0.016387064
        WHEN u ~ '\y(miles?|produced|built)\y' AND u !~ '\yv.?(6|8|10|12)\y|(^|[^0-9.])[1-9][0-9]{2}/[0-9]{3}\y' THEN NULL
        WHEN u ~ '(^|[^0-9.])[1-9][0-9]{2}($|[^0-9])'
          THEN substring(u FROM '(?:^|[^0-9.])([1-9][0-9]{2})(?:$|[^0-9])')::numeric * 0.016387064
        WHEN u ~ '^[0-9]{1,2}(\.[0-9]+)?$' THEN u::numeric
      END AS l
      FROM (SELECT regexp_replace(regexp_replace(s, '([0-9]),([0-9]{3})(?![0-9])', '\1\2', 'g'),
                                  '([0-9]),([0-9])(?![0-9])', '\1.\2', 'g') AS u) c) x
      WHERE l BETWEEN 0.3 AND 15)
    WHEN p_kind = 'transmission_type' THEN CASE
      WHEN s ~ '(\ycvt\y|continuously variable)' THEN 'cvt'
      WHEN s ~ '(auto|turbo.?hydra|\yth.?[0-9]{3}|powerglide|torqueflite|cruise.?o|\y[0-9]l[0-9]{2}e?\y|\ya/?t\y)' THEN 'automatic'
      -- dual_clutch_comparison_v1. Only a complete gearbox designation.
      WHEN translate(s, '‐‑–', '---') ~ (
        '^(?:(?:graziano|tremec|getrag|zf) )?' ||
        '(?:(?:[4-9]|10|four|five|six|seven|eight|nine|ten)[ -]speed )?' ||
        '(?:(?:m[ -]?dct|dct|dsg|pdk)(?: dual[ -]clutch)?|(?:f1 )?dual[ -]clutch)' ||
        '(?: transmission| transaxle| gearbox)?$') THEN 'automatic'
      WHEN s ~ '(manual|stick|[0-9].?speed|(three|four|five|six).?speed|muncie|saginaw|\yt.?10\y|borg|tremec|getrag|\ym/?t\y)' THEN 'manual'
      END
    WHEN p_kind = 'layout' THEN CASE
      WHEN s ~ '(4wd|4x4|four.?wheel)' THEN '4WD'
      WHEN s ~ '(awd|all.?wheel)' THEN 'AWD'
      WHEN s ~ '(fwd|front.?wheel)' THEN 'FWD'
      WHEN s ~ '(rwd|rear.?wheel)' THEN 'RWD'
      WHEN s ~ '(2wd|4x2|two.?wheel)' THEN '2WD'
      END
    WHEN p_kind = 'axle_type' THEN coalesce(public.axle_type_from_words(s), s)
    WHEN p_kind = 'configuration' THEN CASE
      WHEN s ~ 'rotary' THEN 'rotary'
      WHEN s ~ '\yv.?(4|6|8|10|12|16)\y' THEN 'V' || substring(s FROM '\yv.?(4|6|8|10|12|16)\y')
      WHEN s ~ '\y(flat|h|boxer).?(4|6|12)\y' THEN 'H' || substring(s FROM '\y(?:flat|h|boxer).?(4|6|12)\y')
      WHEN s ~ '\y(i|l|inline|straight).?(3|4|5|6|8)\y' THEN 'I' || substring(s FROM '\y(?:i|l|inline|straight).?(3|4|5|6|8)\y')
      -- configuration_words_v1. A layout written in words ("3.6-Liter Flat-Six", "Inline-Four"), and a W engine.
      WHEN s ~ '\yw-?(8|12|16)\y' THEN 'W' || substring(s FROM '\yw-?(8|12|16)\y')
      WHEN s ~ '\y(?:v)[\s-]{0,3}(?:three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'
        THEN 'V' || (array[3,4,5,6,8,10,12,16])[array_position(array['three','four','five','six','eight','ten','twelve','sixteen'],
               substring(s FROM '\y(?:v)[\s-]{0,3}(three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'))]
      WHEN s ~ '\y(?:flat|boxer|opposed)[\s-]{0,3}(?:three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'
        THEN 'H' || (array[3,4,5,6,8,10,12,16])[array_position(array['three','four','five','six','eight','ten','twelve','sixteen'],
               substring(s FROM '\y(?:flat|boxer|opposed)[\s-]{0,3}(three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'))]
      WHEN s ~ '\y(?:inline|straight|slant)[\s-]{0,3}(?:three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'
        THEN 'I' || (array[3,4,5,6,8,10,12,16])[array_position(array['three','four','five','six','eight','ten','twelve','sixteen'],
               substring(s FROM '\y(?:inline|straight|slant)[\s-]{0,3}(three|four|five|six|eight|ten|twelve|sixteen)\y(?![\s-]*(?:speed|door|barrel|wheel|main))'))]
      END
    WHEN p_kind = 'ratio' THEN to_char(round(substring(s FROM '([0-9]+\.[0-9]+)')::numeric, 2), 'FM990.00')
    WHEN p_kind = 'tire_diameter_in' THEN CASE
      WHEN s ~ '[0-9]{3}/[0-9]{2}\s*z?r?\s*-?\s*[0-9]{2}' THEN to_char(round(
        substring(s FROM '[0-9]{3}/[0-9]{2}\s*z?r?\s*-?\s*([0-9]{2})')::numeric
        + 2 * substring(s FROM '([0-9]{3})/[0-9]{2}')::numeric * substring(s FROM '[0-9]{3}/([0-9]{2})')::numeric / 100 / 25.4, 1), 'FM990.0')
      WHEN s ~ '^\s*[0-9]{2}(\.[0-9])?\s*x' THEN to_char(substring(s FROM '^\s*([0-9]{2}(?:\.[0-9])?)\s*x')::numeric, 'FM990.0')
      END
    END
  FROM (SELECT lower(regexp_replace(btrim(p_value), '\s+', ' ', 'g'))) AS t(s)
$function$;
