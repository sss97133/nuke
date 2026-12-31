-- Rule 3, batch 2: world-fact and partly-sourced reference tables.
-- Every table gets a nullable citation column. Only rows with a source that was read get a citation:
--   * Nuke's own vocabularies (angle, condition, question, assembly): path@commit of the file whose INSERT holds the row's key, plus the reason.
--   * World facts (vehicle make groups, brand aliases, model drivetrain and model year rules): a URL and a verbatim quote from a page
--     read on 2026-12-15 (Wikipedia, secondary). A repo seed is not a citation for a world fact, so those rows were not cited from the repo.
-- A row nobody could source stays NULL. vehicle_make_aliases is fully cited and moves to enforced (with cited_on and source_kind);
-- every other table here keeps its registry status and records its uncited row count in the registry reason.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

-- angle_aliases: 7 cited, rest uncited
ALTER TABLE public.angle_aliases ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.angle_aliases.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
UPDATE public.angle_aliases x SET citation = v.c || ': precise angle taxonomy populated from the documented system, with weak labels mapped onto it'
  FROM (VALUES
    ('front_3quarter', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('interior_front', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('engine_bay', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('engine', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('undercarriage', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('detail_shot', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('exterior_three_quarter', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d')
  ) AS v(k, c) WHERE x.alias_key::text = v.k AND x.citation IS NULL;

-- angle_taxonomy: 18 cited, rest uncited
ALTER TABLE public.angle_taxonomy ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.angle_taxonomy.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
UPDATE public.angle_taxonomy x SET citation = v.c || ': precise angle taxonomy populated from the documented system, with weak labels mapped onto it'
  FROM (VALUES
    ('exterior.side.driver', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('exterior.side.passenger', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('detail.general', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('work.progress', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('exterior.front.straight', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('exterior.front_three_quarter.driver', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('exterior.front_three_quarter.passenger', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('exterior.rear.straight', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('engine.bay.full', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('engine.bay.driver_side', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('engine.bay.passenger_side', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('interior.dash.full', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('interior.dash.driver', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('undercarriage.full.center', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d'),
    ('exterior.front_three_quarter.unknown', 'supabase/migrations/20250128000005_fix_angle_taxonomy_and_mapping.sql@cbd824d1d')
  ) AS v(k, c) WHERE x.canonical_key::text = v.k AND x.citation IS NULL;
UPDATE public.angle_taxonomy x SET citation = v.c || ': angle keys added so landed classifier readings resolve to a taxonomy row (side or end is not guessed)'
  FROM (VALUES
    ('exterior.side.unknown', 'supabase/migrations/20261122232000_land_child_vehicle_sync.sql@130f6ae1a'),
    ('exterior.three_quarter.unknown', 'supabase/migrations/20261122232000_land_child_vehicle_sync.sql@130f6ae1a'),
    ('exterior.general', 'supabase/migrations/20261122232000_land_child_vehicle_sync.sql@130f6ae1a')
  ) AS v(k, c) WHERE x.canonical_key::text = v.k AND x.citation IS NULL;

-- component_assembly_map: 3 cited, rest uncited
ALTER TABLE public.component_assembly_map ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.component_assembly_map.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
UPDATE public.component_assembly_map x SET citation = v.c || ': assembly definition: the parts that make up the assembly so the AI can recognise its states'
  FROM (VALUES
    ('door', 'supabase/migrations/20251206_component_assembly_map.sql@644cc6c1c'),
    ('front_clip', 'supabase/migrations/20251206_component_assembly_map.sql@644cc6c1c'),
    ('seat_assembly', 'supabase/migrations/20251206_component_assembly_map.sql@644cc6c1c')
  ) AS v(k, c) WHERE x.assembly_name::text = v.k AND x.citation IS NULL;

-- condition_aliases: 167 cited, rest uncited
ALTER TABLE public.condition_aliases ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.condition_aliases.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
UPDATE public.condition_aliases x SET citation = v.c || ': aliases generated from condition_knowledge for YONO flag matching'
  FROM (VALUES
    ('rust', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('dent', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('crack', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('paint_fade', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('missing_parts', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('lift_kit', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('lowered', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('aftermarket_wheels', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('roll_cage', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('hail_damage', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('seat_tear', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('surface_rust', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('light_bar', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('winch', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('noise', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('leak', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('loose', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('inoperative', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Leak', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('missing', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Rust', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('RUST', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Surface_rust', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('corrosion', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Corrosion', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('oxidation', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Oxidation', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('rust_spot', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('rust_spots', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('body_rust', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('frame_rust', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Paint_fade', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('uv_fade', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('UV_fade', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('paint_oxidation', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('faded_paint', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('paint_fading', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('clearcoat_failure', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('paint_peel', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('paint_peeling', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Dent', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('ding', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('crease', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('body_damage', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('impact_damage', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('door_ding', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('dented', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('scratch', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Scratch', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('scrape', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('scuff', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('paint_scratch', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('key_scratch', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('scratched', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('scratches', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Crack', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('cracked', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('hairline_crack', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('stress_crack', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('fatigue_crack', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('leaking', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('oil_leak', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('fluid_leak', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('coolant_leak', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('seal_leak', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('gasket_leak', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('drip', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('seepage', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Missing_parts', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('missing_part', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('absent', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('removed', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('not_present', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('aftermarket', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Aftermarket', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('non_original', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('non_oem', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('replacement', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('custom', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('modified_part', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('wear', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Wear', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('worn', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('worn_out', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('excessive_wear', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('wear_pattern', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('rot', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Rot', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('rotted', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('wood_rot', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('floor_rot', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('bed_rot', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('dry_rot', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('bent', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Bent', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('twisted', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('warped', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('deformed', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('bent_frame', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Torn', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('ripped', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('damaged_upholstery', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('top_tear', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('convertible_top_damage', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('stain', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('chrome_pitting', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Chrome_pitting', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('chrome_damage', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('pitted_chrome', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('bumper_pitting', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('glass_crack', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Glass_crack', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('windshield_crack', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('window_crack', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('chipped_glass', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('tire_wear', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Tire_wear', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('bald_tire', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('worn_tire', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('uneven_wear', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('tire_dry_rot', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('exhaust_smoke', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('oil_consumption', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('compression_loss', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('overheating', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('vibration', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('pull', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Pull', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('pulling', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('drift', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('wander', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('steering_pull', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('rough_idle', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('hard_start', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('brake_fade', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('clutch_slip', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('gear_grind', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Lift_kit', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('lifted', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('suspension_lift', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('body_lift', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Lowered', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('slammed', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('dropped', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('lowering_kit', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Custom_wheels', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('upgraded_wheels', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Roll_bar', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Winch', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('front_winch', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('bumper_winch', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('brush_guard', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Brush_guard', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('bull_bar', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('push_bar', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('grille_guard', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('tonneau_cover', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Tonneau_cover', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('bed_cover', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('truck_bed_cover', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('running_boards', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('Running_boards', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('side_steps', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('nerf_bars', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('original', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('restored', 'scripts/expand-condition-taxonomy.py@58bebe4fa'),
    ('patina', 'scripts/expand-condition-taxonomy.py@58bebe4fa')
  ) AS v(k, c) WHERE x.alias_key::text = v.k AND x.citation IS NULL;

-- condition_taxonomy: 16 cited, rest uncited
ALTER TABLE public.condition_taxonomy ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.condition_taxonomy.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
UPDATE public.condition_taxonomy x SET citation = v.c || ': condition descriptors for text-claim notation, added for the LX450 condition question (C26)'
  FROM (VALUES
    ('mechanical.engine.oil_seepage', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('provenance.usage.dormant', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('mechanical.intake.snorkel', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('mechanical.drivetrain.axle_seal_leak', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('exterior.accessories.rock_sliders', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('mechanical.emissions.catalytic_converter_absent', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('provenance.title.salvage_rebuilt', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('provenance.title.not_actual_mileage', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('provenance.documentation.inspection_report', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('mechanical.drivetrain.lockers_front_rear', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('exterior.tires.aged', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('exterior.accessories.aftermarket_bumper', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('interior.function.inoperative', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('provenance.odometer.discrepancy', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('mechanical.emissions.egr_bypassed', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be'),
    ('provenance.history.theft_recovered', 'supabase/migrations/20261001140000_c26_condition_claims_notation.sql@c306066be')
  ) AS v(k, c) WHERE x.canonical_key::text = v.k AND x.citation IS NULL;

-- question_taxonomy: 2 cited, rest uncited
ALTER TABLE public.question_taxonomy ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.question_taxonomy.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
UPDATE public.question_taxonomy x SET citation = v.c || ': buyer-question categories discovered from auction comment questions'
  FROM (VALUES
    ('mechanical.engine_originality', 'scripts/question-taxonomy-discovery.mjs@5b0c340e1'),
    ('mechanical.transmission_type', 'scripts/question-taxonomy-discovery.mjs@5b0c340e1')
  ) AS v(k, c) WHERE x.id::text = v.k AND x.citation IS NULL;

-- model_year_rules: 2 rows cited from a page, 14 not (see PR)
ALTER TABLE public.model_year_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.model_year_rules.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
UPDATE public.model_year_rules x SET citation = v.c
  FROM (VALUES
    ('CHEVROLET|K5 Blazer', 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer (read 2026-12-15, secondary): "The Chevrolet K5 Blazer is a full-size sport-utility vehicle (SUV) that was marketed by Chevrolet from the 1969 to 1994 model years" and "The full-size Blazer was replaced for 1995, as the Chevrolet Tahoe"'),
    ('GMC|Jimmy', 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer (read 2026-12-15, secondary): "the K5 Blazer was marketed by GMC from 1970 to 1991 as the GMC Jimmy"')
  ) AS v(k, c) WHERE x.make || '|' || x.model = v.k AND x.citation IS NULL;

-- model_drivetrain_rules: 6 of 7 cited
ALTER TABLE public.model_drivetrain_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.model_drivetrain_rules.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
UPDATE public.model_drivetrain_rules x SET citation = v.c
  FROM (VALUES
    ('CHEVROLET|^C[0-9]', 'https://en.wikipedia.org/wiki/Chevrolet_C/K (read 2026-12-15, secondary): ""C" denoted two-wheel drive, while "K" denoted four-wheel drive"'),
    ('GMC|^C[0-9]', 'https://en.wikipedia.org/wiki/Chevrolet_C/K (read 2026-12-15, secondary): ""C" denoted two-wheel drive, while "K" denoted four-wheel drive"'),
    ('CHEVROLET|^K[0-9]', 'https://en.wikipedia.org/wiki/Chevrolet_C/K (read 2026-12-15, secondary): ""C" denoted two-wheel drive, while "K" denoted four-wheel drive"'),
    ('GMC|^K[0-9]', 'https://en.wikipedia.org/wiki/Chevrolet_C/K (read 2026-12-15, secondary): ""C" denoted two-wheel drive, while "K" denoted four-wheel drive"'),
    ('CHEVROLET|^Blazer$', 'https://en.wikipedia.org/wiki/Chevrolet_S-10_Blazer (read 2026-12-15, secondary): "Early production models between March and August 1990 were initially available as 4WD models only; 2WD versions commenced production thereafter"'),
    ('CHEVROLET|^Suburban', 'https://en.wikipedia.org/wiki/Chevrolet_Suburban (read 2026-12-15, secondary): "Layout | Front engine, rear-wheel drive / four-wheel drive"')
  ) AS v(k, c) WHERE x.make || '|' || x.model_pattern = v.k AND x.citation IS NULL;

-- brand_aliases: 4 of 80 cited
ALTER TABLE public.brand_aliases ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.brand_aliases.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
UPDATE public.brand_aliases x SET citation = v.c
  FROM (VALUES
    ('Chevy', 'https://en.wikipedia.org/wiki/Chevrolet (read 2026-12-15, secondary): ""Chevrolet" or its affectionate nickname Chevy"'),
    ('Mercedes', 'https://en.wikipedia.org/wiki/Mercedes-Benz (read 2026-12-15, secondary): "commonly referred to simply as Mercedes and occasionally as Benz"'),
    ('Benz', 'https://en.wikipedia.org/wiki/Mercedes-Benz (read 2026-12-15, secondary): "commonly referred to simply as Mercedes and occasionally as Benz"'),
    ('VW', 'https://en.wikipedia.org/wiki/Volkswagen (read 2026-12-15, secondary): "commonly abbreviated to VW"')
  ) AS v(k, c) WHERE x.alias_name = v.k AND x.citation IS NULL;

-- vehicle_make_aliases: 11 of 11 cited, so enforced
ALTER TABLE public.vehicle_make_aliases ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.vehicle_make_aliases.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
UPDATE public.vehicle_make_aliases x SET citation = v.c
  FROM (VALUES
    ('chevrolet', 'https://en.wikipedia.org/wiki/General_Motors (read 2026-12-15, secondary): "The company is most known for owning and manufacturing four automobile brands: Chevrolet, Buick, GMC, and Cadillac, each a separate division of GM"'),
    ('gmc', 'https://en.wikipedia.org/wiki/General_Motors (read 2026-12-15, secondary): "The company is most known for owning and manufacturing four automobile brands: Chevrolet, Buick, GMC, and Cadillac, each a separate division of GM"'),
    ('chevy', 'https://en.wikipedia.org/wiki/Chevrolet (read 2026-12-15, secondary): ""Chevrolet" or its affectionate nickname Chevy"'),
    ('dodge', 'https://en.wikipedia.org/wiki/Ram_Trucks (read 2026-12-15, secondary): "It was established in a spin-off of Dodge in 2009 using the name of the Ram pickup line of trucks"'),
    ('ram', 'https://en.wikipedia.org/wiki/Ram_Trucks (read 2026-12-15, secondary): "It was established in a spin-off of Dodge in 2009 using the name of the Ram pickup line of trucks"'),
    ('landrover', 'https://en.wikipedia.org/wiki/Land_Rover (read 2026-12-15, secondary): "the marque today includes two models of Discovery, four distinct models of Range Rover"'),
    ('rangerover', 'https://en.wikipedia.org/wiki/Land_Rover (read 2026-12-15, secondary): "the marque today includes two models of Discovery, four distinct models of Range Rover"'),
    ('mercedes', 'https://en.wikipedia.org/wiki/Mercedes-Benz (read 2026-12-15, secondary): "commonly referred to simply as Mercedes and occasionally as Benz"'),
    ('mercedesbenz', 'https://en.wikipedia.org/wiki/Mercedes-Benz (read 2026-12-15, secondary): "commonly referred to simply as Mercedes and occasionally as Benz"'),
    ('volkswagen', 'https://en.wikipedia.org/wiki/Volkswagen (read 2026-12-15, secondary): "commonly abbreviated to VW"'),
    ('vw', 'https://en.wikipedia.org/wiki/Volkswagen (read 2026-12-15, secondary): "commonly abbreviated to VW"')
  ) AS v(k, c) WHERE x.make_norm = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('vehicle_make_aliases', 'enforced', 'world_fact', 'citation');
UPDATE public.vehicle_make_aliases SET cited_on = DATE '2026-12-15', source_kind = 'secondary' WHERE cited_on IS NULL;

-- tables with no sourced row yet: the column only
ALTER TABLE public.code_validation_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.code_validation_rules.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
ALTER TABLE public.field_decay_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.field_decay_rules.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
ALTER TABLE public.session_type_taxonomy ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.session_type_taxonomy.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
ALTER TABLE public.subject_taxonomy ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.subject_taxonomy.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
ALTER TABLE public.vehicle_model_aliases ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.vehicle_model_aliases.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';
ALTER TABLE public.vehicle_resolver_aliases ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.vehicle_resolver_aliases.citation IS 'Rule 3. Where this row came from: path@commit and reason for Nuke-defined rows, or URL and a verbatim quote for world facts. NULL = not sourced.';

-- record the column and the uncited count in the registry (rows are counted now, not hard-coded)
DO $reg$
DECLARE t text; n_null bigint; n_all bigint;
BEGIN
  FOREACH t IN ARRAY ARRAY['angle_aliases', 'angle_taxonomy', 'component_assembly_map', 'condition_aliases', 'condition_taxonomy', 'question_taxonomy', 'model_year_rules', 'model_drivetrain_rules', 'brand_aliases', 'code_validation_rules', 'field_decay_rules', 'session_type_taxonomy', 'subject_taxonomy', 'vehicle_model_aliases', 'vehicle_resolver_aliases'] LOOP
    EXECUTE format('SELECT count(*) FILTER (WHERE citation IS NULL), count(*) FROM public.%I', t) INTO n_null, n_all;
    UPDATE public.reference_table_registry
       SET citation_column = 'citation',
           reason = format('citation column added 2026-12-16: %s of %s rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.', n_null, n_all)
     WHERE table_name = t AND status <> 'enforced';
  END LOOP;
END
$reg$;
COMMIT;
