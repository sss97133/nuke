-- gmc_truck_vin_layouts_1967_71 (20261230101500): truck_vin_format and truck_vin_char rows for GMC 1967-71 serials.
--
-- WHY. gm_truck_acceptance_items() item 7 counts Chevrolet / GMC make-years 1947-2006 that have a truck_vin_format
-- layout; it read 82 of 120 and has not moved since 2026-12-14 (job gm-truck-acceptance). GMC 1960-71 had no layout,
-- so gm_truck_decode_v1 read no VIN format, year, chassis or weight for any GMC of those years.
--
-- WHAT. Cited to Out in the Shop's GMC charts (https://outintheshop.com/vin_decode.html; images 69GMCdecode.JPG and
-- 70_71GMC.JPG, opened and read 2026-12-30):
--   1967-69 chart: chassis C conv. cab / K 4x4 / P forward control, engine E V8 / M V6 / S I6, GVW 10/20/30, body
--     C/D/H/M/P/S/V, assembly plant, model year C 1967 / B 1968 / A 1969, 5-digit serial.
--   1970-71 chart: chassis C 4x2 / K 4x4 / P, engine E / S, GVW 1/2/3, 2-digit model code (04, 34, 14, 06 ...),
--     assembly plant (A B F J P S T U Z 1), model year Z 1970 / I 1971, 5-digit serial.
-- Measured against the stored VINs (vehicles, make GMC, read 2026-12-30):
--   gmc_truck_1967     28 of 29 stored 1967 VINs. They carry four digits where the chart prints the 2-character GVW
--                      (1570, 1590, 2590): the first is the GVW digit; the chart does not print the other three.
--                      Body, plant and year (C) follow in the chart's order.
--   gmc_truck_1968_69  51 of 55 (1968) and 55 of 57 (1969); year B on 51 of 53 1968 rows, A on 55 of 55 1969 rows.
--   gmc_truck_1970_71  94 of 98 (1970) and 106 of 112 (1971); the 1971 year character is stored as '1' on 109 of 111
--                      (the chart prints I), so both read 1971.
-- The chassis and weight characters get truck_vin_char rows listing only these three formats, so the decoder reads
-- drive and weight class from them. No two layouts match one serial (checked below); none matches a make-NULL layout
-- (1972-80 is 13 characters, 1981-2006 is 17). Still open: GMC 1960-66, every 1947-59 serial, truck_spid_label.
-- gm_truck_rules_version_v1 moves with these rows, so the decode tick re-reads trucks under the new rules.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

-- One transaction: the deploy runs a file statement by statement, and ON COMMIT DROP took _gmc_rule away before the
-- next statement (run 52699829515, 2026-12-30: "relation _gmc_rule does not exist"; nothing was applied).
BEGIN;

CREATE TEMP TABLE _gmc_rule (rule_key text, code text, y0 int, y1 int, locator text, qualifiers jsonb, value jsonb) ON COMMIT DROP;

INSERT INTO _gmc_rule VALUES
 ('truck_vin_format', 'gmc_truck_1967', 1967, 1967, 'image 69GMCdecode.JPG (1967-1969 GMC VIN decoder)',
  '{"position_order": "chart: chassis, engine, GVW, body, plant, year (C = 1967), serial. Measured: 28 of 29 stored 1967 GMC VINs match with four digits in the GVW place (1570, 1590, 2590); the chart does not print digits 2-4 of that group (2026-12-30)"}',
  '{"regex": "^[CKP][EMS][1-3][0-9]{3}[CDHMPSVL][A-Z1]C[0-9]{4,5}[A-Z]?$", "positions": {"chassis": [1, 1], "engine": [2, 1], "weight": [3, 1], "body": [7, 1], "plant": [8, 1], "year": [9, 1]}, "year_chars": {"C": 1967}}'),
 ('truck_vin_format', 'gmc_truck_1968_69', 1968, 1969, 'image 69GMCdecode.JPG (1967-1969 GMC VIN decoder)',
  '{"position_order": "chart: chassis, engine, GVW 10/20/30, body, plant, year (B = 1968, A = 1969), serial. Measured: 51 of 55 (1968) and 55 of 57 (1969) stored GMC VINs match (2026-12-30)"}',
  '{"regex": "^[CKP][EMS][123]0[A-Z][A-Z1][AB][0-9]{5}$", "positions": {"chassis": [1, 1], "engine": [2, 1], "weight": [3, 1], "body": [5, 1], "plant": [6, 1], "year": [7, 1]}, "year_chars": {"B": 1968, "A": 1969}}'),
 ('truck_vin_format', 'gmc_truck_1970_71', 1970, 1971, 'image 70_71GMC.JPG (1970-1971 GMC VIN decoder)',
  '{"position_order": "chart: chassis, engine, GVW 1/2/3, 2-digit model code, plant, year (Z = 1970, I = 1971), serial. Measured: 94 of 98 (1970) and 106 of 112 (1971) stored GMC VINs match; 1971 is stored as 1 on 109 of 111 (2026-12-30)"}',
  '{"regex": "^[CKP][ES][123][0-9]{2}[A-Z1][Z1I][0-9]{5}$", "positions": {"chassis": [1, 1], "engine": [2, 1], "weight": [3, 1], "model": [4, 2], "plant": [6, 1], "year": [7, 1]}, "year_chars": {"Z": 1970, "1": 1971, "I": 1971}}');

