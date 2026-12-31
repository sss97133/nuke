# Pre-1981 VIN engine-code reference

Status 2026-12-16: built as rows in vehicle_decode_rules (not a new table) plus vin_engine_decode_v1(); measured in README.md (v3).
The draft below is kept as written.

## Draft (2026-12-15)
Problem: vin_decoded_data decodes engine for 1981+ only (1 of 581 pre-1981 labelled vehicles). Pre-1981 holdout accuracy is 47% (strong prior).
Existing: vehicle_decode_rules has vin_engine_char = 48 rows, Pontiac Firebird 1973 only; engine_stamp_code 1,176 rows (Pontiac, engine-pad stamps, not VIN).

Proposed table vin_engine_codes (reference, cited): make, model_line?, year_from, year_to, vin_length, position (1-based), code, displacement_ci/liters, cylinders, config, variant (e.g. '455 SD'), citation_url, citation_title, citation_locator, cited_on. Same shape as vehicle_decode_rules (rule_key='vin_engine_char') so it can extend that table instead of a new one.

Where the engine code sits (to be verified per make/year against cited sources before any row is written):
- GM 1972-80 (Chevrolet, Pontiac, Buick, Oldsmobile, Cadillac; 13-char VIN): 5th character is the engine code. 1971 and earlier GM VINs have no engine character (series/body only), so engine must come from the engine pad stamp / cowl tag instead.
- Ford/Mercury/Lincoln 1968-79 (11-char VIN): 5th character is the engine code; 1967 and earlier Fords carry engine as part of the model/body code in the first characters only for some years.
- Mopar (Plymouth/Dodge/Chrysler) 1966-74: engine displacement/series is coded in the VIN prefix (2nd-3rd characters), varying by year; 1975-80 uses the 5th-6th characters in the 13-char VIN.
- Imports (Porsche, Mercedes, Jaguar, BMW, Toyota): generally no engine code in the pre-1981 chassis number; use engine-number stamps/other evidence.

Citations required per entry: a primary or marque-registry source (factory VIN chart, e.g. GM/Ford service or identification manuals, marque club decode pages already cited in vin_series_nameplates) with URL, title, locator, retrieval date; no entry without a citation; conflicting sources -> row flagged, not used.

Feeding the strong prior: decode VIN -> displacement/cylinders -> reweight the make+model+year prior toward matching classes (same likelihood fusion used for vin_decoded_data: multiply prior by likelihood with train-measured decode precision). Falls back to prior alone when VIN missing/undecodable.

Coverage (labelled pre-1981 vehicles = 578): 289 (50%) have a VIN of 11-13 chars. Of those: GM 168 (72-80: 38, 68-71: 49, <68: 81), Ford-family 78 (72-80: 21, 68-71: 24, <68: 33), Mopar 14, other 29. Realistic decodable ceiling: GM 72-80 (38) + Ford 68-79 (~45) + Mopar (~14) ~= 97 vehicles, ~17% of pre-1981 labelled; the 86 pre-1981 vehicles with no VIN and the pre-1968 GM/Ford ones are not reachable by VIN.
