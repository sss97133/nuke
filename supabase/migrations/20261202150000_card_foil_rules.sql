-- The card foil, decided in Postgres: every car's card wears a foil cut for it from rule rows.
--
-- How trading-card makers build a print run, mapped onto the car:
--   set      the era (card_foil_sets, by model year): each era has its own foil pattern, the way each year's
--            Chrome set has its own refractor pattern. Brass, Deco, Atomic, Wave, Stripe, Prism, X-Fractor, Speckle.
--   ink      the make (card_foil_inks): the badge or racing colour the foil's light is tinted with. A make row wins;
--            otherwise the make's country racing colour (International motor racing colours); otherwise silver.
--   cut      the model: a hash of make and model turns, centres and shifts the set's pattern, so no two models
--            wear the same cut of the same foil.
--   parallel the scarcity tier (card_foil_parallels, from vehicle_card_scarcity's cited production): base for common
--            and unrated cars, then refractor, ink refractor, gold, Superfractor, and the one-off.
-- The iOS card (CardFoil.swift / CardFoil.metal) draws whatever the row says: a new set, ink or parallel is a row
-- here, not app code. A live lot adds starlight on top, client-side, from its close time.
--
-- Reader: vehicle_card_foil(uuid[]) — one row per requested car with a model year (at most 200 ids).

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.card_foil_sets (
  key text PRIMARY KEY,
  name text NOT NULL,
  year_min integer,
  year_max integer,
  pattern smallint NOT NULL,          -- the shader pattern (CardFoil.metal `pattern`)
  rule text NOT NULL,
  source_url text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  CHECK (year_min IS NULL OR year_max IS NULL OR year_min <= year_max)
);
COMMENT ON TABLE public.card_foil_sets IS
  'Card foil set by model year: the era picks the foil pattern. Read by vehicle_card_foil.';

CREATE TABLE IF NOT EXISTS public.card_foil_inks (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  canonical_make_id uuid REFERENCES public.canonical_makes(id),
  country text,                       -- canonical country name, when the row is a country's racing colour
  ink text NOT NULL CHECK (ink ~ '^#[0-9A-F]{6}$'),
  ink_name text NOT NULL,
  rule text NOT NULL,
  source_url text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  CHECK ((canonical_make_id IS NULL) <> (country IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS card_foil_inks_make_live ON public.card_foil_inks (canonical_make_id)
  WHERE retired_at IS NULL AND canonical_make_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS card_foil_inks_country_live ON public.card_foil_inks (country)
  WHERE retired_at IS NULL AND country IS NOT NULL;
COMMENT ON TABLE public.card_foil_inks IS
  'Card foil ink: a make''s badge or racing colour, else its country''s racing colour. Read by vehicle_card_foil.';

CREATE TABLE IF NOT EXISTS public.card_foil_parallels (
  tier text PRIMARY KEY,              -- vehicle_card_scarcity tier, or 'unrated'
  key text NOT NULL,
  name text NOT NULL,
  pattern smallint,                   -- replaces the set's pattern when set (Superfractor, one-off)
  sat real NOT NULL,                  -- rainbow saturation: 0.35 reads as silver, 1 as a full refractor
  ink_amount real NOT NULL,           -- how much the make's ink tints the light
  gold real NOT NULL,
  strength real NOT NULL,
  rule text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.card_foil_parallels IS
  'Card foil parallel by cited scarcity tier (vehicle_card_scarcity). Price never enters it. Read by vehicle_card_foil.';

ALTER TABLE public.card_foil_sets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_foil_inks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_foil_parallels ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY card_foil_sets_read ON public.card_foil_sets FOR SELECT USING (true);
  CREATE POLICY card_foil_inks_read ON public.card_foil_inks FOR SELECT USING (true);
  CREATE POLICY card_foil_parallels_read ON public.card_foil_parallels FOR SELECT USING (true);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT SELECT ON public.card_foil_sets, public.card_foil_inks, public.card_foil_parallels TO anon, authenticated;
GRANT ALL ON public.card_foil_sets, public.card_foil_inks, public.card_foil_parallels TO service_role;

-- Sets. Era boundaries follow the eras collectors already use; each pattern echoes the era's own ornament.
INSERT INTO public.card_foil_sets (key, name, year_min, year_max, pattern, rule, source_url, run_id) VALUES
 ('brass', 'Brass', NULL, 1918, 5,
  'Brass Era (to the end of the First World War): engine-turned guilloche, the jewelled finish on brass-era dashes.',
  'https://en.wikipedia.org/wiki/Brass_Era_car', 'card_foil_rules_20261202'),
 ('deco', 'Deco', 1919, 1945, 6,
  'Vintage and pre-war (1919-1945): an Art Deco sunburst, rays from one point.',
  'https://en.wikipedia.org/wiki/Art_Deco', 'card_foil_rules_20261202'),
 ('atomic', 'Atomic', 1946, 1959, 7,
  'Post-war (1946-1959): Atomic Age starbursts scattered over the card.',
  'https://en.wikipedia.org/wiki/Atomic_Age_(design)', 'card_foil_rules_20261202'),
 ('wave', 'Wave', 1960, 1972, 8,
  'Sixties to the muscle-car peak (1960-1972): an op-art wave refractor.',
  'https://en.wikipedia.org/wiki/Muscle_car', 'card_foil_rules_20261202'),
 ('stripe', 'Stripe', 1973, 1983, 9,
  'Malaise era (1973-1983): tape-stripe graphics, parallel bands across the card.',
  'https://en.wikipedia.org/wiki/Malaise_era', 'card_foil_rules_20261202'),
 ('prism', 'Prism', 1984, 1995, 10,
  'Eighties and early nineties (1984-1995): a prism refractor of triangular facets.',
  'https://en.wikipedia.org/wiki/Radwood', 'card_foil_rules_20261202'),
 ('xfractor', 'X-Fractor', 1996, 2009, 11,
  'Late nineties and noughties (1996-2009): the X-Fractor cross-hatch grid of 1997.',
  'https://en.wikipedia.org/wiki/Refractor_card', 'card_foil_rules_20261202'),
 ('speckle', 'Speckle', 2010, NULL, 12,
  'Modern (2010 on): a fine speckle refractor.',
  'https://en.wikipedia.org/wiki/Refractor_card', 'card_foil_rules_20261202')
ON CONFLICT (key) DO NOTHING;

-- Country racing colours (canonical country names; the reader folds USA / UK spellings into these).
INSERT INTO public.card_foil_inks (country, ink, ink_name, rule, source_url, run_id) VALUES
 ('Italy', '#D40000', 'Rosso corsa', 'Italian racing colour', 'https://en.wikipedia.org/wiki/International_motor_racing_colours', 'card_foil_rules_20261202'),
 ('United Kingdom', '#004225', 'British racing green', 'British racing colour', 'https://en.wikipedia.org/wiki/British_racing_green', 'card_foil_rules_20261202'),
 ('Germany', '#C0C6CC', 'Silver', 'German racing colour (white, then silver from 1934)', 'https://en.wikipedia.org/wiki/Silver_Arrows', 'card_foil_rules_20261202'),
 ('France', '#0055A4', 'Racing blue', 'French racing colour', 'https://en.wikipedia.org/wiki/French_racing_blue', 'card_foil_rules_20261202'),
 ('United States', '#1F4E9C', 'Racing blue on white', 'American racing colours: white with blue', 'https://en.wikipedia.org/wiki/International_motor_racing_colours', 'card_foil_rules_20261202'),
 ('Japan', '#BC002D', 'Red on white', 'Japanese racing colours: white with a red sun', 'https://en.wikipedia.org/wiki/International_motor_racing_colours', 'card_foil_rules_20261202'),
 ('Belgium', '#FFD500', 'Yellow', 'Belgian racing colour', 'https://en.wikipedia.org/wiki/International_motor_racing_colours', 'card_foil_rules_20261202'),
 ('Netherlands', '#FF6F00', 'Orange', 'Dutch racing colour', 'https://en.wikipedia.org/wiki/International_motor_racing_colours', 'card_foil_rules_20261202'),
 ('Sweden', '#FECC02', 'Yellow on blue', 'Swedish racing colours: blue and yellow', 'https://en.wikipedia.org/wiki/International_motor_racing_colours', 'card_foil_rules_20261202')
ON CONFLICT DO NOTHING;

-- Make inks: the badge colour where it is the make's signature, and the home racing colour for makes whose
-- canonical_makes row has no country yet.
INSERT INTO public.card_foil_inks (canonical_make_id, ink, ink_name, rule, source_url, run_id)
SELECT m.id, x.ink, x.ink_name, x.rule, x.url, 'card_foil_rules_20261202'
  FROM (VALUES
   ('Ferrari', '#D40000', 'Rosso corsa', 'Ferrari: rosso corsa', 'https://en.wikipedia.org/wiki/Rosso_corsa'),
   ('Alfa Romeo', '#D40000', 'Rosso corsa', 'Italian make: rosso corsa', 'https://en.wikipedia.org/wiki/Rosso_corsa'),
   ('Lancia', '#D40000', 'Rosso corsa', 'Italian make: rosso corsa', 'https://en.wikipedia.org/wiki/Rosso_corsa'),
   ('Maserati', '#1B3F8B', 'Trident blue', 'Maserati: the trident badge''s blue', 'https://en.wikipedia.org/wiki/Maserati'),
   ('Lamborghini', '#D4AF37', 'Bull gold', 'Lamborghini: the gold bull badge', 'https://en.wikipedia.org/wiki/Lamborghini'),
   ('Porsche', '#C9A23F', 'Crest gold', 'Porsche: the Stuttgart crest''s gold', 'https://en.wikipedia.org/wiki/Porsche'),
   ('Mercedes-Benz', '#C0C6CC', 'Silver Arrows', 'Mercedes-Benz: the Silver Arrows', 'https://en.wikipedia.org/wiki/Silver_Arrows'),
   ('BMW', '#1C69D4', 'Roundel blue', 'BMW: the roundel''s blue', 'https://en.wikipedia.org/wiki/BMW'),
   ('Chevrolet', '#D1A33C', 'Bowtie gold', 'Chevrolet: the gold bowtie', 'https://en.wikipedia.org/wiki/Chevrolet'),
   ('Ford', '#133A7C', 'Blue oval', 'Ford: the blue oval', 'https://en.wikipedia.org/wiki/Ford_Motor_Company'),
   ('Shelby', '#1B3F8B', 'Guardsman blue', 'Shelby: Guardsman blue stripes on Wimbledon white', 'https://en.wikipedia.org/wiki/Shelby_Mustang'),
   ('Aston Martin', '#004225', 'British racing green', 'British make: British racing green', 'https://en.wikipedia.org/wiki/British_racing_green'),
   ('Lotus', '#004225', 'British racing green', 'British make: British racing green', 'https://en.wikipedia.org/wiki/British_racing_green'),
   ('Austin-Healey', '#004225', 'British racing green', 'British make: British racing green', 'https://en.wikipedia.org/wiki/British_racing_green'),
   ('Triumph', '#004225', 'British racing green', 'British make: British racing green', 'https://en.wikipedia.org/wiki/British_racing_green'),
   ('Bugatti', '#0055A4', 'Racing blue', 'Bugatti: French racing blue', 'https://en.wikipedia.org/wiki/French_racing_blue'),
   ('Mazda', '#BC002D', 'Red on white', 'Japanese make: red on white', 'https://en.wikipedia.org/wiki/International_motor_racing_colours'),
   ('Volvo', '#FECC02', 'Yellow on blue', 'Swedish make: blue and yellow', 'https://en.wikipedia.org/wiki/International_motor_racing_colours'),
   ('Saab', '#FECC02', 'Yellow on blue', 'Swedish make: blue and yellow', 'https://en.wikipedia.org/wiki/International_motor_racing_colours'),
   ('Lincoln', '#1F4E9C', 'Racing blue on white', 'American make: white with blue', 'https://en.wikipedia.org/wiki/International_motor_racing_colours'),
   ('Mercury', '#1F4E9C', 'Racing blue on white', 'American make: white with blue', 'https://en.wikipedia.org/wiki/International_motor_racing_colours'),
   ('Packard', '#1F4E9C', 'Racing blue on white', 'American make: white with blue', 'https://en.wikipedia.org/wiki/International_motor_racing_colours')
  ) AS x(make, ink, ink_name, rule, url)
  JOIN public.canonical_makes m ON m.display_name = x.make
 WHERE NOT EXISTS (SELECT 1 FROM public.card_foil_inks i WHERE i.canonical_make_id = m.id AND i.retired_at IS NULL);

-- Parallels. Unrated and common cars wear the set's base foil: silver light, little rainbow.
INSERT INTO public.card_foil_parallels (tier, key, name, pattern, sat, ink_amount, gold, strength, rule, run_id) VALUES
 ('unrated',  'base',         'Base',          NULL, 0.35, 0.25, 0,    0.55, 'No cited production: the set''s base foil', 'card_foil_rules_20261202'),
 ('common',   'base',         'Base',          NULL, 0.35, 0.25, 0,    0.55, '100,000 or more built: the set''s base foil', 'card_foil_rules_20261202'),
 ('uncommon', 'refractor',    'Refractor',     NULL, 1.0,  0.15, 0,    0.75, '10,000 to 99,999 built: full rainbow', 'card_foil_rules_20261202'),
 ('rare',     'ink',          'Ink refractor', NULL, 0.9,  0.75, 0,    0.85, '1,000 to 9,999 built: the rainbow in the make''s ink', 'card_foil_rules_20261202'),
 ('ultra',    'gold',         'Gold',          NULL, 0.7,  0.2,  1,    0.95, '100 to 999 built: gold', 'card_foil_rules_20261202'),
 ('grail',    'superfractor', 'Superfractor',  4,    1.0,  0.2,  0.75, 1,    'Under 100 built: the gold spiral', 'card_foil_rules_20261202'),
 ('one_off',  'one_of_one',   '1 of 1',        3,    1.0,  0.3,  1,    1,    'One built: etched gold', 'card_foil_rules_20261202')
ON CONFLICT (tier) DO NOTHING;

CREATE OR REPLACE FUNCTION public.vehicle_card_foil(p_vehicle_ids uuid[])
 RETURNS TABLE(
   vehicle_id uuid,
   set_key text, set_name text, pattern smallint, set_rule text, set_url text,
   ink text, ink_name text, ink_basis text, ink_rule text, ink_url text,
   cut_deg real, cut_x real, cut_y real,
   parallel_key text, parallel_name text, sat real, ink_amount real, gold real, strength real,
   produced integer, tier text, basis text, production_url text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH v AS (
    SELECT v.id, v.year, v.canonical_make_id,
           lower(btrim(coalesce(v.make, ''))) AS make,
           split_part(lower(btrim(coalesce(v.model, ''))), ' ', 1) AS model_word,
           CASE lower(btrim(m.country_of_origin))
             WHEN 'usa' THEN 'United States' WHEN 'united states' THEN 'United States'
             WHEN 'uk' THEN 'United Kingdom' WHEN 'united kingdom' THEN 'United Kingdom' WHEN 'england' THEN 'United Kingdom'
             ELSE btrim(m.country_of_origin) END AS country
      FROM public.vehicles v
      LEFT JOIN public.canonical_makes m ON m.id = v.canonical_make_id
     WHERE v.id = ANY (p_vehicle_ids[1:200])
       AND v.deleted_at IS NULL
       AND v.year IS NOT NULL
  ), s AS (
    SELECT * FROM public.vehicle_card_scarcity(p_vehicle_ids[1:200])
  )
  SELECT v.id,
         fs.key, fs.name, coalesce(fp.pattern, fs.pattern), fs.rule, fs.source_url,
         coalesce(mi.ink, ci.ink, '#C0C6CC'),
         coalesce(mi.ink_name, ci.ink_name, 'Silver'),
         CASE WHEN mi.id IS NOT NULL THEN 'make' WHEN ci.id IS NOT NULL THEN 'country' ELSE 'none' END,
         coalesce(mi.rule, ci.rule), coalesce(mi.source_url, ci.source_url),
         -- the cut: make and model's first word, so every Corvette shares a cut and a Camaro gets another
         ((h.h % 360))::real,
         (((h.h / 360) % 1000) / 1000.0)::real,
         (((h.h / 360000) % 1000) / 1000.0)::real,
         fp.key, fp.name, fp.sat, fp.ink_amount, fp.gold, fp.strength,
         s.produced, coalesce(s.tier, 'unrated'), s.basis, s.source_url
    FROM v
    CROSS JOIN LATERAL (SELECT (hashtext(v.make || '|' || v.model_word)::bigint & 2147483647) AS h) h
    JOIN public.card_foil_sets fs
      ON fs.retired_at IS NULL
     AND (fs.year_min IS NULL OR v.year >= fs.year_min)
     AND (fs.year_max IS NULL OR v.year <= fs.year_max)
    LEFT JOIN s ON s.vehicle_id = v.id
    JOIN public.card_foil_parallels fp ON fp.tier = coalesce(s.tier, 'unrated')
    LEFT JOIN public.card_foil_inks mi
      ON mi.retired_at IS NULL AND mi.canonical_make_id = v.canonical_make_id
    LEFT JOIN public.card_foil_inks ci
      ON ci.retired_at IS NULL AND ci.country = v.country;
$function$;

COMMENT ON FUNCTION public.vehicle_card_foil(uuid[]) IS
  'The card foil for each car with a model year: set by era (card_foil_sets), ink by make or country (card_foil_inks), cut by make and model, parallel by cited scarcity (card_foil_parallels, vehicle_card_scarcity). At most 200 ids.';

GRANT EXECUTE ON FUNCTION public.vehicle_card_foil(uuid[]) TO anon, authenticated, service_role;
