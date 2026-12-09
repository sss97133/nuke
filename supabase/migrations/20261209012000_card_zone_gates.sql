-- card_zone_requirements: the programmatic contract every card zone must meet before it prints.
--
-- WHY. Owner, 2026-12-08: "make and model are supposed to be exactly accurate to the vehicle, the period-correct
-- branding logo, typo[graphy]. You can't use a zone unless you have all the assets established. It's more important
-- you pivot to establish the programmatic requirement of every zone." The doctrine (card_zone_doctrine) says what a
-- zone is for and what it does when its datum is absent; nothing says what a zone needs before it may print, so a
-- card could set a raw make string in a stock font where the brand's mark belongs.
--
-- WHAT (additive; no existing table or function changes).
-- 1. card_zone_requirements: one row per (zone, requirement): the datum or asset, its source table/column or reader,
--    its identity key, the provenance it must carry, its freshness, and whether it blocks. Covers the 13 doctrine
--    zones and the frame-layer zones of card_frame_zones (credit, counts, seller, title, cylinders, flavor; bar, move
--    and move2 read the doctrine zone they stand for).
-- 2. card_venue_marks: the venue mark for a normalised source label. Until now this lived only in the iOS app
--    (VehicleFirstScreen.markFiles); the files are nuke_frontend/public/source-logos. card_venue_inks keeps the ink.
-- 3. card_zone_readiness(uuid[]): for each vehicle and zone, ready or absent, the doctrine absence action, and what
--    is missing. Period make marks come from the existing vehicle_visual_assets / vehicle_identity_marks (no new
--    brand table); model lettering from vehicle_identity_marks model_wordmark; the model line from canonical_models.
-- 4. brand_marks (view): one reader over the brand art that already exists, with era range, vector flag and
--    provenance: vehicle_visual_assets (make / emblem / model / variant art) and vehicle_identity_marks (marque
--    emblems, model wordmarks, badges). A view, not a second table, so the two catalogues cannot drift.
-- 5. card_zone_coverage(uuid[]): per zone, how many of the given cards can print it and the top missing items.
--
-- Gate: a zone prints only when every blocking requirement holds; otherwise it applies its doctrine absence
-- (omit / yield / print_unknown). No generic substitute counts as an asset.
--
-- Reads at call time: vehicles, canonical_makes, canonical_models, vehicle_identity_marks, vehicle_visual_assets,
-- vehicle_images, vehicle_card_face_fold, vehicle_card_cohort, vehicle_card_numbers, vehicle_card_scarcity(),
-- card_lot_engagement(), live_finish_estimates(), classified_asks_live, card_production_rarity_scale,
-- card_design_imprints, card_zone_doctrine. Writes: none at runtime. Batches are capped at 500 vehicles.
--
-- REVERT: supabase/rollbacks/20261209012000_card_zone_gates_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.card_zone_requirements (
  zone_key     text NOT NULL,
  req_key      text NOT NULL,
  req_kind     text NOT NULL CHECK (req_kind IN ('datum', 'asset', 'gate')),
  source       text NOT NULL,
  identity_key text NOT NULL,
  provenance   text NOT NULL,
  freshness    text,
  blocking     boolean NOT NULL DEFAULT true,
  rule         text NOT NULL,
  run_id       text NOT NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  retired_at   timestamptz,
  PRIMARY KEY (zone_key, req_key)
);
COMMENT ON TABLE public.card_zone_requirements IS
'What a card zone needs before it prints: each required datum or asset with its source, identity key, provenance and freshness. A zone prints only when every blocking row holds; otherwise its card_zone_doctrine absence applies. Checked by card_zone_readiness(uuid[]). Writers: migrations only.';

