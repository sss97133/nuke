-- Card zones, decided in Postgres: every printed element of a trading card is converted to one vehicle fact, and the
-- conversion, its reader and the reasoning are rule rows the card can show ("How this card reads").
--
--   card_frame_zones  one row per (frame, zone). frame_key '*' is the content every frame prints (the working group's
--                     Z1-Z10); a frame row names the school element that dresses it in that frame. The iOS card
--                     (TradingCard.swift) reads the rows for its sheet; the values come from vehicle_card_face.
--
-- vehicle_card_face gains the zone facts that have a reader today: trim and body (Z1), photo count, times seen on the
-- market and VIN identity (Z8). The bid count (Z6 move two) waits: anon cannot read external_auction_bids, and the
-- reader runs as its caller. Grouped reads over the requested ids, never per-row
-- subqueries (measured 2026-12-02 on 199 feed cars as anon: public photos on 140 cars in 1.6 s, events 174 rows).
-- The set number "n / N" (Z10) needs a fold: an inline count over make+model timed out at 10 s for 200 cars.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.card_frame_zones (
  frame_key text NOT NULL,            -- '*' (every frame) or a card_frames.key
  zone_key text NOT NULL CHECK (zone_key ~ '^[a-z0-9_]+$'),
  ord smallint NOT NULL,
  school_element text NOT NULL,       -- what the zone is on the school's card
  conversion text NOT NULL,           -- the vehicle fact it prints, and its fallbacks
  reader text NOT NULL,               -- where the value comes from
  reasoning text NOT NULL,            -- why that fact is the honest translation of the element
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  PRIMARY KEY (frame_key, zone_key)
);
COMMENT ON TABLE public.card_frame_zones IS
  'Each trading-card zone converted to a vehicle fact: the school element, the conversion, its reader and the reasoning. frame_key * = every frame.';

ALTER TABLE public.card_frame_zones ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY card_frame_zones_read ON public.card_frame_zones FOR SELECT USING (true);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT SELECT ON public.card_frame_zones TO anon, authenticated;
GRANT ALL ON public.card_frame_zones TO service_role;

INSERT INTO public.card_frame_zones (frame_key, zone_key, ord, school_element, conversion, reader, reasoning, run_id) VALUES
 ('*','state',1,'Stage tag / card-type tab','Trim and body, then the price state: Live · high bid, For sale · asking, Sold · date.','vehicles.trim, vehicles.canonical_body_style; the feed row''s state',
  'A card''s type line says what kind of card it is before its name; a car''s trim and body, and whether it is live, asking or sold, say what kind of listing this is.','card-zones-20261202'),
 ('*','name',2,'Name bar','Model line (the title after its year and make), the year, the make''s wordmark.','vehicles.year/make; NukeDisplay.modelTitle',
  'The name is the subject; the make sits as a wordmark the way a set or publisher mark does.','card-zones-20261202'),
 ('*','figure',3,'HP / power / level','Horsepower; else engine litres; else the model year. Labelled with what it is.','vehicle_card_face.headline_*',
  'HP is the creature''s capacity; horsepower is the car''s. A car without a recorded output shows its displacement, then its year, never an invented number.','card-zones-20261202'),
 ('*','art',4,'Art window','The car''s photos, primary first, each with its own foil.','vehicle_card_images + the gallery reader; vehicle_card_foil',
  'The art is the subject itself; the foil is the print, not the car.','card-zones-20261202'),
 ('*','credit',5,'Illustrator line','Where the photo came from: "Photo · Bring a Trailer".','the photo row''s source',
  'Every card credits its artist; every photo on Nuke credits its source.','card-zones-20261202'),
 ('*','move',6,'Attack: energy cost, name, damage','The market move: the price against the median of similar sales, as a multiple ("1.2× the $130,000 median of 11 sold"), cost circles are the evidence it rests on (C cohort, B bid, S sold). No range: the price and its label only.','classified_ask_board ask position (ratio, p50, sales); live_finish_estimates',
  'An attack says what the card does to the board, and how hard; a price says what this car does to its market, and by how much. Gated like the price rail: five sales and a slice not marked thin.','card-zones-20261202'),
 ('*','move2',7,'Second attack','The clock on a live lot; otherwise what the listing says. The bid count joins when anon has a reader for it.','the feed clock',
  'The second move is the one that is still in play: time and bidders on a live lot.','card-zones-20261202'),
 ('*','bar',8,'Weakness / resistance / retreat','Up to three specs the vehicle row carries (drive, transmission, miles), labelled as what they are.','vehicle_card_face.stats',
  'No vehicle fact means weakness or resistance, so the bar prints specs under their own names rather than inventing a matchup.','card-zones-20261202'),
 ('*','counts',9,'Three counts (house)','Photos on Nuke · times seen on the market · VIN identity confidence.','vehicle_card_face.photos, seen, vin_confidence',
  'How much of this car Nuke has seen: pictures, market appearances, and whether its identity is pinned to a VIN.','card-zones-20261202'),
 ('*','flavor',10,'Flavour text','The listing''s own words.','the feed row''s facts',
  'Flavour text is the voice of the card; the listing is the voice of the seller.','card-zones-20261202'),
 ('*','set',11,'Set symbol, number, rarity','The era set and parallel; the cited production and its tier mark. The card number n / N waits on a fold.','card_foil_sets, card_foil_parallels, vehicle_card_scarcity',
  'A set is a print run of an era; rarity is how many were made, cited, never the price.','card-zones-20261202'),
 ('creature','state',1,'"Basic" stage tag above the name','The state line in the stage-tag slot, italic.','*', 'Same content, the school''s position.','card-zones-20261202'),
 ('creature','figure',3,'HP top right, red','HP is horsepower when the row has it; L or YR otherwise.','*','The one place the number is red: the school''s HP colour.','card-zones-20261202'),
 ('creature','info',4,'Info strip under the art ("Length… Weight…")','Make, body and weight or engine, as a sentence.','vehicle_card_face.stats','The strip is the specimen''s measurements.','card-zones-20261202'),
 ('creature','move',6,'Attack row with energy circles and damage','Market move; circles are evidence letters; damage is the multiple.','*','Same content, the school''s grammar.','card-zones-20261202'),
 ('battle','figure',3,'Power number, upper right','Horsepower / litres / year as POWER / LITRES / YEAR.','*','Battle cards lead with power.','card-zones-20261202'),
 ('battle','move',6,'Skill panel','Market move and the clock in the skill panel.','*','The skill is what the card does.','card-zones-20261202'),
 ('stages','move',6,'Power-stage ladder down the right edge','The range''s real rungs (high, the price, low), else the specs.','*','Stages rise in fixed steps on the school''s card; here only numbers a reader returned are rungs.','card-zones-20261202'),
 ('tech','bar',8,'Hex stat cells','Specs in hex cells.','*','The 2014 frame''s cells.','card-zones-20261202')
