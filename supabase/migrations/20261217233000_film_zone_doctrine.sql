-- Film zone doctrine: what a zone of a content film is, which asset classes it may hold, and a checker a render
-- plan must pass before a frame is drawn. The film counterpart of card_zone_doctrine (20261204131500).
--
-- Skylar, 2026-12-17, on the first content films: "youre breaking rules of static posts thats devaluing them. you
-- need design RULES"; "the rules are that of zones. need to use logos, colors, vectors, assets of the subject etc
-- needs to have coherent design"; on films: "lacks a system of design like brand dna"; "the video automation
-- reglements to ensure that assets are used within zones properly, data is there for free we already normalized
-- it"; on listing photos: "we can cite the user and we are happy to".
--
-- Measured the same day on the eleven films rendered by hand (1080 x 1920, 22 to 40 s): every film placed the mark,
-- the series label, the caption and the source line by constants in a Python file; three films were type on a
-- flat ground with no subject asset in any frame; a listing photo was drawn with no seller credit; the cartoon
-- took its shading from card_foil_sets by the subject's year but the eight idioms sat in a local JSON file.
--
--   film_asset_classes   new: every class of thing a frame may draw (the subject's photo, the Nuke mark, a venue
--                        mark, a make mark, a figure, a chart, a quotation, a drawing, the caption, a credit, a
--                        source line), where it is read from, and whether it obliges a credit in the same frame.
--   film_zone_doctrine   new: one row per zone of the 9:16 frame: its box in thousandths of the frame, purpose,
--                        capacity (lines), overflow (wrap, scale, to_next_beat: no truncate member) and absence.
--   film_zone_assets     new: which asset classes a zone may hold, PRIMARY KEY (zone_key, class_key). An asset in a
--                        zone with no row here is a violation.
--   film_beat_types      new: the kinds of beat a film is cut from (hook, subject, evidence, measure, relative,
--                        chain, turn, end), the longest a beat may hold, and whether it must show a subject asset.
--   film_cartoon_idioms  new: the drawing idiom per era set, keyed to card_foil_sets.key (shade pattern, paper
--                        ink), so a drawing of a 1999 car is cross-hatched because its set is xfractor.
--   film_plan_violations(jsonb)  new reader: takes a render plan {"beats":[{"beat":..,"seconds":..,
--                        "zones":{"<zone>":["<class>",..]}}]} and returns one row per broken rule: unknown zone or
--                        class, class not allowed in the zone, a credit-bearing class with no credit zone filled, a
--                        beat over its hold, a subject beat with no subject asset, a film whose last beat is not
--                        'end', a film with no relative beat. An empty result is the only pass.
--
-- Doctrine rows are design rules, not measurements of the world; every figure a zone prints still comes from a reader.
-- Touches no existing table. REVERT: DROP FUNCTION public.film_plan_violations(jsonb); DROP TABLE
--   public.film_cartoon_idioms, public.film_beat_types, public.film_zone_assets, public.film_zone_doctrine,
--   public.film_asset_classes;

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.film_asset_classes (
  class_key       text PRIMARY KEY CHECK (class_key ~ '^[a-z0-9_]+$'),
  purpose         text NOT NULL,
  read_from       text NOT NULL,            -- the table or reader the asset comes from; never a file constant
  is_subject      boolean NOT NULL DEFAULT false,   -- an asset of the car itself
  credit_required boolean NOT NULL DEFAULT false,   -- the frame that shows it must fill the credit zone
  run_id          text NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  retired_at      timestamptz
);

CREATE TABLE IF NOT EXISTS public.film_zone_doctrine (
  zone_key       text PRIMARY KEY CHECK (zone_key ~ '^[a-z0-9_]+$'),
  purpose        text NOT NULL,
  x_milli        integer NOT NULL CHECK (x_milli BETWEEN 0 AND 1000),   -- thousandths of the frame width
  y_milli        integer NOT NULL CHECK (y_milli BETWEEN 0 AND 1000),   -- thousandths of the frame height
  w_milli        integer NOT NULL CHECK (w_milli BETWEEN 1 AND 1000),
  h_milli        integer NOT NULL CHECK (h_milli BETWEEN 1 AND 1000),
  capacity_lines smallint NOT NULL CHECK (capacity_lines BETWEEN 0 AND 6),
  overflow       text NOT NULL CHECK (overflow IN ('wrap','scale','wrap_then_scale','to_next_beat')),
  absence        text NOT NULL CHECK (absence IN ('omit','required')),
  rule           text NOT NULL,
  run_id         text NOT NULL,
  created_at     timestamptz NOT NULL DEFAULT now(),
  retired_at     timestamptz,
  CHECK (x_milli + w_milli <= 1000 AND y_milli + h_milli <= 1000)
);

