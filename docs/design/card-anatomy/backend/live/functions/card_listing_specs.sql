-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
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
  re_eng1 CONSTANT text := '([0-9]\.[0-9]) ?-? ?(?:l|liter|litre)\M(?:[ -]+[A-Za-z0-9]+){0,3}?[ -]+(V ?-?(?:4|6|8|10|12|16)|flat[ -]?' || num || '|inline[ -]?' || num || '|straight[ -]?' || num || '|I-?(?:3|4|5|6))\M';
  re_eng2 CONSTANT text := '([0-9]{3}) ?(?:ci|cid|cu\.? ?in|cubic[ -]inch(?:es)?)\M(?:[ -]+[A-Za-z0-9]+){0,4}?[ -]+(V ?-?(?:6|8|10|12)|flat[ -]?(?:four|six|eight|4|6|8)|inline[ -]?(?:four|six|eight|4|6|8)|straight[ -]?(?:six|eight|6|8))\M';
  re_cy1  CONSTANT text := '\m(3|4|5|6|8|10|12|three|four|five|six|eight|ten|twelve)[ -]cylinder\M';
  re_cy2  CONSTANT text := '\mV-?(6|8|10|12)\M';
  re_tr1  CONSTANT text := '\m([2-9]|10|two|three|four|five|six|seven|eight|nine|ten)[ -]?speed(?:[ -]+[A-Za-z]+){0,2}?[ -]+(manual|automatic|dual[ -]clutch|sequential)\M';
  re_tr2  CONSTANT text := '\m(CVT|continuously variable transmission)\M';
  re_dr1  CONSTANT text := '\m(rear|front|all|four)[ -]wheel[ -]drive\M|\m(RWD|FWD|AWD|4WD|4[x×]4)\M';
  re_any  CONSTANT text := '(?:[0-9]\.[0-9]|[0-9]{3} ?(?:ci|cid|cu|cubic)|cylinder|speed|\m(?:cvt|continuously variable|rwd|fwd|awd|4wd|4[x×]4)\M|wheel[ -]drive|\mV-?(?:6|8|10|12)\M)';
  v_clean text;
  s text; m text[]; w text;
  eng text[] := '{}'; tr text[] := '{}'; dr text[] := '{}'; cy int[] := '{}';
  bad_eng boolean := false; bad_tr boolean := false; bad_dr boolean := false; bad_cy boolean := false;
  m_eng1 boolean; m_eng2 boolean; m_cy1 boolean; m_cy2 boolean; m_tr1 boolean; m_tr2 boolean; m_dr1 boolean;
  cfg text; n int; disp text;
