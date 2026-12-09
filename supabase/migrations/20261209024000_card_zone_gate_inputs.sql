-- card_zone_gate_inputs: close the cheapest zone gaps at the data model, not by patching rows.
--
-- Owner, 2026-12-08: a zone prints only when every datum and asset is established. Coverage on 1,936 live cards
-- (20261209012000_card_zone_gates.sql) showed four gaps whose cause is in how the data is modelled or read:
--
-- 1. PRICE. card_cohort_fold_run stores, for a live lot, the similar-sales MEDIAN as the cohort price (right for
--    bucketing the cohort: a bid of $200 on day one says nothing about the car) and the current bid only when the band
--    is thin. The card's price zone needs the lot's OWN price. The fold now also writes own_price / own_price_basis
--    (the current bid on a live lot, the ask on a classified) on every row it writes; they are not a change trigger,
--    so the fold writes no more rows than before. The gate reads the lot's price from the live sources (the market board
--    snapshot's current bid, classified_asks_live.current_price, the sold price), never the cohort price.
-- 2. SOURCE LABELS. Extractors wrote their own name into vehicles.listing_source ('drain-no-ai', 'mecum-fast-discover')
--    and a URL host appears as a label. The venue is now resolved from the first label that maps to a venue mark,
--    through the existing source_alias_mapping (mecum-fast-discover -> mecum, www.gatewayclassiccars.com ->
--    gateway-classic-cars); extractor names with no venue are recorded there as 'unknown' and skipped. The drain
--    extractor (scripts/drain-queue-no-ai.mjs) now writes the venue, not its own name, into listing_source.
-- 3. NAME. vehicles.model_source / make_source / year_source are legacy columns that no live importer fills (null on all
--    live cards, except 'title_only_card' from the Craigslist card path). Identity provenance lives in field_evidence
--    (field_name model, with its source type and status). The gate now takes provenance from field_evidence rows that are
--    not rejected, superseded or conflicted, or from model_source where present.
--
-- Additive: two nullable columns on vehicle_card_cohort; alias rows (on conflict do nothing); the fold and the readiness
-- function are replaced (the fold by patching its live definition, each patch asserted). No existing row is rewritten.
--
-- REVERT: supabase/rollbacks/20261209024000_card_zone_gate_inputs_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

ALTER TABLE public.vehicle_card_cohort
  ADD COLUMN IF NOT EXISTS own_price numeric,
  ADD COLUMN IF NOT EXISTS own_price_basis text;
COMMENT ON COLUMN public.vehicle_card_cohort.own_price IS
'The lot''s own price when the row was written: the current bid on a live lot, the ask on a classified. Unit: USD. Grain: one cohort row. Clock: as_of. Reader: none at call time (card_zone_readiness reads the live sources); price is the cohort''s bucketing price.';
COMMENT ON COLUMN public.vehicle_card_cohort.own_price_basis IS
'Source of own_price (market_pulse_live current_bid; classified_asks_live current_price (platform)). NULL with own_price.';
COMMENT ON COLUMN public.vehicle_card_cohort.price IS
'The price that buckets the cohort: for a live lot the similar-sales median when the band rests on 5 or more sales, else the current bid; for a classified its ask. NOT the lot''s own price: see own_price.';

