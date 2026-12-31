-- Contract for 20261231005100_model_text_not_a_tribute in a fresh dm_refinement_* database: the vocabulary contracts' stubs and
-- rows, then these rows, then what the decoder says a text is (presentation) and which badge the car claims (sub-model).
\set ON_ERROR_STOP on
\ir test_model_text_vocab_batch2.sql
\ir ../migrations/20261213030300_model_text_vocab_batch1.sql

CREATE TEMP TABLE parts_case (brand text, family text, model text, was_marked boolean, is_tribute boolean);
INSERT INTO parts_case VALUES
  -- parts wording: marked before, not after, and the badge in the phrase is not claimed
  ('Chevrolet','Corvette','Corvette Convertible with replica wheels', true, false),
  ('Chevrolet','Corvette','Corvette Coupe rally-style wheels', true, false),
  ('Chevrolet','Corvette','Corvette Coupe L88-style wheels', true, false),
  ('Chevrolet','Corvette','Corvette L88 replica wheels', true, false),
  ('Porsche','911','911 Coupe RSR-style 15×8 and 9″ Fuchs wheels', true, false),
  ('Porsche','911','911 Coupe with RS-style ducktail', true, false),
  ('Ferrari','360','360 Modena Tubi Style rear exhaust', true, false),
  ('BMW','M3','M3 Coupe Style 163M wheels', true, false),
  ('Ford','Mustang','Mustang Fastback on replica Halibrand wheels', true, false),
  ('Ford','Mustang','Mustang Fastback replica window sticker', true, false),
  ('Chevrolet','Camaro','Camaro Coupe Yenko-style wheels', true, false),
  ('Chevrolet','Camaro','Camaro Yenko replica wheels', true, false),
  ('Chevrolet','Corvette','Corvette Grand Sport-style wheels', true, false),
  ('Triumph','TR6','TR6 replica wheels', true, false),
  -- factory names: not marked after
  ('Ducati','900SS','900SS Mike Hailwood Replica', true, false),
  ('Ducati','1000','1000 - Mike Hailwood Replica - One Owner', true, false),
  ('Ducati','916','916 SPS - Carl Fogarty Replica', true, false),
  ('Ducati','996','996 S - Neil Hodgson Replica', true, false),
  ('Ducati','998','998S Ben Bostrom Replica', true, false),
  ('Ducati','Panigale','Panigale V4 World Champion Replica - Bautista - 1 km', true, false),
  ('Ducati','Panigale','Panigale V4 Martín 2023 Racing Replica', true, false),
  ('BMW','R1100S','R1100 S BoxerCup Replica (BCR)', true, false),
  ('Honda','CBR600','CBR600 F3 Smokin’ Joe’s Replica', true, false),
  ('Indian','FTR1200','FTR1200 S Race Replica', true, false),
  ('Indian','Challenger','Challenger RR King of the Baggers Replica', true, false),
  ('Porsche','718','718 Boxster - Style Edition', true, false),
  ('Porsche','718','718 Cayman ''Style Edition'' - 25 Miles', true, false),
  -- other motorcycles and Porsches stay copies
  ('Ducati','860','860 GTS/900 SS Replica', true, true),
  ('Ducati','750','750 Sport - Spaggiari Replica', true, true),
  ('Ducati','750','750 GT Mike Hailwood Replica', true, true),
  ('Ducati','900SS','900SS Mike Hailwood Replica tribute', true, true),
  ('Ducati','900SS','900SS Mike Hailwood Replica re-creation', true, true),
  ('Honda','CR125M','CR125M RC125 Marty Smith Replica', true, true),
  ('BMW','M3','M3 GTR Replica', true, true),
  ('Porsche','911','911 Mike Hailwood Replica', true, true),
  ('Porsche','Boxster','Boxster S Concept Tribute 6-Speed', true, true),
  -- tributes that also name parts, in both orders
  ('Chevrolet','Corvette','Corvette L88 tribute with replica wheels', true, true),
  ('Chevrolet','Corvette','Corvette with replica wheels, L88 tribute', true, true),
  ('Porsche','911','911 with Fuchs-style wheels, RSR clone', true, true),
  ('Porsche','911','911 with replica seats, RSR-style race car', true, true),
  -- copies whose next word is a part of the car
  ('Shelby','Cobra','427 Cobra replica body', true, true),
  ('Shelby','Cobra','427 Cobra replica side exhaust', true, true),
  ('Shelby','Cobra','Cobra Replica, 17″ wheels', true, true),
  ('Porsche','911','911 RSR-style race car', true, true),
  ('Porsche','911','930-Style Coupe', true, true),
  ('Chevrolet','Camaro','Camaro Yenko tribute 4-Speed', true, true),
  ('Chevrolet','Corvette','Corvette Grand Sport Re-Creation', true, true),
  -- never marked
  ('Chevrolet','Corvette','Corvette L88 rally wheels', false, false);

