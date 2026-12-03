-- Card zones, decided in Postgres: every printed element of a trading card is converted to one vehicle fact, and the
-- conversion, its reader and the reasoning are rule rows the card can show ("How this card reads").
--
--   card_frame_zones  one row per (frame, zone). frame_key '*' is the content every frame prints (the working group's
--                     Z1-Z10); a frame row names the school element that dresses it in that frame. The iOS card
--                     (TradingCard.swift) reads the rows for its sheet; the values come from vehicle_card_face.
--
-- vehicle_card_face gains the zone facts that have a reader today: trim and body (Z1), photo count, times seen on the
-- market and VIN identity (Z8). The bid count (Z6 move two) waits: anon cannot read external_auction_bids, and the
-- reader runs as its caller. Grouped reads over the requested ids, never per-row subqueries. The photo count is
-- vehicles.image_count: photos on Nuke, not duplicate or superseded, kept by the vehicle_images row trigger. It can exceed
-- the logged-out gallery where photos are sensitive or vision-gated (equal on 200 of 200 feed cars and 60 of 60 older
-- cars, 2026-12-03). Counting vehicle_images_public as anon took 290-630 ms warm and timed out cold.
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
 ('*','set',11,'Set symbol, number, rarity','The era set and parallel; the card number n / N: this car''s place among every vehicle of its make and model Nuke has recorded, in the order recorded; the cited production and its tier mark.','card_foil_sets, card_foil_parallels; vehicle_card_numbers + card_number_families (job card-numbers); vehicle_card_scarcity',
  'A set is a print run of an era; rarity is how many were made, cited, never the price.','card-zones-20261202'),
 ('creature','state',1,'"Basic" stage tag above the name','The state line in the stage-tag slot, italic.','*', 'Same content, the school''s position.','card-zones-20261202'),
 ('creature','figure',3,'HP top right, red','HP is horsepower when the row has it; L or YR otherwise.','*','The one place the number is red: the school''s HP colour.','card-zones-20261202'),
 ('creature','info',4,'Info strip under the art ("Length… Weight…")','Make, body and weight or engine, as a sentence.','vehicle_card_face.stats','The strip is the specimen''s measurements.','card-zones-20261202'),
 ('creature','move',6,'Attack row with energy circles and damage','Market move; circles are evidence letters; damage is the multiple.','*','Same content, the school''s grammar.','card-zones-20261202'),
 ('battle','figure',3,'Power number, upper right','Horsepower / litres / year as POWER / LITRES / YEAR.','*','Battle cards lead with power.','card-zones-20261202'),
 ('battle','move',6,'Skill panel','Market move and the clock in the skill panel.','*','The skill is what the card does.','card-zones-20261202'),
 ('stages','move',6,'Power-stage ladder down the right edge','The range''s real rungs (high, the price, low), else the specs.','*','Stages rise in fixed steps on the school''s card; here only numbers a reader returned are rungs.','card-zones-20261202'),
 ('tech','bar',8,'Hex stat cells','Specs in hex cells.','*','The 2014 frame''s cells.','card-zones-20261202'),
 -- The school elements with no vehicle fact that means the same thing: kept as rows so the gap is on the record.
 ('creature','weakness',12,'Weakness / resistance / retreat cost','Not printed. The bar holds specs under their own names.','none',
  'A matchup against another card type has no counterpart in a car''s record; a spec labelled "weakness" would be invented.','card-zones-20261202'),
 ('creature','evolves',13,'Stage 1 / Stage 2, "evolves from"','Not printed until generations exist: the model''s predecessor generation (canonical_models.generation, 14 of 4,497 rows on 2026-12-02; 0 of 199 feed cars).','canonical_models.generation',
  'Evolution is a lineage; a car''s lineage is its model generation, which Nuke does not yet hold for feed cars.','card-zones-20261202'),
 ('creature','dex',14,'Species number ("No. 025")','The card number n / N in the set line.','vehicle_card_numbers',
  'The species number places one creature in the whole roster; the card number places one car among every car of its make and model Nuke recorded.','card-zones-20261202'),
 ('creature','set',11,'Set number "58/102" and rarity symbol, bottom right','n / N, the cited production line, the tier mark.','*','Same content, the school''s position.','card-zones-20261202'),
 ('battle','cost',2,'Energy cost gem, top left','The model year, short ("''77"); the make''s initial when the headline is already the year.','vehicles.year',
  'The cost is the first fact read on a battle card; the year is the first fact read on a car. Price is never the cost: it is a claim, not a property.','card-zones-20261202'),
 ('battle','combo',4,'Combo power ("+5000")','Torque, beside horsepower, only when both are on the row.','vehicle_card_face.torque',
  'Combo power is the number a card adds behind another''s power; torque is the number behind horsepower.','card-zones-20261202'),
 ('stages','pur',9,'Power-up rating (PUR)','Not printed.','none',
  'PUR is how far a card climbs the power ladder per turn; no car fact is a rate of climb, and the ladder already holds the price''s real rungs.','card-zones-20261202'),
 ('stages','anger',10,'Anger counter','Not printed.','none',
  'Anger is game state, not a property of the card; a car''s record has no counter that rises during play.','card-zones-20261202'),
 ('stages','level',3,'Personality level badge','The headline: horsepower, else litres, else the year.','*','The level is the card''s rank; the headline is the car''s.','card-zones-20261202'),
 ('arcane','mana',2,'Mana cost, top right','The year pip.','vehicles.year','The cost slot holds the first fact, as on the battle frame.','card-zones-20261202'),
 ('arcane','type',5,'Type line ("Creature — Elf Warrior")','"Vehicle — <Make> <year>", the set mark coloured by tier.','vehicles.make/year; card_foil tier',
  'The type line says what the card is and its tribe; a car''s tribe is its make.','card-zones-20261202'),
 ('arcane','pt',7,'Power / toughness','Horsepower / torque, only when both are known.','vehicle_card_face.horsepower, torque',
  'Two numbers a card fights with; two numbers an engine is rated by.','card-zones-20261202')
