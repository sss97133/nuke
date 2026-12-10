-- Specs zone: description fallback + two structured columns the fold dropped. The specs gate (card_zone_readiness, 'specs' and
-- 'cylinders') reads vehicle_card_face_fold, which vehicle_card_face_live fills; neither the gate nor the fold run changes.
-- (1) vehicles.engine_type ("6.2L V8", "4-Cylinder") and vehicles.transmission_type (+ transmission_speeds -> "10-Speed Automatic")
--     held values while engine_size / transmission were empty and the Engine / Trans stats and the cylinders count ignored them.
--     They now follow the same record basis; cylinders also reads "N-cylinder" / "Vn" stated in engine_type.
-- (2) card_listing_specs(description) reads only explicit statements in the listing's own text: displacement + configuration
--     ("5.7L V8", "350ci V8"), speeds + type ("4-Speed Automatic"), drivetrain (RWD/FWD/AWD/4WD), cylinders ("V8", "6-cylinder").
--     A value is returned only when every statement of it agrees and none sits near a hedge or history word (believed, reportedly,
--     originally, replaced, swapped, optional, available, ...). Nothing is inferred from make, model or trim.
--     It is used only when the structured fields are empty, as the last fallback. The stat carries basis 'listing' and
--     source 'listing.description (stated)'; stats from the engine_type / transmission_type columns carry their column as source.
-- Tables touched: none. Functions: new card_listing_specs; replaced vehicle_card_face_live. The folds pick the change up as they refresh.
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
      IF hedged THEN bad_tr := true; ELSE tr := tr || 'CVT'; END IF;
    END LOOP;
    -- drivetrain
    FOR m IN SELECT regexp_matches(s, '\m(rear|front|all|four)[ -]wheel[ -]drive\M|\m(RWD|FWD|AWD|4WD|4[x×]4)\M', 'gi') LOOP
      w := lower(coalesce(m[1], m[2]));
      IF hedged THEN bad_dr := true; ELSE
        dr := dr || CASE WHEN w IN ('rear', 'rwd') THEN 'RWD' WHEN w IN ('front', 'fwd') THEN 'FWD' WHEN w IN ('all', 'awd') THEN 'AWD' ELSE '4WD' END;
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
CREATE OR REPLACE FUNCTION public.vehicle_card_face_live(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, frame_key text, frame_name text, frame_rule text, headline_value text, headline_label text, headline_basis text, horsepower integer, torque integer, stats jsonb, "trim" text, body text, photos integer, seen integer, vin_present boolean, vin_confidence integer, card_no integer, card_total integer, cylinders integer, condition text, engine_text text, title_status text, fuel text, interior text, claim_observation_id uuid, claim_url text, claim_at timestamp with time zone, claim_trust numeric, seller_type text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH ids AS (
    SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id
  ), f AS (
    SELECT key, name, rule,
           sum(weight) OVER (ORDER BY key) AS upto,
           sum(weight) OVER () AS total
      FROM public.card_frames
     WHERE retired_at IS NULL AND weight > 0
  ), v AS (
    SELECT v.id, v.year,
           coalesce(nullif(v.horsepower, 0), public.card_listing_horsepower(v.description)) AS horsepower,
           (coalesce(v.horsepower, 0) <= 0 AND public.card_listing_horsepower(v.description) IS NOT NULL) AS hp_listed,
           v.torque, v.engine_liters, v.engine_size, v.engine_type, v.transmission, v.transmission_type, v.transmission_speeds, v.drivetrain,
           public.card_listing_specs(v.description) AS sp,
           v.mileage, v.color, v.interior_color, v.body_style, v.weight_lbs, v.trim, v.canonical_body_style,
           v.fuel_type, v.title_status, v.vin, v.vin_confidence, v.image_count,
           -- the displacement the row's own engine text names ("5.7L V8" -> 5.7; "350 V8" -> 350 CI), same rules as the listing's
           public.card_listing_engine_phrase(v.engine_size, v.model) AS rowp,
           (hashtext(v.id::text)::bigint & 2147483647) AS h
      FROM public.vehicles v
      JOIN ids ON ids.id = v.id
     WHERE v.deleted_at IS NULL
  ), caught AS (
    SELECT caught_up_at IS NOT NULL AS ok FROM public.card_number_state WHERE id
  ), ev AS (
    SELECT e.vehicle_id, count(*)::int AS n
      FROM public.vehicle_events e JOIN ids ON ids.id = e.vehicle_id
     GROUP BY 1
  )
  SELECT v.id,
         fr.key, fr.name, fr.rule,
         CASE WHEN v.horsepower > 0 THEN v.horsepower::text
              WHEN v.engine_liters > 0 THEN to_char(v.engine_liters, 'FM90.0')
              WHEN v.rowp->>'phrase' ~ '^[2-4][0-9]{2}' THEN substring(v.rowp->>'phrase' FROM '^([2-4][0-9]{2})')
              WHEN (v.rowp->>'liters')::numeric > 0 THEN to_char((v.rowp->>'liters')::numeric, 'FM90.0')
              WHEN k.engine_text ~ '^[2-4][0-9]{2}' THEN substring(k.engine_text FROM '^([2-4][0-9]{2})')
              WHEN k.engine_text_liters > 0 THEN to_char(k.engine_text_liters, 'FM90.0')
              WHEN k.cylinders > 0 THEN k.cylinders::text
              ELSE v.year::text END,
         CASE WHEN v.horsepower > 0 THEN 'HP'
              WHEN v.engine_liters > 0 THEN 'L'
              WHEN v.rowp->>'phrase' ~ '^[2-4][0-9]{2}' THEN 'CI'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'L'
              WHEN k.engine_text ~ '^[2-4][0-9]{2}' THEN 'CI'
              WHEN k.engine_text_liters > 0 THEN 'L'
              WHEN k.cylinders > 0 THEN 'CYL'
              WHEN v.year IS NOT NULL THEN 'YR' END,
         CASE WHEN v.horsepower > 0 AND v.hp_listed THEN 'listing.description (stated rating)'
              WHEN v.horsepower > 0 THEN 'vehicles.horsepower'
              WHEN v.engine_liters > 0 THEN 'vehicles.engine_liters'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'vehicles.engine_size'
              WHEN k.engine_text_liters > 0 THEN 'listing.engine_text'
              WHEN k.cylinders > 0 THEN 'listing.cylinders'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
         nullif(v.horsepower, 0), nullif(v.torque, 0),
         coalesce((
           SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('label', s.label, 'value', s.value, 'field', s.field, 'basis', s.basis, 'source', s.source))
                            ORDER BY s.ord)
             FROM (
               SELECT ord, label, value, field, basis, source
                 FROM (VALUES
                   (1, 'Engine', coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), ''), k.engine_text,
                                          CASE WHEN k.cylinders > 0 THEN k.cylinders || ' cyl' END, v.sp->>'engine'),
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN 'engine_size'
                            WHEN nullif(btrim(v.engine_type), '') IS NOT NULL THEN 'engine_type'
                            WHEN k.engine_text IS NOT NULL THEN 'engine_text'
                            WHEN k.cylinders > 0 THEN 'cylinders' ELSE 'engine' END,
                       CASE WHEN coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), '')) IS NOT NULL THEN 'record' ELSE 'listing' END,
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN NULL
                            WHEN nullif(btrim(v.engine_type), '') IS NOT NULL THEN 'vehicles.engine_type'
                            WHEN k.engine_text IS NULL AND NOT (k.cylinders > 0) AND v.sp ? 'engine' THEN 'listing.description (stated)' END),
                   (2, 'Trans', coalesce(nullif(btrim(v.transmission), ''),
                                         CASE WHEN nullif(btrim(v.transmission_type), '') IS NOT NULL
                                              THEN coalesce(CASE WHEN v.transmission_speeds > 0 THEN v.transmission_speeds::text || '-Speed ' END, '') || initcap(btrim(v.transmission_type)) END,
                                         v.sp->>'transmission'),
                       'transmission',
                       CASE WHEN nullif(btrim(v.transmission), '') IS NULL AND nullif(btrim(v.transmission_type), '') IS NULL AND v.sp ? 'transmission' THEN 'listing' ELSE 'record' END,
                       CASE WHEN nullif(btrim(v.transmission), '') IS NOT NULL THEN NULL
                            WHEN nullif(btrim(v.transmission_type), '') IS NOT NULL THEN 'vehicles.transmission_type'
                            WHEN v.sp ? 'transmission' THEN 'listing.description (stated)' END),
                   (3, 'Drive', coalesce(nullif(btrim(v.drivetrain), ''), v.sp->>'drivetrain'), 'drivetrain',
                       CASE WHEN nullif(btrim(v.drivetrain), '') IS NULL AND v.sp ? 'drivetrain' THEN 'listing' ELSE 'record' END,
                       CASE WHEN nullif(btrim(v.drivetrain), '') IS NULL AND v.sp ? 'drivetrain' THEN 'listing.description (stated)' END),
                   (4, 'Miles',  CASE WHEN v.mileage > 0 THEN to_char(v.mileage, 'FM999,999,999') END, 'mileage', 'record', NULL),
                   (5, 'Title',  coalesce(nullif(btrim(v.title_status), ''), k.title_status), 'title_status',
                       CASE WHEN nullif(btrim(v.title_status), '') IS NOT NULL THEN 'record' ELSE 'listing' END, NULL),
                   (6, 'Color',  nullif(btrim(v.color), ''), 'color', 'record', NULL),
                   (7, 'Cond',   k.condition, 'condition', 'listing', NULL),
                   (8, 'Inside', nullif(btrim(v.interior_color), ''), 'interior_color', 'record', NULL),
                   (9, 'Fuel',   nullif(btrim(v.fuel_type), ''), 'fuel_type', 'record', NULL),
                   (10, 'Body',  nullif(btrim(v.body_style), ''), 'body_style', 'record', NULL),
                   (11, 'Weight', CASE WHEN v.weight_lbs > 0 THEN to_char(v.weight_lbs, 'FM99,999') || ' lb' END,
                        'weight_lbs', 'record', NULL)
                 ) AS t(ord, label, value, field, basis, source)
                WHERE value IS NOT NULL
                ORDER BY ord
                LIMIT 8
             ) s), '[]'::jsonb),
         nullif(btrim(v.trim), ''), nullif(btrim(v.canonical_body_style), ''),
         coalesce(v.image_count, 0), coalesce(ev.n, 0),
         nullif(btrim(v.vin), '') IS NOT NULL, v.vin_confidence,
         CASE WHEN (SELECT ok FROM caught) THEN cn.n END,
         CASE WHEN (SELECT ok FROM caught) THEN cf.total END,
         coalesce(k.cylinders::int, (substring(btrim(v.engine_type) FROM '(?i)\m([2-9]|1[0-2])[ -]?cyl'))::int, (substring(btrim(v.engine_type) FROM '(?i)\mV ?-?(4|6|8|10|12)\M'))::int, (v.sp->>'cylinders')::int), k.condition, k.engine_text, coalesce(nullif(btrim(v.title_status), ''), k.title_status),
         nullif(btrim(v.fuel_type), ''),
         nullif(btrim(v.interior_color), ''),
         k.observation_id, k.source_url, k.observed_at, k.trust, k.seller_type
    FROM v
    LEFT JOIN public.vehicle_card_claims k ON k.vehicle_id = v.id
    LEFT JOIN public.vehicle_card_numbers cn ON cn.vehicle_id = v.id
    LEFT JOIN public.card_number_families cf ON cf.make_key = cn.make_key AND cf.model_key = cn.model_key
    LEFT JOIN ev ON ev.vehicle_id = v.id
    LEFT JOIN LATERAL (
      SELECT f.key, f.name, f.rule FROM f WHERE f.upto > v.h % f.total ORDER BY f.upto LIMIT 1
    ) fr ON true;
$function$;
COMMIT;