CREATE TABLE IF NOT EXISTS public.film_zone_assets (
  zone_key   text NOT NULL REFERENCES public.film_zone_doctrine(zone_key),
  class_key  text NOT NULL REFERENCES public.film_asset_classes(class_key),
  run_id     text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (zone_key, class_key)
);

CREATE TABLE IF NOT EXISTS public.film_beat_types (
  beat_key         text PRIMARY KEY CHECK (beat_key ~ '^[a-z0-9_]+$'),
  purpose          text NOT NULL,
  max_seconds      numeric(4,1) NOT NULL CHECK (max_seconds BETWEEN 0.5 AND 12),
  requires_subject boolean NOT NULL DEFAULT false,
  run_id           text NOT NULL,
  created_at       timestamptz NOT NULL DEFAULT now(),
  retired_at       timestamptz
);

CREATE TABLE IF NOT EXISTS public.film_cartoon_idioms (
  set_key    text PRIMARY KEY REFERENCES public.card_foil_sets(key),
  shade      text NOT NULL CHECK (shade IN ('guilloche','rays','stars','wave','bands','tri','cross','dots')),
  paper_hex  text NOT NULL CHECK (paper_hex ~ '^#[0-9A-F]{6}$'),
  rule       text NOT NULL,
  run_id     text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz
);

INSERT INTO public.film_asset_classes (class_key, purpose, read_from, is_subject, credit_required, run_id) VALUES
  ('subject_photo', 'A photograph of the car the beat is about.', 'vehicle_images / the source listing', true,  true,  'film-zone-doctrine-20261217'),
  ('subject_drawing','A drawing traced from the subject''s own side photograph.', 'vehicle_images + film_cartoon_idioms', true, false, 'film-zone-doctrine-20261217'),
  ('subject_quote', 'The seller''s or a commenter''s own words, quoted short.', 'the source listing text', true, true, 'film-zone-doctrine-20261217'),
  ('nuke_mark',     'The Nuke mark.', 'brand asset', false, false, 'film-zone-doctrine-20261217'),
  ('venue_mark',    'The mark of the venue a figure was read from.', 'card_venue_marks', false, false, 'film-zone-doctrine-20261217'),
  ('make_mark',     'The make''s period-correct vector mark.', 'brand_marks', true, false, 'film-zone-doctrine-20261217'),
  ('series_label',  'The series the film belongs to.', 'the film plan', false, false, 'film-zone-doctrine-20261217'),
  ('figure',        'One headline number with its unit.', 'a reader named in the plan', false, false, 'film-zone-doctrine-20261217'),
  ('chart',         'A drawn comparison: the subject against its cohort, market or its own earlier state.', 'a reader named in the plan', false, false, 'film-zone-doctrine-20261217'),
  ('prop',          'A drawn object that acts the point out (a receipt, a folder, a paddle).', 'film_cartoon_idioms', false, false, 'film-zone-doctrine-20261217'),
  ('caption',       'The spoken line, as it is spoken.', 'the narration script', false, false, 'film-zone-doctrine-20261217'),
  ('credit',        'The seller''s public listing username and the listing.', 'the source listing', false, false, 'film-zone-doctrine-20261217'),
  ('source_line',   'What was counted, from where, and how many.', 'the reader''s own count', false, false, 'film-zone-doctrine-20261217')
ON CONFLICT (class_key) DO NOTHING;

INSERT INTO public.film_zone_doctrine (zone_key, purpose, x_milli, y_milli, w_milli, h_milli, capacity_lines, overflow, absence, rule, run_id) VALUES
  ('mark',    'Whose film this is.',                         65,  55, 120,  45, 0, 'scale', 'required', 'The Nuke mark, every frame but the end beat, same place and size.', 'film-zone-doctrine-20261217'),
  ('series',  'Which series the film belongs to.',          500,  60, 435,  35, 1, 'scale', 'omit',     'One line, upper case, right aligned. Never a second headline.', 'film-zone-doctrine-20261217'),
  ('stage',   'The picture: the subject or the drawing.',     0, 120, 1000, 600, 0, 'scale', 'omit',     'The subject prints whole inside the stage: fitted, never cropped through the car. Props may cross it.', 'film-zone-doctrine-20261217'),
  ('figure',  'The one number of the beat.',                 65, 730, 870, 110, 1, 'scale', 'omit',     'One figure per beat. It counts to its value; it never changes meaning inside a beat.', 'film-zone-doctrine-20261217'),
  ('label',   'What the figure or stage is.',                65, 840, 870,  40, 1, 'wrap_then_scale', 'omit', 'Names the figure. A figure with no label is not drawn.', 'film-zone-doctrine-20261217'),
  ('caption', 'The spoken line.',                            45, 870, 910,  60, 2, 'to_next_beat', 'required', 'Whole phrases only; a line that does not fit moves to the next beat. Never cut.', 'film-zone-doctrine-20261217'),
  ('credit',  'Who made the photograph or said the words.',  65, 930, 870,  22, 1, 'scale', 'omit',     'Filled in every frame that shows a class with credit_required. The public username and the listing.', 'film-zone-doctrine-20261217'),
  ('source',  'Where the numbers came from.',                65, 952, 870,  28, 1, 'wrap_then_scale', 'required', 'The venue mark and one line: what was counted, how many, what is left out.', 'film-zone-doctrine-20261217')
