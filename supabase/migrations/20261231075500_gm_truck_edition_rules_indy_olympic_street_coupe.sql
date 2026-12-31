-- gm-truck-acceptance item 6 (special editions) has failed every day since 2026-12-14 with 12 of 15 listed edition names
-- read by a rule row; gm_truck_acceptance_runs on 2026-12-30 09:41 UTC: "no rule: Indy Hauler, Olympic, Street Coupe".
-- 20261213171300 left these three out because no page it read printed their years. Pages read 2026-12-31 that do:
--   Indy Hauler   Driving.ca, five obscure GMC vehicles: "1980 GMC Indy Hauler", the official Indianapolis 500 truck,
--                 "Just 300". Other years' Indy 500 trucks (GMC 1974-77, Chevrolet 1976/78) are not given that name by a page
--                 read here, so they stay unread rather than marked.
--   Olympic       Gearheads, 73-87 Chevy and GMC special editions part I: "Chevy and GMC Olympic Edition (Canada) Year: 1976",
--                 RPO ZE2 (white paint, red beltline stripe, Olympic decal and hood ornament).
--   Street Coupe  Hagerty Valuation Tools lists a 1978 GMC C1500 Street Coupe; Driving Line: "1979-1981 GMC Street Coupe",
--                 built on the Sierra Grande half-ton. The 1984 S-15 Jimmy Street Coupe is an S-series truck and out of scope.
-- Rule rows only (truck_text_token, the shape of se_sarge / se_sno_chaser). The patterns need the edition's own words, not a
-- bare "Olympic" or "Indy 500", so a description that mentions the race or the Games does not mark a truck.
-- The new rows move gm_truck_rules_version_v1's hash, so the gm-truck-nomenclature-decode fold re-reads every truck and the
-- matching ones gain is_special_edition; the acceptance check reads the rule rows, so item 6 reads 15 of 15 at its next run.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url, citation_title, cited_on, citation_class, source_kind)
SELECT 'truck_text_token', r.make, r.code, r.y0, r.y1, r.qualifiers, r.value, r.url, r.title, DATE '2026-12-31', 'web_reference', 'secondary'
  FROM (VALUES
    ('GMC', 'se_indy_hauler', 1980, 1980,
     '{"scope":"text","pattern":"\\mindy ?hauler\\M","priority":50}'::jsonb,
     '{"special_edition":"Indy Hauler (Indianapolis 500 official truck)"}'::jsonb,
     'https://driving.ca/gmc/auto-news/entertainment/you-might-have-forgotten-about-these-five-obscure-gmc-vehicles',
     'Driving.ca: five obscure GMC vehicles (1980 GMC Indy Hauler)'),
    (NULL::text, 'se_olympic', 1976, 1976,
     '{"scope":"text","pattern":"\\molympic (edition|package|truck)\\M","priority":50}'::jsonb,
     '{"special_edition":"Olympic Edition (Canada, ZE2)"}'::jsonb,
     'https://gearheads.org/all-of-73-87-chevy-and-gmc-special-edition-pickup-trucks-part-i',
     'Gearheads: all of 73-87 Chevy and GMC special edition pickup trucks, part I'),
    ('GMC', 'se_street_coupe', 1978, 1978,
     '{"scope":"text","pattern":"\\mstreet coupe\\M","priority":50}'::jsonb,
     '{"special_edition":"Street Coupe"}'::jsonb,
     'https://www.hagerty.com/valuation-tools/gmc/c1500/1978/1978-gmc-c1500-street_coupe',
     'Hagerty Valuation Tools: 1978 GMC C1500 Street Coupe'),
    ('GMC', 'se_street_coupe', 1979, 1981,
     '{"scope":"text","pattern":"\\mstreet coupe\\M","priority":50}'::jsonb,
     '{"special_edition":"Street Coupe"}'::jsonb,
     'https://www.drivingline.com/articles/5-more-special-edition-classic-trucks-and-suvs-that-were-too-cool-for-their-time/',
     'Driving Line: 5 more special edition classic trucks and SUVs (1979-1981 GMC Street Coupe)')
  ) AS r(make, code, y0, y1, qualifiers, value, url, title)
 WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_decode_rules x
                    WHERE x.rule_key = 'truck_text_token' AND x.superseded_at IS NULL AND coalesce(x.make, '') = coalesce(r.make, '')
                      AND x.code = r.code AND coalesce(x.year_min, 0) = coalesce(r.y0, 0) AND coalesce(x.year_max, 0) = coalesce(r.y1, 0));

DO $check$
DECLARE missing text;
BEGIN
  SELECT string_agg(w.name, ', ') INTO missing
    FROM unnest(ARRAY['Indy Hauler', 'Olympic', 'Street Coupe']) AS w(name)
   WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_decode_rules r
                      WHERE r.rule_key = 'truck_text_token' AND r.superseded_at IS NULL
                        AND r.value ->> 'special_edition' ILIKE '%' || w.name || '%');
  IF missing IS NOT NULL THEN
    RAISE EXCEPTION 'gm truck edition rules: no live rule row reads %', missing;
  END IF;
END $check$;

COMMIT;
