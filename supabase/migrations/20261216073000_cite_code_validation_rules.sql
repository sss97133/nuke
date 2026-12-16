-- Cite code_validation_rules row by row from readable secondary sources (manufacturer option and VIN references, registries, marque guides).
-- Each citation is a URL, the date it was read, and a verbatim quote. Rows whose claim a source contradicts, or for which no readable
-- source was found, stay NULL with provenance_kind 'unknown'. The table stays unenforced while any row is uncited.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

UPDATE public.code_validation_rules SET citation = 'https://mustangnerd.com/technical-tools/mustang-vin-decoder (read 2026-12-16, secondary): "| G | 1969–1970 | 302 V8 Boss 302 | 4-barrel | 290 hp |"', provenance_kind = 'source_document'
 WHERE id = 'd324eaea-68a2-484f-a253-144e8b8bd524' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://mustangnerd.com/technical-tools/mustang-vin-decoder (read 2026-12-16, secondary): "| G | 1969–1970 | 302 V8 Boss 302 | 4-barrel | 290 hp |"', provenance_kind = 'source_document'
 WHERE id = '67379c2b-cb2d-4b25-a542-a207a55fceae' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://mustangnerd.com/technical-tools/mustang-vin-decoder (read 2026-12-16, secondary): "| Z | 1969–1970 | 429 V8 Boss 429 | 4-barrel | 375 hp |"', provenance_kind = 'source_document'
 WHERE id = '8a7e1f9f-d886-4856-94f8-f0a5b459f6f0' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://mustangnerd.com/technical-tools/mustang-vin-decoder (read 2026-12-16, secondary): "| Z | 1969–1970 | 429 V8 Boss 429 | 4-barrel | 375 hp |"', provenance_kind = 'source_document'
 WHERE id = 'a743a038-bdd2-4bc0-a22c-33b81d89c852' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://mustangnerd.com/technical-tools/mustang-vin-decoder (read 2026-12-16, secondary): "| K | 1965–1967 | 289 V8 High Performance | 4-barrel | 271 hp |"; https://classiccarsarena.com/magazine/features/the-289-k-code-hi-po-mustang (read 2026-12-16, secondary): "the letter K in the engine-code position of the VIN is how you know a car left the line with one." and "271 hp from 289 cubic inches"', provenance_kind = 'source_document'
 WHERE id = '8f437fa0-9a88-419d-9d4f-60e219436eba' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://mustangnerd.com/technical-tools/mustang-vin-decoder (read 2026-12-16, secondary): "| K | 1965–1967 | 289 V8 High Performance | 4-barrel | 271 hp |"; https://classiccarsarena.com/magazine/features/the-289-k-code-hi-po-mustang (read 2026-12-16, secondary): "the letter K in the engine-code position of the VIN is how you know a car left the line with one." and "271 hp from 289 cubic inches"', provenance_kind = 'source_document'
 WHERE id = '59c447e1-b78e-4a9d-b529-c16031cf674b' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://mustangnerd.com/technical-tools/mustang-vin-decoder (read 2026-12-16, secondary): "| R | 1968 | 428 V8 Cobra Jet Ram Air | 4-barrel | 335 hp |" and "| R | 1969–1970 | 428 V8 Cobra Jet Ram Air | 4-barrel | 335 hp |" and "| R | 1971 | 351 V8 Boss 351 | 4-barrel | 330 hp |"', provenance_kind = 'source_document'
 WHERE id = 'aae35b53-9ae0-4ef1-956a-39379c1bc545' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://mustangnerd.com/technical-tools/mustang-vin-decoder (read 2026-12-16, secondary): "| R | 1968 | 428 V8 Cobra Jet Ram Air | 4-barrel | 335 hp |" and "| R | 1969–1970 | 428 V8 Cobra Jet Ram Air | 4-barrel | 335 hp |" and "| R | 1971 | 351 V8 Boss 351 | 4-barrel | 330 hp |"', provenance_kind = 'source_document'
 WHERE id = 'c0a06c4a-fed7-45b5-8c59-2ade87fa9b3d' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://en.wikipedia.org/wiki/Boss_429 (read 2026-12-16, secondary): "The huge engine, shoehorned into a modified Mustang front end, left no room for air conditioning."', provenance_kind = 'source_document'
 WHERE id = '6001df58-7602-4564-b319-336e3d0aa80b' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://woodsidecredit.com/ford-mustang-boss-302-buyers-guide/ (read 2026-12-16, secondary): "Ford’s period guide lists air conditioning as unavailable."', provenance_kind = 'source_document'
 WHERE id = 'a1a608e1-f165-4862-998c-6a1916f8fc13' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://camaros.org/Z28.shtml (read 2026-12-16, secondary): "including a high-revving 302 engine" and "The only engine code for the 302 in the 1969 model year is DZ."', provenance_kind = 'source_document'
 WHERE id = '2537838a-2953-4355-855d-d9eb2f1b4459' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://chevyhardcore.com/news/l88-corvette-the-hidden-power-chevrolet-tried-to-hide/ (read 2026-12-16, secondary): "The L88 package came without air conditioning, power steering, or a radio."', provenance_kind = 'source_document'
 WHERE id = 'b4c8beb3-3398-4e92-9f3d-3fd30632a379' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://chevyhardcore.com/news/l88-corvette-the-hidden-power-chevrolet-tried-to-hide/ (read 2026-12-16, secondary): "Chevrolet officially rated its 1967–1969 L88 Corvette engine at 430 gross horsepower and 460 ft-lb of torque, but those numbers were never the full story." and "Factory-spec L88 engines have consistently produced between 520 and 540 horsepower"', provenance_kind = 'source_document'
 WHERE id = '625a1170-39e0-4268-8a6c-247799bdacac' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://en.wikipedia.org/wiki/Chevrolet_L78 (read 2026-12-16, secondary): "Rated at 425 hp (317 kW) for its first year, the rating dropped to 375 hp (280 kW) in subsequent years"', provenance_kind = 'source_document'
 WHERE id = 'c452ab57-c3b6-49de-89fc-cd167b95e3a5' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://en.wikipedia.org/wiki/Chevrolet_Chevelle (read 2026-12-16, secondary): "the optional LS6 version equipped with a single, four-barrel 800 CFM Holley carburetor produced 450 bhp (336 kW) at 5600 rpm"', provenance_kind = 'source_document'
 WHERE id = '7820bbbb-a5dc-4a1a-b139-fc6747673ea6' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://classiccarsarena.com/magazine/features/the-289-k-code-hi-po-mustang (read 2026-12-16, secondary): "271 hp from 289 cubic inches"', provenance_kind = 'source_document'
 WHERE id = '2f57ce71-827c-4db7-a7d3-5bbf5dffee9c' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://hotrod.com/how-to/testing-4-2-8how-much-horsepower-ford-428-cobra-jet-really-make (read 2026-12-16, secondary): "Ford claimed the new CJ made 335 hp at 5,600 rpm" and "The 335hp rating was nothing more than a ploy to distract the NHRA from the CJ''s true ability"', provenance_kind = 'source_document'
 WHERE id = '2e34caf2-6c2b-49ba-a5ac-2eeb1bdfe753' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://hotrod.com/how-to/testing-4-2-8how-much-horsepower-ford-428-cobra-jet-really-make (read 2026-12-16, secondary): "Ford claimed the new CJ made 335 hp at 5,600 rpm" and "The 335hp rating was nothing more than a ploy to distract the NHRA from the CJ''s true ability"', provenance_kind = 'source_document'
 WHERE id = '495d98d8-cc63-4295-8c6b-f16e4a467d82' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://en.wikipedia.org/wiki/Chrysler_Hemi_engine (read 2026-12-16, secondary): "Chrysler introduced a detuned \"Street Hemi\" rated at 425 hp (317 kW) in Dodge and Plymouth models from 1966."', provenance_kind = 'source_document'
 WHERE id = 'f55f2f41-a0ca-4605-af18-77bf12b3a93c' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://htpmotorsport.com/blog/e90-e92-m3-s65-maintenance-guide/ (read 2026-12-16, secondary): "prone to premature wear, and in extreme cases, complete failure"', provenance_kind = 'source_document'
 WHERE id = '39226423-2758-4d46-bafa-dae6561f7142' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://mlreng.com/blogs/news/smg-pump-assembly-failure-diagnosis-and-replacement-in-the-bmw-e46-m3 (read 2026-12-16, secondary): "SMG Pump Assembly Failure, Diagnosis, and Replacement in the BMW E46 M3"', provenance_kind = 'source_document'
 WHERE id = '1e63dd75-3038-4b5b-9ad8-4c2d2be1327b' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://en.wikipedia.org/wiki/Porsche_Intermediate_Shaft_Bearing_issue (read 2026-12-16, secondary; the URL resolves to the Porsche 996 article): "produced between 1998 and 2005, is known for some mechanical issues including problems with the rear main seal (RMS), cylinder cracking, slipped sleeves, and bore scoring, and last, the intermediate shaft (IMS) bearing."', provenance_kind = 'source_document'
 WHERE id = '61d92638-6116-4c3f-8c6d-16a5662f1726' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://en.wikipedia.org/wiki/Porsche_997 (read 2026-12-16, secondary): "Although the 996 had issues with the intermediate shaft bearing and rear main seal, the 997.1 addressed these problem areas. IMS and RMS failures with the 997 are uncommon."', provenance_kind = 'source_document'
 WHERE id = '6cad29b4-1320-4ee5-bc53-e0254b416a8e' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://renndriver.com/guides/mezger-engine/ (read 2026-12-16, secondary): "It has no IMS bearing issue, uses dry sump lubrication, and traces its internals directly to the 962 Le Mans engine."', provenance_kind = 'source_document'
 WHERE id = 'cdca7f35-0fe1-47be-a902-c99e8c5cce14' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://boss302.com/buying.php (read 2026-12-16, secondary): "The V.I.N. should have the letter \"G\" in the fifth position, left to right. Example: 0F02G123456. \"G\" is the code letter for the BOSS 302 engine. If there is no \"G\", then, plain and simple, it''s not a BOSS 302 even if the car has the stripes, louvers, spoiler, etc."', provenance_kind = 'source_document'
 WHERE id = 'dd63e3e4-0331-4c35-9080-31619909e84d' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://autos.yahoo.com/classic-and-collector/articles/boss-429-mustang-kk-number-185000885.html (read 2026-12-16, secondary): "The single detail that does the most to close that question is the Boss 429 KK number, the Kar Kraft production number each car received when it was finished by hand in Brighton, Michigan."', provenance_kind = 'source_document'
 WHERE id = 'baf95bdc-4a03-4006-bc40-325dc9785267' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://autos.yahoo.com/classic-and-collector/articles/boss-429-mustang-kk-number-185000885.html (read 2026-12-16, secondary): "The single detail that does the most to close that question is the Boss 429 KK number, the Kar Kraft production number each car received when it was finished by hand in Brighton, Michigan." and "The fifth character should be Z, the Boss 429 engine code."', provenance_kind = 'source_document'
 WHERE id = '23421ab3-f00d-45af-bfdf-9d2e8ca3bae6' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://classiccarsarena.com/magazine/restoration/how-to-spot-a-real-shelby-mustang (read 2026-12-16, secondary): "The Shelby American Automobile Club, known universally as SAAC, functions as the primary independent authority on Shelby Mustang authentication." and "Requesting a registry search before purchase is not optional on a serious acquisition, it is the first call you make."', provenance_kind = 'source_document'
 WHERE id = '5ed6e67d-5103-4c43-bdd5-0f2ee227cb4e' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://chevyhardcore.com/news/camaro-letters-rs-ss-z28/ (read 2026-12-16, secondary): "The Z28 could be ordered with the Rally Sport package, but not the SS option."', provenance_kind = 'source_document'
 WHERE id = '6685eb48-5018-491b-86c4-bdd1337e0e58' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://motrs.au/bmw/e36/workshop/vanos-seal-failure (read 2026-12-16, secondary): "The VANOS unit (Variable Nockenwellensteuerung, variable camshaft timing) uses rubber O-ring seals that harden and shrink with age and heat exposure."', provenance_kind = 'source_document'
 WHERE id = '33122458-815f-449f-a8c3-97788610736b' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://hemmings.com/stories/1969-70-mustang-boss-429/ (read 2026-12-16, secondary): "A close-ratio Toploader four-speed transmission was the only gearbox available"', provenance_kind = 'source_document'
 WHERE id = '1e00a509-bd6d-469f-ba3a-27dd128ef3ca' AND citation IS NULL;

