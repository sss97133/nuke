-- Vehicle parse repairs, identity rules (20261213061100): listing words and a repeated make come out of the model text
-- (on arrival and on the rows already stored), and year / make / model are read back from the listing URL where the
-- extractor left them empty.
--
-- WHY (vehicle_parse_defect_daily, 2026-12-12, listing_kind vehicle): listing_words_in_model 1,389 (barnfinds headlines
-- "F-250 With 22k Original Miles!", Facebook titles "Silverado 2500HD 4x4. 58,000 miles"; 552 of them created in the
-- last 30 days), make_repeated_in_model 674 ("MAZDA MAZDA6"; 169 in the last 30 days), no_model 10,625 of which 1,763
-- are erclassics.com rows whose URL carries the model ("volvo-p1800e-1970-1702"), year_in_url_unparsed 301 (115 on
-- jamesedition.com, whose discovery_url also holds the listing title), bad_year 18 of which 13 are barnfinds
-- "Volvo 1800" headlines read as the year 1800.
--
-- ROWS.
--  1. vehicle_model_strip_listing_noise(model): the model without a trailing mileage / price / for-sale / no-reserve /
--     owner-count phrase, or NULL when there is none. vehicle_model_strip_repeated_make(make, model): the model without
--     its leading copy of a canonical make, or NULL.
--  2. trg_03_model_listing_noise (BEFORE INSERT on vehicles): applies both on arrival, whichever extractor wrote the row,
--     and keeps the text as written in origin_metadata.model_text_fix. Insert only: a stored row is corrected through
--     the writer (rule 3), never by a trigger.
--  3. vehicle_parse_repair_candidates gains: model_listing_noise (the same two functions over stored rows),
--     erclassics_identity_from_url, jamesedition_identity_from_url, volvo_1800_read_as_year. Rules version bumps, so
--     the sweep walks the table again. The rules read one shared scan of the key range (r).
--  4. Both crons move to a 20-second beat; the sweep takes 10,000 rows a call.
-- vehicle_text_make_prefix(text) is the shared reader: the canonical make a text starts with (canonical, display or
-- short name; hyphens read as spaces), longest first.
-- Not touched: body, trim, transmission, engine and edition words in the model (model_text_token rules own those).
-- Revert: drop trigger trg_03_model_listing_noise; restore vehicle_parse_repair_candidates / _rules_version from
-- 20261213053900; drop the four functions.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.vehicle_model_strip_listing_noise(p_model text)
RETURNS text LANGUAGE plpgsql IMMUTABLE AS $fn$
DECLARE m text;
BEGIN
  IF p_model IS NULL OR p_model !~* '(mile(s|age)?\M|\mmi\M|\$|for sale|no reserve|owner|http|\msold\M|[\r\n])' THEN RETURN NULL; END IF;
  m := regexp_replace(p_model,
         '(?:'
         -- "With 22k Original Miles", "- 33k Miles, 1 Owner", "4x4. 58,000 miles", "131.000 miles"
         || '\s*(?:[-–—,.(|/]|\mwith\M|\mw/|\mhas\M)?\s*(?:only\s+|just\s+)?\m[0-9][0-9.,]*\s*k?\s+(?:(?:original|actual|genuine|documented|low)\s+)*(?:miles?|mi)\M'
         -- "for sale", "For $3,500"
         || '|\s+for\s+(?:sale\M|(?:just\s+|only\s+)?\$\s*[0-9])'
         -- "With No Reserve", "No Reserve"
         || '|\s+(?:(?:with|at)\s+)?no\s+reserve\M'
         -- "– $150 OBO"
         || '|\s*[-–—,(]?\s*\$\s*[0-9][0-9.,]*\s*k?\M'
         -- "- 1 Owner", ", One Owner"
         || '|\s*[-–—,(]?\s*\m(?:[0-9]+|one|single|two)[- ]owners?\M'
         -- "Low Miles", "- low mileage"
         || '|\s*[-–—,(]?\s*\m(?:very\s+)?low\s+mile(?:s|age)?\M'
         -- a pasted link, a second line, a closing "SOLD"
         || '|\s+https?\M|\s*[\r\n]|\s+sold\s*$'
         || ').*$', '', 'i');
  IF m = p_model OR btrim(m) = '' THEN RETURN NULL; END IF;
  m := btrim(regexp_replace(m, '[^[:alnum:])"''’]+$', ''));
  -- a connector left dangling by the cut ("... with", "For")
  m := btrim(regexp_replace(m, '(^|\s+)(for|with|w/|at|and|only|just|has)$', '', 'i'));
  IF length(m) < 2 THEN RETURN NULL; END IF;
  RETURN m;
