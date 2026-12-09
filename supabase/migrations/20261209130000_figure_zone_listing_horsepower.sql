-- Figure zone (horsepower): the gate and the card's figure read only vehicles.horsepower, but 4.6% of the cohort slice sampled
-- (35 of 763 cards without it) carries the rating in its own listing text ("was factory rated at 278 horsepower",
-- "Engine: 389/360 hp", "427CI/400HP"). No extractor writes it to a field: 0 structured hp keys in vehicle_observations,
-- 0 hp rows in field_evidence, 1 OEM spec match. card_listing_horsepower reads only explicit statements (a single number
-- across every statement, 30..1500, "estimated/reported/approximately/about/claimed/~" disqualify); nothing is inferred from
-- displacement or model. The fold (vehicle_card_face_live) and the gate (card_zone_readiness) use it only when vehicles.horsepower
-- is empty, and the figure's basis then reads 'listing.description (stated rating)'.
-- Tables touched: none. Functions: new card_listing_horsepower; replaced vehicle_card_face_live, card_zone_readiness.
BEGIN;
CREATE OR REPLACE FUNCTION public.card_listing_horsepower(p_text text)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- Only horsepower the listing itself states as the engine's rating. No inference from displacement, no estimates.
  --  (a) "... was factory rated at 278 horsepower", "was rated at 305 horsepower and 410 lb-ft" (auction write-up wording)
  --  (b) a spec line "Engine: 454-450 HP", "Engine: 389/360 hp Tri-Power", "Engine: 3.2, in line 6 cylinder, 240hp"
  --  (c) a tank-sticker style "427CI/400HP"
  -- A figure counts only when every statement of these forms in the text names the same number (30..1500);
  -- "estimated", "reported", "approximately", "about", "claimed" and "~" before the number disqualify that statement.
  WITH s AS (
    SELECT m[1] AS pre, m[2]::int AS hp FROM regexp_matches(coalesce(p_text, ''),
      '(.{0,40}?)\mrated (?:at|to|output of) (?:approximately |about |roughly )?([0-9]{2,4}) ?(?:hp|bhp|horsepower)\M', 'gi') AS m
    UNION ALL
    SELECT m[1], m[2]::int FROM regexp_matches(coalesce(p_text, ''),
      '(.{0,0})\mEngine: ?[^\n:]{0,40}?[^0-9.]([0-9]{2,4}) ?(?:hp|bhp)\M', 'gi') AS m
    UNION ALL
    SELECT m[1], m[2]::int FROM regexp_matches(coalesce(p_text, ''),
      '(.{0,0})\m[0-9]{3} ?(?:ci|cid|cu\.? ?in)/([0-9]{2,4}) ?hp\M', 'gi') AS m
  ), ok AS (
    SELECT hp FROM s WHERE hp BETWEEN 30 AND 1500 AND pre !~* '(estimat|report|approx|about|claim|roughly|~)'
  ), n AS (SELECT count(DISTINCT hp) AS d, min(hp) AS hp FROM ok), bad AS (
    SELECT count(*) AS b FROM s WHERE NOT (hp BETWEEN 30 AND 1500 AND pre !~* '(estimat|report|approx|about|claim|roughly|~)')
  )
  SELECT CASE WHEN n.d = 1 AND bad.b = 0 THEN n.hp END FROM n, bad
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
           v.torque, v.engine_liters, v.engine_size, v.transmission, v.drivetrain,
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
           SELECT jsonb_agg(jsonb_build_object('label', s.label, 'value', s.value, 'field', s.field, 'basis', s.basis)
                            ORDER BY s.ord)
             FROM (
               SELECT ord, label, value, field, basis
                 FROM (VALUES
                   (1, 'Engine', coalesce(nullif(btrim(v.engine_size), ''), k.engine_text,
                                          CASE WHEN k.cylinders > 0 THEN k.cylinders || ' cyl' END),
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN 'engine_size'
                            WHEN k.engine_text IS NOT NULL THEN 'engine_text' ELSE 'cylinders' END,
                       CASE WHEN nullif(btrim(v.engine_size), '') IS NOT NULL THEN 'record' ELSE 'listing' END),
                   (2, 'Trans',  nullif(btrim(v.transmission), ''), 'transmission', 'record'),
                   (3, 'Drive',  nullif(btrim(v.drivetrain), ''), 'drivetrain', 'record'),
                   (4, 'Miles',  CASE WHEN v.mileage > 0 THEN to_char(v.mileage, 'FM999,999,999') END, 'mileage', 'record'),
                   (5, 'Title',  coalesce(nullif(btrim(v.title_status), ''), k.title_status), 'title_status',
                       CASE WHEN nullif(btrim(v.title_status), '') IS NOT NULL THEN 'record' ELSE 'listing' END),
                   (6, 'Color',  nullif(btrim(v.color), ''), 'color', 'record'),
                   (7, 'Cond',   k.condition, 'condition', 'listing'),
                   (8, 'Inside', nullif(btrim(v.interior_color), ''), 'interior_color', 'record'),
                   (9, 'Fuel',   nullif(btrim(v.fuel_type), ''), 'fuel_type', 'record'),
                   (10, 'Body',  nullif(btrim(v.body_style), ''), 'body_style', 'record'),
                   (11, 'Weight', CASE WHEN v.weight_lbs > 0 THEN to_char(v.weight_lbs, 'FM99,999') || ' lb' END,
                        'weight_lbs', 'record')
                 ) AS t(ord, label, value, field, basis)
                WHERE value IS NOT NULL
                ORDER BY ord
                LIMIT 8
             ) s), '[]'::jsonb),
         nullif(btrim(v.trim), ''), nullif(btrim(v.canonical_body_style), ''),
         coalesce(v.image_count, 0), coalesce(ev.n, 0),
         nullif(btrim(v.vin), '') IS NOT NULL, v.vin_confidence,
         CASE WHEN (SELECT ok FROM caught) THEN cn.n END,
         CASE WHEN (SELECT ok FROM caught) THEN cf.total END,
         k.cylinders::int, k.condition, k.engine_text, coalesce(nullif(btrim(v.title_status), ''), k.title_status),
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
$function$
;

CREATE OR REPLACE FUNCTION public.card_zone_readiness(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, zone_key text, status text, absence_action text, missing text[])
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
WITH v AS (
  SELECT x.id, x.year, x.make, coalesce(nullif(btrim(x.normalized_model),''), btrim(x.model)) AS model_line, x.model_source,
         x.canonical_make_id, coalesce(nullif(x.horsepower, 0), public.card_listing_horsepower(x.description)) AS horsepower, x.auction_source, x.listing_source, x.platform_source, x.source AS source_col,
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

$function$
;
COMMIT;