INSERT INTO public.card_zone_requirements
  (zone_key, req_key, req_kind, source, identity_key, provenance, freshness, blocking, rule, run_id) VALUES
  ('name', 'year', 'datum', 'vehicles.year', 'vehicles.id', 'vehicles.year_source', NULL, true, 'The model year the name plate prints; also the era key for every period asset on the card.', 'card-zone-requirements-20261209'),
  ('name', 'model_line', 'datum', 'canonical_models.canonical_model (+ canonical_series, aliases) matched to coalesce(vehicles.normalized_model, vehicles.model) for vehicles.canonical_make_id and a year inside year_start..year_end', 'canonical_models.id', 'canonical_models row (the taxonomy citation) and vehicles.model_source', NULL, true, 'The exact model line from the vehicle taxonomy for that make and model year. A model string the taxonomy does not hold for that year does not print as the name.', 'card-zone-requirements-20261209'),
  ('name', 'model_provenance', 'datum', 'vehicles.model_source', 'vehicles.id', 'vehicles.model_source names who asserted the model', NULL, true, 'No uncited model line.', 'card-zone-requirements-20261209'),
  ('name', 'period_model_lettering', 'asset', 'vehicle_identity_marks (mark_kind model_wordmark, vetted, svg_markup) for the brand and canonical model, year inside year_start..year_end', 'vehicle_identity_marks.id', 'provenance_note, source_asset_id', NULL, true, 'Where the brand''s own lettering for that model is recorded, the period-correct vetted vector covering the model year is required. Nuke''s name type role (card_type_roles.name) sets the model line only where no brand lettering is recorded; it never imitates a brand script.', 'card-zone-requirements-20261209'),
  ('make', 'canonical_make', 'datum', 'vehicles.canonical_make_id -> canonical_makes', 'canonical_makes.id', 'canonical_make_citations', NULL, true, 'The make resolved to its canonical entity; a raw make string never prints.', 'card-zone-requirements-20261209'),
  ('make', 'period_make_mark', 'asset', 'brand_marks (view over vehicle_visual_assets and vehicle_identity_marks): usable, vector, mark_role make or emblem, era_basis evidenced with era_from..era_to covering the model year, or current_at_pin only for years >= era_from', 'vehicle_visual_assets.id | vehicle_identity_marks.id', 'source_url, evidence_url, license, sha256_base64 | provenance_note', NULL, true, 'The period-correct vector wordmark or emblem for that make and model year (Pontiac 1975 is not Pontiac 2005). A stock font or typed make standing in for the mark is a FAIL; with no mark the zone is omitted (doctrine absence omit).', 'card-zone-requirements-20261209'),
  ('art', 'gated_photo', 'asset', 'vehicle_images (vehicle_id, shot_type whole_vehicle, people_present false, bbox, is_sensitive not true, frame_read_at)', 'vehicle_images.id', 'frame_read_by, frame_read_run, frame_read_at', NULL, true, 'Art that passed the gate: a measured whole-vehicle photo with no people, fitted whole (photo_fit fit).', 'card-zone-requirements-20261209'),
  ('state', 'state_mark', 'asset', 'card_state_marks (label, symbol, rule)', 'card_state_marks.state_key', 'card_state_marks.reasoning', NULL, true, 'The mark for the first state rule that holds.', 'card-zone-requirements-20261209'),
  ('state', 'listing_status', 'datum', 'vehicle_card_cohort.listing_kind, classified_asks_live, vehicles.auction_status / sale_status', 'vehicles.id', 'vehicle_card_cohort.as_of', '48 hours', true, 'A status older than 48 hours on an open listing prints status unknown (doctrine absence print_unknown).', 'card-zone-requirements-20261209'),
  ('state', 'clock', 'datum', 'vehicles.auction_end_date (live lots)', 'vehicles.id', 'the listing observation', NULL, true, 'A live lot needs its end time; the clock prints only in this zone.', 'card-zone-requirements-20261209'),
  ('price', 'price', 'datum', 'vehicle_card_cohort.price', 'vehicles.id', 'vehicle_card_cohort.price_basis', '7 days', true, 'The current bid on a live lot, the ask on a classified, the hammer on a sold lot, with its label. A similar-sales median is the analysis zone''s datum and never prints as the price.', 'card-zone-requirements-20261209'),
  ('price', 'band_palette', 'asset', 'card_zone_palettes palette band', 'card_zone_palettes (palette_key, case_key)', 'card_zone_palettes.rule', NULL, true, 'The band case colours the price plate.', 'card-zone-requirements-20261209'),
  ('analysis', 'estimate_or_band', 'datum', 'live_finish_estimates(ids) model 32 rows; else the similar-sales band (vehicle_card_cohort.price_basis ''market_pulse_live band_p50 (N similar sales)''); else classified_asks_live.sold_positioned', 'vehicles.id', 'estimated_at / band sale count / classified_asks_live.observation_id', 'the estimator''s writer_at', true, 'With neither, the zone prints the no_band case (print_unknown), never an empty panel.', 'card-zone-requirements-20261209'),
  ('engagement', 'thread_or_page_counts', 'datum', 'card_lot_engagement(ids): bids, bidders, comments, watchers, views', 'vehicles.id', 'thread_read_at, page_basis, page_read_at', NULL, true, 'Counts print only when a thread or page was read (thread_read_at or page_read_at); zeros from an unread lot are not counts. With neither, the row yields to the specs (absence yield).', 'card-zone-requirements-20261209'),
  ('figure', 'horsepower', 'datum', 'vehicle_card_face_fold.horsepower, else vehicles.horsepower', 'vehicles.id', 'vehicle_card_face_fold.headline_basis', NULL, true, 'Horsepower only; no hex without a measured figure (absence omit).', 'card-zone-requirements-20261209'),
  ('specs', 'specs', 'datum', 'vehicle_card_face_fold.stats (field, basis)', 'vehicles.id', 'stats[].basis', 'vehicle_card_face_fold.folded_at', true, 'Whole label and value pairs in card_frame_zones bar order; overflow to the panel with +N.', 'card-zone-requirements-20261209'),
  ('set', 'card_number', 'datum', 'vehicle_card_numbers (make_key, model_key, n)', 'vehicle_card_numbers.vehicle_id', 'card_number_families', NULL, true, 'The card number n / N.', 'card-zone-requirements-20261209'),
  ('set', 'cited_production', 'datum', 'vehicle_card_scarcity(ids).produced, source_url, production_row_id', 'production_row_id', 'vehicle_card_scarcity.source_url', NULL, true, 'Rarity prints the tier with the cited production count; never a name an agent chose.', 'card-zone-requirements-20261209'),
  ('set', 'rarity_tier_mark', 'asset', 'card_production_rarity_scale (tier, mark_key)', 'card_production_rarity_scale.tier', 'card_production_rarity_scale.production_range', NULL, true, 'The tier''s mark.', 'card-zone-requirements-20261209'),
  ('source', 'venue_mark', 'asset', 'card_venue_marks (label_key -> mark_file, file_path) for the listing''s source; card_venue_inks for the ink', 'card_venue_marks.label_key', 'card_venue_marks.source_note', NULL, true, 'The venue''s own mark. Doctrine absence print_unknown prints the source name; a source label that is an extractor name (drain-no-ai, mecum-fast-discover) is a data-model gap, not a venue.', 'card-zone-requirements-20261209'),
  ('location', 'location', 'datum', 'vehicles.listing_location, else vehicles.city, vehicles.state', 'vehicles.id', 'vehicles.listing_location_source, listing_location_observed_at', NULL, true, 'Omitted when unknown.', 'card-zone-requirements-20261209'),
  ('imprint', 'design_imprint', 'asset', 'card_design_imprints', 'card_design_imprints.design_key', 'design_source_url, rights_url', NULL, true, 'The original NUKE imprint.', 'card-zone-requirements-20261209'),
  ('credit', 'photo_source', 'datum', 'the gated art photo''s row source', 'vehicle_images.id', 'the photo row''s source', NULL, true, 'Frame zone (card_frame_zones credit): prints only with gated art and a known source.', 'card-zone-requirements-20261209'),
  ('counts', 'photos_seen_vin', 'datum', 'vehicle_card_face_fold.photos, seen, vin_confidence', 'vehicles.id', 'vehicle_card_face_fold.folded_at', NULL, true, 'Frame zone (house counts).', 'card-zone-requirements-20261209'),
  ('seller', 'seller_type', 'datum', 'vehicle_card_face_fold.seller_type', 'vehicles.id', 'claim_observation_id', NULL, true, 'Frame zone (claims line).', 'card-zone-requirements-20261209'),
  ('title', 'title_status', 'datum', 'vehicle_card_face_fold.title_status', 'vehicles.id', 'stats basis / claim_observation_id', NULL, true, 'Frame zone (claims line).', 'card-zone-requirements-20261209'),
  ('cylinders', 'cylinders', 'datum', 'vehicle_card_face_fold.cylinders', 'vehicles.id', 'claim_observation_id', NULL, true, 'Frame zone (claims line); not printed where the engine already names it.', 'card-zone-requirements-20261209'),
  ('flavor', 'listing_words', 'datum', 'vehicle_card_face_fold.claim_observation_id, claim_url', 'vehicle_observations.id', 'claim_url, claim_at, claim_trust', NULL, true, 'Frame zone (flavour text): the listing''s own words, cited.', 'card-zone-requirements-20261209'),
  ('bar', 'same_as_specs', 'gate', 'card_zone_readiness zone specs', 'vehicles.id', '-', NULL, true, 'Frame zone bar is the specs zone on the older frames; it reads the specs requirements.', 'card-zone-requirements-20261209'),
  ('move', 'same_as_analysis', 'gate', 'card_zone_readiness zone analysis', 'vehicles.id', '-', NULL, true, 'Frame zone move is the analysis zone on the older frames.', 'card-zone-requirements-20261209'),
  ('move2', 'same_as_state_clock', 'gate', 'card_zone_readiness zone state', 'vehicles.id', '-', NULL, true, 'Frame zone move2 is the state clock on the older frames.', 'card-zone-requirements-20261209')