END $fn$;
COMMENT ON FUNCTION public.vehicle_model_strip_listing_noise(text) IS
  'A model string without its trailing listing phrase (mileage, price, for sale, no reserve, owner count), or NULL when it has none or nothing would be left. Used by trg_03_model_listing_noise and the model_listing_noise repair.';

CREATE OR REPLACE FUNCTION public.vehicle_text_make_prefix(p_text text)
RETURNS TABLE (make text, consumed integer) LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $fn$
  SELECT cm.display_name, length(a.k)
    FROM (SELECT lower(replace(p_text, '-', ' ')) AS s) t
    CROSS JOIN public.canonical_makes cm
    CROSS JOIN LATERAL (SELECT DISTINCT lower(replace(x, '-', ' ')) AS k
                          FROM unnest(ARRAY[cm.canonical_name, cm.display_name, cm.short_name]) x
                         WHERE length(x) >= 2) a
   WHERE cm.is_active IS NOT FALSE AND (t.s = a.k OR left(t.s, length(a.k) + 1) = a.k || ' ')
   ORDER BY length(a.k) DESC, cm.display_name
   LIMIT 1
$fn$;
COMMENT ON FUNCTION public.vehicle_text_make_prefix(text) IS
  'The canonical make a text starts with (canonical, display or short name; hyphens read as spaces; longest name first) and how many characters it takes. No row when the text starts with no known make.';

CREATE OR REPLACE FUNCTION public.vehicle_model_strip_repeated_make(p_make text, p_model text)
RETURNS text LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $fn$
  SELECT CASE WHEN length(r.rest) >= 1 THEN r.rest END
    FROM (SELECT btrim(substr(btrim(p_model), length(btrim(p_make)) + 1)) AS rest) r
   WHERE p_make IS NOT NULL AND p_model IS NOT NULL AND length(btrim(p_make)) >= 2
     AND lower(left(btrim(p_model), length(btrim(p_make)) + 1)) = lower(btrim(p_make)) || ' '
     AND EXISTS (SELECT 1 FROM public.vehicle_text_make_prefix(btrim(p_make)) k WHERE k.consumed = length(btrim(p_make)))
$fn$;
COMMENT ON FUNCTION public.vehicle_model_strip_repeated_make(text, text) IS
  'A model string without its leading copy of the make ("MAZDA MAZDA6" under Mazda reads "MAZDA6"), only when the make is a canonical make; NULL otherwise.';

CREATE OR REPLACE FUNCTION public.vehicle_slug_text_case(p_text text)
RETURNS text LANGUAGE sql IMMUTABLE AS $fn$
  SELECT string_agg(CASE WHEN w ~ '[0-9]' THEN upper(w) ELSE initcap(w) END, ' ' ORDER BY n)
    FROM regexp_split_to_table(btrim(p_text), '\s+') WITH ORDINALITY AS t(w, n)
$fn$;
COMMENT ON FUNCTION public.vehicle_slug_text_case(text) IS
  'Display case for lower-cased URL slug words: a word holding a digit is upper-cased (p1800e -> P1800E), any other word is capitalised.';

CREATE OR REPLACE FUNCTION public.trg_model_listing_noise()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE nm text; fixed text := NEW.model; rules text[] := '{}';
BEGIN
  IF NEW.model IS NULL OR NEW.listing_kind = 'non_vehicle_item' THEN RETURN NEW; END IF;
  nm := public.vehicle_model_strip_listing_noise(fixed);
  IF nm IS NOT NULL THEN fixed := nm; rules := rules || 'listing_noise'::text; END IF;
  IF NEW.make IS NOT NULL AND lower(left(fixed, length(NEW.make) + 1)) = lower(NEW.make) || ' ' THEN
    nm := public.vehicle_model_strip_repeated_make(NEW.make, fixed);
    IF nm IS NOT NULL THEN fixed := nm; rules := rules || 'repeated_make'::text; END IF;
  END IF;
  IF fixed IS DISTINCT FROM NEW.model THEN
    NEW.origin_metadata := coalesce(NEW.origin_metadata, '{}'::jsonb) || jsonb_build_object('model_text_fix',
       jsonb_build_object('old_model', NEW.model, 'rules', to_jsonb(rules), 'run', 'model_listing_noise_20261213061100'));
    NEW.model := fixed;
  END IF;
  RETURN NEW;
