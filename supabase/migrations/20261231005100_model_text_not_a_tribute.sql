-- "Replica" and "style" that do not mean a copied car: rule rows for model_text_decode_v1 (20261231005100).
-- The TRIBUTE row (20261210093100) reads the bare words "replica" and "style", so it also marks parts wording ("with replica
-- wheels"), motorcycles whose maker sold them as a Replica (Ducati Mike Hailwood Replica) and the Porsche 718 Style Edition.
-- These rows read the longer phrase; the decoder keeps the longer of two overlapping matches, so TRIBUTE does not stand on the
-- word inside it. The decoder reads one match per row, the first, so each row stands aside when a tribute word follows.
-- vehicle_model_text_decode_* decode model, series, trim and title as one text: a phrase usually occurs twice, and a repeated
-- parts phrase does not count as a tribute word.
--
-- 1. PARTS_WORDING, every make, slot lot_text as "with trailer": the phrase is removed from the name and says nothing about the
--    car. The word before "-style" or a bare "replica" is part of the phrase: once TRIBUTE no longer holds the badge back,
--    "Yenko-style wheels" must not claim a Yenko. A body or gearbox word standing there is removed with it.
--    Left out: body, bodywork, coachwork, chassis, kit, engine, conversion, livery ("427 Cobra replica body" is a copy). After a
--    bare "replica" only nouns that do not follow a car's name are read ("Cobra replica side exhaust" is a copy).
-- 2. Factory names, by make and model, slot trim: the name stays in the sub-model, so a Mike Hailwood Replica is not a 900SS.
--    Other bikes stay marked, among them an 860 GTS built as a 900 SS.
-- One migration, because any new row changes the rules version and every name and vehicle is decoded again.
-- Revert: supabase/sql/revert_20261231005100_model_text_not_a_tribute.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

WITH w AS (SELECT
  '(?:(?:[0-9][^ ]*|and|front|rear|side|bucket|sport|alloy|steel|wire|mesh|forged|aluminum|magnesium|steering|window|license|fender|fuchs|minilite|halibrand|bbs) ){0,4}'
  || '(?:wheels?|rims?|alloys|hub ?caps?|wheel covers?|tires?|seats?|seating|upholstery|interior|shifter|shift knob|exhausts?|bumpers?|grilles?|hood|bonnet|spoiler|ducktail|wing|flares?|mirrors?|head ?lights?|headlamps?|tail ?lights?|gauges|dash(?:board)?|radio|stereo|badges?|badging|emblems?|decals?|stickers?|plates?)\M' AS part,
  '(?:steering |window |license )?(?:wheels?|rims?|alloys|hub ?caps?|wheel covers?|seats?|bumpers?|badges?|badging|emblems?|decals?|stickers?|plates?)\M' AS bare_part)
INSERT INTO public.vehicle_decode_rules (rule_key, make, model, code, qualifiers, value, citation_class, citation_url,
                                         citation_title, citation_locator, cited_on)
SELECT 'model_text_token', NULL, NULL, 'PARTS_WORDING',
       jsonb_build_object('slot', 'lot_text', 'priority', 5, 'pattern',
         '\m(?:(?:with|w/|on|and) replica ' || w.part || '|(?:[^ ]+[-– ])?style ' || w.part || '|(?:[^ ]+ )?replica ' || w.bare_part || ')'
         || '(?!.*\m(?:(?:tribute|clone|re-?creation|look[- ]?alike)\M|style\M(?! ' || w.part || ')'
         || '|(?:with|w/|on|and) replica\M(?! ' || w.part || ')|(?<!\m(?:with|w/|on|and) )replica\M(?! ' || w.bare_part || ')))'),
       jsonb_build_object('label', 'Parts wording'),
       'web_reference', 'https://en.wikipedia.org/wiki/Automotive_aftermarket', 'Wikipedia: Automotive aftermarket',
       'model-text token vocabulary (lot_text)', DATE '2026-12-30'
FROM w
ON CONFLICT DO NOTHING;

-- head: the model as the maker writes it; tail: the factory name that follows it
INSERT INTO public.vehicle_decode_rules (rule_key, make, model, code, qualifiers, value, citation_class, citation_url,
                                         citation_title, citation_locator, cited_on)
SELECT 'model_text_token', r.make, NULL, r.code,
       jsonb_build_object('slot', 'trim', 'priority', 30, 'pattern',
         '\m' || r.head || '(?!.*\m(?:tribute|clone|re-?creation|look[- ]?alike)\M).*\m' || r.tail || '\M'),
       jsonb_build_object('label', r.label),
       'web_reference', r.citation_url, r.citation_title, 'factory model name', DATE '2026-12-30'
FROM (VALUES
  ('Ducati','MIKE_HAILWOOD_REPLICA','Mike Hailwood Replica','(?:900|1000)(?![0-9])','hailwood replica',
   'https://ducaticlassics.com/motorcycles/900-mike-hailwood-replica','Back to Classics: Ducati 900 Mike Hailwood Replica'),
  ('Ducati','FOGARTY_REPLICA','Fogarty Replica','916 ?sps\M','fogarty replica',
   'https://tuners.net/articles/ducati-916-explained','Ducati 916 Explained'),
  ('Ducati','HODGSON_REPLICA','Neil Hodgson Replica','996 ?s\M','hodgson replica',
   'https://cars.bonhams.com/auction/28184/lot/549/2001-ducati-996-s-hodgson-replica-frame-no-zdmh100aa1b005400-engine-no-zdm996w4-018267','Bonhams: 2001 Ducati 996 S Hodgson Replica'),
  ('Ducati','BAYLISS_BOSTROM_REPLICA','Team Replica','998 ?s\M','(?:bayliss|bostrom) replica',
   'https://en.wikipedia.org/wiki/Ducati_998','Wikipedia: Ducati 998'),
  ('Ducati','WORLD_CHAMPION_REPLICA','World Champion Replica','panigale v[24]\M','world champion replica',
   'https://ducati.com/ww/en/news/two-limited-editions-of-ducati-panigale-v4-celebrate-the-world-titles-of-francesco-bagnaia-and-alvaro-bautista','Ducati: two limited editions of the Panigale V4'),
  ('Ducati','RACING_REPLICA','Racing Replica','panigale v4\M','racing replica',
   'https://ducati.com.sg/model/panigale-racing-replica-2023','Ducati: Panigale Racing Replica 2023'),
  ('BMW','BOXERCUP_REPLICA','BoxerCup Replika','r ?1100 ?s\M','boxer ?cup replica',
   'https://en.wikipedia.org/wiki/BMW_R1100S','Wikipedia: BMW R1100S'),
  ('Honda','SMOKIN_JOES_REPLICA','Smokin'' Joe''s Replica','cbr ?600','smokin.? joe.?s replica',
   'https://en.wikipedia.org/wiki/Honda_CBR600F','Wikipedia: Honda CBR600F'),
  ('Indian','FTR_RACE_REPLICA','Race Replica','ftr ?1200','race replica',
   'https://indianmotorcycle.com/en-us/news/press-releases/indian-motorcycle-debuts-highly-anticipated-ftr-1200-and-ftr-1200-s','Indian Motorcycle: FTR 1200 press release'),
  ('Indian','CHALLENGER_RR','Challenger RR','challenger rr\M','replica',
   'https://ir.polaris.com/news/news-details/2023/INDIAN-MOTORCYCLE-CELEBRATES-2022-KING-OF-THE-BAGGERS-CHAMPIONSHIP-WITH-ULTRA-LIMITED-INDIAN-CHALLENGER-RR','Polaris: Indian Challenger RR press release'),
  ('Porsche','STYLE_EDITION','Style Edition','(?:718|boxster|cayman)\M','style edition',
   'https://newsroom.porsche.com/en/2022/products/porsche-718-cayman-boxster-style-edition-30223.html','Porsche Newsroom: 718 Style Edition models')
) AS r(make, code, label, head, tail, citation_url, citation_title)
ON CONFLICT DO NOTHING;

DO $check$
BEGIN
  IF (SELECT count(*) FROM public.vehicle_decode_rules
       WHERE rule_key = 'model_text_token' AND cited_on = DATE '2026-12-30' AND superseded_at IS NULL) <> 12 THEN
    RAISE EXCEPTION 'model_text_not_a_tribute: expected 12 active rule rows';
  END IF;
END $check$;

COMMIT;
