-- One listing_kind_rules row: karts, pedal cars, golf carts, coin-operated rides, sofas, wall art and simulators are not
-- vehicles. trg_zz_apply_listing_kind_rules reads the row on every insert into vehicles, from the model text or, when the
-- model is null, from the words of the Bring a Trailer address.
--
-- Measured 2026-12-30 on local copies (no production read), with the 24 December bodies of classify_listing_kind and
-- listing_kind_text on Postgres 17:
--   * Bring a Trailer export of 25 September, 183,588 rows, the text the trigger reads: 365 match. 364 of them have a
--     page title in the archive, and every one names an object. A random 40 graded by hand: 40 objects, 0 vehicles.
--   * 815,942 stored titles (Bring a Trailer 277,387, Mecum 302,221, Collecting Cars 27,728, descriptions, Gooding,
--     classifieds): 5,944 match and no vehicle was found. 3,842 of them are in Mecum's own Road Art division and were
--     taken on that label, not read one by one.
--   * The exclusion keeps a vehicle sold with one of these things ("Prowler w/Trailer & Go-Kart"). It reads the bare word
--     "w" because names built from an address lose the slash ("W Trailer").
--   * A 17-character VIN keeps the row a vehicle: street-legal carts stay.
-- Stored rows are not changed here. After the row exists, two readers besides the insert trigger use it:
-- vehicle_parse_repair_candidates (new Mecum rows with no known make) and repair_junk_make_vehicles (reads the title without the VIN; no migration schedules it).
-- Reversal: supabase/sql/revert_20261231005200_listing_kind_karts_and_furniture.sql sets active = false.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.listing_kind_rules (match_pattern, exclude_pattern, target_kind, require_no_full_vin, rationale, evidence, created_by)
SELECT '\m(go[- ]?karts?|go carts?|cycle ?karts?|sofas?|pedal (cars?|planes?|tractors?)|simulators?|children[''’]?s (ride|car)|kiddie ride|coin-operated|wall art|golf carts?)\M',
       '(\m(w|with|and|plus)\M|&)', 'non_vehicle_item', true,
       'A kart, pedal car, golf cart, coin-operated ride, sofa, wall piece or simulator is not a vehicle. A name that joins one to something else, or a row with a 17-character VIN, stays a vehicle.',
       jsonb_build_object('measured_on', '2026-12-30', 'bat_export_rows', 183588, 'bat_export_matches', 365,
                          'graded', 40, 'graded_vehicles', 0, 'titles_scanned', 815942, 'title_matches', 5944),
       'listing_kind_karts_and_furniture_20261231005200'
 WHERE NOT EXISTS (SELECT 1 FROM public.listing_kind_rules r
                    WHERE r.created_by = 'listing_kind_karts_and_furniture_20261231005200');

COMMIT;
