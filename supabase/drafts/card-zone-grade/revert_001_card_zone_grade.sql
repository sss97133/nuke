-- Reverts 001_card_zone_grade.sql. Safe only while no frame places the grade zone (check card_frame_layers.zone_key = 'grade').
DELETE FROM public.card_zone_datums WHERE zone_key = 'grade' AND run_id = 'card-zone-grade-20261208';
DELETE FROM public.card_zone_doctrine WHERE zone_key = 'grade' AND run_id = 'card-zone-grade-20261208';
ALTER TABLE public.card_zone_doctrine DROP CONSTRAINT card_zone_doctrine_purpose_class_check;
ALTER TABLE public.card_zone_doctrine ADD CONSTRAINT card_zone_doctrine_purpose_class_check
  CHECK (purpose_class = ANY (ARRAY['identity','state','market','engagement','spec','provenance','set','art']));