END $fn$;

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_rules_version() RETURNS text LANGUAGE sql IMMUTABLE AS $fn$ SELECT '20261213061100'::text $fn$;

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_candidates(p_lo uuid, p_hi uuid)
RETURNS TABLE (vehicle_id uuid, repair text, writer text, corrections jsonb, source jsonb, reason text)
LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $fn$
  -- one pass over the key range; every rule below reads these rows
  WITH r AS MATERIALIZED (
    SELECT v.id, v.year, v.make, v.model, v.vin, v.sale_price, v.asking_price, v.title, v.listing_title, v.body_style,
           v.auction_source, v.discovery_url, v.listing_url, v.listing_kind
      FROM public.vehicles v
     WHERE v.id > p_lo AND v.id <= p_hi AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL)
  -- Mecum Road Art: the house's own category for signs, pumps, pedal cars, engines and displays
  SELECT v.id, 'mecum_road_art_not_a_vehicle', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('listing_kind', jsonb_build_object('value', 'non_vehicle_item', 'expected', v.listing_kind)),
         jsonb_build_object('type', 'house_category', 'ref', coalesce('vehicle_events/' || e.id, v.discovery_url, v.listing_url, 'vehicles/' || v.id),
                            'url', coalesce(e.source_url, v.discovery_url, v.listing_url), 'category', 'Road Art',
                            'read_from', CASE WHEN e.id IS NOT NULL THEN 'vehicle_events.metadata.body_style' ELSE 'vehicles.body_style' END),
         'Mecum catalogues this lot under Road Art (memorabilia, signs, engines, displays), not as a vehicle'
    FROM r v
    LEFT JOIN LATERAL (SELECT ev.id, ev.source_url FROM public.vehicle_events ev
                        WHERE ev.vehicle_id = v.id AND ev.source_platform = 'mecum' AND ev.metadata ->> 'body_style' = 'Road Art'
                        ORDER BY ev.id LIMIT 1) e ON true
   WHERE v.auction_source = 'mecum' AND v.listing_kind = 'vehicle'
     AND (v.body_style = 'Road Art' OR e.id IS NOT NULL)
     AND (v.vin IS NULL OR length(btrim(v.vin)) <> 17)
  UNION ALL
  -- a dealer's stock number in the vin field of a 1981+ car (3 letters, optional dash, 3-5 digits, sometimes zero-padded)
  SELECT v.id, 'dealer_stock_number_in_vin', 'correct_vehicle_vin',
         jsonb_build_object('vin', jsonb_build_object('value', NULL, 'expected', v.vin)),
         jsonb_build_object('type', 'listing', 'ref', coalesce(v.listing_url, v.discovery_url, 'vehicles/' || v.id),
                            'finding', 'the stored value is the dealer''s stock number (three letters and three to five digits), not a chassis number: a ' || v.year || ' vehicle carries a 17-character VIN'),
         'classiccars.com dealer stock number was read into vin; the VIN is unknown'
    FROM r v
   WHERE v.auction_source = 'classiccars' AND v.year >= 1981
     AND v.vin ~ '^(0{5,})?[A-Z]{3}-?[0-9]{3,5}$'
  UNION ALL
  -- jamesedition.com: the stored page is the marketplace landing page or its not-found page, so the amount is not this listing's
  SELECT v.id, 'jamesedition_landing_page_amount', 'correct_vehicle_sale_provenance_batch',
         CASE WHEN v.sale_price IS NOT NULL THEN jsonb_build_object('sale_price', jsonb_build_object('value', NULL, 'expected', v.sale_price)) ELSE '{}'::jsonb END
         || CASE WHEN v.asking_price IS NOT NULL THEN jsonb_build_object('asking_price', jsonb_build_object('value', NULL, 'expected', v.asking_price)) ELSE '{}'::jsonb END,
         jsonb_build_object('type', 'stored_page_title', 'ref', coalesce(v.discovery_url, v.listing_url), 'title', v.title,
                            'finding', 'the page stored for this listing is the marketplace landing or not-found page; no amount on it belongs to this listing'),
         'jamesedition.com amount was read from the landing page, not the listing; the price is unknown'
    FROM r v
   WHERE coalesce(v.discovery_url, v.listing_url) ~ '^https?://(www\.)?jamesedition\.com/'
     AND v.title ~ '^(The World''s\s+Luxury Marketplace|Hmm, we can.t find that page\.?)$'
     AND (v.sale_price IS NOT NULL OR v.asking_price IS NOT NULL)
  UNION ALL
  -- listing words at the end of the model, and the make repeated at its start
  SELECT v.id, 'model_listing_noise', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('model', jsonb_build_object('value', f.fixed, 'expected', v.model)),
         jsonb_build_object('type', 'rule', 'ref', 'vehicle_model_strip_listing_noise+vehicle_model_strip_repeated_make',
                            'url', coalesce(v.discovery_url, v.listing_url), 'model_as_written', v.model),
         'the model text held listing words or a second copy of the make; the model itself is unchanged'
    FROM r v
    CROSS JOIN LATERAL (SELECT coalesce(public.vehicle_model_strip_listing_noise(v.model), v.model) AS m1) a
    CROSS JOIN LATERAL (SELECT coalesce(public.vehicle_model_strip_repeated_make(v.make, a.m1), a.m1) AS fixed) f
   WHERE v.listing_kind = 'vehicle' AND v.model IS NOT NULL
     AND (v.model ~* '(mile(s|age)?\M|\mmi\M|\$|for sale|no reserve|owner|http|\msold\M|[\r\n])'
          OR lower(left(v.model, length(v.make) + 1)) = lower(v.make) || ' ')
     AND f.fixed IS DISTINCT FROM v.model
  UNION ALL
  -- erclassics.com: /<make>-<model words>-<year>-<stock no>/ ; the extractor stored the make and year only
  SELECT v.id, 'erclassics_identity_from_url', 'correct_vehicle_sale_provenance_batch',
         CASE WHEN nullif(btrim(v.model), '') IS NULL AND s.rest <> ''
              THEN jsonb_build_object('model', jsonb_build_object('value', public.vehicle_slug_text_case(s.rest), 'expected', v.model)) ELSE '{}'::jsonb END
         || CASE WHEN v.year IS NULL THEN jsonb_build_object('year', jsonb_build_object('value', u.yr, 'expected', NULL)) ELSE '{}'::jsonb END
         || CASE WHEN nullif(btrim(v.make), '') IS NULL
                   OR (lower(s.make) <> lower(v.make) AND lower(replace(s.make, '-', ' ')) LIKE lower(replace(v.make, '-', ' ')) || ' %')
              THEN jsonb_build_object('make', jsonb_build_object('value', s.make, 'expected', v.make)) ELSE '{}'::jsonb END,
         jsonb_build_object('type', 'url_slug', 'ref', u.url, 'slug', u.slug),
         'erclassics.com URL names the car (make, model words, year); the stored row had dropped part of it'
    FROM r v
    CROSS JOIN LATERAL (SELECT coalesce(v.listing_url, v.discovery_url) AS url) x
    CROSS JOIN LATERAL (SELECT x.url, (regexp_match(x.url, '^https?://www\.erclassics\.com/([a-z0-9-]+?)-((?:18|19|20)[0-9]{2})-[a-z]?[0-9]+/?$')) AS m) r
    CROSS JOIN LATERAL (SELECT r.url, replace(r.m[1], '-', ' ') AS slug, r.m[2]::integer AS yr) u
    CROSS JOIN LATERAL (SELECT k.make, btrim(substr(u.slug, k.consumed + 1)) AS rest FROM public.vehicle_text_make_prefix(u.slug) k) s
   WHERE x.url LIKE 'https://www.erclassics.com/%'
     AND (nullif(btrim(v.model), '') IS NULL OR v.year IS NULL OR nullif(btrim(v.make), '') IS NULL)
     AND (v.year IS NULL OR v.year = u.yr)
     AND (nullif(btrim(v.make), '') IS NULL OR lower(replace(s.make, '-', ' ')) LIKE lower(replace(v.make, '-', ' ')) || '%'
          OR EXISTS (SELECT 1 FROM public.vehicle_text_make_prefix(v.make) k2 WHERE k2.make = s.make))
  UNION ALL
  -- jamesedition.com: discovery_url ends with the listing title in quotes ("2023 mercedes-benz g 63 amg awd")
  SELECT v.id, 'jamesedition_identity_from_url', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('year', jsonb_build_object('value', t.yr, 'expected', NULL))
         || CASE WHEN nullif(btrim(v.make), '') IS NULL THEN jsonb_build_object('make', jsonb_build_object('value', s.make, 'expected', v.make)) ELSE '{}'::jsonb END
         || CASE WHEN nullif(btrim(v.model), '') IS NULL AND s.rest <> ''
              THEN jsonb_build_object('model', jsonb_build_object('value',
                     CASE WHEN t.rest = lower(t.rest) THEN public.vehicle_slug_text_case(s.rest) ELSE s.rest END, 'expected', v.model)) ELSE '{}'::jsonb END,
         jsonb_build_object('type', 'listing_title_in_url', 'ref', v.discovery_url, 'title', t.title),
         'jamesedition.com listing title kept with the URL names year, make and model; the stored row had none'
    FROM r v
    CROSS JOIN LATERAL (SELECT regexp_replace(btrim(substring(v.discovery_url FROM ' "(.+)"$'), ' \"'), '\s+', ' ', 'g') AS title) q
    CROSS JOIN LATERAL (SELECT q.title, (substring(q.title FROM '^((?:19|20)[0-9]{2}) '))::integer AS yr, substr(q.title, 6) AS rest) t
    CROSS JOIN LATERAL (SELECT k.make, btrim(substr(t.rest, k.consumed + 1)) AS rest FROM public.vehicle_text_make_prefix(t.rest) k) s
   WHERE v.discovery_url ~ '^https?://(www\.)?jamesedition\.com/.* ".+"$'
     AND v.year IS NULL AND t.yr IS NOT NULL
     AND (nullif(btrim(v.make), '') IS NULL OR EXISTS (SELECT 1 FROM public.vehicle_text_make_prefix(v.make) k2 WHERE k2.make = s.make))
  UNION ALL
  -- a "Volvo 1800" (or "1800's") headline read as the model year 1800
  SELECT v.id, 'volvo_1800_read_as_year', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('year', jsonb_build_object('value', NULL, 'expected', v.year)),
         jsonb_build_object('type', 'stored_title', 'ref', coalesce(v.discovery_url, v.listing_url, 'vehicles/' || v.id),
                            'title', coalesce(v.listing_title, v.title),
                            'finding', '1800 in the headline is the model name or a century, not a model year; the year is unknown'),
         'the year 1800 was read from a model name or a century in the headline; the year is unknown'
    FROM r v
   WHERE v.year = 1800
     AND coalesce(v.listing_title, v.title, '') || ' ' || coalesce(v.discovery_url, '') ~ '1800'