INSERT INTO _gmc_rule
SELECT 'truck_vin_char', x.pos || ':' || x.ch || ':gmc6771', 1967, 1971, 'images 69GMCdecode.JPG and 70_71GMC.JPG',
       jsonb_build_object('position', x.pos, 'char', x.ch, 'formats', '["gmc_truck_1967","gmc_truck_1968_69","gmc_truck_1970_71"]'::jsonb), x.val
  FROM (VALUES ('chassis', 'C', '{"drive_type":"C","driven_wheels":"2WD"}'::jsonb),
               ('chassis', 'K', '{"drive_type":"K","driven_wheels":"4WD"}'),
               ('weight', '1', '{"weight_class":"1500"}'),
               ('weight', '2', '{"weight_class":"2500"}'),
               ('weight', '3', '{"weight_class":"3500"}')) AS x(pos, ch, val);

INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url, citation_title,
                                         citation_locator, cited_on, citation_class, source_kind, provenance_kind)
SELECT r.rule_key, 'GMC', r.code, r.y0, r.y1, r.qualifiers, r.value, 'https://outintheshop.com/vin_decode.html',
       'Out in the Shop: 1967-72 Chevrolet / GMC truck VIN decode', r.locator, DATE '2026-12-30', 'web_reference', 'secondary', 'source_document'
  FROM _gmc_rule r
 WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_decode_rules x
                    WHERE x.rule_key = r.rule_key AND x.superseded_at IS NULL AND x.make = 'GMC' AND x.code = r.code);

-- Each sample serial matches exactly one live GMC-readable layout, and every new layout has chassis and weight rows.
DO $chk$
DECLARE v_bad int;
BEGIN
  SELECT count(*) INTO v_bad
    FROM (VALUES ('CE1590DPC3660A'), ('CM1570CPC11623A'), ('CE20DZB24123'), ('CM20DPA10001'), ('CE10DSA40123'),
                 ('KE134SZ74123'), ('KE114S134123'), ('CE104AZ50001')) s(vin)
   WHERE (SELECT count(*) FROM public.vehicle_decode_rules d
           WHERE d.rule_key = 'truck_vin_format' AND d.superseded_at IS NULL AND (d.make IS NULL OR d.make = 'GMC')
             AND s.vin ~ (d.value ->> 'regex')) <> 1;
  IF v_bad > 0 THEN
    RAISE EXCEPTION 'gmc_truck_vin_layouts_1967_71: % sample serial(s) match no layout or more than one', v_bad;
  END IF;
  SELECT count(*) INTO v_bad
    FROM unnest(ARRAY['gmc_truck_1967', 'gmc_truck_1968_69', 'gmc_truck_1970_71']) f(code)
   WHERE (SELECT count(DISTINCT c.qualifiers ->> 'position') FROM public.vehicle_decode_rules c
           WHERE c.rule_key = 'truck_vin_char' AND c.superseded_at IS NULL AND c.qualifiers -> 'formats' ? f.code
             AND c.qualifiers ->> 'position' IN ('chassis', 'weight')) <> 2;
  IF v_bad > 0 THEN
    RAISE EXCEPTION 'gmc_truck_vin_layouts_1967_71: % layout(s) without chassis and weight character rows', v_bad;
  END IF;
END $chk$;

COMMIT;
