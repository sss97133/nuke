-- card_listing_specs: `tr := tr || 'CVT'` appended an untyped literal to a text[] and raised "malformed array literal" on any listing that
-- states a CVT, which aborted the fold batch holding it. The literal is now cast to text (the drivetrain append is cast too).
-- Tables touched: none. Functions: replaced card_listing_specs.
BEGIN;
CREATE OR REPLACE FUNCTION public.card_listing_specs(p_text text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  -- Explicit statements in a listing's own description only; nothing is inferred from make, model or trim.
  -- A field is returned only when every statement of it in the text names the same value and none is hedged.
  hedge CONSTANT text := '(believed|reportedly|reported|said to|claimed|supposedly|presumably|possibly|probably|apparently|assumed|unconfirmed|purported|rumou?red|thought to|may have|may be|might|appears? to|originally|formerly|previously|replaced|swapped|swap|converted|conversion|upgraded|optional|available|offered|came with|could|can be|no longer|non-original|not original|unknown|unsure|not sure|similar|compared|versus|\mvs\M)';
  num CONSTANT text := '(?:four|six|eight|ten|twelve|3|4|5|6|8|10|12|16)';
  s text; hedged boolean; m text[]; w text;
  eng text[] := '{}'; tr text[] := '{}'; dr text[] := '{}'; cy int[] := '{}';
  bad_eng boolean := false; bad_tr boolean := false; bad_dr boolean := false; bad_cy boolean := false;
  cfg text; n int; disp text;
BEGIN
  IF p_text IS NULL OR length(p_text) < 40 THEN RETURN '{}'::jsonb; END IF;
  FOR s IN SELECT regexp_split_to_table(left(regexp_replace(regexp_replace(left(p_text, 40000), '<[^>]{0,250}>|\{[^{}]*\}', ' ', 'g'), '&#?[a-z0-9]+;', ' ', 'gi'), 10000), '[.!?]+[ \t]+|[\r\n]+|[;|]| +(?=[A-Z][A-Za-z]+(?: [A-Za-z]+){0,2} ?: )') LOOP
    hedged := false;
    -- engine: displacement plus configuration ("5.7L V8", "2.4-liter DOHC inline-four", "350ci V8")
    FOR m IN SELECT regexp_matches(s, '([0-9]\.[0-9]) ?-? ?(?:l|liter|litre)\M(?:[ -]+[A-Za-z0-9]+){0,3}?[ -]+(V ?-?(?:4|6|8|10|12|16)|flat[ -]?' || num || '|inline[ -]?' || num || '|straight[ -]?' || num || '|I-?(?:3|4|5|6))\M', 'gi') LOOP
      cfg := lower(regexp_replace(m[2], '[ -]', '', 'g')); disp := m[1] || 'L';
      n := CASE WHEN cfg ~ '(sixteen|16)$' THEN 16 WHEN cfg ~ '(four|4)$' THEN 4 WHEN cfg ~ '(six|6)$' THEN 6 WHEN cfg ~ '(eight|8)$' THEN 8 WHEN cfg ~ '(ten|10)$' THEN 10 WHEN cfg ~ '(twelve|12)$' THEN 12 WHEN cfg ~ '(three|3)$' THEN 3 WHEN cfg ~ '(five|5)$' THEN 5 END;
      IF hedged THEN bad_eng := true; bad_cy := true; ELSE
        eng := eng || (disp || ' ' || CASE WHEN cfg ~ '^v' THEN 'V' || n WHEN cfg ~ '^flat' THEN 'Flat-' || n ELSE 'Inline-' || n END);
        cy := cy || n;
      END IF;
    END LOOP;
    FOR m IN SELECT regexp_matches(s, '([0-9]{3}) ?(?:ci|cid|cu\.? ?in|cubic[ -]inch(?:es)?)\M(?:[ -]+[A-Za-z0-9]+){0,4}?[ -]+(V ?-?(?:6|8|10|12)|flat[ -]?(?:four|six|eight|4|6|8)|inline[ -]?(?:four|six|eight|4|6|8)|straight[ -]?(?:six|eight|6|8))\M', 'gi') LOOP
      cfg := lower(regexp_replace(m[2], '[ -]', '', 'g'));
      n := CASE WHEN cfg ~ '(four|4)$' THEN 4 WHEN cfg ~ '(six|6)$' THEN 6 WHEN cfg ~ '(eight|8)$' THEN 8 WHEN cfg ~ '(ten|10)$' THEN 10 WHEN cfg ~ '(twelve|12)$' THEN 12 END;
      IF hedged THEN bad_eng := true; bad_cy := true; ELSE
        eng := eng || (m[1] || 'ci ' || CASE WHEN cfg ~ '^v' THEN 'V' || n WHEN cfg ~ '^flat' THEN 'Flat-' || n ELSE 'Inline-' || n END);
        cy := cy || n;
      END IF;
    END LOOP;
    -- cylinders on their own: "6-cylinder", "V8"
    FOR m IN SELECT regexp_matches(s, '\m(3|4|5|6|8|10|12|three|four|five|six|eight|ten|twelve)[ -]cylinder\M', 'gi') LOOP
      n := CASE lower(m[1]) WHEN 'three' THEN 3 WHEN 'four' THEN 4 WHEN 'five' THEN 5 WHEN 'six' THEN 6 WHEN 'eight' THEN 8 WHEN 'ten' THEN 10 WHEN 'twelve' THEN 12 ELSE m[1]::int END;
      IF hedged THEN bad_cy := true; ELSE cy := cy || n; END IF;
    END LOOP;
    FOR m IN SELECT regexp_matches(s, '\mV-?(6|8|10|12)\M', 'g') LOOP
      IF hedged THEN bad_cy := true; ELSE cy := cy || m[1]::int; END IF;
    END LOOP;
    -- transmission: speeds plus type ("4-speed manual", "six-speed automatic"), or CVT
    FOR m IN SELECT regexp_matches(s, '\m([2-9]|10|two|three|four|five|six|seven|eight|nine|ten)[ -]?speed(?:[ -]+[A-Za-z]+){0,2}?[ -]+(manual|automatic|dual[ -]clutch|sequential)\M', 'gi') LOOP
      n := CASE lower(m[1]) WHEN 'two' THEN 2 WHEN 'three' THEN 3 WHEN 'four' THEN 4 WHEN 'five' THEN 5 WHEN 'six' THEN 6 WHEN 'seven' THEN 7 WHEN 'eight' THEN 8 WHEN 'nine' THEN 9 WHEN 'ten' THEN 10 ELSE m[1]::int END;
      IF hedged THEN bad_tr := true; ELSE
        tr := tr || (n || '-Speed ' || CASE WHEN lower(m[2]) ~ 'dual' THEN 'Dual-Clutch' ELSE initcap(lower(m[2])) END);
      END IF;
    END LOOP;
    FOR m IN SELECT regexp_matches(s, '\m(CVT|continuously variable transmission)\M', 'gi') LOOP
      IF hedged THEN bad_tr := true; ELSE tr := tr || 'CVT'::text; END IF;
    END LOOP;
    -- drivetrain
    FOR m IN SELECT regexp_matches(s, '\m(rear|front|all|four)[ -]wheel[ -]drive\M|\m(RWD|FWD|AWD|4WD|4[x×]4)\M', 'gi') LOOP
      w := lower(coalesce(m[1], m[2]));
      IF hedged THEN bad_dr := true; ELSE
        dr := dr || (CASE WHEN w IN ('rear', 'rwd') THEN 'RWD' WHEN w IN ('front', 'fwd') THEN 'FWD' WHEN w IN ('all', 'awd') THEN 'AWD' ELSE '4WD' END)::text;
      END IF;
    END LOOP;
    -- hedge proximity: a hedge word within 50 characters before or 30 after any statement disqualifies that field
    FOR w, cfg IN SELECT * FROM (VALUES
      ('eng', '([0-9]\.[0-9]) ?-? ?(?:l|liter|litre)\M(?:[ -]+[A-Za-z0-9]+){0,3}?[ -]+(?:V ?-?(?:4|6|8|10|12|16)|flat[ -]?' || num || '|inline[ -]?' || num || '|straight[ -]?' || num || '|I-?(?:3|4|5|6))\M'),
      ('eng', '([0-9]{3}) ?(?:ci|cid|cu\.? ?in|cubic[ -]inch(?:es)?)\M(?:[ -]+[A-Za-z0-9]+){0,4}?[ -]+(?:V ?-?(?:6|8|10|12)|flat[ -]?(?:four|six|eight|4|6|8)|inline[ -]?(?:four|six|eight|4|6|8)|straight[ -]?(?:six|eight|6|8))\M'),
      ('cy', '\m(?:3|4|5|6|8|10|12|three|four|five|six|eight|ten|twelve)[ -]cylinder\M'),
      ('cy', '\mV-?(?:6|8|10|12)\M'),
      ('tr', '\m(?:[2-9]|10|two|three|four|five|six|seven|eight|nine|ten)[ -]?speed(?:[ -]+[A-Za-z]+){0,2}?[ -]+(?:manual|automatic|dual[ -]clutch|sequential)\M'),
      ('tr', '\m(?:CVT|continuously variable transmission)\M'),
      ('dr', '\m(?:rear|front|all|four)[ -]wheel[ -]drive\M|\m(?:RWD|FWD|AWD|4WD|4[x×]4)\M')) AS c(f, re) LOOP
      IF s ~* cfg THEN
        FOR m IN SELECT regexp_matches(s, '(.{0,50})(?:' || cfg || ')(.{0,30})', 'gi') LOOP
          IF (m[1] || ' ' || m[array_upper(m, 1)]) ~* hedge THEN
            IF w = 'eng' THEN bad_eng := true; bad_cy := true; ELSIF w = 'cy' THEN bad_cy := true; ELSIF w = 'tr' THEN bad_tr := true; ELSE bad_dr := true; END IF;
          END IF;
        END LOOP;
      END IF;
    END LOOP;
  END LOOP;
  RETURN jsonb_strip_nulls(jsonb_build_object(
    'engine', CASE WHEN NOT bad_eng AND (SELECT count(DISTINCT x) FROM unnest(eng) x) = 1 THEN eng[1] END,
    'cylinders', CASE WHEN NOT bad_cy AND (SELECT count(DISTINCT x) FROM unnest(cy) x) = 1 THEN cy[1] END,
    'transmission', CASE WHEN NOT bad_tr AND (SELECT count(DISTINCT x) FROM unnest(tr) x) = 1 THEN tr[1] END,
    'drivetrain', CASE WHEN NOT bad_dr AND (SELECT count(DISTINCT x) FROM unnest(dr) x) = 1 THEN dr[1] END));
END
$function$;
COMMIT;