$fn$;

-- the sweep and the tick on a 20-second beat. Measured on the first minutes of 20261213053900 (2026-12-13 04:24 UTC):
-- a 20,000-row sweep took 24 s, then hit its 50 s timeout (each rule scanned the range again), and the tick applied
-- about 34 rows in its 8 s. The rules now share one scan, the sweep takes 10,000 rows a call, and both run three
-- times a minute.
DO $cron$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname IN ('vehicle-parse-repair-sweep', 'vehicle-parse-repair');
  PERFORM cron.schedule('vehicle-parse-repair-sweep', '20 seconds',
    $job$SET client_min_messages = error; SET statement_timeout = '45s'; SET lock_timeout = '2s'; SELECT public.vehicle_parse_repair_sweep(10000);$job$);
  PERFORM cron.schedule('vehicle-parse-repair', '20 seconds',
    $job$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '2s'; SELECT public.vehicle_parse_repair_tick(100) WHERE NOT public.auction_close_yield('vehicle-parse-repair');$job$);
END $cron$;

COMMIT;

-- the insert hook, with short lock waits: CREATE TRIGGER needs a brief exclusive lock on vehicles
DO $trg$
DECLARE i integer;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.vehicles'::regclass AND tgname = 'trg_03_model_listing_noise') THEN RETURN; END IF;
  FOR i IN 1..40 LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      CREATE TRIGGER trg_03_model_listing_noise BEFORE INSERT ON public.vehicles
        FOR EACH ROW EXECUTE FUNCTION public.trg_model_listing_noise();
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
  RAISE EXCEPTION 'trg_03_model_listing_noise: vehicles stayed locked for 40 attempts';
END $trg$;