ON CONFLICT (zone_key) DO NOTHING;

INSERT INTO public.film_zone_assets (zone_key, class_key, run_id) VALUES
  ('mark','nuke_mark','film-zone-doctrine-20261217'),
  ('series','series_label','film-zone-doctrine-20261217'),
  ('stage','subject_photo','film-zone-doctrine-20261217'), ('stage','subject_drawing','film-zone-doctrine-20261217'),
  ('stage','subject_quote','film-zone-doctrine-20261217'), ('stage','chart','film-zone-doctrine-20261217'),
  ('stage','prop','film-zone-doctrine-20261217'),          ('stage','make_mark','film-zone-doctrine-20261217'),
  ('stage','nuke_mark','film-zone-doctrine-20261217'),
  ('figure','figure','film-zone-doctrine-20261217'),
  ('label','series_label','film-zone-doctrine-20261217'),  ('label','make_mark','film-zone-doctrine-20261217'),
  ('caption','caption','film-zone-doctrine-20261217'),
  ('credit','credit','film-zone-doctrine-20261217'),
  ('source','venue_mark','film-zone-doctrine-20261217'),   ('source','source_line','film-zone-doctrine-20261217')
ON CONFLICT (zone_key, class_key) DO NOTHING;

INSERT INTO public.film_beat_types (beat_key, purpose, max_seconds, requires_subject, run_id) VALUES
  ('hook',     'The concrete puzzle, on the subject.',                         5.0, true,  'film-zone-doctrine-20261217'),
  ('subject',  'The car itself, shown.',                                       4.0, true,  'film-zone-doctrine-20261217'),
  ('evidence', 'The source in its own words or its own picture.',              5.0, true,  'film-zone-doctrine-20261217'),
  ('measure',  'One number about the subject.',                                4.0, false, 'film-zone-doctrine-20261217'),
  ('relative', 'The number against a cohort, a market or an earlier state.',   6.0, false, 'film-zone-doctrine-20261217'),
  ('chain',    'How the records are joined: the same chassis in two places.',  5.0, true,  'film-zone-doctrine-20261217'),
  ('turn',     'What the measure does not settle; the next question.',         5.0, false, 'film-zone-doctrine-20261217'),
  ('end',      'The mark and the address.',                                    3.0, false, 'film-zone-doctrine-20261217')
ON CONFLICT (beat_key) DO NOTHING;