DO $patch$
DECLARE old text; patched text;
BEGIN
  old := pg_get_functiondef('public.card_cohort_fold_run(integer)'::regprocedure);
  patched := replace(old, $o$watchers integer, produced integer, rarity text, production_url text) ON COMMIT DROP;$o$, $n$watchers integer, produced integer, rarity text, production_url text,
    own_price numeric, own_price_basis text) ON COMMIT DROP;$n$);
  IF patched = old THEN RAISE EXCEPTION 'card_cohort_fold_run patch 1 did not apply; rebase on the live body'; END IF;
  old := patched;
  patched := replace(old, $o$  INSERT INTO _cc (vehicle_id, kind, price, price_basis, family_resolved)
  SELECT DISTINCT ON (id) id, 'live',$o$, $n$  INSERT INTO _cc (vehicle_id, kind, price, price_basis, family_resolved, own_price, own_price_basis)
  SELECT DISTINCT ON (id) id, 'live',$n$);
  IF patched = old THEN RAISE EXCEPTION 'card_cohort_fold_run patch 2 did not apply; rebase on the live body'; END IF;
  old := patched;
  patched := replace(old, $o$              WHEN bid > 0 THEN 'market_pulse_live current_bid' ELSE 'none' END,
         true
$o$, $n$              WHEN bid > 0 THEN 'market_pulse_live current_bid' ELSE 'none' END,
         true,
         -- The lot's own price is its current bid; the cohort price above is the similar-sales median, kept for bucketing.
         CASE WHEN bid > 0 THEN bid END,
         CASE WHEN bid > 0 THEN 'market_pulse_live current_bid' END
$n$);
  IF patched = old THEN RAISE EXCEPTION 'card_cohort_fold_run patch 3 did not apply; rebase on the live body'; END IF;
  old := patched;
  patched := replace(old, $o$  INSERT INTO _cc (vehicle_id, kind, price, price_basis, family_resolved)
  SELECT a.vehicle_id, 'ask', a.current_price,
         CASE WHEN a.current_price IS NOT NULL THEN 'classified_asks_live current_price (' || a.source_platform || ')' ELSE 'none' END,
         a.family_id IS NOT NULL$o$, $n$  INSERT INTO _cc (vehicle_id, kind, price, price_basis, family_resolved, own_price, own_price_basis)
  SELECT a.vehicle_id, 'ask', a.current_price,
         CASE WHEN a.current_price IS NOT NULL THEN 'classified_asks_live current_price (' || a.source_platform || ')' ELSE 'none' END,
         a.family_id IS NOT NULL,
         a.current_price,
         CASE WHEN a.current_price IS NOT NULL THEN 'classified_asks_live current_price (' || a.source_platform || ')' END$n$);
  IF patched = old THEN RAISE EXCEPTION 'card_cohort_fold_run patch 4 did not apply; rebase on the live body'; END IF;
  old := patched;
  patched := replace(old, $o$condition_case, identity_case, points, points_total, dress_tier, cabinet, frame_key, parallel_tier)
  SELECT$o$, $n$condition_case, identity_case, points, points_total, dress_tier, cabinet, frame_key, parallel_tier,
    own_price, own_price_basis)
  SELECT$n$);
  IF patched = old THEN RAISE EXCEPTION 'card_cohort_fold_run patch 5 did not apply; rebase on the live body'; END IF;
  old := patched;
  patched := replace(old, $o$tier_key, cabinet, frame_key, parallel_tier
    FROM changed$o$, $n$tier_key, cabinet, frame_key, parallel_tier, own_price, own_price_basis
    FROM changed$n$);
  IF patched = old THEN RAISE EXCEPTION 'card_cohort_fold_run patch 6 did not apply; rebase on the live body'; END IF;
  old := patched;
  EXECUTE old;
END $patch$;

INSERT INTO public.source_alias_mapping (raw_value, canonical_slug, notes) VALUES
  ('drain-no-ai', 'unknown', 'extractor name (scripts/drain-queue-no-ai.mjs), not a venue; the venue is auction_source'),
  ('gateway_classics', 'gateway-classic-cars', 'card source label'),
  ('gr_auto_gallery', 'gr-auto-gallery', 'card source label')
ON CONFLICT (raw_value) DO NOTHING;

UPDATE public.card_zone_requirements SET
  source = 'the lot''s own price: market_pulse_live_snapshot current_bid (live), classified_asks_live.current_price (classified), vehicles.canonical_sold_price / sold_price (sold); vehicle_card_cohort.own_price records it per row',
  provenance = 'vehicle_card_cohort.own_price_basis; the market board snapshot built_at',
  rule = 'The current bid on a live lot, the ask on a classified, the hammer on a sold lot, with its label. The cohort price (a live lot''s similar-sales median) buckets the cohort and never prints as the price.'
WHERE zone_key = 'price' AND req_key = 'price';
UPDATE public.card_zone_requirements SET
  source = 'field_evidence (field_name model, status not rejected, superseded or conflicted) with its source_type; else vehicles.model_source (legacy: filled only by the Craigslist card path)',
  provenance = 'field_evidence.source_type, status, observed lineage',
  rule = 'No uncited model line. Provenance is the evidence row that asserted the model; the legacy *_source columns are not required.'