ON CONFLICT (frame_key, zone_key) DO NOTHING;


-- The card number (Z10, the school's "58/102"): a car's place in its make and model, numbered in the order Nuke
-- recorded the vehicles (vehicles.created_at, then id). Population: every vehicle row with a make and a model that was
-- not deleted when it was numbered. A number, once printed, never changes; the total grows as cars land.
--   card_number_state      one row: the watermark the numbering job has reached, and when it first caught up.
--   card_number_families   per (make, model) key: how many cars are numbered.
--   vehicle_card_numbers   per vehicle: its family key and number.
-- Job card-numbers (every minute): card_numbers_run() numbers the next 2,000 vehicles past the watermark (index scan on
-- idx_vehicles_created_at with an incremental sort; the heap reads are cold, so the live job measured 25-45 s per
-- 10,000 on 2026-12-03 and the batch is 2,000). ~1.57M rows → caught up in about 13 hours; the reader prints numbers
-- only after the first catch-up, so a partial total never reaches a card.
CREATE TABLE IF NOT EXISTS public.card_number_state (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  watermark_at timestamptz NOT NULL DEFAULT '-infinity',
  watermark_id uuid NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000',
  numbered bigint NOT NULL DEFAULT 0,
  caught_up_at timestamptz,
  last_run_at timestamptz
);
INSERT INTO public.card_number_state (id) VALUES (true) ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS public.card_number_families (
  make_key text NOT NULL,
  model_key text NOT NULL,
  total integer NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (make_key, model_key)
);

CREATE TABLE IF NOT EXISTS public.vehicle_card_numbers (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  make_key text NOT NULL,
  model_key text NOT NULL,
  n integer NOT NULL CHECK (n > 0),
  numbered_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (make_key, model_key, n)
);
COMMENT ON TABLE public.vehicle_card_numbers IS
  'Fold: a vehicle''s card number within its make and model, in the order Nuke recorded the vehicles. Writer: card_numbers_run() (job card-numbers). Read by vehicle_card_face.';
COMMENT ON TABLE public.card_number_families IS
  'Fold: cars numbered per make and model (the card number''s total). Writer: card_numbers_run().';
COMMENT ON TABLE public.card_number_state IS
  'The card-numbers job''s watermark and first catch-up time. Writer: card_numbers_run().';

ALTER TABLE public.card_number_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_number_families ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_card_numbers ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY card_number_state_read ON public.card_number_state FOR SELECT USING (true);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE POLICY card_number_families_read ON public.card_number_families FOR SELECT USING (true);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE POLICY vehicle_card_numbers_read ON public.vehicle_card_numbers FOR SELECT USING (true);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT SELECT ON public.card_number_state, public.card_number_families, public.vehicle_card_numbers TO anon, authenticated;
GRANT ALL ON public.card_number_state, public.card_number_families, public.vehicle_card_numbers TO service_role;

CREATE OR REPLACE FUNCTION public.card_numbers_run(p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  st public.card_number_state;
  got integer;
  last_at timestamptz;
  last_id uuid;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_numbers_run')) THEN RETURN 0; END IF;
  SELECT * INTO st FROM public.card_number_state WHERE id FOR UPDATE;

  CREATE TEMP TABLE IF NOT EXISTS _card_batch (id uuid, created_at timestamptz, make_key text, model_key text) ON COMMIT DROP;
  TRUNCATE _card_batch;
  INSERT INTO _card_batch
  SELECT v.id, v.created_at,
         CASE WHEN v.deleted_at IS NULL THEN lower(nullif(btrim(v.make), '')) END,
         CASE WHEN v.deleted_at IS NULL THEN lower(nullif(btrim(v.model), '')) END
    FROM public.vehicles v
   WHERE v.created_at >= st.watermark_at
     AND NOT (v.created_at = st.watermark_at AND v.id <= st.watermark_id)
   ORDER BY v.created_at, v.id
   LIMIT greatest(1, least(p_batch, 20000));
  GET DIAGNOSTICS got = ROW_COUNT;

  IF got = 0 THEN
    UPDATE public.card_number_state
       SET caught_up_at = coalesce(caught_up_at, now()), last_run_at = now() WHERE id;
    RETURN 0;
  END IF;

  WITH b AS (
    SELECT b.id, b.make_key, b.model_key,
           coalesce(f.total, 0) + row_number() OVER (PARTITION BY b.make_key, b.model_key ORDER BY b.created_at, b.id) AS n
      FROM _card_batch b
      LEFT JOIN public.card_number_families f ON f.make_key = b.make_key AND f.model_key = b.model_key
     WHERE b.make_key IS NOT NULL AND b.model_key IS NOT NULL
  ), ins AS (
    INSERT INTO public.vehicle_card_numbers (vehicle_id, make_key, model_key, n)
    SELECT id, make_key, model_key, n FROM b
    ON CONFLICT (vehicle_id) DO NOTHING
    RETURNING make_key, model_key, n
  )
  INSERT INTO public.card_number_families AS f (make_key, model_key, total)
  SELECT make_key, model_key, max(n) FROM ins GROUP BY 1, 2
  ON CONFLICT (make_key, model_key) DO UPDATE SET total = greatest(f.total, excluded.total), updated_at = now();

  SELECT created_at, id INTO last_at, last_id FROM _card_batch ORDER BY created_at DESC, id DESC LIMIT 1;
  UPDATE public.card_number_state
     SET watermark_at = last_at, watermark_id = last_id, numbered = numbered + got, last_run_at = now(),
         caught_up_at = CASE WHEN got < p_batch THEN coalesce(caught_up_at, now()) ELSE caught_up_at END
   WHERE id;
  RETURN got;
END;
$function$;
REVOKE ALL ON FUNCTION public.card_numbers_run(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.card_numbers_run(integer) TO service_role;
COMMENT ON FUNCTION public.card_numbers_run(integer) IS
  'Writer of vehicle_card_numbers / card_number_families: numbers the next batch of vehicles past the watermark, in the order Nuke recorded them. Job card-numbers.';

-- 2,000 a run: on live (2026-12-03) the walk reads cold vehicles heap pages in created_at order, 25-45 s per 10,000
-- (IO DataFileRead), and a 10,000 run hit the 45 s limit. 2,000 keeps a run near 5-9 s; 1.57M vehicles number in
-- about 13 h. The job created by the first, partial apply is restated to the same command.
DO $sched$
DECLARE
  cmd text := $c$SET client_min_messages = error; SET statement_timeout = '45s'; SELECT public.card_numbers_run(2000)$c$;
  jid bigint;
BEGIN
  SELECT jobid INTO jid FROM cron.job WHERE jobname = 'card-numbers';
  IF jid IS NULL THEN
    PERFORM cron.schedule('card-numbers', '* * * * *', cmd);
  ELSE
    PERFORM cron.alter_job(jid, command := cmd);
  END IF;
END $sched$;

DROP FUNCTION IF EXISTS public.vehicle_card_face(uuid[]);
CREATE FUNCTION public.vehicle_card_face(p_vehicle_ids uuid[])
 RETURNS TABLE(
   vehicle_id uuid,
   frame_key text, frame_name text, frame_rule text,
   headline_value text, headline_label text, headline_basis text,
   horsepower integer, torque integer,
   stats jsonb,
   "trim" text, body text,
   photos integer, seen integer,
   vin_present boolean, vin_confidence integer,
   card_no integer, card_total integer)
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
           v.vin, v.vin_confidence, v.image_count,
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
         coalesce(v.image_count, 0), coalesce(ev.n, 0),
         nullif(btrim(v.vin), '') IS NOT NULL, v.vin_confidence,
         CASE WHEN (SELECT ok FROM caught) THEN cn.n END,
         CASE WHEN (SELECT ok FROM caught) THEN cf.total END
    FROM v
    LEFT JOIN public.vehicle_card_numbers cn ON cn.vehicle_id = v.id
    LEFT JOIN public.card_number_families cf ON cf.make_key = cn.make_key AND cf.model_key = cn.model_key
    LEFT JOIN ev ON ev.vehicle_id = v.id
    LEFT JOIN LATERAL (
      SELECT f.key, f.name, f.rule FROM f WHERE f.upto > v.h % f.total ORDER BY f.upto LIMIT 1
    ) fr ON true;
$function$;

COMMENT ON FUNCTION public.vehicle_card_face(uuid[]) IS
  'The printed face of each car''s card: its frame (card_frames), the headline number and basis, up to four stats, and the zone facts (card_frame_zones): trim and body, photos on Nuke (vehicles.image_count), times seen on the market, VIN identity, card number n / N. At most 200 ids.';

GRANT EXECUTE ON FUNCTION public.vehicle_card_face(uuid[]) TO anon, authenticated, service_role;