ON CONFLICT (zone_key, req_key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.card_venue_marks (
  label_key   text PRIMARY KEY CHECK (label_key ~ '^[a-z0-9]+$'),
  mark_file   text NOT NULL,
  file_path   text NOT NULL,
  mime        text NOT NULL,
  is_vector   boolean NOT NULL,
  source_note text NOT NULL,
  run_id      text NOT NULL DEFAULT 'card-zone-requirements-20261209',
  created_at  timestamptz NOT NULL DEFAULT now(),
  retired_at  timestamptz
);
COMMENT ON TABLE public.card_venue_marks IS
'Venue mark for a source label, normalised to lower-case letters and digits (the iOS rule). file_path is under https://nuke.ag. card_venue_inks.mark_file joins for the ink. Writers: migrations only.';

INSERT INTO public.card_venue_marks (label_key, mark_file, file_path, mime, is_vector, source_note) VALUES
  ('bringatrailer', 'bat', '/source-logos/bat.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('bat', 'bat', '/source-logos/bat.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('carsbids', 'cars-and-bids', '/source-logos/cars-and-bids.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('carsandbids', 'cars-and-bids', '/source-logos/cars-and-bids.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('carsandbidscom', 'cars-and-bids', '/source-logos/cars-and-bids.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('craigslist', 'craigslist', '/source-logos/craigslist.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('facebookmarketplace', 'facebook_marketplace', '/source-logos/facebook_marketplace.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('ksl', 'ksl', '/source-logos/ksl.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('kslcars', 'ksl', '/source-logos/ksl.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('mecum', 'mecum', '/source-logos/mecum.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('barrettjackson', 'barrett-jackson', '/source-logos/barrett-jackson.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('ebaymotors', 'ebay-motors', '/source-logos/ebay-motors.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('ebay', 'ebay-motors', '/source-logos/ebay-motors.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('classiccarscom', 'classiccars-com', '/source-logos/classiccars-com.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('grautogallery', 'gr-auto-gallery', '/source-logos/gr-auto-gallery.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('grautogallerycom', 'gr-auto-gallery', '/source-logos/gr-auto-gallery.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('gatewayclassiccars', 'gateway-classic-cars', '/source-logos/gateway-classic-cars.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('streetsideclassics', 'streetside-classics', '/source-logos/streetside-classics.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('barnfinds', 'barnfinds', '/source-logos/barnfinds.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('collectingcars', 'collecting-cars', '/source-logos/collecting-cars.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('pcarmarket', 'pcarmarket', '/source-logos/pcarmarket.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('hemmings', 'hemmings', '/source-logos/hemmings.png', 'image/png', false, 'VehicleFirstScreen.markFiles (iOS), moved to data'),
  ('bonhams', 'bonhams', '/source-logos/bonhams.png', 'image/png', false, 'nuke_frontend/public/source-logos/bonhams.png; label is the file name normalised'),
  ('gooding', 'gooding', '/source-logos/gooding.png', 'image/png', false, 'nuke_frontend/public/source-logos/gooding.png; label is the file name normalised'),
  ('rmsothebys', 'rm-sothebys', '/source-logos/rm-sothebys.png', 'image/png', false, 'nuke_frontend/public/source-logos/rm-sothebys.png; label is the file name normalised'),
  ('jamesedition', 'jamesedition', '/source-logos/jamesedition.png', 'image/png', false, 'nuke_frontend/public/source-logos/jamesedition.png; label is the file name normalised'),
  ('classicdriver', 'classicdriver', '/source-logos/classicdriver.png', 'image/png', false, 'nuke_frontend/public/source-logos/classicdriver.png; label is the file name normalised'),
  ('hagertymarketplace', 'hagerty-marketplace', '/source-logos/hagerty-marketplace.png', 'image/png', false, 'nuke_frontend/public/source-logos/hagerty-marketplace.png; label is the file name normalised'),
  ('sbxcars', 'sbx-cars', '/source-logos/sbx-cars.png', 'image/png', false, 'nuke_frontend/public/source-logos/sbx-cars.png; label is the file name normalised'),
  ('broadarrow', 'broad-arrow', '/source-logos/broad-arrow.png', 'image/png', false, 'nuke_frontend/public/source-logos/broad-arrow.png; label is the file name normalised'),
  ('carandclassic', 'carandclassic', '/source-logos/carandclassic.png', 'image/png', false, 'nuke_frontend/public/source-logos/carandclassic.png; label is the file name normalised'),
  ('motorious', 'motorious', '/source-logos/motorious.png', 'image/png', false, 'nuke_frontend/public/source-logos/motorious.png; label is the file name normalised'),
  ('classiccom', 'classic-com', '/source-logos/classic-com.png', 'image/png', false, 'nuke_frontend/public/source-logos/classic-com.png; label is the file name normalised'),
  ('autotraderclassics', 'autotrader-classics', '/source-logos/autotrader-classics.png', 'image/png', false, 'nuke_frontend/public/source-logos/autotrader-classics.png; label is the file name normalised'),
  ('classiccars', 'classiccars-com', '/source-logos/classiccars-com.png', 'image/png', false, 'nuke_frontend/public/source-logos/classiccars-com.png; label is the file name normalised, a source_platform spelling seen on live cards'),
  ('gatewayclassics', 'gateway-classic-cars', '/source-logos/gateway-classic-cars.png', 'image/png', false, 'nuke_frontend/public/source-logos/gateway-classic-cars.png; label is the file name normalised, a source_platform spelling seen on live cards')
ON CONFLICT (label_key) DO NOTHING;

ALTER TABLE public.card_zone_requirements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_venue_marks       ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS card_zone_requirements_read ON public.card_zone_requirements;
CREATE POLICY card_zone_requirements_read ON public.card_zone_requirements FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS card_venue_marks_read ON public.card_venue_marks;
CREATE POLICY card_venue_marks_read ON public.card_venue_marks FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON public.card_zone_requirements, public.card_venue_marks TO anon, authenticated;


CREATE OR REPLACE VIEW public.brand_marks AS
  SELECT 'vehicle_visual_assets'::text AS catalogue, a.id::text AS mark_id, a.make AS brand,
         CASE WHEN cardinality(a.models) > 0 THEN a.models[1] END AS family,
         a.role AS mark_role, a.year_start AS era_from, a.year_end AS era_to, a.era_basis,
         (a.mime = 'image/svg+xml' OR a.file_path ILIKE '%.svg') AS is_vector,
         a.file_path AS asset, coalesce(a.source_url, a.evidence_url) AS source, a.license,
         (a.era_basis = 'evidenced') AS era_evidenced, a.headline AS usable
  FROM public.vehicle_visual_assets a
  WHERE a.retired_at IS NULL
  UNION ALL
  SELECT 'vehicle_identity_marks', im.id::text, im.brand, im.family,
         CASE im.mark_kind WHEN 'marque_emblem' THEN 'emblem' WHEN 'model_wordmark' THEN 'model' ELSE im.mark_kind END,
         im.year_start, im.year_end, 'evidenced',
         (im.svg_markup IS NOT NULL), 'vehicle_identity_marks.svg_markup', im.provenance_note, NULL,
         true, coalesce(im.vetted, false)
  FROM public.vehicle_identity_marks im;
COMMENT ON VIEW public.brand_marks IS
'Brand art with its era range and provenance, over vehicle_visual_assets and vehicle_identity_marks. A make zone may print only a usable vector mark whose era covers the model year (era_basis current_at_pin covers only years >= era_from). Reader: card_zone_readiness.';
GRANT SELECT ON public.brand_marks TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.card_zone_readiness(p_vehicle_ids uuid[])
RETURNS TABLE (vehicle_id uuid, zone_key text, status text, absence_action text, missing text[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
WITH v AS (
  SELECT x.id, x.year, x.make, coalesce(nullif(btrim(x.normalized_model),''), btrim(x.model)) AS model_line, x.model_source,
         x.canonical_make_id, x.horsepower,
         CASE WHEN x.auction_end_date ~ '^\d{4}-\d{2}-\d{2}' THEN left(x.auction_end_date, 10)::date END AS ends_on, x.auction_status, x.sale_status,
         coalesce(nullif(btrim(x.listing_location),''), nullif(btrim(concat_ws(', ', nullif(btrim(x.city),''), nullif(btrim(x.state),''))),'')) AS place,
         lower(regexp_replace(coalesce(x.listing_source, x.auction_source, x.platform_source, x.source, ''), '[^A-Za-z0-9]', '', 'g')) AS source_key
  FROM public.vehicles x
  WHERE x.id = ANY (p_vehicle_ids[1:500]) AND x.deleted_at IS NULL
),
mk AS (
  SELECT v.id, m.canonical_name, m.display_name
  FROM v JOIN public.canonical_makes m ON m.id = v.canonical_make_id
),
tax AS (   -- the exact model line in the taxonomy for that make and model year
  SELECT DISTINCT ON (v.id) v.id, cm.id AS canonical_model_id, cm.canonical_model
  FROM v JOIN mk ON mk.id = v.id
  JOIN public.canonical_models cm
    ON lower(cm.make) IN (lower(mk.canonical_name), lower(coalesce(mk.display_name, mk.canonical_name)))
   AND v.year BETWEEN coalesce(cm.year_start, 0) AND coalesce(cm.year_end, 9999)
   AND (lower(v.model_line) = lower(cm.canonical_model)
        OR lower(v.model_line) = lower(btrim(cm.canonical_model || ' ' || coalesce(cm.canonical_series, '')))
        OR lower(v.model_line) = ANY (SELECT lower(a) FROM unnest(coalesce(cm.aliases, '{}'::text[])) a))
  ORDER BY v.id, (cm.year_end IS NULL), (coalesce(cm.year_end, 9999) - coalesce(cm.year_start, 0))
),
lettering AS (  -- the brand's own model lettering, where the brand's lettering for that model is recorded
  SELECT v.id,
         bool_or(true) AS recorded,
         bool_or(im.vetted AND im.svg_markup IS NOT NULL AND v.year BETWEEN im.year_start AND coalesce(im.year_end, 9999)) AS covers_year
  FROM v JOIN mk ON mk.id = v.id JOIN tax ON tax.id = v.id
  JOIN public.vehicle_identity_marks im
    ON lower(im.brand) IN (lower(mk.canonical_name), lower(coalesce(mk.display_name, mk.canonical_name)))
   AND im.mark_kind = 'model_wordmark' AND lower(im.family) = lower(tax.canonical_model)
  GROUP BY v.id
),
make_mark AS (  -- a period-correct vector make mark for that model year (brand_marks; no current-only mark for an older car)
  SELECT v.id,
         EXISTS (SELECT 1 FROM public.brand_marks b
                 WHERE b.usable AND b.is_vector AND b.mark_role IN ('make', 'emblem')
                   AND lower(b.brand) IN (lower(mk.canonical_name), lower(coalesce(mk.display_name, mk.canonical_name)))
                   AND ((b.era_basis = 'evidenced' AND v.year BETWEEN coalesce(b.era_from, 0) AND coalesce(b.era_to, 9999))
                     OR (b.era_basis = 'current_at_pin' AND v.year >= b.era_from))) AS ok
  FROM v JOIN mk ON mk.id = v.id
),
art AS (
  SELECT v.id,
         count(i.id) FILTER (WHERE i.frame_read_at IS NOT NULL) AS read_n,
         count(i.id) FILTER (WHERE i.shot_type = 'whole_vehicle' AND i.people_present IS FALSE AND i.bbox IS NOT NULL
                               AND coalesce(i.is_sensitive, false) = false) AS gate_n
  FROM v LEFT JOIN public.vehicle_images i ON i.vehicle_id = v.id
  GROUP BY v.id
),
ff AS (SELECT DISTINCT ON (f.vehicle_id) f.* FROM public.vehicle_card_face_fold f WHERE f.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY f.vehicle_id, f.folded_at DESC NULLS LAST),
co AS (SELECT DISTINCT ON (c.vehicle_id) c.* FROM public.vehicle_card_cohort c WHERE c.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY c.vehicle_id, c.as_of DESC NULLS LAST),
num AS (SELECT DISTINCT ON (n.vehicle_id) n.vehicle_id, n.n FROM public.vehicle_card_numbers n WHERE n.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY n.vehicle_id, n.numbered_at DESC NULLS LAST),
sc AS (SELECT DISTINCT ON (s.vehicle_id) s.* FROM public.vehicle_card_scarcity(p_vehicle_ids[1:500]) s ORDER BY s.vehicle_id, (s.produced IS NOT NULL AND s.source_url IS NOT NULL) DESC),
eng AS (SELECT DISTINCT ON (e.vehicle_id) e.* FROM public.card_lot_engagement(p_vehicle_ids[1:500]) e ORDER BY e.vehicle_id, greatest(e.thread_read_at, e.page_read_at) DESC NULLS LAST),
cal AS (SELECT DISTINCT ON (a.vehicle_id) a.vehicle_id, a.source_platform, a.sold_positioned, a.seen_at FROM public.classified_asks_live a WHERE a.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY a.vehicle_id, a.seen_at DESC NULLS LAST),
est AS (SELECT DISTINCT (r ->> 0)::uuid AS vehicle_id FROM jsonb_array_elements(coalesce(public.live_finish_estimates(p_vehicle_ids[1:500]) -> 'rows', '[]'::jsonb)) r),
checks AS (
  SELECT v.id, z.zone_key, z.missing
  FROM v
  LEFT JOIN mk ON mk.id = v.id LEFT JOIN tax ON tax.id = v.id LEFT JOIN lettering l ON l.id = v.id
  LEFT JOIN make_mark mm ON mm.id = v.id LEFT JOIN art ON art.id = v.id
  LEFT JOIN ff ON ff.vehicle_id = v.id LEFT JOIN co ON co.vehicle_id = v.id LEFT JOIN num ON num.vehicle_id = v.id
  LEFT JOIN sc ON sc.vehicle_id = v.id LEFT JOIN eng ON eng.vehicle_id = v.id
  LEFT JOIN cal ON cal.vehicle_id = v.id LEFT JOIN est ON est.vehicle_id = v.id
  CROSS JOIN LATERAL (SELECT coalesce(nullif(lower(regexp_replace(coalesce(cal.source_platform, ''), '[^A-Za-z0-9]', '', 'g')), ''), v.source_key) AS skey) sk
  CROSS JOIN LATERAL (VALUES
    ('name', array_remove(ARRAY[
        CASE WHEN v.year IS NULL THEN 'year' END,
        CASE WHEN v.model_line IS NULL THEN 'model' END,
        CASE WHEN mk.id IS NULL THEN 'canonical_make' END,
        CASE WHEN v.model_line IS NOT NULL AND mk.id IS NOT NULL AND tax.id IS NULL THEN 'model_line_in_taxonomy_for_year' END,
        CASE WHEN v.model_source IS NULL THEN 'model_provenance' END,
        CASE WHEN l.recorded AND NOT coalesce(l.covers_year, false) THEN 'period_model_lettering' END], NULL)),
    ('make', array_remove(ARRAY[
        CASE WHEN mk.id IS NULL THEN 'canonical_make' END,
        CASE WHEN mk.id IS NOT NULL AND NOT coalesce(mm.ok, false)
             THEN 'period_make_mark:' || mk.canonical_name || ' ' || coalesce((v.year / 10 * 10)::text || 's', 'year?') END], NULL)),
    ('art', array_remove(ARRAY[
        CASE WHEN coalesce(art.read_n, 0) = 0 THEN 'art_frame_not_read'
             WHEN coalesce(art.gate_n, 0) = 0 THEN 'whole_vehicle_photo_without_people' END], NULL)),
    ('state', array_remove(ARRAY[
        CASE WHEN co.vehicle_id IS NULL AND v.auction_status IS NULL AND v.sale_status IS NULL THEN 'listing_status' END,
        CASE WHEN co.listing_kind = 'live' AND v.ends_on IS NULL THEN 'clock_ends_at' END,
        CASE WHEN co.vehicle_id IS NOT NULL AND co.as_of < now() - interval '48 hours'
              AND NOT (v.ends_on IS NOT NULL AND v.ends_on < current_date) THEN 'status_stale_48h' END], NULL)),
    ('price', array_remove(ARRAY[
        CASE WHEN co.price IS NULL THEN 'price' END,
        CASE WHEN co.price IS NOT NULL AND (co.price_basis IS NULL OR co.price_basis = 'none') THEN 'price_basis' END,
        CASE WHEN co.price IS NOT NULL AND co.listing_kind = 'live' AND co.price_basis ILIKE '%band_p50%' THEN 'current_bid (price is the band median)' END,
        CASE WHEN co.price IS NOT NULL AND co.as_of < now() - interval '7 days' THEN 'price_stale_7d' END], NULL)),
    ('analysis', array_remove(ARRAY[
        CASE WHEN est.vehicle_id IS NULL
              AND NOT (co.listing_kind = 'live' AND co.price_basis ~ 'band_p50 \(\d+ similar sales\)')
              AND cal.sold_positioned IS NULL THEN 'estimate_or_similar_sales_band' END], NULL)),
    ('engagement', array_remove(ARRAY[
        CASE WHEN eng.vehicle_id IS NULL OR (eng.thread_read_at IS NULL AND eng.page_read_at IS NULL) THEN 'thread_or_page_counts' END], NULL)),
    ('figure', array_remove(ARRAY[
        CASE WHEN coalesce(ff.horsepower, v.horsepower, 0) <= 0 THEN 'horsepower' END], NULL)),
    ('specs', array_remove(ARRAY[
        CASE WHEN ff.vehicle_id IS NULL THEN 'face_fold' WHEN jsonb_typeof(ff.stats) <> 'array' OR jsonb_array_length(ff.stats) = 0 THEN 'specs' END], NULL)),
    ('set', array_remove(ARRAY[
        CASE WHEN num.vehicle_id IS NULL THEN 'card_number' END,
        CASE WHEN sc.produced IS NULL OR sc.source_url IS NULL THEN 'cited_production' END,
        CASE WHEN sc.tier IS NULL OR NOT EXISTS (SELECT 1 FROM public.card_production_rarity_scale r WHERE r.tier = sc.tier) THEN 'rarity_tier_mark' END], NULL)),
    ('source', array_remove(ARRAY[
        CASE WHEN sk.skey = '' THEN 'source_label'
             WHEN NOT EXISTS (SELECT 1 FROM public.card_venue_marks vm WHERE vm.label_key = sk.skey AND vm.retired_at IS NULL)
             THEN 'venue_mark:' || sk.skey END], NULL)),
    ('location', array_remove(ARRAY[CASE WHEN v.place IS NULL THEN 'location' END], NULL)),
    ('imprint', array_remove(ARRAY[CASE WHEN NOT EXISTS (SELECT 1 FROM public.card_design_imprints) THEN 'design_imprint' END], NULL)),
    ('credit', array_remove(ARRAY[CASE WHEN coalesce(art.gate_n, 0) = 0 THEN 'gated_photo' END,
        CASE WHEN sk.skey = '' THEN 'photo_source' END], NULL)),
    ('counts', array_remove(ARRAY[CASE WHEN ff.vehicle_id IS NULL OR ff.photos IS NULL OR ff.seen IS NULL OR ff.vin_confidence IS NULL THEN 'photos_seen_vin_confidence' END], NULL)),
    ('seller', array_remove(ARRAY[CASE WHEN ff.seller_type IS NULL THEN 'seller_type' END], NULL)),
    ('title', array_remove(ARRAY[CASE WHEN ff.title_status IS NULL THEN 'title_status' END], NULL)),
    ('cylinders', array_remove(ARRAY[CASE WHEN ff.cylinders IS NULL THEN 'cylinders' END], NULL)),
    ('flavor', array_remove(ARRAY[CASE WHEN ff.claim_observation_id IS NULL THEN 'listing_claim_observation' END], NULL))
  ) AS z(zone_key, missing)
)
SELECT c.id AS vehicle_id, c.zone_key,
       CASE WHEN cardinality(c.missing) = 0 THEN 'ready' ELSE 'absent' END AS status,
       CASE WHEN cardinality(c.missing) = 0 THEN NULL ELSE coalesce(d.absence, 'omit') END AS absence_action,
       c.missing
FROM checks c LEFT JOIN public.card_zone_doctrine d ON d.zone_key = c.zone_key AND d.retired_at IS NULL

$fn$;
COMMENT ON FUNCTION public.card_zone_readiness(uuid[]) IS
'Per vehicle and zone: ready, or absent with the doctrine absence action and the missing requirement keys (card_zone_requirements). At most 500 vehicles per call.';

CREATE OR REPLACE FUNCTION public.card_zone_coverage(p_vehicle_ids uuid[])
RETURNS TABLE (zone_key text, cards int, ready int, ready_pct numeric, top_missing jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  WITH r AS (SELECT * FROM public.card_zone_readiness(p_vehicle_ids)),
  m AS (
    SELECT r.zone_key, x.item, count(*) AS n
    FROM r CROSS JOIN LATERAL unnest(r.missing) AS x(item)
    GROUP BY 1, 2
  ),
  top AS (
    SELECT m.zone_key, jsonb_agg(jsonb_build_object('missing', m.item, 'cards', m.n) ORDER BY m.n DESC) AS top_missing
    FROM (SELECT m.*, row_number() OVER (PARTITION BY m.zone_key ORDER BY m.n DESC) AS rn FROM m) m
    WHERE m.rn <= 5
    GROUP BY 1
  )
  SELECT r.zone_key, count(*)::int, count(*) FILTER (WHERE r.status = 'ready')::int,
         round(100.0 * count(*) FILTER (WHERE r.status = 'ready') / nullif(count(*), 0), 1),
         coalesce(top.top_missing, '[]'::jsonb)
  FROM r LEFT JOIN top ON top.zone_key = r.zone_key
  GROUP BY r.zone_key, top.top_missing
  ORDER BY r.zone_key
$fn$;
COMMENT ON FUNCTION public.card_zone_coverage(uuid[]) IS
'For the given cards (at most 500): per zone, how many can print today and the five most common missing requirements.';

REVOKE ALL ON FUNCTION public.card_zone_readiness(uuid[]) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.card_zone_coverage(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.card_zone_readiness(uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.card_zone_coverage(uuid[]) TO authenticated, service_role;

COMMIT;
