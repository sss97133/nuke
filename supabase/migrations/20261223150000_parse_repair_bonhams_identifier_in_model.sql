-- Parse repair (20261223150000): a VIN, chassis or engine number left in the model of a Bonhams car.
--
-- Measured 2026-12-23: 1,001 live Bonhams vehicles carry a labelled identifier in vehicles.model ("z8 vin. <vin>",
-- "speedster chassis no. <no>"), so they join no cohort, no comparable and no model page. The parser of the day cut
-- "chassis no." but not "VIN."; the current one strips a 17-character VIN, and this change's code strips the rest.
-- Read-only run of the rule below over those ids: 979 corrected, 8 left (nothing before the label), 12 left (no number
-- after the label), 2 are not vehicles.
-- What this does:
--   1. vehicle_parse_repair_candidates gains bonhams_identifier_in_model. It writes model only, through
--      correct_vehicle_sale_provenance_batch; the text as written stays in the repair's source. It never writes vin: the number
--      is testimony, landed as evidence by the stated-lot reader (20261223140000).
--   2. The affected vehicles are named in vehicle_parse_repair_backlog, which the sweep reads first (400 per 15 minutes).
-- Tables written: vehicle_parse_repair_backlog here; vehicles.model later, by the repair tick.
-- The function body is the live one (md5 checked below) plus one branch.
-- Reversal: restore the body from 20261213151100; vehicle_parse_repair_queue keeps every model as it was written.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

