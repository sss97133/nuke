-- The card frame, decided in Postgres: which printed frame a car's 63 x 88 card wears, and the facts the frame prints.
--
-- A frame is a card-design school (a monster TCG, the anime battle CCGs, a fantasy TCG, the house frame), drawn as an
-- original frame in that school's grammar: no publisher's name, logo, symbol or border colour. The iOS card
-- (TradingCard.swift) draws the frame the row names; the facts and tap targets are the same in every frame, only the
-- dress changes.
--
--   card_frames   one row per frame. weight > 0 puts it in the feed rotation (a car's frame is a stable weighted pick
--                 by its id, so a car keeps its frame); weight 0 keeps it in the frames gallery only. Trimming a frame
--                 is setting its weight to 0 or retiring it, not an app release.
--
-- Reader: vehicle_card_face(uuid[]) — per car (at most 200 ids): the frame, the headline number and its basis, and up to
-- four printed stats, each only when the vehicle row carries it (none are inferred). Feed cars carry few specs
-- (2026-12-02, 199 feed cars: horsepower 12, engine 52, transmission 68, drivetrain 31, colour 96, mileage 61), so the
-- headline falls back: horsepower, else engine litres, else the model year.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.card_frames (
  key text PRIMARY KEY CHECK (key ~ '^[a-z]+$'),
  name text NOT NULL,
  school text NOT NULL,               -- the design school it is drawn in, described (never a publisher's mark)
  weight smallint NOT NULL DEFAULT 1 CHECK (weight >= 0),
  rule text NOT NULL,
  source_url text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz
);
COMMENT ON TABLE public.card_frames IS
  'Printed card frames (TradingCard.swift draws them). weight > 0: in the feed rotation; 0: gallery only. Read by vehicle_card_face.';

ALTER TABLE public.card_frames ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY card_frames_read ON public.card_frames FOR SELECT USING (true);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT SELECT ON public.card_frames TO anon, authenticated;
GRANT ALL ON public.card_frames TO service_role;

INSERT INTO public.card_frames (key, name, school, weight, rule, source_url, run_id) VALUES
  ('creature', 'Creature', 'Monster TCG, 1999 base-set grammar', 2,
   'Name and the headline number (HP is horsepower) across the top, an inset art window with a spec strip under it, two move rows (the price, the clock or what the listing says), a stat bar, a flavour line, the set line and a rarity mark. The field takes the make''s ink.',
   'https://en.wikipedia.org/wiki/Pok%C3%A9mon_Trading_Card_Game', 'card-frames-20261202'),
  ('battle', 'Battle', 'Anime battle cards, 1990s prism-sticker and 2017 battle-card grammar', 2,
   'A dark angled frame, a cost gem with the headline number, a speed-burst art window, the name in a heavy slanted banner, a skill panel for the price and clock, and the power number at the foot.',
   'https://en.wikipedia.org/wiki/Carddass', 'card-frames-20261202'),
  ('stages', 'Stages', 'Anime battle CCG, 2000 main-personality grammar', 2,
   'A coloured style border, the name and level across the top, the art, and a power-stage ladder down the right edge: the price range rungs the card already has (estimate or similar sales, low to high) with the price marked on it, never a made-up scale.',
   'https://en.wikipedia.org/wiki/Dragon_Ball_Z_Collectible_Card_Game', 'card-frames-20261202'),
  ('tech', 'Tech', 'Anime battle CCG, 2014 revival grammar', 2,
   'A bevelled metallic frame with cut corners, a type tab, a wide art window, the name on a chamfered plate, the price and clock on a two-cell panel, the stats as a row of hex cells.',
   'https://en.wikipedia.org/wiki/Dragon_Ball_Z_Collectible_Card_Game', 'card-frames-20261202'),
  ('house', 'Nuke', 'The house frame: the working group''s skeleton B (63 x 88, 2 mm frame, 6:5 photo)', 1,
   'Header strip with the year, name and make, a 6:5 photo, one move (the price and clock), three counts, the set line.',
   'https://card-layout-working-group-the-nuke-card-2v72.pages.grok.bot/', 'card-frames-20261202'),
  ('arcane', 'Arcane', 'Fantasy TCG, 2014 creature-frame grammar', 0,
   'A black border, a title bar with the name and rarity pips, the art box, a type line (Vehicle, make and model, a set mark coloured by tier), the rules box (price, clock, flavour) and a power/toughness box (horsepower/torque, when both are known).',
   'https://en.wikipedia.org/wiki/Magic:_The_Gathering', 'card-frames-20261202')
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.vehicle_card_face(p_vehicle_ids uuid[])
 RETURNS TABLE(
   vehicle_id uuid,
   frame_key text, frame_name text, frame_rule text,
   headline_value text, headline_label text, headline_basis text,
   horsepower integer, torque integer,
   stats jsonb)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH f AS (
    SELECT key, name, rule,
           sum(weight) OVER (ORDER BY key) AS upto,
           sum(weight) OVER () AS total
      FROM public.card_frames
     WHERE retired_at IS NULL AND weight > 0
  ), v AS (
    SELECT v.id, v.year, v.horsepower, v.torque, v.engine_liters, v.engine_size, v.transmission, v.drivetrain,
           v.mileage, v.color, v.body_style, v.weight_lbs,
           (hashtext(v.id::text)::bigint & 2147483647) AS h
      FROM public.vehicles v
     WHERE v.id = ANY (p_vehicle_ids[1:200])
       AND v.deleted_at IS NULL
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
             ) s), '[]'::jsonb)
    FROM v
    LEFT JOIN LATERAL (
      SELECT f.key, f.name, f.rule FROM f WHERE f.upto > v.h % f.total ORDER BY f.upto LIMIT 1
    ) fr ON true;
$function$;

COMMENT ON FUNCTION public.vehicle_card_face(uuid[]) IS
  'The printed face of each car''s card: its frame (card_frames, a stable weighted pick by id among weight > 0), the headline number with its basis (horsepower, else engine litres, else model year) and up to four stats the vehicle row carries. At most 200 ids.';

GRANT EXECUTE ON FUNCTION public.vehicle_card_face(uuid[]) TO anon, authenticated, service_role;
