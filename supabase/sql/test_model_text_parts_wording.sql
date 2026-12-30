-- Contract for 20261231005100_model_text_parts_wording in a fresh dm_refinement_* database: the vocabulary contracts' stubs and
-- rows, then this row, then what the decoder says a text is (presentation) and which badge the car claims (sub-model).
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

CREATE TEMP TABLE parts_before AS
SELECT c.*, (x.slots -> 'presentation' ->> 'code') IS NOT DISTINCT FROM 'TRIBUTE' AS marked, x.sub_model AS got
  FROM parts_case c CROSS JOIN LATERAL public.model_text_decode_v1(ARRAY[c.brand], ARRAY[c.family], ARRAY[c.model]) x;

\ir ../migrations/20261231005100_model_text_parts_wording.sql
\ir ../migrations/20261231005100_model_text_parts_wording.sql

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
    IF r.was_marked AND NOT r.is_tribute AND r.slots ? 'trim' THEN
      RAISE EXCEPTION '"%" claims the badge % from parts wording', r.model, r.slots -> 'trim' ->> 'code';
    END IF;
  END LOOP;
  -- a genuine badge outside the phrase is claimed again: TRIBUTE held it back before
  IF (SELECT x.sub_model FROM public.model_text_decode_v1(ARRAY['Chevrolet'], ARRAY['Camaro'],
        ARRAY['Camaro Yenko Coupe with rally-style wheels']) x) <> 'Camaro Yenko' THEN
    RAISE EXCEPTION 'a genuine badge beside parts wording is not claimed';
  END IF;
END $parts$;

\ir revert_20261231005100_model_text_parts_wording.sql
DO $revert$
BEGIN
  IF EXISTS (SELECT 1 FROM parts_before b CROSS JOIN LATERAL public.model_text_decode_v1(ARRAY[b.brand], ARRAY[b.family], ARRAY[b.model]) x
              WHERE x.sub_model IS DISTINCT FROM b.got
                 OR ((x.slots -> 'presentation' ->> 'code') IS NOT DISTINCT FROM 'TRIBUTE') <> b.marked) THEN
    RAISE EXCEPTION 'the revert does not restore the earlier decode';
  END IF;
END $revert$;
