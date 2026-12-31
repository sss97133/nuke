-- Rule 3, batch 1: 27 internal-policy reference tables move to enforced.
-- Each gets a nullable citation column, backfilled per row with path@commit of the migration or script whose INSERT
-- contains that row's key, then the table's reason (from its table comment or the defining migration's header).
-- A row whose key is in no INSERT in the repo is not cited; every table below had none, so each is fully cited and
-- register_reference_table(..., 'enforced') makes the column NOT NULL and adds CHECK (length(btrim(citation)) > 0)
-- (NOT VALID, then VALIDATE). Left out on purpose: harness_model_rules (immutable by trigger), ops_session_guard_rule (the guard another agent is stabilizing),
-- supply_vendor_aliases (written at run time by vendor_organization_proposals_fold) and the tables that still have uncited rows.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

-- ai_part_recognition_rules: 3 rows, key part_category
ALTER TABLE public.ai_part_recognition_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.ai_part_recognition_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.ai_part_recognition_rules x SET citation = v.c || ': instructions for AI to identify parts and assess condition from photos'
  FROM (VALUES
    ('headlight', 'supabase/migrations/20251025_intelligent_parts_knowledge.sql@bf6f4aaa7'),
    ('grille', 'supabase/migrations/20251025_intelligent_parts_knowledge.sql@bf6f4aaa7'),
    ('front_bumper', 'supabase/migrations/20251025_intelligent_parts_knowledge.sql@bf6f4aaa7')
  ) AS v(k, c) WHERE x.part_category::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('ai_part_recognition_rules', 'enforced', 'policy', 'citation');

-- aml_rules: 6 rows, key rule_code
ALTER TABLE public.aml_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.aml_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.aml_rules x SET citation = v.c || ': configurable AML detection rules'
  FROM (VALUES
    ('CTR-10K', 'supabase/migrations/20260125000050_kyc_aml_integration.sql@1d5e56cd9'),
    ('SAR-5K', 'supabase/migrations/20260125000050_kyc_aml_integration.sql@1d5e56cd9'),
    ('STRUCT-24H', 'supabase/migrations/20260125000050_kyc_aml_integration.sql@1d5e56cd9'),
    ('HIGH-RISK-JUR', 'supabase/migrations/20260125000050_kyc_aml_integration.sql@1d5e56cd9'),
    ('PEP-MATCH', 'supabase/migrations/20260125000050_kyc_aml_integration.sql@1d5e56cd9'),
    ('SANCTION-MATCH', 'supabase/migrations/20260125000050_kyc_aml_integration.sql@1d5e56cd9')
  ) AS v(k, c) WHERE x.rule_code::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('aml_rules', 'enforced', 'policy', 'citation');

-- auction_source_outcome_map: 90 rows, key raw_outcome
ALTER TABLE public.auction_source_outcome_map ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.auction_source_outcome_map.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.auction_source_outcome_map x SET citation = v.c || ': per-source mapping of each auction house''s raw outcome to the normalized outcome vocabulary, as rule rows not code (FIR-15)'
  FROM (VALUES
    ('sold', 'supabase/migrations/20261209286000_auction_platform_state_model.sql@0083b532d'),
    ('reserve_not_met', 'supabase/migrations/20261209286000_auction_platform_state_model.sql@0083b532d'),
    ('bid_to', 'supabase/migrations/20261209286000_auction_platform_state_model.sql@0083b532d'),
    ('no_sale', 'supabase/migrations/20261209286000_auction_platform_state_model.sql@0083b532d'),
    ('cancelled', 'supabase/migrations/20261209286000_auction_platform_state_model.sql@0083b532d'),
    ('live', 'supabase/migrations/20261209286000_auction_platform_state_model.sql@0083b532d'),
    ('upcoming', 'supabase/migrations/20261209286000_auction_platform_state_model.sql@0083b532d'),
    ('pending', 'supabase/migrations/20261209286000_auction_platform_state_model.sql@0083b532d'),
    ('relisted', 'supabase/migrations/20261209286000_auction_platform_state_model.sql@0083b532d')
  ) AS v(k, c) WHERE x.raw_outcome::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('auction_source_outcome_map', 'enforced', 'mapping', 'citation');

-- business_type_taxonomy: 23 rows, key type_name
ALTER TABLE public.business_type_taxonomy ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.business_type_taxonomy.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.business_type_taxonomy x SET citation = v.c || ': taxonomy of business types tracked by the discovery snowball system'
  FROM (VALUES
    ('dealership', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('auction_house', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('marketplace', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('restoration_shop', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('performance_shop', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('body_shop', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('garage', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('builder', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('fabrication', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('detailing', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('parts_supplier', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('transport', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('storage', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('insurance', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('finance', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('collection', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('club', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('registry', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('event', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('media', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('influencer', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('youtube_channel', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b'),
    ('web_developer', 'supabase/migrations/20260119_discovery_snowball_system.sql@3f045670b')
  ) AS v(k, c) WHERE x.type_name::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('business_type_taxonomy', 'enforced', 'mapping', 'citation');

-- capability_evidence_map: 101 rows, key source_key
ALTER TABLE public.capability_evidence_map ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.capability_evidence_map.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.capability_evidence_map x SET citation = v.c || ': reviewed mapping from evidence keys onto actor_capabilities.capability_type'
  FROM (VALUES
    ('welding.tig', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('welding.mig', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('welding.stick', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('welding.gas', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('welding.oxyacetylene', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('welding.brazing', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('brazing', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('machining.lathe', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('machining.mill', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('machining.cnc', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('machining.hone', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('machining.grind', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('paint.refinish', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('coating.powder', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('plating.chrome', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('anodizing', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('engine_exhaust', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('exhaust', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('engine_intake', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('intake', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('engine_fuel', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('fuel', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('engine_cooling', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('cooling', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('radiator', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('electrical', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('wiring', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('ac', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('hvac', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('audio', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('hydraulic', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('brake', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('suspension', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('steering', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('frame', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('body', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('transmission', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('differential', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('transfer_case', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('fabricate:exhaust', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('fabricate:brake', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('fabricate:suspension', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('fabricate:steering', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('fabricate:frame', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('fabricate:body', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('rebuild:brake', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('rebuild:suspension', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('rebuild:steering', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('rebuild:transmission', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('rebuild:differential', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('rebuild:transfer_case', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('repair:frame', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('repair:body', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('repair:electrical', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('inspect', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('paint', 'supabase/migrations/20261019235000_capability_fold.sql@bd1d4b470'),
    ('dent_repair_paintless_or_conventional:body_repair', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('rust_repair_and_panel_welding:rust_repair', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('rust_repair_and_panel_welding:welding_mig', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('automotive_paint_refinishing:paint_refinish', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('exhaust_repair_and_fabrication:fabrication_exhaust', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('exhaust_repair_and_fabrication:exhaust_system', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('automotive_upholstery:upholstery_repair', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('automotive_interior_trim:upholstery_repair', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('auto_glass_installation:glass_installation', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('cooling_system_service:cooling_system', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('automotive_electrical_diagnosis_and_repair:electrical_repair', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('diagnose_the_engine_condition_before_repair:engine_diagnostics', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('diagnose_the_engine_condition_before_repair:inspection', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('engine_diagnosis_and_repair:engine_diagnostics', 'supabase/migrations/20261020060000_requirement_capability_keys.sql@8a62e8462'),
    ('oil_change:general_maintenance', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('oil_filter:general_maintenance', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('spark_plug:general_maintenance', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('v_belt:general_maintenance', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('battery:general_maintenance', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('light_bulb:general_maintenance', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('oil_pan_gasket:general_maintenance', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('transmission_pan_gasket:general_maintenance', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('motor_mount:general_maintenance', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('radiator:cooling_system', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('thermostat_housing:cooling_system', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('header_collector:exhaust_system', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('collector_flange:exhaust_system', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('header_bolt:exhaust_system', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('header_polish:exhaust_system', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('intake_manifold:intake_system', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('fuel_pump:fuel_system', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('fuel_line:fuel_system', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('recover_seat:upholstery_full', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('seat_finished:upholstery_repair', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('window_locking_strip:glass_installation', 'supabase/migrations/20261020120000_requirement_keyword_capabilities.sql@b41fd4cf3'),
    ('steering_box:steering_suspension_alignment', 'supabase/migrations/20261020130000_requirement_key_exclusions_trim_steering.sql@eac8fd645'),
    ('idler_arm:steering_suspension_alignment', 'supabase/migrations/20261020130000_requirement_key_exclusions_trim_steering.sql@eac8fd645'),
    ('crossover_steering:steering_suspension_alignment', 'supabase/migrations/20261020130000_requirement_key_exclusions_trim_steering.sql@eac8fd645'),
    ('steering_column:steering_suspension_alignment', 'supabase/migrations/20261020130000_requirement_key_exclusions_trim_steering.sql@eac8fd645'),
    ('tie_rod_end:steering_suspension_alignment', 'supabase/migrations/20261020130000_requirement_key_exclusions_trim_steering.sql@eac8fd645'),
    ('front_end_alignment:steering_suspension_alignment', 'supabase/migrations/20261020130000_requirement_key_exclusions_trim_steering.sql@eac8fd645'),
    ('window_molding:trim_installation', 'supabase/migrations/20261020130000_requirement_key_exclusions_trim_steering.sql@eac8fd645'),
    ('trim_piece:trim_installation', 'supabase/migrations/20261020130000_requirement_key_exclusions_trim_steering.sql@eac8fd645'),
    ('shift_indicator:trim_installation', 'supabase/migrations/20261020130000_requirement_key_exclusions_trim_steering.sql@eac8fd645'),
    ('vent_seal:trim_installation', 'supabase/migrations/20261020130000_requirement_key_exclusions_trim_steering.sql@eac8fd645')
  ) AS v(k, c) WHERE x.source_key::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('capability_evidence_map', 'enforced', 'mapping', 'citation');

-- comment_question_rules: 28 rows, key rule_key
ALTER TABLE public.comment_question_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.comment_question_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.comment_question_rules x SET citation = v.c || ': versioned deterministic rule rows read by classify_comment_question_v1 (FIR-14 commenter-response pipeline)'
  FROM (VALUES
    ('q_mark', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('q_please_advise', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('q_can_you', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('q_any_x', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('q_were_was', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('q_how_about', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('q_wondering', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('q_concerned', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('nq_jk', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('t_body', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('t_drive', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('t_docs', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('t_int', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('t_prov', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('t_video', 'supabase/migrations/20261202050000_lot_comment_answers.sql@c04c5915e'),
    ('o_concern', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('o_poor_work', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('o_not_original', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('o_would_change', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('o_shakedown', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('o_many_issues', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('r_media', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('r_some_media', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('r_answer', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('c_other_lot', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('c_other_link', 'supabase/migrations/20261202201500_lot_inbox.sql@44cbdde3d'),
    ('o_identity_altered', 'supabase/migrations/20261203042700_lot_inbox_identity_rule_and_notifications.sql@944b4b1c5'),
    ('t_identity', 'supabase/migrations/20261203042700_lot_inbox_identity_rule_and_notifications.sql@944b4b1c5')
  ) AS v(k, c) WHERE x.rule_key::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('comment_question_rules', 'enforced', 'policy', 'citation');

-- data_parsing_rules: 26 rows, key pattern
ALTER TABLE public.data_parsing_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.data_parsing_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.data_parsing_rules x SET citation = v.c || ': rules for parsing unstructured model strings into structured components'
  FROM (VALUES
    ('\s+(Silverado|Scottsdale|Cheyenne|Custom Deluxe|Big 10|CST)\b', 'supabase/migrations/20251203_intelligent_data_parser.sql@544979418'),
    ('\s+(Sierra Classic|Sierra|SLE|SLS|SLT|Denali)\b', 'supabase/migrations/20251203_intelligent_data_parser.sql@544979418'),
    ('\s+(V1500|V2500|C1500|K1500|C2500|K2500)\b', 'supabase/migrations/20251203_intelligent_data_parser.sql@544979418'),
    ('\s+([24]×[24]|[24]x[24]|4WD|2WD|AWD|RWD|FWD)\b', 'supabase/migrations/20251203_intelligent_data_parser.sql@544979418'),
    ('\s+(\d+)-Speed\b', 'supabase/migrations/20251203_intelligent_data_parser.sql@544979418'),
    ('\s+(L\d{2}|LS\d|LT\d)\b', 'supabase/migrations/20251203_intelligent_data_parser.sql@544979418'),
    ('\s+(\d{3})/(\d{3})\b', 'supabase/migrations/20251203_intelligent_data_parser.sql@544979418'),
    ('\s+(Coupe|Convertible|Sedan|Wagon|Hatchback|Roadster)\b', 'supabase/migrations/20251203_intelligent_data_parser.sql@544979418'),
    ('\s+(Crew Cab|Extended Cab|Regular Cab|Woody)\b', 'supabase/migrations/20251203_intelligent_data_parser.sql@544979418')
  ) AS v(k, c) WHERE x.pattern::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('data_parsing_rules', 'enforced', 'policy', 'citation');

-- data_validation_rules: 13 rows, key rule_name
ALTER TABLE public.data_validation_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.data_validation_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.data_validation_rules x SET citation = v.c || ': rules for validating vehicle data quality'
  FROM (VALUES
    ('price_too_low', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('price_too_high', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('price_is_view_count', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('mileage_too_high', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('mileage_is_auction_stat', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('mileage_negative', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('year_future', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('year_too_old', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('make_is_descriptor', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('model_contains_location', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('model_is_generic', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('vin_invalid_length', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b'),
    ('vin_invalid_chars', 'supabase/migrations/20251202_vehicle_nomenclature_standardization.sql@26085817b')
  ) AS v(k, c) WHERE x.rule_name::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('data_validation_rules', 'enforced', 'policy', 'citation');

-- establishment_rules: 1 rows, key rule_key
ALTER TABLE public.establishment_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.establishment_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.establishment_rules x SET citation = v.c || ': when a value is established: alone classes, counted classes, minimum photos and reader families; read by establishment_basis and vehicle_vin_established'
  FROM (VALUES
    ('default', 'supabase/migrations/20261124195700_establishment_basis.sql@07756ebf6')
  ) AS v(k, c) WHERE x.rule_key::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('establishment_rules', 'enforced', 'policy', 'citation');

-- image_near_duplicate_rules: 1 rows, key rule_id
ALTER TABLE public.image_near_duplicate_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.image_near_duplicate_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.image_near_duplicate_rules x SET citation = v.c || ': thresholds for cross-source near-duplicate photos, set by a labelled agent sample check (link_near_duplicate_vehicle_images)'
  FROM (VALUES
    ('phash2_dhash4_v1', 'supabase/migrations/20261203004700_vehicle_image_near_duplicate_links.sql@aa9482580')
  ) AS v(k, c) WHERE x.rule_id::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('image_near_duplicate_rules', 'enforced', 'policy', 'citation');

-- listing_observation_rules: 49 rows, key value_text
ALTER TABLE public.listing_observation_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.listing_observation_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.listing_observation_rules x SET citation = v.c || ': rule rows that land each reading of a listing as a typed, normalized observation (whole-listing observation layer, owner direction 2026-12-09)'
  FROM (VALUES
    ('present', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('claimed_free', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('original', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('resprayed', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('worn_patina', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('runs_drives', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('non_running', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('project', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('parts_car', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('redone', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('needs_work', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('rot', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('true', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('unrestored', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('one_owner', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('two_owner', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('original_claimed', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('tmu', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('lifted', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('lowered', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('frame_off', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('restored', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('concours', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('rebuilt', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('recent', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('clean', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('branded', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('no_title', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('4wd', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('manual', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('automatic', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('big_block', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('diesel', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('factory_ac', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('dealer', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('motivated', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('firm', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('obo', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('trades', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840'),
    ('no_lowballers', 'supabase/migrations/20261209280000_listing_observation_layer.sql@d4d452840')
  ) AS v(k, c) WHERE x.value_text::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('listing_observation_rules', 'enforced', 'policy', 'citation');

-- listing_service_capability_map: 53 rows, key service_term
ALTER TABLE public.listing_service_capability_map ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.listing_service_capability_map.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.listing_service_capability_map x SET citation = v.c || ': reviewed map from a business listing''s service term to a requirement capability key; feeds the stated_by_listing Plan-B tier only, never evidence'
  FROM (VALUES
    ('oil_changes', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('oil_change', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('oil', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('maintenance', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('maintenance_packages', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('light_diesel_maintenance', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('tune_ups', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('tune_up', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('batteries', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('general_repair', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('general_auto_repair', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('complete_auto_repair', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('full_repair', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('repair_services', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('alignment', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('alignments', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('wheel_alignment', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('suspension', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('undercar', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('steering', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('radiator', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('cooling', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('ac', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('air_conditioning', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('exhaust', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('muffler', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('mufflers', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('inspections', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('inspection', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('pre_purchase_inspection', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('diagnostics', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('engine_diag', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('engine_repair', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('engine', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('electrical', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('transmission', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('transmissions', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('paint', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('body_paint', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('auto_paint', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('auto_body', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('body_repair', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('body_work', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('collision_repair', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('auto_glass', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('windshield', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('custom_upholstery', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('upholstery', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('powder_coating', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1'),
    ('chrome_plating', 'supabase/migrations/20261020173000_requirement_plan_b_listing_tier.sql@60294dca1')
  ) AS v(k, c) WHERE x.service_term::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('listing_service_capability_map', 'enforced', 'mapping', 'citation');

-- normalization_rules: 36 rows, key canonical_value
ALTER TABLE public.normalization_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.normalization_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.normalization_rules x SET citation = v.c || ': rules for normalizing variant spellings to canonical values (seeded by migration, extended by scripts/expand-normalization-rules.mjs against NHTSA/EPA canonical names)'
  FROM (VALUES
    ('2WD', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('4-Speed Manual', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('4-Speed Automatic', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('C10', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('K10', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('C20', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('K20', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('C1500', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('K1500', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('Silverado', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('Cheyenne', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('Scottsdale', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('Custom Deluxe', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('3-Speed Automatic', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('3-Speed Manual', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('4WD', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('AWD', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('RWD', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('FWD', 'supabase/migrations/20251203_forensic_data_assignment_system.sql@544979418'),
    ('Gasoline', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Diesel', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Coupe', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Pickup', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Convertible', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Wagon', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Fastback', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Van', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Sedan', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Hatchback', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Mercedes-Benz', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Chevrolet', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Land Rover', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Rolls-Royce', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Alfa Romeo', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Aston Martin', 'scripts/expand-normalization-rules.mjs@c2a928659'),
    ('Volkswagen', 'scripts/expand-normalization-rules.mjs@c2a928659')
  ) AS v(k, c) WHERE x.canonical_value::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('normalization_rules', 'enforced', 'policy', 'citation');

-- pricing_channel_map: 26 rows, key source
ALTER TABLE public.pricing_channel_map ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.pricing_channel_map.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.pricing_channel_map x SET citation = v.c || ': which channel a listing source sells through, a classification rule row (pricing v2 foundation, owner direction 2026-12-01)'
  FROM (VALUES
    ('facebook_marketplace', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('facebook', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('craigslist', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('ksl', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('offerup', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('classiccars', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('jamesedition', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('hemmings', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('autotrader', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('ebay-motors', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('Beverly Hills Car Club', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('bringatrailer', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('bat', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('cars-and-bids', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('cars_and_bids', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('pcarmarket', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('PCARMARKET', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('collecting-cars', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('collecting_cars', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('mecum', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('barrett-jackson', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('bonhams', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('gooding', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('broad-arrow', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('rmsothebys', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446'),
    ('rm-sothebys', 'supabase/migrations/20261201233000_pricing_v2_foundation.sql@813af2446')
  ) AS v(k, c) WHERE x.source::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('pricing_channel_map', 'enforced', 'mapping', 'citation');

-- profile_quality_rules: 7 rows, key rule_key
ALTER TABLE public.profile_quality_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.profile_quality_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.profile_quality_rules x SET citation = v.c || ': rule rows of the profile data-quality scorecard v1'
  FROM (VALUES
    ('cond_min_photos', 'supabase/migrations/20261103210000_profile_quality_scorecard_v1.sql@acbfb854a'),
    ('cond_min_zones', 'supabase/migrations/20261103210000_profile_quality_scorecard_v1.sql@acbfb854a'),
    ('flaw_min_photos', 'supabase/migrations/20261103210000_profile_quality_scorecard_v1.sql@acbfb854a'),
    ('gallery_ok_photos', 'supabase/migrations/20261103210000_profile_quality_scorecard_v1.sql@acbfb854a'),
    ('timeline_ok_events', 'supabase/migrations/20261103210000_profile_quality_scorecard_v1.sql@acbfb854a'),
    ('review_cluster_min', 'supabase/migrations/20261103210000_profile_quality_scorecard_v1.sql@acbfb854a'),
    ('review_cluster_share', 'supabase/migrations/20261103210000_profile_quality_scorecard_v1.sql@acbfb854a')
  ) AS v(k, c) WHERE x.rule_key::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('profile_quality_rules', 'enforced', 'policy', 'citation');

-- reaction_state_rule: 4 rows, key state
ALTER TABLE public.reaction_state_rule ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.reaction_state_rule.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.reaction_state_rule x SET citation = v.c || ': thresholds for the iOS reactor icon read by get_my_reaction_state()'
  FROM (VALUES
    ('goated', 'supabase/migrations/20261203190500_reaction_state_rule.sql@238c78b08'),
    ('active', 'supabase/migrations/20261203190500_reaction_state_rule.sql@238c78b08'),
    ('dormant', 'supabase/migrations/20261203190500_reaction_state_rule.sql@238c78b08'),
    ('chopped', 'supabase/migrations/20261203190500_reaction_state_rule.sql@238c78b08')
  ) AS v(k, c) WHERE x.state::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('reaction_state_rule', 'enforced', 'policy', 'citation');

-- receipt_document_kind_rules: 36 rows, key rule_id
ALTER TABLE public.receipt_document_kind_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.receipt_document_kind_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.receipt_document_kind_rules x SET citation = v.c || ': ordered regex rules mapping a receipt''s vendor, document type and OCR text to a document kind; first match by priority wins'
  FROM (VALUES
    ('parts_service_vendor', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('tax_form_1099', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('tax_form_doctype', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('bank_statement', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('bank_statement_vendor', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('bank_doctype', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('insurance_notice', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('insurance_vendor', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('letter', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('letter_doctype', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('personal_vet', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('personal_vet_text', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('personal_grocery', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('personal_food', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('personal_utility', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('vehicle_txn', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('gov_fee', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('fuel', 'supabase/migrations/20261028005000_receipt_document_kind.sql@09d15da6d'),
    ('vehicle_sale_seller', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('vehicle_sale_vendor', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('consignment_contract', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('vehicle_transport_order', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('personal_travel_dining', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('personal_phone_pharmacy', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('personal_firearms', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('personal_retail_vendor', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('parts_chain_text', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('parts_shop_text', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('hardware_chain_text', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('catalog_specialty', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('shipping_text', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('general_retail_text', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('part_words_items', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('part_words_text', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('fuel_gallons_amount', 'supabase/migrations/20261028006500_receipt_document_kind_rules_v2.sql@ef8d4f65c'),
    ('quote_doctype', 'supabase/migrations/20261121233000_receipt_quote_kind.sql@75f7cdee0')
  ) AS v(k, c) WHERE x.rule_id::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('receipt_document_kind_rules', 'enforced', 'policy', 'citation');

-- receipt_relation_rules: 4 rows, key rule_key
ALTER TABLE public.receipt_relation_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.receipt_relation_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.receipt_relation_rules x SET citation = v.c || ': rule rows deciding which edges between papers of one purchase count, so the spend fold stops counting a purchase twice'
  FROM (VALUES
    ('same_vendor_total_items', 'supabase/migrations/20261125013000_receipt_relations.sql@1cc9fef3b'),
    ('same_vendor_invoice_pages', 'supabase/migrations/20261125013000_receipt_relations.sql@1cc9fef3b'),
    ('same_vendor_invoice_number', 'supabase/migrations/20261125013000_receipt_relations.sql@1cc9fef3b'),
    ('return_same_vendor_items', 'supabase/migrations/20261125013000_receipt_relations.sql@1cc9fef3b')
  ) AS v(k, c) WHERE x.rule_key::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('receipt_relation_rules', 'enforced', 'policy', 'citation');

-- receipt_source_custody_rules: 3 rows, key custody_state
ALTER TABLE public.receipt_source_custody_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.receipt_source_custody_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.receipt_source_custody_rules x SET citation = v.c || ': rule rows giving whether the system holds the pixels of a paper it must re-read'
  FROM (VALUES
    ('in_storage', 'supabase/migrations/20261125014500_receipt_source_custody.sql@1cc9fef3b'),
    ('pixels_not_in_custody', 'supabase/migrations/20261125014500_receipt_source_custody.sql@1cc9fef3b'),
    ('local_path', 'supabase/migrations/20261125014500_receipt_source_custody.sql@1cc9fef3b')
  ) AS v(k, c) WHERE x.custody_state::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('receipt_source_custody_rules', 'enforced', 'policy', 'citation');

-- sale_read_remark_rules: 8 rows, key rule_id
ALTER TABLE public.sale_read_remark_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.sale_read_remark_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.sale_read_remark_rules x SET citation = v.c || ': phrase rules of vehicle_sale_read remarks'
  FROM (VALUES
    ('high_money', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa'),
    ('high_sold', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa'),
    ('high_overpaid', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa'),
    ('low_bought', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa'),
    ('low_bargain', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa'),
    ('low_worth_more', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa'),
    ('fair_price', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa'),
    ('guess_range', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa')
  ) AS v(k, c) WHERE x.rule_id::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('sale_read_remark_rules', 'enforced', 'policy', 'citation');

-- sale_read_verdict_rules: 3 rows, key rule_id
ALTER TABLE public.sale_read_verdict_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.sale_read_verdict_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.sale_read_verdict_rules x SET citation = v.c || ': vehicle_sale_read verdict ranges: under | on_the_money | over'
  FROM (VALUES
    ('quartile_v1_under', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa'),
    ('quartile_v1_on', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa'),
    ('quartile_v1_over', 'supabase/migrations/20261204213000_vehicle_sale_read.sql@3050b4daa')
  ) AS v(k, c) WHERE x.rule_id::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('sale_read_verdict_rules', 'enforced', 'policy', 'citation');

-- specialization_taxonomy: 33 rows, key slug
ALTER TABLE public.specialization_taxonomy ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.specialization_taxonomy.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.specialization_taxonomy x SET citation = v.c || ': organization specialization taxonomy, part 3 of the organization intelligence system; organizations earn badges through demonstrated behavior'
  FROM (VALUES
    ('engine', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('transmission', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('suspension', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('brakes', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('exhaust', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('paint', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('bodywork', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('rust_repair', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('fabrication', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('fiberglass', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('wiring', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('efi_conversion', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('audio', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('upholstery', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('carpet', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('dash', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('european', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('american_muscle', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('japanese', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('british', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('trucks', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('pre_war', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('modern_classic', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('auction_prep', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('ppi', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('transport', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('storage', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('engine_rebuild', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('engine_swap', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('carburetor', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('fuel_injection', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('forced_induction', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e'),
    ('custom_paint', 'supabase/migrations/20260129_org_intelligence_system.sql@9f1578f4e')
  ) AS v(k, c) WHERE x.slug::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('specialization_taxonomy', 'enforced', 'mapping', 'citation');

-- spec_project_column_map: 6 rows, key column_name
ALTER TABLE public.spec_project_column_map ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.spec_project_column_map.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.spec_project_column_map x SET citation = v.c || ': set_kind to vehicles column map for spec_project_v1'
  FROM (VALUES
    ('engine_code', 'supabase/migrations/20261201203000_spec_project.sql@c5cfe5642'),
    ('engine_displacement', 'supabase/migrations/20261201203000_spec_project.sql@c5cfe5642'),
    ('transmission_model', 'supabase/migrations/20261201203000_spec_project.sql@c5cfe5642'),
    ('transmission_speeds', 'supabase/migrations/20261201203000_spec_project.sql@c5cfe5642'),
    ('paint_code', 'supabase/migrations/20261201203000_spec_project.sql@c5cfe5642'),
    ('transmission_type', 'supabase/migrations/20261201203000_spec_project.sql@c5cfe5642')
  ) AS v(k, c) WHERE x.column_name::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('spec_project_column_map', 'enforced', 'mapping', 'citation');

-- thread_relay_rules: 170 rows, key key
ALTER TABLE public.thread_relay_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.thread_relay_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.thread_relay_rules x SET citation = v.c || ': thread_relay_v1 link bases, anchor terms and settings read by thread_relay_rules_v1'
  FROM (VALUES
    ('operator_opened_thread_on_rep_lot', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('operator_opened_thread_on_vehicle', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('vin_mention', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('operator_named_rep_lot', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('listing_url_mention', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('operator_named_vehicle', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('counterparty_named_rep_lot', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('counterparty_named_vehicle', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('ambiguous_name', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('owner_confirmed', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('session_gap_minutes', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('lookback_hours_before_link', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('call_lookback_days', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('thread_opening_quiet_days', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('max_attachments_per_run', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('max_messages_per_run', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('engine', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('motor', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('trans', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('transmission', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('fender', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('fenders', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('hood', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('clip', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('front end', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('nose', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('bumper', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('grille', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('paint', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('body', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('frame', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('chassis', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('rust', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('vin', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('title', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('interior', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('seat', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('seats', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('dash', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('wheel', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('wheels', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('tire', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('tires', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('axle', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('rear end', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('carb', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('carburetor', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('exhaust', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('block', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('heads', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('intake', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('headers', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('shelf', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('panel', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('trunk', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('door', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('doors', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('quarter', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('floor', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('floors', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('original', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('parts', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('build', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('built', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('restoration', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('restored', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('photo', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('photos', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('pics', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('pictures', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('angles', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('yard', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('junkyard', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('miles', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('mileage', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('odometer', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('spoiler', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('shaker', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('decal', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('decals', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('stripe', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('stripes', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('glass', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('windshield', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('brake', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('brakes', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('suspension', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('spring', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('springs', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('shocks', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('radiator', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('gauge', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('gauges', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('console', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('shifter', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('clutch', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('4-speed', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('4 speed', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('auto', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('automatic', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('manual', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('455', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('400', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('350', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('ram air', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('auction', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('listing', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('bid', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('bids', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('reserve', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('buyer', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('sale', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('love you', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('miss you', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('mom', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('dad', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('wife', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('husband', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('girlfriend', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('boyfriend', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('kids', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('son', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('daughter', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('baby', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('birthday', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('dinner', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('church', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('doctor', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('hospital', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('funeral', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('wedding', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('sick', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('pregnant', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('divorce', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('lawyer', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('court', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('rent', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('my family', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('your family', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('happy thanksgiving', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('merry christmas', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('happy new year', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('sorry for your loss', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('coupe', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('sedan', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('truck', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('pickup', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('wagon', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('convertible', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('base', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('standard', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('custom', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('deluxe', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('sport', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('special', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('classic', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('style', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('powered', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('car', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('cars', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('hardtop', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('fastback', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('other', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('unknown', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('2-door', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('4-door', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('2dr', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('4dr', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('series', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0'),
    ('gt', 'supabase/migrations/20261202221500_thread_evidence_relay.sql@b2af79bf0')
  ) AS v(k, c) WHERE x.key::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('thread_relay_rules', 'enforced', 'policy', 'citation');

-- tool_requirement_key_map: 66 rows, key source_key
ALTER TABLE public.tool_requirement_key_map ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.tool_requirement_key_map.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.tool_requirement_key_map x SET citation = v.c || ': reviewed mapping from tool categories, terms and requirement templates onto requirement keys'
  FROM (VALUES
    ('tig welder', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('tig torch', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('argon regulator', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('back purge', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('back-purge', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('purge kit', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('mig welder', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('stick welder', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('oxy-acetylene', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('oxyacetylene', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('brazing torch', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('plasma cutter', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('angle grinder', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('lathe', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('milling machine', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('cylinder hone', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('spray gun', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('paint gun', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('hvlp', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('powder coat', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('paint booth', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('two-post lift', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('2-post lift', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('four-post lift', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('4-post lift', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('vehicle lift', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('car lift', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('engine hoist', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('cherry picker', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('floor jack', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('jack stand', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('engine stand', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('air compressor', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('impact wrench', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('torque wrench', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('compression gauge', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('compression tester', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('scan tool', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('obd2 scanner', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('obd scanner', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('diagnostic scanner', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('multimeter', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('ac recovery machine', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('refrigerant recovery', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('ac pressure gauge', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('manifold gauge', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('wire crimper', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('brake bleeder', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('air tools', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('power tools', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('power_tool', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('hand tools', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('hand_tool', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('diagnostic', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('diagnostic equipment', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('measuring', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('measuring tools', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('compressor', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('lift', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44'),
    ('body shop bay', 'supabase/migrations/20261020030000_tool_requirement_keys.sql@39fc4dc44')
  ) AS v(k, c) WHERE x.source_key::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('tool_requirement_key_map', 'enforced', 'mapping', 'citation');

-- vendor_label_rules: 2 rows, key rule_key
ALTER TABLE public.vendor_label_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.vendor_label_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.vendor_label_rules x SET citation = v.c || ': rule rows saying which organisations a logged-out reader may name on a receipt (receipt_vendor_public_v2.3)'
  FROM (VALUES
    ('public_organization', 'supabase/migrations/20261125031500_receipt_vendor_label_rule.sql@3ef52df68'),
    ('verified_register_domain', 'supabase/migrations/20261125031500_receipt_vendor_label_rule.sql@3ef52df68')
  ) AS v(k, c) WHERE x.rule_key::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('vendor_label_rules', 'enforced', 'policy', 'citation');

-- vendor_organization_proposal_rules: 4 rows, key rule_key
ALTER TABLE public.vendor_organization_proposal_rules ADD COLUMN IF NOT EXISTS citation text;
COMMENT ON COLUMN public.vendor_organization_proposal_rules.citation IS 'Rule 3. path@commit of the migration or script that defines this row, then the reason.';
UPDATE public.vendor_organization_proposal_rules x SET citation = v.c || ': gate rule rows for vendor-to-organization proposals; promotion only through reviewed rows'
  FROM (VALUES
    ('exact_name', 'supabase/migrations/20261125021500_vendor_organization_proposals.sql@e5a407251'),
    ('printed_phone', 'supabase/migrations/20261125021500_vendor_organization_proposals.sql@e5a407251'),
    ('printed_domain', 'supabase/migrations/20261125021500_vendor_organization_proposals.sql@e5a407251'),
    ('promote', 'supabase/migrations/20261125021500_vendor_organization_proposals.sql@e5a407251')
  ) AS v(k, c) WHERE x.rule_key::text = v.k AND x.citation IS NULL;
SELECT public.register_reference_table('vendor_organization_proposal_rules', 'enforced', 'policy', 'citation');

COMMIT;