DO $guard$ BEGIN
  IF md5(pg_get_functiondef('public.vehicle_parse_repair_candidates(uuid[])'::regprocedure)) <> 'f80c6b9bfa0de0713b8324eae88c8fb1'
     AND pg_get_functiondef('public.vehicle_parse_repair_candidates(uuid[])'::regprocedure) NOT LIKE '%bonhams_identifier_in_model%' THEN
    RAISE EXCEPTION 'vehicle_parse_repair_candidates changed since 2026-12-23; rebuild this migration on its current body';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_rules_version() RETURNS text LANGUAGE sql IMMUTABLE AS $fn$ SELECT '20261223150000'::text $fn$;

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_candidates(p_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, repair text, writer text, corrections jsonb, source jsonb, reason text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- one keyed read of the named vehicles; every rule below reads these rows
  WITH r AS MATERIALIZED (
    SELECT v.id, v.year, v.make, v.model, v.vin, v.sale_price, v.asking_price, v.title, v.listing_title, v.body_style,
           v.auction_source, v.discovery_url, v.listing_url, v.listing_kind, v.canonical_make_id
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
       AND (nullif(btrim(v.model), '') IS NULL OR nullif(btrim(v.make), '') IS NULL OR v.year IS NULL OR i.size_read_as_year)),
  -- sold rows with no year: the year the row's own stored evidence states (description statement, VIN, lot heading)
  ny AS MATERIALIZED (
    SELECT v.id, v.vin, coalesce(v.discovery_url, v.listing_url) AS url, e.year AS e_year, e.evidence, e.quote
      FROM r v
      JOIN public.vehicles d ON d.id = v.id
      CROSS JOIN LATERAL public.vehicle_year_from_stored_evidence(d.description, v.vin, extract(year FROM d.sale_date)::integer) e
     WHERE v.year IS NULL AND v.sale_price > 0 AND coalesce(v.listing_kind, 'vehicle') = 'vehicle')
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
  UNION ALL
  -- Mecum: the lot name in the URL is memorabilia by the reviewed listing_kind_rules (press kit, lobby card, movie poster, guitar)
  SELECT v.id, 'mecum_lot_name_not_a_vehicle', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('listing_kind', jsonb_build_object('value', 'non_vehicle_item', 'expected', v.listing_kind)),
         jsonb_build_object('type', 'lot_name_rule', 'ref', s.url, 'lot_name', s.slug, 'listing_kind_rule_id', s.rule_id),
         'the Mecum lot name matches a listing_kind_rules pattern for memorabilia; the make and model fields held its words'
    FROM r v
    CROSS JOIN LATERAL (SELECT coalesce(v.discovery_url, v.listing_url) AS url) u
    CROSS JOIN LATERAL (SELECT u.url, replace(substring(u.url FROM 'mecum\.com/lots/[0-9]+/([^/?#]+)'), '-', ' ') AS slug) g
    CROSS JOIN LATERAL (SELECT g.url, g.slug, public.classify_listing_kind(g.slug, v.vin) AS rule_id) s
   WHERE v.auction_source = 'mecum' AND v.listing_kind = 'vehicle' AND v.canonical_make_id IS NULL
     AND s.slug IS NOT NULL AND s.rule_id IS NOT NULL
  UNION ALL
  -- Bonhams: the first model word was read into the make ("Mercer Raceabout" / "roadster")
  SELECT v.id, 'bonhams_model_word_in_make', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('make', jsonb_build_object('value', k.make, 'expected', v.make),
                            'model', jsonb_build_object('value', btrim(k.rest || ' ' || coalesce(v.model, '')), 'expected', v.model)),
         jsonb_build_object('type', 'rule', 'ref', coalesce(v.discovery_url, v.listing_url, 'vehicles/' || v.id), 'make_as_written', v.make, 'model_as_written', v.model),
         'the make field held a canonical make followed by the first word of the model; the words are unchanged, only where they sit'
    FROM r v
    CROSS JOIN LATERAL (SELECT p.make, regexp_replace(substr(btrim(v.make), p.consumed + 1), '^[\s-]+', '') AS rest
                          FROM public.vehicle_text_make_prefix(btrim(v.make)) p WHERE p.consumed < length(btrim(v.make))) k
   WHERE v.auction_source = 'bonhams' AND v.listing_kind = 'vehicle' AND v.canonical_make_id IS NULL
     AND k.rest <> '' AND k.rest !~* '^(by|and|et|&|/)(\s|$)'
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_text_make_prefix(k.rest))
  UNION ALL
  -- a sold row with no year, where the row's stored description or VIN states one
  SELECT n.id, 'sold_year_from_stored_evidence', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('year', jsonb_build_object('value', n.e_year, 'expected', NULL)),
         jsonb_build_object('type', n.evidence,
                            'ref', CASE WHEN n.evidence = 'vin_position_10' THEN 'vehicles/' || n.id || '#vin'
                                        ELSE coalesce(n.url, 'vehicles/' || n.id) || '#description' END,
                            'read_from', CASE WHEN n.evidence = 'vin_position_10' THEN 'vehicles.vin' ELSE 'vehicles.description' END,
                            'quote', left(n.quote, 240)),
         CASE n.evidence
           WHEN 'title_statement' THEN 'the listing has no year in its name; its description states the year on the title'
           WHEN 'vin_position_10' THEN 'the listing has no year in its name; the tenth character of its 17-character VIN is the model year'
           WHEN 'lot_heading' THEN 'the year stands in the lot heading stored in the description and was not read into year'
           ELSE 'the listing has no year in its name; its description states the year the car was built' END
    FROM ny n
  UNION ALL
  -- a lot with no year whose lot name the kind rules read as an object: Mecum lot names without a leading model year,
  -- Bonhams lots catalogued with an article ("A Stephen Grebel sidelamp") and no chassis, frame, engine or registration number
  SELECT v.id, 'lot_name_without_year_not_a_vehicle', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('listing_kind', jsonb_build_object('value', 'non_vehicle_item', 'expected', v.listing_kind)),
         jsonb_build_object('type', 'lot_name_rule', 'ref', coalesce(v.discovery_url, v.listing_url, 'vehicles/' || v.id),
                            'lot_name', left(n.lot_name, 200), 'listing_kind_rule_id', n.rule_id),
         'the lot has no year and its lot name matches a listing_kind_rules row for objects that are not vehicles'
    FROM r v
    CROSS JOIN LATERAL (
      SELECT 'mecum lot name: ' || replace(substring(coalesce(v.discovery_url, v.listing_url) FROM 'mecum\.com/lots/[^/]+/([^/?#]+)'), '-', ' ') AS lot_name
       WHERE v.auction_source = 'mecum'
      UNION ALL
      SELECT 'bonhams lot name: ' || left(x.t, 160)
        FROM (SELECT regexp_replace(coalesce(d.description, ''), '\s+', ' ', 'g') AS t FROM public.vehicles d WHERE d.id = v.id) x
       WHERE v.auction_source = 'bonhams' AND length(x.t) > 20 AND x.t !~* '(chassis|frame|engine|registration) no') g
    CROSS JOIN LATERAL (SELECT g.lot_name, public.classify_listing_kind(g.lot_name, v.vin) AS rule_id) n
   WHERE v.year IS NULL AND v.listing_kind = 'vehicle' AND v.auction_source IN ('mecum', 'bonhams')
     AND n.lot_name IS NOT NULL AND n.rule_id IS NOT NULL
     -- the Mecum shape rule does not sweep a lot name headed by a canonical make ("Ford ...", "John Deere ..."): that stays a vehicle
     AND NOT (v.auction_source = 'mecum'
              AND EXISTS (SELECT 1 FROM public.listing_kind_rules lr WHERE lr.id = n.rule_id AND lr.match_pattern LIKE '^mecum lot name:%')
              AND EXISTS (SELECT 1 FROM public.vehicle_text_make_prefix(substr(n.lot_name, 17))))
  UNION ALL
  -- Bonhams: the lot name's identifier was read into the model ("z8 vin. <vin>", "speedster chassis no. <no>, engine no. <no>").
  -- The model ends where the first labelled number starts. A name with nothing before the label, or no number after it, is left.
  SELECT v.id, 'bonhams_identifier_in_model', 'correct_vehicle_sale_provenance_batch',
         jsonb_build_object('model', jsonb_build_object('value', k.model, 'expected', v.model)),
         jsonb_build_object('type', 'rule', 'ref', coalesce(v.discovery_url, v.listing_url, 'vehicles/' || v.id), 'model_as_written', v.model),
         'the model field held the lot name through its VIN, chassis, frame, engine, serial or body number; the model is the words before that label'
    FROM r v
    CROSS JOIN LATERAL (SELECT btrim(regexp_replace(v.model,
           '[\s,(]*(?:(?:\y(?:chassis|frame|engine|serial|body)\s*(?:no|nos|number)?|\yvin(?:\s*no)?)\s*[.:]+|vin[.:])\s*(?:no\.?\s*)?(?=[a-z0-9*/-]*[0-9])[a-z0-9*/-]{4,}.*$', '', 'i'), ' ,-(') AS model) k
   WHERE v.auction_source = 'bonhams' AND v.listing_kind = 'vehicle'
     AND v.model ~* '(chassis|frame|engine|serial|body|vin)\s*(no|nos|number)?\s*[.:]'
     AND k.model <> '' AND k.model <> btrim(v.model, ' ,-(')
$function$;

INSERT INTO public.vehicle_parse_repair_backlog (vehicle_id, named_by)
SELECT v.id, '20261223150000 bonhams_identifier_in_model'
  FROM public.vehicles v
 WHERE v.auction_source = 'bonhams' AND v.listing_kind = 'vehicle' AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
   AND v.model ~* '(chassis|frame|engine|serial|body|vin)\s*(no|nos|number)?\s*[.:]'
ON CONFLICT DO NOTHING;