ON CONFLICT (frame_key, zone_key) DO NOTHING;

DROP FUNCTION IF EXISTS public.vehicle_card_face(uuid[]);
CREATE FUNCTION public.vehicle_card_face(p_vehicle_ids uuid[])
 RETURNS TABLE(
   vehicle_id uuid,
   frame_key text, frame_name text, frame_rule text,
   headline_value text, headline_label text, headline_basis text,
   horsepower integer, torque integer,
   stats jsonb,
   trim text, body text,
   photos integer, seen integer,
   vin_present boolean, vin_confidence integer)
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
    SELECT v.id, v.year, v.horsepower, v.torque, v.engine_liters, v.engine_size, v.transmission, v.drivetrain,
           v.mileage, v.color, v.body_style, v.weight_lbs, v.trim, v.canonical_body_style,
           v.vin, v.vin_confidence,
           (hashtext(v.id::text)::bigint & 2147483647) AS h
      FROM public.vehicles v
      JOIN ids ON ids.id = v.id
     WHERE v.deleted_at IS NULL
  ), ph AS (
    -- The public photo view (what a logged-out visitor's gallery reads), without documents, duplicates or superseded.
    SELECT i.vehicle_id, count(*)::int AS n
      FROM public.vehicle_images_public i JOIN ids ON ids.id = i.vehicle_id
     WHERE coalesce(i.is_document, false) = false
       AND coalesce(i.is_duplicate, false) = false
       AND coalesce(i.is_superseded, false) = false
     GROUP BY 1
  ), ev AS (
    SELECT e.vehicle_id, count(*)::int AS n
      FROM public.vehicle_events e JOIN ids ON ids.id = e.vehicle_id
     GROUP BY 1
  )
  SELECT v.id,
         fr.key, fr.name, fr.rule,
         CASE WHEN v.horsepower > 0 THEN v.horsepower::text
              WHEN v.engine_liters > 0 THEN to_char(v.engine_liters, 'FM90.0')
              ELSE v.year::text END,
         CASE WHEN v.horsepower > 0 THEN 'HP'
              WHEN v.engine_liters > 0 THEN 'L'
              WHEN v.year IS NOT NULL THEN 'YR' END,
         CASE WHEN v.horsepower > 0 THEN 'vehicles.horsepower'
              WHEN v.engine_liters > 0 THEN 'vehicles.engine_liters'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
         nullif(v.horsepower, 0), nullif(v.torque, 0),
         coalesce((
           SELECT jsonb_agg(jsonb_build_object('label', s.label, 'value', s.value) ORDER BY s.ord)
             FROM (
               SELECT ord, label, value
                 FROM (VALUES
                   (1, 'Engine', nullif(btrim(v.engine_size), '')),
                   (2, 'Trans',  nullif(btrim(v.transmission), '')),
                   (3, 'Drive',  nullif(btrim(v.drivetrain), '')),
                   (4, 'Miles',  CASE WHEN v.mileage > 0 THEN to_char(v.mileage, 'FM999,999,999') END),
                   (5, 'Color',  nullif(btrim(v.color), '')),
                   (6, 'Body',   nullif(btrim(v.body_style), '')),
                   (7, 'Weight', CASE WHEN v.weight_lbs > 0 THEN to_char(v.weight_lbs, 'FM99,999') || ' lb' END)
                 ) AS t(ord, label, value)
                WHERE value IS NOT NULL
                ORDER BY ord
                LIMIT 4
             ) s), '[]'::jsonb),
         nullif(btrim(v.trim), ''), nullif(btrim(v.canonical_body_style), ''),
         coalesce(ph.n, 0), coalesce(ev.n, 0),
         nullif(btrim(v.vin), '') IS NOT NULL, v.vin_confidence
    FROM v
    LEFT JOIN ph ON ph.vehicle_id = v.id
    LEFT JOIN ev ON ev.vehicle_id = v.id
    LEFT JOIN LATERAL (
      SELECT f.key, f.name, f.rule FROM f WHERE f.upto > v.h % f.total ORDER BY f.upto LIMIT 1
    ) fr ON true;
$function$;

COMMENT ON FUNCTION public.vehicle_card_face(uuid[]) IS
  'The printed face of each car''s card: its frame (card_frames), the headline number and basis, up to four stats, and the zone facts (card_frame_zones): trim and body, public photos, times seen on the market, VIN identity. At most 200 ids.';

GRANT EXECUTE ON FUNCTION public.vehicle_card_face(uuid[]) TO anon, authenticated, service_role;
