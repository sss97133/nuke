-- Parse repair (20261213085700): the sweep reads named rows, never a cold walk; Facebook titles are read once, in the database.
--
-- Measured 2026-12-13 (UTC):
--   * vehicle_parse_repair_sweep walked vehicles by primary key: one random heap read per row, about 3 s cold per 800
--     rows, 25 to 45 s per 10,000-row call. On the 20-second beat it saturated disk reads; 42 of 238 sweeps and 83 of
--     266 ticks hit their statement timeout between 05:21 and 07:05. The full pass is done (8,206 corrections).
--   * Facebook is the one source still producing defects: 27 on 322 new public rows in 100 minutes. The clients send
--     parsed_year / parsed_make / parsed_model with the listing, and they keep one word of a two-word make ("Sea" /
--     "Ray"; trg_01_make_token_split then rebuilds the make and the model is gone), read 26" as model year 2026, and
--     send no model at all for 3,453 stored rows whose title has it.
--
-- What this does:
--   1. vehicle_parse_repair_sweep(n) takes at most 1,000 rows a call (about 4 ms a row cold, so under 10 s) from two keyed sources: vehicle_parse_repair_backlog
--      (ids named by a migration when a rule is added) and vehicles created since the cursor (idx_vehicles_created_at).
--      vehicle_parse_repair_candidates takes those ids. The (p_lo, p_hi) form and the full re-walk are gone.
--   2. marketplace_title_identity(title): year, make (canonical, longest name first), model, and two flags (a size in
--      inches at the start; a parts advert). trg_marketplace_listing_title_identity applies it BEFORE INSERT OR UPDATE
--      on marketplace_listings, so every client's parse is corrected at one place before a vehicle is made from it.
--      It only fills what is empty, completes a make the title continues, and clears a year that was a size in inches;
--      what the client sent is kept in raw_scrape_data.title_identity.
--   3. Rules for stored rows: facebook_identity_from_listing_title, facebook_part_ad_not_a_vehicle,
--      facebook_size_read_as_year, model_dangling_tail, erclassics_model_case. The backlog is filled with the Facebook
--      vehicles whose listing shows one of those faults and with the rows the two earlier text rules touched.
--   4. vehicle_model_strip_listing_noise no longer leaves "in", "or", "possible" or a comma at the end;
--      vehicle_slug_text_case writes letter designations (MGA, MGB, MkIII) in capitals.
-- Cron schedules are not changed here (tick 2-59/5, sweep 6-59/15).
-- Reversal: drop the trigger and the three new functions; restore the sweep and candidates bodies from
-- 20261213053900 / 20261213061100; drop vehicle_parse_repair_backlog and the two cursor columns.
SET lock_timeout = '5s';
SET statement_timeout = '100s';

BEGIN;