UPDATE public.code_validation_rules SET citation = 'https://mustangnerd.com/technical-tools/mustang-vin-decoder (read 2026-12-16, secondary): "| F | 1965 (1964½ cars) | 260 V8 | 2-barrel | 164 hp |"', provenance_kind = 'source_document'
 WHERE id = '2f69e343-b9fe-4808-ada2-bea9a7d81f62' AND citation IS NULL;

COMMENT ON COLUMN public.code_validation_rules.citation IS 'Rule 3. Source URL (read date, secondary or primary) with a verbatim quote supporting the rule; NULL when no readable source supports it.';

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.code_validation_rules WHERE id IN ('d324eaea-68a2-484f-a253-144e8b8bd524', '67379c2b-cb2d-4b25-a542-a207a55fceae', '8a7e1f9f-d886-4856-94f8-f0a5b459f6f0', 'a743a038-bdd2-4bc0-a22c-33b81d89c852', '8f437fa0-9a88-419d-9d4f-60e219436eba', '59c447e1-b78e-4a9d-b529-c16031cf674b', 'aae35b53-9ae0-4ef1-956a-39379c1bc545', 'c0a06c4a-fed7-45b5-8c59-2ade87fa9b3d', '6001df58-7602-4564-b319-336e3d0aa80b', 'a1a608e1-f165-4862-998c-6a1916f8fc13', '2537838a-2953-4355-855d-d9eb2f1b4459', 'b4c8beb3-3398-4e92-9f3d-3fd30632a379', '625a1170-39e0-4268-8a6c-247799bdacac', 'c452ab57-c3b6-49de-89fc-cd167b95e3a5', '7820bbbb-a5dc-4a1a-b139-fc6747673ea6', '2f57ce71-827c-4db7-a7d3-5bbf5dffee9c', '2e34caf2-6c2b-49ba-a5ac-2eeb1bdfe753', '495d98d8-cc63-4295-8c6b-f16e4a467d82', 'f55f2f41-a0ca-4605-af18-77bf12b3a93c', '39226423-2758-4d46-bafa-dae6561f7142', '1e63dd75-3038-4b5b-9ad8-4c2d2be1327b', '61d92638-6116-4c3f-8c6d-16a5662f1726', '6cad29b4-1320-4ee5-bc53-e0254b416a8e', 'cdca7f35-0fe1-47be-a902-c99e8c5cce14', 'dd63e3e4-0331-4c35-9080-31619909e84d', 'baf95bdc-4a03-4006-bc40-325dc9785267', '23421ab3-f00d-45af-bfdf-9d2e8ca3bae6', '5ed6e67d-5103-4c43-bdd5-0f2ee227cb4e', '6685eb48-5018-491b-86c4-bdd1337e0e58', '33122458-815f-449f-a8c3-97788610736b', '1e00a509-bd6d-469f-ba3a-27dd128ef3ca', '2f69e343-b9fe-4808-ada2-bea9a7d81f62')
              AND (citation IS NULL OR provenance_kind IS DISTINCT FROM 'source_document')) THEN
    RAISE EXCEPTION 'code_validation_rules: a targeted row was not cited';
  END IF;
END $$;

COMMIT;