BEGIN
  IF p_text IS NULL OR length(p_text) < 40 THEN RETURN '{}'::jsonb; END IF;
  v_clean := left(p_text, 40000);
  IF strpos(v_clean, '<') > 0 OR strpos(v_clean, '{') > 0 THEN
    v_clean := regexp_replace(v_clean, '<[^>]{0,250}>|\{[^{}]*\}', ' ', 'g');
  END IF;
  IF strpos(v_clean, '&') > 0 THEN
    v_clean := regexp_replace(v_clean, '&#?[a-z0-9]+;', ' ', 'gi');
  END IF;
  v_clean := left(v_clean, 10000);

  IF v_clean !~* re_any THEN
    RETURN '{}'::jsonb;
  END IF;

  FOR s IN SELECT regexp_split_to_table(v_clean, '[.!?]+[ \t]+|[\r\n]+|[;|]| +(?=[A-Z][A-Za-z]+(?: [A-Za-z]+){0,2} ?: )') LOOP
    CONTINUE WHEN length(s) < 2 OR s !~* re_any;
    m_eng1 := false; m_eng2 := false; m_cy1 := false; m_cy2 := false; m_tr1 := false; m_tr2 := false; m_dr1 := false;

    IF strpos(s, '.') > 0 AND s ~* re_eng1 THEN
      m_eng1 := true;
      FOR m IN SELECT regexp_matches(s, re_eng1, 'gi') LOOP
        cfg := lower(regexp_replace(m[2], '[ -]', '', 'g')); disp := m[1] || 'L';
        n := CASE WHEN cfg ~ '(sixteen|16)$' THEN 16 WHEN cfg ~ '(four|4)$' THEN 4 WHEN cfg ~ '(six|6)$' THEN 6 WHEN cfg ~ '(eight|8)$' THEN 8 WHEN cfg ~ '(ten|10)$' THEN 10 WHEN cfg ~ '(twelve|12)$' THEN 12 WHEN cfg ~ '(three|3)$' THEN 3 WHEN cfg ~ '(five|5)$' THEN 5 END;
        eng := eng || (disp || ' ' || CASE WHEN cfg ~ '^v' THEN 'V' || n WHEN cfg ~ '^flat' THEN 'Flat-' || n ELSE 'Inline-' || n END);
        cy := cy || n;
      END LOOP;
    END IF;

    IF s ~* '[0-9]{3} ?(?:ci|cu)' AND s ~* re_eng2 THEN
      m_eng2 := true;
      FOR m IN SELECT regexp_matches(s, re_eng2, 'gi') LOOP
        cfg := lower(regexp_replace(m[2], '[ -]', '', 'g'));
        n := CASE WHEN cfg ~ '(four|4)$' THEN 4 WHEN cfg ~ '(six|6)$' THEN 6 WHEN cfg ~ '(eight|8)$' THEN 8 WHEN cfg ~ '(ten|10)$' THEN 10 WHEN cfg ~ '(twelve|12)$' THEN 12 END;
        eng := eng || (m[1] || 'ci ' || CASE WHEN cfg ~ '^v' THEN 'V' || n WHEN cfg ~ '^flat' THEN 'Flat-' || n ELSE 'Inline-' || n END);
        cy := cy || n;
      END LOOP;
    END IF;

    IF s ~* 'cylinder' AND s ~* re_cy1 THEN
      m_cy1 := true;
      FOR m IN SELECT regexp_matches(s, re_cy1, 'gi') LOOP
        n := CASE lower(m[1]) WHEN 'three' THEN 3 WHEN 'four' THEN 4 WHEN 'five' THEN 5 WHEN 'six' THEN 6 WHEN 'eight' THEN 8 WHEN 'ten' THEN 10 WHEN 'twelve' THEN 12 ELSE m[1]::int END;
        cy := cy || n;
      END LOOP;
    END IF;

    IF strpos(s, 'V') > 0 AND s ~ re_cy2 THEN
      m_cy2 := true;
      FOR m IN SELECT regexp_matches(s, re_cy2, 'g') LOOP
        cy := cy || m[1]::int;
      END LOOP;
    END IF;

    IF s ~* 'speed' AND s ~* re_tr1 THEN
      m_tr1 := true;
      FOR m IN SELECT regexp_matches(s, re_tr1, 'gi') LOOP
        n := CASE lower(m[1]) WHEN 'two' THEN 2 WHEN 'three' THEN 3 WHEN 'four' THEN 4 WHEN 'five' THEN 5 WHEN 'six' THEN 6 WHEN 'seven' THEN 7 WHEN 'eight' THEN 8 WHEN 'nine' THEN 9 WHEN 'ten' THEN 10 ELSE m[1]::int END;
        tr := tr || (n || '-Speed ' || CASE WHEN lower(m[2]) ~ 'dual' THEN 'Dual-Clutch' ELSE initcap(lower(m[2])) END);
      END LOOP;
    END IF;

    IF s ~* '(?:cvt|continuously variable)' AND s ~* re_tr2 THEN
      m_tr2 := true;
      FOR m IN SELECT regexp_matches(s, re_tr2, 'gi') LOOP
        tr := tr || 'CVT'::text;
      END LOOP;
    END IF;

    IF s ~* re_dr1 THEN
      m_dr1 := true;
      FOR m IN SELECT regexp_matches(s, re_dr1, 'gi') LOOP
        w := lower(coalesce(m[1], m[2]));
        dr := dr || (CASE WHEN w IN ('rear', 'rwd') THEN 'RWD' WHEN w IN ('front', 'fwd') THEN 'FWD' WHEN w IN ('all', 'awd') THEN 'AWD' ELSE '4WD' END)::text;
      END LOOP;
    END IF;

    -- hedge proximity: only check when sentence contains a hedge word AND at least one spec pattern matched
    IF s ~* hedge AND (m_eng1 OR m_eng2 OR m_cy1 OR m_cy2 OR s ~* re_cy2 OR m_tr1 OR m_tr2 OR m_dr1) THEN
      IF m_eng1 AND NOT (bad_eng AND bad_cy) THEN
        FOR m IN SELECT regexp_matches(s, '(.{0,50})(?:' || re_eng1 || ')(.{0,30})', 'gi') LOOP
          IF (m[1] || ' ' || m[array_upper(m, 1)]) ~* hedge THEN bad_eng := true; bad_cy := true; EXIT; END IF;
        END LOOP;
      END IF;
      IF m_eng2 AND NOT (bad_eng AND bad_cy) THEN
        FOR m IN SELECT regexp_matches(s, '(.{0,50})(?:' || re_eng2 || ')(.{0,30})', 'gi') LOOP
          IF (m[1] || ' ' || m[array_upper(m, 1)]) ~* hedge THEN bad_eng := true; bad_cy := true; EXIT; END IF;
        END LOOP;
      END IF;
      IF m_cy1 AND NOT bad_cy THEN
        FOR m IN SELECT regexp_matches(s, '(.{0,50})(?:' || re_cy1 || ')(.{0,30})', 'gi') LOOP
          IF (m[1] || ' ' || m[array_upper(m, 1)]) ~* hedge THEN bad_cy := true; EXIT; END IF;
        END LOOP;
      END IF;
      IF (m_cy2 OR s ~* re_cy2) AND NOT bad_cy THEN
        FOR m IN SELECT regexp_matches(s, '(.{0,50})(?:' || re_cy2 || ')(.{0,30})', 'gi') LOOP
          IF (m[1] || ' ' || m[array_upper(m, 1)]) ~* hedge THEN bad_cy := true; EXIT; END IF;
        END LOOP;
      END IF;
      IF m_tr1 AND NOT bad_tr THEN
        FOR m IN SELECT regexp_matches(s, '(.{0,50})(?:' || re_tr1 || ')(.{0,30})', 'gi') LOOP
          IF (m[1] || ' ' || m[array_upper(m, 1)]) ~* hedge THEN bad_tr := true; EXIT; END IF;
        END LOOP;
      END IF;
      IF m_tr2 AND NOT bad_tr THEN
        FOR m IN SELECT regexp_matches(s, '(.{0,50})(?:' || re_tr2 || ')(.{0,30})', 'gi') LOOP
          IF (m[1] || ' ' || m[array_upper(m, 1)]) ~* hedge THEN bad_tr := true; EXIT; END IF;
        END LOOP;
      END IF;
      IF m_dr1 AND NOT bad_dr THEN
        FOR m IN SELECT regexp_matches(s, '(.{0,50})(?:' || re_dr1 || ')(.{0,30})', 'gi') LOOP
          IF (m[1] || ' ' || m[array_upper(m, 1)]) ~* hedge THEN bad_dr := true; EXIT; END IF;
        END LOOP;
      END IF;
    END IF;
  END LOOP;
  RETURN jsonb_strip_nulls(jsonb_build_object(
    'engine', CASE WHEN NOT bad_eng AND (SELECT count(DISTINCT x) FROM unnest(eng) x) = 1 THEN eng[1] END,
    'cylinders', CASE WHEN NOT bad_cy AND (SELECT count(DISTINCT x) FROM unnest(cy) x) = 1 THEN cy[1] END,
    'transmission', CASE WHEN NOT bad_tr AND (SELECT count(DISTINCT x) FROM unnest(tr) x) = 1 THEN tr[1] END,
    'drivetrain', CASE WHEN NOT bad_dr AND (SELECT count(DISTINCT x) FROM unnest(dr) x) = 1 THEN dr[1] END));
END
$function$