WHERE zone_key = 'name' AND req_key = 'model_provenance';
UPDATE public.card_zone_requirements SET
  source = 'card_venue_marks for the first source label that resolves: classified_asks_live.source_platform, vehicles.auction_source, listing_source, platform_source, source, each through source_alias_mapping; card_venue_inks for the ink',
  rule = 'The venue''s own mark. Extractor names are not venues (source_alias_mapping maps them or marks them unknown); a card whose labels resolve to no mark prints the source name under the doctrine absence.'
WHERE zone_key = 'source' AND req_key = 'venue_mark';

CREATE OR REPLACE FUNCTION public.card_zone_readiness(p_vehicle_ids uuid[])
RETURNS TABLE (vehicle_id uuid, zone_key text, status text, absence_action text, missing text[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
WITH v AS (
  SELECT x.id, x.year, x.make, coalesce(nullif(btrim(x.normalized_model),''), btrim(x.model)) AS model_line, x.model_source,
         x.canonical_make_id, x.horsepower, x.auction_source, x.listing_source, x.platform_source, x.source AS source_col,
         x.sold_price, x.canonical_sold_price, x.bat_sold_price,
         CASE WHEN x.auction_end_date ~ '^\d{4}-\d{2}-\d{2}' THEN left(x.auction_end_date, 10)::date END AS ends_on, x.auction_status, x.sale_status,
         coalesce(nullif(btrim(x.listing_location),''), nullif(btrim(concat_ws(', ', nullif(btrim(x.city),''), nullif(btrim(x.state),''))),'')) AS place,
         NULL::text AS source_key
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
fe AS (  -- identity provenance lives in field_evidence; vehicles.model_source is a legacy column almost no importer fills
  SELECT e.vehicle_id, bool_or(e.status = 'accepted') AS accepted, count(*) AS n
  FROM public.field_evidence e
  WHERE e.vehicle_id = ANY (p_vehicle_ids[1:500]) AND e.field_name = 'model' AND e.status NOT IN ('rejected', 'superseded', 'conflicted')
  GROUP BY e.vehicle_id
),
mpl AS (  -- live lots' own price: the current bid in the market board's latest snapshot
  SELECT (a ->> 0)::uuid AS vehicle_id, nullif(a ->> 4, '')::numeric AS bid
  FROM (SELECT payload FROM public.market_pulse_live_snapshot ORDER BY built_at DESC LIMIT 1) s,
       jsonb_array_elements(s.payload -> 'auctions') a
  WHERE pg_input_is_valid(a ->> 0, 'uuid') AND (a ->> 0)::uuid = ANY (p_vehicle_ids[1:500])
),
ff AS (SELECT DISTINCT ON (f.vehicle_id) f.* FROM public.vehicle_card_face_fold f WHERE f.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY f.vehicle_id, f.folded_at DESC NULLS LAST),
co AS (SELECT DISTINCT ON (c.vehicle_id) c.* FROM public.vehicle_card_cohort c WHERE c.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY c.vehicle_id, c.as_of DESC NULLS LAST),
num AS (SELECT DISTINCT ON (n.vehicle_id) n.vehicle_id, n.n FROM public.vehicle_card_numbers n WHERE n.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY n.vehicle_id, n.numbered_at DESC NULLS LAST),
sc AS (SELECT DISTINCT ON (s.vehicle_id) s.* FROM public.vehicle_card_scarcity(p_vehicle_ids[1:500]) s ORDER BY s.vehicle_id, (s.produced IS NOT NULL AND s.source_url IS NOT NULL) DESC),
eng AS (SELECT DISTINCT ON (e.vehicle_id) e.* FROM public.card_lot_engagement(p_vehicle_ids[1:500]) e ORDER BY e.vehicle_id, greatest(e.thread_read_at, e.page_read_at) DESC NULLS LAST),
cal AS (SELECT DISTINCT ON (a.vehicle_id) a.vehicle_id, a.source_platform, a.sold_positioned, a.seen_at, a.current_price FROM public.classified_asks_live a WHERE a.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY a.vehicle_id, a.seen_at DESC NULLS LAST),
est AS (SELECT DISTINCT (r ->> 0)::uuid AS vehicle_id FROM jsonb_array_elements(coalesce(public.live_finish_estimates(p_vehicle_ids[1:500]) -> 'rows', '[]'::jsonb)) r),
checks AS (
  SELECT v.id, z.zone_key, z.missing
  FROM v
  LEFT JOIN mk ON mk.id = v.id LEFT JOIN tax ON tax.id = v.id LEFT JOIN lettering l ON l.id = v.id
  LEFT JOIN make_mark mm ON mm.id = v.id LEFT JOIN art ON art.id = v.id
  LEFT JOIN ff ON ff.vehicle_id = v.id LEFT JOIN co ON co.vehicle_id = v.id LEFT JOIN num ON num.vehicle_id = v.id
  LEFT JOIN sc ON sc.vehicle_id = v.id LEFT JOIN eng ON eng.vehicle_id = v.id
  LEFT JOIN cal ON cal.vehicle_id = v.id LEFT JOIN est ON est.vehicle_id = v.id
  LEFT JOIN fe ON fe.vehicle_id = v.id LEFT JOIN mpl ON mpl.vehicle_id = v.id
  CROSS JOIN LATERAL (
    -- The venue is the first source label that resolves to a venue mark: the classified feed's platform, then the
    -- vehicle's auction_source, listing_source, platform_source and source. Extractor names resolve through
    -- source_alias_mapping (mecum-fast-discover -> mecum); an extractor name with no venue ('drain-no-ai') is skipped.
    SELECT coalesce(
      (SELECT k.key FROM (VALUES (1, cal.source_platform), (2, v.auction_source), (3, v.listing_source), (4, v.platform_source), (5, v.source_col)) c(ord, raw)
         CROSS JOIN LATERAL (SELECT lower(regexp_replace(coalesce(nullif(m.canonical_slug, 'unknown'), c.raw), '[^A-Za-z0-9]', '', 'g')) AS key
                               FROM (SELECT 1) one LEFT JOIN public.source_alias_mapping m ON m.raw_value = c.raw) k
        WHERE c.raw IS NOT NULL AND EXISTS (SELECT 1 FROM public.card_venue_marks vm WHERE vm.label_key = k.key AND vm.retired_at IS NULL)
        ORDER BY c.ord LIMIT 1),
      lower(regexp_replace(coalesce(cal.source_platform, v.listing_source, v.auction_source, v.platform_source, v.source_col, ''), '[^A-Za-z0-9]', '', 'g'))) AS skey
  ) sk
  CROSS JOIN LATERAL (VALUES
    ('name', array_remove(ARRAY[
        CASE WHEN v.year IS NULL THEN 'year' END,
        CASE WHEN v.model_line IS NULL THEN 'model' END,
        CASE WHEN mk.id IS NULL THEN 'canonical_make' END,
        CASE WHEN v.model_line IS NOT NULL AND mk.id IS NOT NULL AND tax.id IS NULL THEN 'model_line_in_taxonomy_for_year' END,
        CASE WHEN v.model_source IS NULL AND fe.vehicle_id IS NULL THEN 'model_provenance' END,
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
        -- The card's own price: a live lot's current bid, a classified's ask, a sold car's hammer. The cohort price of a live
        -- lot is the similar-sales median used for bucketing, never the price zone's datum.
        CASE WHEN co.listing_kind = 'live' AND coalesce(mpl.bid, 0) <= 0 AND coalesce(v.canonical_sold_price, v.sold_price, v.bat_sold_price, 0) <= 0 THEN 'current_bid' END,
        CASE WHEN co.listing_kind = 'ask' AND coalesce(cal.current_price, 0) <= 0 THEN 'ask_price' END,
        CASE WHEN co.listing_kind IS NULL THEN 'price' END,
        CASE WHEN co.vehicle_id IS NOT NULL AND co.as_of < now() - interval '7 days' THEN 'price_stale_7d' END], NULL)),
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
'Per vehicle and zone: ready, or absent with the doctrine absence action and the missing requirement keys (card_zone_requirements). Price reads the lot''s own price from the live sources; the venue resolves through source_alias_mapping; model provenance reads field_evidence. At most 500 vehicles per call.';

COMMIT;
