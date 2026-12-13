-- vehicle_parse_defect_daily: what the gauge does not cover, written on the table so it is read with the numbers.
-- Comment only. Reversal: restore the previous comment.
SET lock_timeout = '5s';
SET statement_timeout = '15s';

COMMENT ON TABLE public.vehicle_parse_defect_daily IS
  'Daily count of public vehicles in each parse defect class (vehicle_parse_defect_classes, plus rare_make_no_canonical), one row per day x class x listing_kind. first_rows is the day''s first reading, rows the latest. Written by record_vehicle_parse_defects (cron vehicle-parse-defects). '
  'Known and not repaired as of 2026-12-13: (1) three rows the model_listing_noise repair left wrong, findable in vehicle_parse_repair_queue where repair = ''model_listing_noise'': two models that still hold a 17-character VIN ("Sonic LTZ 1G1JE6SB4E4226302 Patterson Kilgore", "911 (type 993) supercup vin. wp0zzz99zss398082") and one glued page scrape ("Mustang V6 Deluxe VALUE BUY4.0L V65 SPEED MANUAL..."); '
  '(2) readers that still group on raw vehicles.make and are not counted here: views mv_question_by_make and marketplace_velocity, and function market_pulse_filtered; '
  '(3) rare_make_no_canonical is mostly real small makes; only the Mecum lot-name and Bonhams make-word rules repair it.';