-- guardrail-allow(center-key-fk): vehicle_parse_repair_backlog.vehicle_id: a transient worklist, each row deleted as the sweep reads it; an id with no live vehicle yields no candidate
CREATE TABLE IF NOT EXISTS public.vehicle_parse_repair_backlog (
  vehicle_id uuid PRIMARY KEY,
  named_by   text NOT NULL,
  named_at   timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.vehicle_parse_repair_backlog IS
  'Vehicles a migration named for vehicle_parse_repair_sweep to read when a rule was added (keyed, never a table walk). Rows are deleted as they are read.';
ALTER TABLE public.vehicle_parse_repair_backlog ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_parse_repair_backlog FROM anon, authenticated;

ALTER TABLE public.vehicle_parse_repair_cursor ADD COLUMN IF NOT EXISTS created_after timestamptz;
COMMENT ON COLUMN public.vehicle_parse_repair_cursor.created_after IS
  'vehicles.created_at up to which new rows have been read by vehicle_parse_repair_sweep.';
-- rows created since the primary-key pass began may have been behind its cursor
UPDATE public.vehicle_parse_repair_cursor SET created_after = coalesce(created_after, '2026-12-13 05:21:00+00');

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_rules_version() RETURNS text LANGUAGE sql IMMUTABLE AS $fn$ SELECT '20261213085700'::text $fn$;

-- ---------------------------------------------------------------------------------------------------------------------
-- text functions
CREATE OR REPLACE FUNCTION public.vehicle_model_strip_dangling_tail(p_model text)
RETURNS text LANGUAGE plpgsql IMMUTABLE AS $fn$
DECLARE m text := btrim(p_model); prev text;
BEGIN
  IF m IS NULL THEN RETURN NULL; END IF;
  LOOP
    prev := m;
    m := btrim(regexp_replace(m, '[\s,;:—–-]+$', ''));
    m := btrim(regexp_replace(m, '\s+(for|with|w/|at|and|or|in|only|just|has|possible|possibly)$', '', 'i'));
    EXIT WHEN m = prev;
  END LOOP;
  RETURN m;
END $fn$;
COMMENT ON FUNCTION public.vehicle_model_strip_dangling_tail(text) IS
  'A model string without a connector word or a dash or comma left at its end ("Kombi Bus in" -> "Kombi Bus").';

CREATE OR REPLACE FUNCTION public.vehicle_model_strip_listing_noise(p_model text)
RETURNS text LANGUAGE plpgsql IMMUTABLE AS $fn$
DECLARE m text;
BEGIN
  IF p_model IS NULL OR p_model !~* '(mile(s|age)?\M|\mmi\M|\$|for sale|no reserve|owner|http|\msold\M|[\r\n])' THEN RETURN NULL; END IF;
  m := regexp_replace(p_model,
         '(?:'
         -- "With 22k Original Miles", "- 33k Miles, 1 Owner", "4x4. 58,000 miles", "131.000 miles"
         || '\s*(?:[-–—,.(|/]|\mwith\M|\mw/|\mhas\M)?\s*(?:only\s+|just\s+)?\m[0-9][0-9.,]*\s*k?\s+(?:(?:original|actual|genuine|documented|low)\s+)*(?:miles?|mi)\M'
         -- "for sale", "For $3,500", "For Only $750"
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
  -- a connector or a mark left dangling by the cut ("... with", "Kombi Bus in", "GTO — Possible")
  m := public.vehicle_model_strip_dangling_tail(m);
  -- nothing but a connector was in front of the cut ("For Only $750")
  IF length(m) < 2 OR m ~* '^(for|with|at|and|or|in|only|just|has)$' THEN RETURN NULL; END IF;
  RETURN m;
END $fn$;

CREATE OR REPLACE FUNCTION public.vehicle_slug_text_case(p_text text)
RETURNS text LANGUAGE sql IMMUTABLE AS $fn$
  SELECT string_agg(CASE WHEN w ~ '[0-9]' THEN upper(w)
                         WHEN lower(w) ~ '^mk(i{1,3}|iv|v|vi{1,3})$' THEN 'Mk' || upper(substr(w, 3))
                         WHEN lower(w) ~ '^(mg[abcf]?|i{2,3}|iv|vi{1,3}|gt[abcersv]?|gti|tr|sl[ck]?|se[cl]?|xk|xj[s]?|ds|cv|t[cdf]|tvr|bmw|rs|ss)$' THEN upper(w)
                         ELSE initcap(w) END, ' ' ORDER BY n)
    FROM regexp_split_to_table(btrim(p_text), '\s+') WITH ORDINALITY AS t(w, n)
$fn$;
COMMENT ON FUNCTION public.vehicle_slug_text_case(text) IS
  'Display case for URL slug words: a word holding a digit and a letter designation (mga, gtv, sl) are upper-cased, mkiii reads MkIII, any other word is capitalised.';

CREATE OR REPLACE FUNCTION public.marketplace_title_identity(p_title text)
RETURNS TABLE (year integer, make text, model text, size_read_as_year boolean, part_ad boolean)
LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE t text; rest text; k record; m text;
BEGIN
  IF p_title IS NULL OR btrim(p_title) = '' THEN RETURN; END IF;
  -- styled unicode letters read as plain ones; one line; a price glued in front of the year ("$15,9882020 ...") dropped
  t := btrim(regexp_replace(normalize(p_title, NFKC), '\s+', ' ', 'g'));
  t := regexp_replace(t, '^\$\s?[0-9]{1,3}(?:,[0-9]{3})*(?=(?:19|20)[0-9]{2}\M)', '');
  size_read_as_year := t ~* '^[0-9]{2}\s?(?:"|''''|”|″|in\M|inch)';
  year := (substring(t FROM '^((?:19|20)[0-9]{2})\M'))::integer;
  rest := t;
  IF year IS NOT NULL THEN
    rest := btrim(substr(t, 5));
    rest := btrim(regexp_replace(rest, '^' || year::text || '\M', ''));  -- "2001 2001 Winnebago"
  END IF;
  -- a parts advert: no model year at the start (or a run of years, "64 65 66", "65/66") and a part named
  part_ad := (year IS NULL OR t ~ '^(?:19|20)[0-9]{2}\s?[-/]\s?(?:(?:19|20)[0-9]{2}|[0-9]{2})\M')
    AND t ~* '\m(wheels?|rims?|tires?|engines?|transmission|heads|glass|windshield|bumpers?|hood|fenders?|tailgate|headlights?|tail ?lights?|luces|carburetor|carb|intake|axles?|rear end|small block|big block|camper shell|topper|grille?|radiator|manifold|headers|hubcaps?|lug|snowflake|parts?)\M'
    AND t !~* '\mparts?\s+(car|truck|vehicle)\M';
  SELECT p.make, p.consumed INTO k FROM public.vehicle_text_make_prefix(rest) p;
  IF k.make IS NOT NULL THEN
    make := k.make;
    m := btrim(substr(rest, k.consumed + 1));
    -- "... Salisbury, NC6.6K miles": the card's place and mileage glued to the title by a page scrape
    m := btrim(regexp_replace(m, '[A-Z][a-z]+(?: [A-Z][a-z]+)*, [A-Z]{2}(?:[0-9].*)?$', ''));
    m := coalesce(public.vehicle_model_strip_listing_noise(m), m);
    m := public.vehicle_model_strip_dangling_tail(m);
    model := nullif(left(m, 80), '');
  END IF;
  RETURN NEXT;
END $fn$;
COMMENT ON FUNCTION public.marketplace_title_identity(text) IS
  'What a marketplace listing title says: a four-digit model year at its start, the canonical make that follows (longest name first), the model text after it, whether the title opens with a size in inches, and whether it reads as a parts advert. One row; fields it cannot read are NULL.';

CREATE OR REPLACE FUNCTION public.trg_marketplace_listing_title_identity()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE i record; v_old jsonb; v_cur_make text;
BEGIN
  IF NEW.title IS NULL THEN RETURN NEW; END IF;
  SELECT * INTO i FROM public.marketplace_title_identity(NEW.title);
  IF NOT FOUND THEN RETURN NEW; END IF;
  v_old := jsonb_build_object('parsed_year', NEW.parsed_year, 'parsed_make', NEW.parsed_make, 'parsed_model', NEW.parsed_model);
  IF i.size_read_as_year AND i.year IS NULL AND NEW.parsed_year IS NOT NULL
     AND NEW.parsed_year % 100 = (substring(btrim(NEW.title) FROM '^[0-9]{2}'))::int THEN
    NEW.parsed_year := NULL;
    IF NEW.extracted_year IS NOT NULL THEN NEW.extracted_year := NULL; END IF;
  END IF;
  IF i.make IS NOT NULL AND NOT i.part_ad THEN
    v_cur_make := nullif(btrim(NEW.parsed_make), '');
    IF v_cur_make IS NULL THEN
      NEW.parsed_make := i.make;
      IF nullif(btrim(NEW.parsed_model), '') IS NULL
         OR lower(replace(i.make, '-', ' ')) LIKE lower(replace(btrim(NEW.parsed_model), '-', ' ')) || '%' THEN
        NEW.parsed_model := i.model;
      END IF;
    ELSIF lower(v_cur_make) <> lower(i.make)
          AND lower(replace(i.make, '-', ' ')) LIKE lower(replace(v_cur_make, '-', ' ')) || ' %' THEN
      NEW.parsed_make := i.make;      -- "Sea" + "Ray ..." is Sea Ray; the model is what follows the whole make
      NEW.parsed_model := i.model;
    ELSIF nullif(btrim(NEW.parsed_model), '') IS NULL AND i.model IS NOT NULL
          AND (lower(v_cur_make) = lower(i.make)
               OR EXISTS (SELECT 1 FROM public.vehicle_text_make_prefix(v_cur_make) k WHERE k.make = i.make AND k.consumed = length(v_cur_make))) THEN
      NEW.parsed_model := i.model;
    END IF;
    IF NEW.parsed_year IS NULL AND i.year IS NOT NULL AND i.year <= extract(year FROM now())::int + 1 THEN
      NEW.parsed_year := i.year;
    END IF;
  END IF;
  IF v_old IS DISTINCT FROM jsonb_build_object('parsed_year', NEW.parsed_year, 'parsed_make', NEW.parsed_make, 'parsed_model', NEW.parsed_model) THEN
    NEW.raw_scrape_data := coalesce(NEW.raw_scrape_data, '{}'::jsonb) || jsonb_build_object('title_identity',
      v_old || jsonb_build_object('run', 'marketplace_title_identity_20261213085700'));
  END IF;
  RETURN NEW;
END $fn$;
COMMENT ON FUNCTION public.trg_marketplace_listing_title_identity() IS
  'BEFORE INSERT OR UPDATE on marketplace_listings: completes parsed_year / parsed_make / parsed_model from the title (marketplace_title_identity) where the client sent nothing, one word of a longer make, or a size in inches as the year. What the client sent is kept in raw_scrape_data.title_identity.';

-- ---------------------------------------------------------------------------------------------------------------------
-- rules, by vehicle id
DROP FUNCTION IF EXISTS public.vehicle_parse_repair_candidates(uuid, uuid);
CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_candidates(p_ids uuid[])
RETURNS TABLE (vehicle_id uuid, repair text, writer text, corrections jsonb, source jsonb, reason text)
LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $fn$
  -- one keyed read of the named vehicles; every rule below reads these rows
  WITH r AS MATERIALIZED (
    SELECT v.id, v.year, v.make, v.model, v.vin, v.sale_price, v.asking_price, v.title, v.listing_title, v.body_style,
           v.auction_source, v.discovery_url, v.listing_url, v.listing_kind
      FROM public.vehicles v
     WHERE v.id = ANY (p_ids) AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL),
  -- Facebook rows with the title of the listing they were made from (the newest listing when there are several)
  fb AS MATERIALIZED (
    SELECT v.*, m.id AS listing_id, m.url AS listing_page, m.title AS listing_text,
           i.year AS t_year, i.make AS t_make, i.model AS t_model, i.size_read_as_year, i.part_ad
      FROM r v
      CROSS JOIN LATERAL (SELECT ml.id, ml.url, ml.title FROM public.marketplace_listings ml
                           WHERE ml.vehicle_id = v.id AND ml.title IS NOT NULL ORDER BY ml.created_at DESC LIMIT 1) m
      CROSS JOIN LATERAL public.marketplace_title_identity(m.title) i
     WHERE v.auction_source IN ('facebook_marketplace', 'facebook-marketplace') AND v.listing_kind = 'vehicle'
       AND (nullif(btrim(v.model), '') IS NULL OR nullif(btrim(v.make), '') IS NULL OR v.year IS NULL OR i.size_read_as_year))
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
  UNION ALL
  -- Facebook: the listing title names the vehicle; the client's parse kept one word of a two-word make or no model
  SELECT v.id, 'facebook_identity_from_listing_title', 'correct_vehicle_sale_provenance_batch',
         CASE WHEN nullif(btrim(v.make), '') IS NULL OR c.make_extended
              THEN jsonb_build_object('make', jsonb_build_object('value', v.t_make, 'expected', v.make)) ELSE '{}'::jsonb END
         || CASE WHEN (nullif(btrim(v.model), '') IS NULL AND v.t_model IS NOT NULL) OR (c.model_is_make_word AND v.t_model IS DISTINCT FROM v.model)
              THEN jsonb_build_object('model', jsonb_build_object('value', v.t_model, 'expected', v.model)) ELSE '{}'::jsonb END
         || CASE WHEN v.year IS NULL AND v.t_year IS NOT NULL
              THEN jsonb_build_object('year', jsonb_build_object('value', v.t_year, 'expected', NULL)) ELSE '{}'::jsonb END,
         jsonb_build_object('type', 'listing_title', 'ref', 'marketplace_listings/' || v.listing_id, 'url', v.listing_page, 'title', v.listing_text),
         'the Facebook listing title names the make and model; the stored row had dropped part of it'
    FROM fb v
    CROSS JOIN LATERAL (SELECT
        nullif(btrim(v.make), '') IS NOT NULL AND lower(v.make) <> lower(v.t_make)
          AND lower(replace(v.t_make, '-', ' ')) LIKE lower(replace(btrim(v.make), '-', ' ')) || ' %' AS make_extended,
        nullif(btrim(v.make), '') IS NULL AND nullif(btrim(v.model), '') IS NOT NULL
          AND lower(replace(v.t_make, '-', ' ')) LIKE lower(replace(btrim(v.model), '-', ' ')) || '%' AS model_is_make_word) c
   WHERE v.t_make IS NOT NULL AND NOT v.part_ad
     AND (v.year IS NULL OR v.t_year IS NULL OR v.year = v.t_year)
     AND (v.t_year IS NULL OR v.t_year <= extract(year FROM now())::int + 1)
     AND (nullif(btrim(v.make), '') IS NULL OR c.make_extended OR lower(v.make) = lower(v.t_make)
          OR EXISTS (SELECT 1 FROM public.vehicle_text_make_prefix(btrim(v.make)) k2 WHERE k2.make = v.t_make AND k2.consumed = length(btrim(v.make))))
     AND (nullif(btrim(v.make), '') IS NOT NULL OR nullif(btrim(v.model), '') IS NULL OR c.model_is_make_word)
  UNION ALL
  -- Facebook: a parts advert (no model year at the start, a part named in the title) made into a vehicle
  SELECT v.id, 'facebook_part_ad_not_a_vehicle', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('listing_kind', jsonb_build_object('value', 'non_vehicle_item', 'expected', v.listing_kind)),
         jsonb_build_object('type', 'listing_title', 'ref', 'marketplace_listings/' || v.listing_id, 'url', v.listing_page, 'title', v.listing_text),
         'the Facebook listing title offers a part (wheels, glass, an engine), not a vehicle'
    FROM fb v
   WHERE v.part_ad AND (nullif(btrim(v.model), '') IS NULL OR nullif(btrim(v.make), '') IS NULL)
  UNION ALL
  -- Facebook: a size in inches at the start of the title (26" wheels) read as the model year
  SELECT v.id, 'facebook_size_read_as_year', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('year', jsonb_build_object('value', NULL, 'expected', v.year)),
         jsonb_build_object('type', 'listing_title', 'ref', 'marketplace_listings/' || v.listing_id, 'url', v.listing_page, 'title', v.listing_text,
                            'finding', 'the number at the start of the title is a size in inches, not a model year; the year is unknown'),
         'a size in inches at the start of the Facebook title was read as the model year; the year is unknown'
    FROM fb v
   WHERE v.size_read_as_year AND v.t_year IS NULL AND v.year IS NOT NULL
     AND v.year % 100 = (substring(btrim(v.listing_text) FROM '^[0-9]{2}'))::int
  UNION ALL
  -- a model the noise strip left with a dangling word or mark ("Kombi Bus in", "SL500R,")
  SELECT v.id, 'model_dangling_tail', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('model', jsonb_build_object('value', t.fixed, 'expected', v.model)),
         jsonb_build_object('type', 'rule', 'ref', 'vehicle_model_strip_dangling_tail', 'url', coalesce(v.discovery_url, v.listing_url), 'model_as_written', v.model),
         'the earlier strip of listing words left a connector or a mark at the end of the model'
    FROM r v
    CROSS JOIN LATERAL (SELECT public.vehicle_model_strip_dangling_tail(v.model) AS fixed) t
   WHERE v.model IS NOT NULL AND t.fixed IS DISTINCT FROM v.model AND length(t.fixed) >= 2
     AND EXISTS (SELECT 1 FROM public.vehicle_parse_repair_queue q WHERE q.vehicle_id = v.id AND q.repair = 'model_listing_noise' AND q.status = 'applied')
  UNION ALL
  -- erclassics slug words written in title case that are letters, not words (Mga, Mgb, Mkiii)
  SELECT v.id, 'erclassics_model_case', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('model', jsonb_build_object('value', public.vehicle_slug_text_case(v.model), 'expected', v.model)),
         jsonb_build_object('type', 'rule', 'ref', 'vehicle_slug_text_case', 'url', coalesce(v.listing_url, v.discovery_url), 'model_as_written', v.model),
         'the model came from a lower-cased URL slug; its letter designations are written in capitals'
    FROM r v
   WHERE v.model IS NOT NULL AND public.vehicle_slug_text_case(v.model) IS DISTINCT FROM v.model
     AND EXISTS (SELECT 1 FROM public.vehicle_parse_repair_queue q WHERE q.vehicle_id = v.id AND q.repair = 'erclassics_identity_from_url'
                    AND q.status = 'applied' AND q.corrections -> 'model' ->> 'value' = v.model)
$fn$;
COMMENT ON FUNCTION public.vehicle_parse_repair_candidates(uuid[]) IS
  'What the parse repair rules propose for the named vehicles: one row per vehicle and rule with the writer, the corrections (value and expected) and the source. Read-only; vehicle_parse_repair_sweep queues the rows.';
REVOKE ALL ON FUNCTION public.vehicle_parse_repair_candidates(uuid[]) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_sweep(p_n integer DEFAULT 1000)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE c public.vehicle_parse_repair_cursor%ROWTYPE; v_n integer := least(greatest(coalesce(p_n, 1000), 1), 1000);
        v_ids uuid[]; v_new uuid[] := '{}'; v_to timestamptz; v_queued integer;
BEGIN
  INSERT INTO public.vehicle_parse_repair_cursor (rules_version) VALUES (public.vehicle_parse_repair_rules_version())
  ON CONFLICT (singleton) DO NOTHING;
  SELECT * INTO c FROM public.vehicle_parse_repair_cursor FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('skipped', 'another sweep holds the cursor'); END IF;
  -- named rows first
  WITH d AS (DELETE FROM public.vehicle_parse_repair_backlog b
              WHERE b.vehicle_id IN (SELECT vehicle_id FROM public.vehicle_parse_repair_backlog ORDER BY named_at, vehicle_id LIMIT v_n)
             RETURNING b.vehicle_id)
  SELECT coalesce(array_agg(vehicle_id), '{}') INTO v_ids FROM d;
  -- then rows created since the cursor, oldest first, up to a whole created_at value so equal stamps are never split
  v_to := c.created_after;
  IF cardinality(v_ids) < v_n THEN
    SELECT v.created_at INTO v_to FROM public.vehicles v
     WHERE v.created_at > coalesce(c.created_after, now() - interval '1 day') AND v.created_at <= now() - interval '1 minute'
     ORDER BY v.created_at OFFSET (v_n - cardinality(v_ids) - 1) LIMIT 1;
    IF v_to IS NULL THEN v_to := now() - interval '1 minute'; END IF;
    SELECT coalesce(array_agg(x.id), '{}') INTO v_new FROM (
      SELECT v.id FROM public.vehicles v
       WHERE v.created_at > coalesce(c.created_after, now() - interval '1 day') AND v.created_at <= v_to
       ORDER BY v.created_at LIMIT 2000) x;
  END IF;
  INSERT INTO public.vehicle_parse_repair_queue (vehicle_id, repair, writer, corrections, source, reason)
  SELECT k.vehicle_id, k.repair, k.writer, k.corrections, k.source, k.reason
    FROM public.vehicle_parse_repair_candidates(v_ids || v_new) k
   WHERE k.corrections <> '{}'::jsonb
  ON CONFLICT (vehicle_id, repair) DO NOTHING;
  GET DIAGNOSTICS v_queued = ROW_COUNT;
  UPDATE public.vehicle_parse_repair_cursor SET
    rules_version = public.vehicle_parse_repair_rules_version(), created_after = greatest(v_to, c.created_after), updated_at = now();
  RETURN jsonb_build_object('queued', v_queued, 'named', cardinality(v_ids), 'new', cardinality(v_new), 'created_after', v_to);
END $fn$;
COMMENT ON FUNCTION public.vehicle_parse_repair_sweep(integer) IS
  'Reads at most 1,000 vehicles a call, by key: ids named in vehicle_parse_repair_backlog, then vehicles created since vehicle_parse_repair_cursor.created_after. Queues what vehicle_parse_repair_candidates proposes for them (once per vehicle x repair). Cron vehicle-parse-repair-sweep.';
REVOKE ALL ON FUNCTION public.vehicle_parse_repair_sweep(integer) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- the rows to read for the new rules, named by key
INSERT INTO public.vehicle_parse_repair_backlog (vehicle_id, named_by)
SELECT DISTINCT q.vehicle_id, '20261213085700:text_rules'
  FROM public.vehicle_parse_repair_queue q
 WHERE q.status = 'applied'
   AND ((q.repair = 'model_listing_noise' AND public.vehicle_model_strip_dangling_tail(q.corrections -> 'model' ->> 'value') IS DISTINCT FROM q.corrections -> 'model' ->> 'value')
     OR (q.repair = 'erclassics_identity_from_url' AND public.vehicle_slug_text_case(q.corrections -> 'model' ->> 'value') IS DISTINCT FROM q.corrections -> 'model' ->> 'value'))
ON CONFLICT (vehicle_id) DO NOTHING;

INSERT INTO public.vehicle_parse_repair_backlog (vehicle_id, named_by)
SELECT DISTINCT m.vehicle_id, '20261213085700:facebook_titles'
  FROM public.marketplace_listings m
 WHERE m.vehicle_id IS NOT NULL AND m.title IS NOT NULL
   AND (nullif(btrim(m.parsed_model), '') IS NULL OR nullif(btrim(m.parsed_make), '') IS NULL OR m.parsed_year IS NULL
        OR m.title ~ '^\s*[0-9]{2}\s?("|''''|in\M|inch)'
        OR lower(btrim(m.parsed_make) || ' ' || split_part(btrim(m.parsed_model), ' ', 1)) IN (
             SELECT lower(replace(x, '-', ' ')) FROM public.canonical_makes cm
              CROSS JOIN LATERAL unnest(ARRAY[cm.canonical_name, cm.display_name, cm.short_name]) x
              WHERE cm.is_active IS NOT FALSE AND x ~ '[ -]'))
ON CONFLICT (vehicle_id) DO NOTHING;

COMMIT;

-- the listing hook, with short lock waits (marketplace_listings is written every few seconds)
DO $trg$
DECLARE i integer;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.marketplace_listings'::regclass AND tgname = 'trg_00_title_identity') THEN RETURN; END IF;
  FOR i IN 1..40 LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      CREATE TRIGGER trg_00_title_identity BEFORE INSERT OR UPDATE OF title, parsed_year, parsed_make, parsed_model
        ON public.marketplace_listings FOR EACH ROW EXECUTE FUNCTION public.trg_marketplace_listing_title_identity();
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
  RAISE EXCEPTION 'trg_00_title_identity: marketplace_listings stayed locked for 40 attempts';
END $trg$;