-- the vehicle ticks decode model and title as one text, so every case also runs doubled
INSERT INTO parts_case SELECT brand, family, model || ' 1970 ' || brand || ' ' || model, was_marked, is_tribute FROM parts_case;

CREATE TEMP TABLE parts_before AS
SELECT c.*, (x.slots -> 'presentation' ->> 'code') IS NOT DISTINCT FROM 'TRIBUTE' AS marked, x.sub_model AS got
  FROM parts_case c CROSS JOIN LATERAL public.model_text_decode_v1(ARRAY[c.brand], ARRAY[c.family], ARRAY[c.model]) x;

\ir ../migrations/20261231005100_model_text_not_a_tribute.sql
\ir ../migrations/20261231005100_model_text_not_a_tribute.sql

DO $parts$
DECLARE r record;
BEGIN
  SELECT * INTO r FROM parts_before WHERE marked <> was_marked LIMIT 1;
  IF FOUND THEN RAISE EXCEPTION 'before the row, "%" marked = %, expected %', r.model, r.marked, r.was_marked; END IF;
  FOR r IN SELECT c.*, x.slots, x.sub_model AS got, x.badge_held_by FROM parts_case c
            CROSS JOIN LATERAL public.model_text_decode_v1(ARRAY[c.brand], ARRAY[c.family], ARRAY[c.model]) x LOOP
    IF ((r.slots -> 'presentation' ->> 'code') IS NOT DISTINCT FROM 'TRIBUTE') <> r.is_tribute THEN
      RAISE EXCEPTION '"%" marked a tribute = %, expected %', r.model, NOT r.is_tribute, r.is_tribute;
    END IF;
    IF r.was_marked AND NOT r.is_tribute AND r.slots ? 'trim'
       AND (r.slots -> 'trim' ->> 'code') !~ 'REPLICA$|^STYLE_EDITION$|^CHALLENGER_RR$' THEN
      RAISE EXCEPTION '"%" claims the badge % from parts wording', r.model, r.slots -> 'trim' ->> 'code';
    END IF;
  END LOOP;
  -- a genuine badge outside the phrase is claimed again: TRIBUTE held it back before
  IF (SELECT x.sub_model FROM public.model_text_decode_v1(ARRAY['Chevrolet'], ARRAY['Camaro'],
        ARRAY['Camaro Yenko Coupe with rally-style wheels']) x) <> 'Camaro Yenko' THEN
    RAISE EXCEPTION 'a genuine badge beside parts wording is not claimed';
  END IF;
  -- the factory name stays in the sub-model: a Mike Hailwood Replica is not a 900SS
  IF (SELECT x.sub_model FROM public.model_text_decode_v1(ARRAY['Ducati'], ARRAY['900SS'], ARRAY['900SS Mike Hailwood Replica']) x)
     <> '900SS Mike Hailwood Replica' THEN
    RAISE EXCEPTION 'the factory name left the sub-model';
  END IF;
END $parts$;

\ir revert_20261231005100_model_text_not_a_tribute.sql
DO $revert$
BEGIN
  IF EXISTS (SELECT 1 FROM parts_before b CROSS JOIN LATERAL public.model_text_decode_v1(ARRAY[b.brand], ARRAY[b.family], ARRAY[b.model]) x
              WHERE x.sub_model IS DISTINCT FROM b.got
                 OR ((x.slots -> 'presentation' ->> 'code') IS NOT DISTINCT FROM 'TRIBUTE') <> b.marked) THEN
    RAISE EXCEPTION 'the revert does not restore the earlier decode';
  END IF;
END $revert$;