INSERT INTO public.film_cartoon_idioms (set_key, shade, paper_hex, rule, run_id)
SELECT v.set_key, v.shade, v.paper_hex, v.rule, 'film-zone-doctrine-20261217'
FROM (VALUES
  ('brass',   'guilloche','#ECE2C8','Engine-turned rings, as the set''s foil.'),
  ('deco',    'rays',     '#EEE6D2','Rays from one point.'),
  ('atomic',  'stars',    '#F4ECD6','Scattered starbursts.'),
  ('wave',    'wave',     '#F6F0DE','Op-art wave lines.'),
  ('stripe',  'bands',    '#F0E8D4','Parallel tape bands.'),
  ('prism',   'tri',      '#F4F0E6','Triangular facets.'),
  ('xfractor','cross',    '#F2EEE2','Cross-hatch grid.'),
  ('speckle', 'dots',     '#F6F4EE','Fine stipple.')
) AS v(set_key, shade, paper_hex, rule)
WHERE EXISTS (SELECT 1 FROM public.card_foil_sets s WHERE s.key = v.set_key)
ON CONFLICT (set_key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.film_plan_violations(p_plan jsonb)
RETURNS TABLE (beat_no integer, beat text, rule text, detail text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = public, pg_temp AS $$
  WITH b AS (
    SELECT (o.ord)::int AS n, o.e->>'beat' AS beat, NULLIF(o.e->>'seconds','')::numeric AS secs,
           COALESCE(o.e->'zones','{}'::jsonb) AS zones
    FROM jsonb_array_elements(COALESCE(p_plan->'beats','[]'::jsonb)) WITH ORDINALITY AS o(e, ord)
  ), za AS (
    SELECT b.n, b.beat, z.key AS zone_key, c.value AS class_key
    FROM b CROSS JOIN LATERAL jsonb_each(b.zones) AS z(key, val)
           CROSS JOIN LATERAL jsonb_array_elements_text(CASE WHEN jsonb_typeof(z.val) = 'array' THEN z.val ELSE '[]'::jsonb END) AS c(value)
  )
  SELECT 0, NULL::text, 'plan_empty', 'the plan has no beats' WHERE NOT EXISTS (SELECT 1 FROM b)
  UNION ALL
  SELECT b.n, b.beat, 'unknown_beat', 'no film_beat_types row' FROM b
   WHERE NOT EXISTS (SELECT 1 FROM film_beat_types t WHERE t.beat_key = b.beat AND t.retired_at IS NULL)
  UNION ALL
  SELECT b.n, b.beat, 'beat_too_long', b.secs::text || ' s over ' || t.max_seconds::text FROM b
    JOIN film_beat_types t ON t.beat_key = b.beat AND t.retired_at IS NULL WHERE b.secs > t.max_seconds
  UNION ALL
  SELECT za.n, za.beat, 'unknown_zone', za.zone_key FROM za
   WHERE NOT EXISTS (SELECT 1 FROM film_zone_doctrine z WHERE z.zone_key = za.zone_key AND z.retired_at IS NULL)
  UNION ALL
  SELECT za.n, za.beat, 'unknown_class', za.class_key FROM za
   WHERE NOT EXISTS (SELECT 1 FROM film_asset_classes c WHERE c.class_key = za.class_key AND c.retired_at IS NULL)
  UNION ALL
  SELECT za.n, za.beat, 'class_not_allowed_in_zone', za.class_key || ' in ' || za.zone_key FROM za
   WHERE EXISTS (SELECT 1 FROM film_zone_doctrine z WHERE z.zone_key = za.zone_key)
     AND EXISTS (SELECT 1 FROM film_asset_classes c WHERE c.class_key = za.class_key)
     AND NOT EXISTS (SELECT 1 FROM film_zone_assets a WHERE a.zone_key = za.zone_key AND a.class_key = za.class_key)
  UNION ALL
  SELECT DISTINCT za.n, za.beat, 'credit_missing', za.class_key || ' shown with an empty credit zone' FROM za
    JOIN film_asset_classes c ON c.class_key = za.class_key AND c.credit_required
   WHERE NOT EXISTS (SELECT 1 FROM za c2 WHERE c2.n = za.n AND c2.zone_key = 'credit' AND c2.class_key = 'credit')
  UNION ALL
  SELECT b.n, b.beat, 'required_zone_empty', z.zone_key FROM b
    JOIN film_zone_doctrine z ON z.absence = 'required' AND z.retired_at IS NULL
   WHERE NOT (b.beat = 'end' AND z.zone_key IN ('mark','source','caption'))
     AND NOT EXISTS (SELECT 1 FROM za WHERE za.n = b.n AND za.zone_key = z.zone_key)
  UNION ALL
  SELECT b.n, b.beat, 'subject_missing', 'the beat type requires an asset of the car' FROM b
    JOIN film_beat_types t ON t.beat_key = b.beat AND t.requires_subject
   WHERE NOT EXISTS (SELECT 1 FROM za JOIN film_asset_classes c ON c.class_key = za.class_key AND c.is_subject WHERE za.n = b.n)
  UNION ALL
  SELECT (SELECT max(n) FROM b), (SELECT beat FROM b ORDER BY n DESC LIMIT 1), 'last_beat_not_end', 'a film closes on the end beat'
   WHERE EXISTS (SELECT 1 FROM b) AND (SELECT beat FROM b ORDER BY n DESC LIMIT 1) IS DISTINCT FROM 'end'
  UNION ALL
  SELECT 0, NULL::text, 'no_relative_beat', 'a figure is never shown alone: one beat must place it against something'
   WHERE EXISTS (SELECT 1 FROM b) AND NOT EXISTS (SELECT 1 FROM b WHERE beat = 'relative')
  ORDER BY 1, 3;
$$;

REVOKE ALL ON FUNCTION public.film_plan_violations(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.film_plan_violations(jsonb) TO anon, authenticated, service_role;

ALTER TABLE public.film_asset_classes  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_zone_doctrine  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_zone_assets    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_beat_types     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_cartoon_idioms ENABLE ROW LEVEL SECURITY;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['film_asset_classes','film_zone_doctrine','film_zone_assets','film_beat_types','film_cartoon_idioms'] LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_read', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO anon, authenticated USING (true)', t || '_read', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO anon, authenticated', t);
  END LOOP;
END $$;
