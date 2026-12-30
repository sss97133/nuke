-- Parts wording is not a tribute: one rule row for model_text_decode_v1 (20261231005100).
-- The TRIBUTE row (20261210093100) reads "replica" and "style" as the word for a copied car, so "with replica wheels" and
-- "rally-style wheels" mark a genuine car as a tribute and hold its badge back. This row reads the whole parts phrase; the
-- decoder keeps the longer of two overlapping matches, so TRIBUTE no longer stands on the word inside it.
-- - slot lot_text, as "with trailer": the phrase is removed from the name and says nothing about the car. In slot
--   presentation it would compete with TRIBUTE, CUSTOM and RACE_CAR for the one place that slot has.
-- - the word before "-style" or a bare "replica" is part of the phrase: once TRIBUTE no longer holds the badge back,
--   "Yenko-style wheels" must not claim a Yenko. A body or gearbox word standing there is removed with it.
-- - the lookahead: the decoder reads one match per row, the first. In "replica wheels, L88 tribute" that is the parts word, so
--   the phrase is left alone when a tribute word follows, and the car stays a tribute.
-- - body, bodywork, coachwork, chassis, kit, engine, conversion and livery are left out: "427 Cobra replica body" is a copy.
--   After a bare "replica" only nouns that do not follow a car's name are read ("Cobra replica side exhaust" is a copy).
-- The rules version changes, so model_name_decode_tick_v1 and the vehicle text ticks decode every name and vehicle again.
-- Revert: supabase/sql/revert_20261231005100_model_text_parts_wording.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

INSERT INTO public.vehicle_decode_rules (rule_key, make, model, code, qualifiers, value, citation_class, citation_url,
                                         citation_title, citation_locator, cited_on)
SELECT 'model_text_token', NULL, NULL, 'PARTS_WORDING',
       jsonb_build_object('slot', 'lot_text', 'priority', 5, 'pattern',
         '\m(?:(?:(?:with|w/|on|and) replica|(?:[^ ]+[-– ])?style) (?:' || w.between || ' ){0,4}(?:' || w.noun || ')'
         || '|(?:[^ ]+ )?replica (?:steering |window |license )?(?:' || w.bare || '))\M'
         || '(?!.*\m(?:tribute|clone|replica|re-?creation|style|look[- ]?alike)\M)'),
       jsonb_build_object('label', 'Parts wording'),
       'web_reference', 'https://en.wikipedia.org/wiki/Automotive_aftermarket', 'Wikipedia: Automotive aftermarket',
       'model-text token vocabulary (lot_text)', DATE '2026-12-30'
FROM (VALUES (
  '(?:[0-9][^ ]*|and|front|rear|side|bucket|sport|alloy|steel|wire|mesh|forged|aluminum|magnesium|steering|window|license|fender|fuchs|minilite|halibrand|bbs)',
  'wheels?|rims?|alloys|hub ?caps?|wheel covers?|tires?|seats?|seating|upholstery|interior|shifter|shift knob|exhausts?|bumpers?|grilles?|hood|bonnet|spoiler|ducktail|wing|flares?|mirrors?|head ?lights?|headlamps?|tail ?lights?|gauges|dash(?:board)?|radio|stereo|badges?|badging|emblems?|decals?|stickers?|plates?',
  'wheels?|rims?|alloys|hub ?caps?|wheel covers?|seats?|bumpers?|badges?|badging|emblems?|decals?|stickers?|plates?'
)) AS w(between, noun, bare)
ON CONFLICT DO NOTHING;

DO $check$
BEGIN
  IF (SELECT count(*) FROM public.vehicle_decode_rules
       WHERE rule_key = 'model_text_token' AND code = 'PARTS_WORDING' AND superseded_at IS NULL) <> 1 THEN
    RAISE EXCEPTION 'PARTS_WORDING: expected one active rule row';
  END IF;
END $check$;

COMMIT;
