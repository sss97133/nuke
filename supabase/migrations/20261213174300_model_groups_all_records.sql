-- Model groups count every vehicle record, and search knows a group by its names.
--
-- Owner, 2026-12-13: "i just want u to say we have xxxxxx in the db so far and thats all the gm trucks combined" and
-- "we should know instantly like a regular search how many trucks we have".
--
-- Before: model_group_resolve() walked mv_family_outcomes, so a group counted only cars with an auction outcome, and
-- "gm trucks" in the header fell to a text search (94 vehicles). This changes:
--   worklist              names, not outcomes: mv_model_family_names has one row per (make, model text) with its
--                         family. A pass lists the names of the rule makes whose family a rule names or whose text a
--                         platform rule's pattern matches (name level: no vehicle row is read to decide reach), plus
--                         the cars with an in-scope vehicle_nomenclature decode. Vehicle rows come from the existing
--                         index idx_vehicles_lower_make_model_id, about 300 a batch; year is vehicles.year.
--   model_group_market    records, public_records, sold, usd, for_sale per group
--   model_group_families  per group: its member (make, family) with records and sold: what a cross-make group page lists
--   model_group_coverage  per platform and make: names walked, records read, on the platform by edges, kept out by a
--                         rule's exclusion, no year, and the remainder no rule resolved. The gap is a stored number.
--   vehicle_decode_rules  rule_key 'model_group_alias': code = group_key, value {"aliases": [...]}, cited
--   search_suggest        category 'group': key = an alias, value = group_key, count = records; written by
--                         model_group_suggest_refresh() at the end of a pass
--   search_autocomplete   returns group rows first
--   model_group_page(key) one stored-row read for a group's page: counts, coverage, sub-groups, member families
-- A record = a vehicles row with deleted_at IS NULL and merged_into_vehicle_id IS NULL. sold = the car is in
-- mv_family_outcomes with sold_amount > 0 (the map's definition). for_sale = vehicles.is_for_sale. Live auctions are
-- not counted here yet: the live board's own source decides what is live, and that join is a later change.
-- No index on an existing table. No resolve runs inside this migration.

BEGIN;

SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '30s';

-- the pass in progress (if any) was listed by family: drop it, the next call lists names
DELETE FROM public.model_group_cursor;

ALTER TABLE public.model_group_cursor DROP CONSTRAINT IF EXISTS model_group_cursor_kind_check;
ALTER TABLE public.model_group_cursor ADD CONSTRAINT model_group_cursor_kind_check CHECK (kind IN ('name', 'nomenclature'));
ALTER TABLE public.model_group_cursor ALTER COLUMN kind SET DEFAULT 'name';
-- guardrail-allow(center-key-fk): model_group_cursor.last_id: a position in an ordered walk of one name's vehicle ids, not a link to a car.
ALTER TABLE public.model_group_cursor
  ADD COLUMN IF NOT EXISTS make_l   text,
  ADD COLUMN IF NOT EXISTS model_l  text,
  ADD COLUMN IF NOT EXISTS expect   integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_id  uuid,
  ADD COLUMN IF NOT EXISTS no_year  integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS excluded integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS out_of_years integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS decode_only  integer NOT NULL DEFAULT 0;
CREATE UNIQUE INDEX IF NOT EXISTS model_group_cursor_name_key ON public.model_group_cursor (make_l, model_l) WHERE kind = 'name';
CREATE INDEX IF NOT EXISTS model_group_cursor_open_idx ON public.model_group_cursor (unit_no) WHERE done_at IS NULL;
COMMENT ON TABLE public.model_group_cursor IS
  'Resolver walk state: the units of the latest pass of model_group_resolve(). kind name = one model text of a make (make_l, model_l as in mv_model_family_names; expect = its vehicle count there; last_id = position when the name is read in pieces); kind nomenclature = the make''s cars with an in-scope vehicle_nomenclature decode (ids, pos). vehicles = records read, platform_edges = records that got a platform edge, excluded = kept out by a platform rule''s name_exclude, no_year = no year so no edge, out_of_years = a year outside the platform''s years, decode_only (decode units) = platform edges only the decode supports. finalized_at is set on every row when the pass has published.';

ALTER TABLE public.model_group_market
  ADD COLUMN IF NOT EXISTS records             bigint NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS public_records      bigint NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS for_sale            bigint NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS next_records        bigint NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS next_public_records bigint NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS next_for_sale       bigint NOT NULL DEFAULT 0;
COMMENT ON TABLE public.model_group_market IS
  'Per model group, published at the end of a resolver pass: records = vehicle records with an edge (not deleted, not merged), public_records = those with is_public, sold = those in mv_family_outcomes with sold_amount > 0 and usd their dollars, for_sale = is_for_sale. vehicles = records (kept for model_group_rows). next_* are the running sums of the pass in progress. Written only by model_group_resolve().';

CREATE TABLE IF NOT EXISTS public.model_group_families (
  group_id uuid NOT NULL REFERENCES public.model_groups (id) ON DELETE CASCADE,
  brand    text NOT NULL,
  family   text NOT NULL,
  pass_no  integer NOT NULL,
  records  bigint NOT NULL DEFAULT 0,
  sold     bigint NOT NULL DEFAULT 0,
  PRIMARY KEY (group_id, brand, family, pass_no)
);
COMMENT ON TABLE public.model_group_families IS
  'Per model group and resolver pass: the (make, family) its member records sit in, with records and sold. family '''' = no family. Readers take the rows of the last finalized pass. Written only by model_group_resolve().';

CREATE TABLE IF NOT EXISTS public.model_group_coverage (
  platform_id    uuid NOT NULL REFERENCES public.model_groups (id) ON DELETE CASCADE,
  brand          text NOT NULL,
  names          bigint NOT NULL,
  expected       bigint NOT NULL,
  records_read   bigint NOT NULL,
  on_platform    bigint NOT NULL,
  excluded       bigint NOT NULL,
  no_year        bigint NOT NULL,
  out_of_years   bigint NOT NULL,
  unresolved     bigint NOT NULL,
  by_decode_only bigint NOT NULL,
  pass_no        integer NOT NULL,
  as_of          timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (platform_id, brand)
);
COMMENT ON TABLE public.model_group_coverage IS
  'Per platform and make, from the last finished resolver pass: candidate names walked, expected = the vehicles mv_model_family_names counts under them (deleted and merged rows included; a larger shortfall means a name''s text is not lower(model)), vehicle records read under them, records on the platform by edges, records a platform rule''s exclusion kept out (S-10, El Camino ...), records with no year, records whose year is outside the platform''s years, and unresolved = read - on_platform - excluded - no_year - out_of_years (a truck-like name no rule placed). by_decode_only = platform edges that exist only because of a vehicle_nomenclature decode. Written only by model_group_resolve().';

ALTER TABLE public.model_group_families ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.model_group_coverage ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS model_group_families_read ON public.model_group_families;
CREATE POLICY model_group_families_read ON public.model_group_families FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS model_group_coverage_read ON public.model_group_coverage;
CREATE POLICY model_group_coverage_read ON public.model_group_coverage FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON public.model_group_families, public.model_group_coverage TO anon, authenticated, service_role;

-- The platform does not end in 2006: the same trucks continue as GMT900, K2XX and T1XX. Three generation groups and
-- their rules (model years from the cited pages); the platform row loses its end year.
UPDATE public.model_groups SET label = 'GM full-size trucks (Chevrolet and GMC)', year_to = NULL
 WHERE group_key = 'gm_ck' AND (year_to IS NOT NULL OR label <> 'GM full-size trucks (Chevrolet and GMC)');
UPDATE public.model_groups SET label = 'GMT800 1999-2007', year_to = 2007 WHERE group_key = 'gm_ck_gmt800' AND year_to = 2006;
INSERT INTO public.model_groups (group_key, platform_id, maker, axis, label, year_from, year_to)
SELECT x.group_key, p.id, 'General Motors', 'generation', x.label, x.year_from, x.year_to
  FROM (VALUES ('gm_ck_gmt900', 'GMT900 2007-2014', 2007, 2014), ('gm_ck_k2xx', 'K2XX 2014-2020', 2014, 2020),
               ('gm_ck_t1xx', 'T1XX 2019 on', 2019, NULL::integer)) AS x(group_key, label, year_from, year_to)
 CROSS JOIN (SELECT id FROM public.model_groups WHERE group_key = 'gm_ck') p
ON CONFLICT (group_key) DO NOTHING;
INSERT INTO public.vehicle_decode_rules
  (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url, citation_title, citation_locator, cited_on, citation_class)
SELECT 'model_group_member', r.make, r.code, r.year_min, r.year_max, r.qualifiers, r.value, r.url, r.title, r.locator, DATE '2026-12-13', 'web_reference'
  FROM (VALUES
  ('Chevrolet', 'gm_ck', 2007, 2026, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500", "Tahoe", "Yukon", "Yukon XL", "Suburban", "Suburban HD"], "name_exclude": "\\m(?:s[- ]?1[05]|luv|el camino|caballero|motor ?home|coe|cab[- ]over|c[4-9]0|c[4-8]|[4-9]500|kodiak|topkick|syclone|typhoon|sonoma|sprint|van|bus|corvette|trailblazer|envoy|tracker|avalanche|ssr|hummer|canyon|colorado)\\M"}'::jsonb, '{"quoted": "The GMT900 generation of the Silverado/Sierra arrived in the last quarter of 2006 as a 2007 model."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('GMC', 'gm_ck', 2007, 2026, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500", "Tahoe", "Yukon", "Yukon XL", "Suburban", "Suburban HD"], "name_exclude": "\\m(?:s[- ]?1[05]|luv|el camino|caballero|motor ?home|coe|cab[- ]over|c[4-9]0|c[4-8]|[4-9]500|kodiak|topkick|syclone|typhoon|sonoma|sprint|van|bus|corvette|trailblazer|envoy|tracker|avalanche|ssr|hummer|canyon|colorado)\\M"}'::jsonb, '{"quoted": "The GMT900 generation of the Silverado/Sierra arrived in the last quarter of 2006 as a 2007 model."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck_gmt800', 2007, 2007, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_require": "\\mclassic\\M"}'::jsonb, '{"quoted": "used the name Classic to denote the difference between the two generations"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('GMC', 'gm_ck_gmt800', 2007, 2007, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_require": "\\mclassic\\M"}'::jsonb, '{"quoted": "used the name Classic to denote the difference between the two generations"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck_gmt900', 2007, 2013, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_exclude": "\\mclassic\\M"}'::jsonb, '{"quoted": "Production continued until 2013, and 2014 for 2500HD and 3500HD models."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('GMC', 'gm_ck_gmt900', 2007, 2013, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_exclude": "\\mclassic\\M"}'::jsonb, '{"quoted": "Production continued until 2013, and 2014 for 2500HD and 3500HD models."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck_gmt900', 2014, 2014, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_require": "\\m(?:2500|3500)(?:hd)?\\M"}'::jsonb, '{"quoted": "Production continued until 2013, and 2014 for 2500HD and 3500HD models."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('GMC', 'gm_ck_gmt900', 2014, 2014, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_require": "\\m(?:2500|3500)(?:hd)?\\M"}'::jsonb, '{"quoted": "Production continued until 2013, and 2014 for 2500HD and 3500HD models."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck_gmt900', 2007, 2014, '{"families": ["Tahoe", "Yukon", "Yukon XL", "Suburban", "Suburban HD"]}'::jsonb, '{"quoted": "Model years 2007-2014"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe, Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_gmt900', 2007, 2014, '{"families": ["Tahoe", "Yukon", "Yukon XL", "Suburban", "Suburban HD"]}'::jsonb, '{"quoted": "Model years 2007-2014"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe, Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_k2xx', 2014, 2014, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_exclude": "\\m(?:2500|3500)(?:hd)?\\M"}'::jsonb, '{"quoted": "2014-2018 (1500)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_k2xx', 2014, 2014, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_exclude": "\\m(?:2500|3500)(?:hd)?\\M"}'::jsonb, '{"quoted": "2014-2018 (1500)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_k2xx', 2015, 2018, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"]}'::jsonb, '{"quoted": "2014-2018 (1500); 2015-2019 (HD)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_k2xx', 2015, 2018, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"]}'::jsonb, '{"quoted": "2014-2018 (1500); 2015-2019 (HD)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_k2xx', 2019, 2019, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_require": "\\m(?:ld|limited)\\M|\\m(?:2500|3500)(?:hd)?\\M"}'::jsonb, '{"quoted": "2019 (1500 LD); 2015-2019 (HD)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_k2xx', 2019, 2019, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_require": "\\m(?:ld|limited)\\M|\\m(?:2500|3500)(?:hd)?\\M"}'::jsonb, '{"quoted": "2019 (1500 LD); 2015-2019 (HD)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_k2xx', 2015, 2020, '{"families": ["Tahoe", "Yukon", "Yukon XL", "Suburban", "Suburban HD"]}'::jsonb, '{"quoted": "Model years 2015-2020"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe, Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_k2xx', 2015, 2020, '{"families": ["Tahoe", "Yukon", "Yukon XL", "Suburban", "Suburban HD"]}'::jsonb, '{"quoted": "Model years 2015-2020"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe, Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_t1xx', 2019, 2019, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_exclude": "\\m(?:ld|limited)\\M|\\m(?:2500|3500)(?:hd)?\\M"}'::jsonb, '{"quoted": "2019-2026 (1500)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_t1xx', 2019, 2019, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"], "name_exclude": "\\m(?:ld|limited)\\M|\\m(?:2500|3500)(?:hd)?\\M"}'::jsonb, '{"quoted": "2019-2026 (1500)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_t1xx', 2020, 2026, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"]}'::jsonb, '{"quoted": "2019-2026 (1500); 2020-present (2500, 3500)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_t1xx', 2020, 2026, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited", "Pickup", "3500"]}'::jsonb, '{"quoted": "2019-2026 (1500); 2020-present (2500, 3500)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_t1xx', 2021, 2026, '{"families": ["Tahoe", "Yukon", "Yukon XL", "Suburban", "Suburban HD"]}'::jsonb, '{"quoted": "Model years 2021-present"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe, Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_t1xx', 2021, 2026, '{"families": ["Tahoe", "Yukon", "Yukon XL", "Suburban", "Suburban HD"]}'::jsonb, '{"quoted": "Model years 2021-present"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe, Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_body_pickup', 2007, 2026, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited"], "name_exclude": "\\m(?:chassis[- ]cab|cab (?:and|&) chassis|flatbed|stake ?bed|dump|wrecker|tow truck)\\M", "body": ["pickup"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('GMC', 'gm_ck_body_pickup', 2007, 2026, '{"families": ["Silverado", "Sierra", "Silverado HD", "Silverado LD", "Silverado LTD", "Sierra HD", "Sierra Limited"], "name_exclude": "\\m(?:chassis[- ]cab|cab (?:and|&) chassis|flatbed|stake ?bed|dump|wrecker|tow truck)\\M", "body": ["pickup"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck_body_blazer', 2007, 2026, '{"families": ["Tahoe", "Yukon"], "name_exclude": "\\m(?:xl|suburban)\\M", "body": ["utility", "utility_4dr"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe, Wikipedia', 'lead'),
  ('GMC', 'gm_ck_body_blazer', 2007, 2026, '{"families": ["Tahoe", "Yukon"], "name_exclude": "\\m(?:xl|suburban)\\M", "body": ["utility", "utility_4dr"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe, Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_body_suburban', 2007, 2026, '{"families": ["Suburban", "Suburban HD", "Yukon XL"], "name_pattern": "\\myukon xl\\M", "body": ["suburban"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe, Wikipedia', 'lead'),
  ('GMC', 'gm_ck_body_suburban', 2007, 2026, '{"families": ["Suburban", "Suburban HD", "Yukon XL"], "name_pattern": "\\myukon xl\\M", "body": ["suburban"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Tahoe', 'Chevrolet Tahoe, Wikipedia', 'lead')
  ) AS r(make, code, year_min, year_max, qualifiers, value, url, title, locator)
 WHERE NOT EXISTS (
   SELECT 1 FROM public.vehicle_decode_rules d
    WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = r.make AND d.code = r.code
      AND d.year_min = r.year_min AND d.year_max = r.year_max AND d.qualifiers = r.qualifiers);

-- Names people type for a group. One row per group and cited page (the table's current-row key is rule_key, code,
-- years and citation), its names in value.aliases; inserted once.
INSERT INTO public.vehicle_decode_rules
  (rule_key, code, qualifiers, value, citation_url, citation_title, citation_locator, cited_on, citation_class)
SELECT 'model_group_alias', a.code, '{}'::jsonb, jsonb_build_object('aliases', jsonb_agg(a.alias ORDER BY a.alias)), a.url, max(a.title), min(a.locator),
       DATE '2026-12-13', 'web_reference'
  FROM (VALUES
  ('gm_ck_gmt900', 'gmt900', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck_gmt900', 'gmt-900', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck_gmt900', '07-13 chevy', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck_k2xx', 'k2xx', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck_k2xx', '14-18 chevy', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck_t1xx', 't1xx', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck_t1xx', 'gmt t1xx', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck', 'gm trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'gm truck', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'gm pickups', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'gm full-size trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'chevy trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'chevy truck', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'chevrolet trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'chevrolet truck', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'gmc trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'gmc truck', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'chevy pickups', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'c/k', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'c/k trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'ck trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck', 'chevrolet c/k', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck_gen3', 'squarebody', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen3', 'square body', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen3', 'squarebody trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen3', 'squarebody chevy', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen3', '73-87', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen3', '73-87 chevy', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen3', '73-87 gm trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen3', '73-87 trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen3', 'rounded line', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen3', 'rounded-line', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen3', 'r/v trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_gen2', '67-72', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck_gen2', '67-72 chevy', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck_gen2', '67-72 trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck_gen2', '67-72 gm trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck_gen2', 'action line', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck_gen1', '60-66', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck_gen1', '60-66 chevy', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck_gen1', '60-66 trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck_gen1', '60-66 gm trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('gm_ck_gmt400', 'obs', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_gmt400', 'obs chevy', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_gmt400', 'obs trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_gmt400', 'obs truck', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_gmt400', 'gmt400', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_gmt400', 'gmt-400', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_gmt400', '88-98 chevy', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_gmt400', '88-98 trucks', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_gmt800', 'gmt800', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck_gmt800', 'gmt-800', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck_gmt800', '99-06 chevy', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck_gmt800', '99-06 trucks', 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('gm_ck_task_force', 'task force', 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'lead'),
  ('gm_ck_task_force', 'task force trucks', 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'lead'),
  ('gm_ck_task_force', 'task-force', 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'lead'),
  ('gm_ck_task_force', '55-59 chevy', 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'lead'),
  ('gm_ck_task_force', '55-59 trucks', 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'lead'),
  ('gm_ck_advance_design', 'advance design', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_advance_design', 'advance-design', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_advance_design', 'advance design trucks', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_advance_design', '47-54 chevy', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_advance_design', '47-55 chevy', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_advance_design', '47-54 trucks', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_line_apache', 'apache trucks', 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'lead'),
  ('gm_ck_series_c10', 'c10', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_c10', 'c-10', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_c10', 'r10', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_c20', 'c20', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_c20', 'c-20', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_c20', 'r20', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_c30', 'c30', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_c30', 'c-30', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_c30', 'r30', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_c1500', 'c1500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_c1500', 'c-1500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_c2500', 'c2500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_c2500', 'c-2500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_c3500', 'c3500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_c3500', 'c-3500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_k10', 'k10', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_k10', 'k-10', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_k10', 'v10', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_k20', 'k20', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_k20', 'k-20', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_k20', 'v20', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_k30', 'k30', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_k30', 'k-30', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_k30', 'v30', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('gm_ck_series_k1500', 'k1500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_k1500', 'k-1500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_k2500', 'k2500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_k2500', 'k-2500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_k3500', 'k3500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_k3500', 'k-3500', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('gm_ck_series_3100', '3100', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_series_3100', 'chevy 3100', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_series_3600', '3600', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_series_3600', 'chevy 3600', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_series_3800', '3800', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('gm_ck_series_3800', 'chevy 3800', 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead')
  ) AS a(code, alias, url, title, locator)
 WHERE EXISTS (SELECT 1 FROM public.model_groups g WHERE g.group_key = a.code)
   AND NOT EXISTS (SELECT 1 FROM public.vehicle_decode_rules d
                    WHERE d.rule_key = 'model_group_alias' AND d.superseded_at IS NULL AND d.code = a.code AND d.citation_url = a.url)
 GROUP BY a.code, a.url;

-- search_suggest_refresh() replaces the make and model rows; group rows belong to model_group_suggest_refresh().
DO $patch$
DECLARE def text; old text := 'DELETE FROM search_suggest s'; new text := E'DELETE FROM search_suggest s\n   WHERE s.category IN (''make'', ''model'') AND ';
BEGIN
  SELECT pg_get_functiondef('public.search_suggest_refresh()'::regprocedure) INTO def;
  IF position('s.category IN (''make'', ''model'') AND' IN def) > 0 THEN RETURN; END IF;
  IF (length(def) - length(replace(def, old, ''))) / length(old) <> 1 OR def !~ 'DELETE FROM search_suggest s\s+WHERE NOT EXISTS' THEN
    RAISE EXCEPTION 'search_suggest_refresh: its DELETE is not the statement this migration patches';
  END IF;
  EXECUTE regexp_replace(def, 'DELETE FROM search_suggest s\s+WHERE ', new);
END $patch$;

-- Group rows of search_suggest: one per alias key (the alias, and its letters-and-digits form) of a group that has
-- published counts. Only rows that differ are written.
CREATE OR REPLACE FUNCTION public.model_group_suggest_refresh()
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE n integer;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS mg_suggest (key text COLLATE "C", label text, value text, count bigint, PRIMARY KEY (key, value)) ON COMMIT DROP;
  TRUNCATE mg_suggest;
  INSERT INTO mg_suggest
  SELECT k.key, max(g.label), g.group_key, max(m.records)
    FROM public.model_groups g
    JOIN public.model_group_market m ON m.group_id = g.id AND m.as_of IS NOT NULL
    JOIN (SELECT DISTINCT d.code, lower(btrim(regexp_replace(x.alias, '\s+', ' ', 'g'))) AS alias
            FROM public.vehicle_decode_rules d
           CROSS JOIN LATERAL jsonb_array_elements_text(d.value -> 'aliases') AS x(alias)
           WHERE d.rule_key = 'model_group_alias' AND d.superseded_at IS NULL AND jsonb_typeof(d.value -> 'aliases') = 'array') a ON a.code = g.group_key
   CROSS JOIN LATERAL (SELECT a.alias AS key UNION SELECT nullif(regexp_replace(a.alias, '[^a-z0-9]+', '', 'g'), '')) k
   WHERE k.key IS NOT NULL AND k.key <> ''
   GROUP BY k.key, g.group_key;
  DELETE FROM public.search_suggest s
   WHERE s.category = 'group' AND NOT EXISTS (SELECT 1 FROM mg_suggest x WHERE x.key = s.key AND x.value = s.value);
  INSERT INTO public.search_suggest AS s (category, key, label, value, count)
  SELECT 'group', x.key, x.label, x.value, x.count FROM mg_suggest x
  ON CONFLICT (category, key, value) DO UPDATE SET label = EXCLUDED.label, count = EXCLUDED.count
   WHERE s.label IS DISTINCT FROM EXCLUDED.label OR s.count IS DISTINCT FROM EXCLUDED.count;
  SELECT count(*) INTO n FROM mg_suggest;
  RETURN n;
END;
$function$;
REVOKE ALL ON FUNCTION public.model_group_suggest_refresh() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.model_group_suggest_refresh() TO service_role;

-- search_autocomplete: group rows first (a platform or generation typed by one of its names), then makes, models and
-- vehicles exactly as before.
CREATE OR REPLACE FUNCTION public.search_autocomplete(p_prefix text, p_limit integer DEFAULT 10)
 RETURNS TABLE(category text, label text, value text, count bigint)
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_p   text COLLATE "C";
  v_q   text COLLATE "C";
  v_lim integer := least(greatest(coalesce(p_limit, 10), 1), 50);
BEGIN
  v_p := lower(btrim(regexp_replace(coalesce(p_prefix, ''), '\s+', ' ', 'g')));
  IF v_p = '' THEN RETURN; END IF;
  -- Letters-and-digits form of the input (f150, 280sl); NULL when it adds nothing.
  v_q := nullif(regexp_replace(v_p, '[^a-z0-9]+', '', 'g'), '');
  IF v_q = v_p THEN v_q := NULL; END IF;

  -- Groups: from three characters, or an exact name; an exact name first, then the largest.
  RETURN QUERY
    SELECT x.category, x.label, x.value, x.count
      FROM (SELECT DISTINCT ON (s.value) s.category, s.label, s.value, s.count, (s.key = v_p OR s.key = v_q) AS exact
              FROM search_suggest s
             WHERE s.category = 'group' AND (length(v_p) >= 3 OR s.key = v_p OR s.key = v_q)
               AND ((s.key >= v_p AND s.key < v_p || U&'\FFFF') OR (s.key >= v_q AND s.key < v_q || U&'\FFFF'))
             ORDER BY s.value, (s.key = v_p OR s.key = v_q) DESC) x
     ORDER BY x.exact DESC, x.count DESC, x.label
     LIMIT 3;

  RETURN QUERY
    SELECT x.category, x.label, x.value, x.count
      FROM (SELECT DISTINCT ON (s.value) s.category, s.label, s.value, s.count
              FROM search_suggest s
             WHERE s.category = 'make'
               AND ((s.key >= v_p AND s.key < v_p || U&'\FFFF') OR (s.key >= v_q AND s.key < v_q || U&'\FFFF'))
             ORDER BY s.value) x
     ORDER BY x.count DESC, x.label
     LIMIT v_lim;

  RETURN QUERY
    SELECT x.category, x.label, x.value, x.count
      FROM (SELECT DISTINCT ON (s.value) s.category, s.label, s.value, s.count
              FROM search_suggest s
             WHERE s.category = 'model'
               AND ((s.key >= v_p AND s.key < v_p || U&'\FFFF') OR (s.key >= v_q AND s.key < v_q || U&'\FFFF'))
             ORDER BY s.value) x
     ORDER BY x.count DESC, x.label
     LIMIT v_lim;

  -- Specific vehicles: only for an input that names a year and a word. The inner pick is unordered and capped, so the
  -- plan is the search_vector index and never a walk of the year index.
  IF v_p ~ '(^| )(19|20)[0-9]{2}( |$)' AND v_p ~ '[a-z]' THEN
    RETURN QUERY
      SELECT 'vehicle'::text, m.year::text || ' ' || m.make || ' ' || m.model, m.id::text, 0::bigint
        FROM (SELECT v.year, v.make, v.model, v.id
                FROM vehicles v
               WHERE v.is_public = true
                 AND v.search_vector @@ plainto_tsquery('english', v_p)
                 AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
                 AND (v.canonical_vehicle_type IS NULL OR v.canonical_vehicle_type IN ('CAR','TRUCK','SUV','VAN','MINIVAN'))
               LIMIT 60) m
       ORDER BY m.year DESC, m.id
       LIMIT 5;
  END IF;
END;
$function$;

-- One group's page from stored rows: its counts, its platform's coverage, the groups of its platform by axis, and its
-- member families (Chevrolet and GMC side by side).
CREATE OR REPLACE FUNCTION public.model_group_page(p_group_key text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH g AS (
    SELECT g.*, p.group_key AS platform_key, p.label AS platform_label
      FROM public.model_groups g JOIN public.model_groups p ON p.id = g.platform_id
     WHERE g.group_key = p_group_key
  ), pass AS (
    -- the last finished pass: model_group_coverage is rewritten when a pass publishes
    SELECT max(c.pass_no) AS pass_no FROM public.model_group_coverage c
  )
  SELECT jsonb_build_object(
    'group_key', g.group_key, 'axis', g.axis, 'label', g.label, 'maker', g.maker,
    'year_from', g.year_from, 'year_to', g.year_to, 'platform_key', g.platform_key, 'platform_label', g.platform_label,
    'records', coalesce(k.records, 0), 'public_records', coalesce(k.public_records, 0), 'sold', coalesce(k.sold, 0),
    'usd', coalesce(k.usd, 0), 'for_sale', coalesce(k.for_sale, 0), 'as_of', k.as_of,
    'coverage', (SELECT coalesce(jsonb_agg(jsonb_build_object('brand', c.brand, 'names', c.names, 'expected', c.expected, 'records_read', c.records_read,
                          'on_platform', c.on_platform, 'excluded', c.excluded, 'no_year', c.no_year, 'out_of_years', c.out_of_years, 'unresolved', c.unresolved,
                          'by_decode_only', c.by_decode_only, 'as_of', c.as_of) ORDER BY c.brand), '[]'::jsonb)
                   FROM public.model_group_coverage c WHERE c.platform_id = g.platform_id),
    'groups', (SELECT coalesce(jsonb_agg(jsonb_build_object('group_key', s.group_key, 'axis', s.axis, 'label', s.label,
                          'year_from', s.year_from, 'year_to', s.year_to, 'records', coalesce(sk.records, 0), 'sold', coalesce(sk.sold, 0),
                          'for_sale', coalesce(sk.for_sale, 0))
                          ORDER BY s.axis, s.year_from NULLS LAST, coalesce(sk.records, 0) DESC, s.group_key), '[]'::jsonb)
                 FROM public.model_groups s LEFT JOIN public.model_group_market sk ON sk.group_id = s.id
                WHERE s.platform_id = g.platform_id AND s.id <> g.id),
    'families', (SELECT coalesce(jsonb_agg(jsonb_build_object('make', f.brand, 'family', nullif(f.family, ''), 'records', f.records, 'sold', f.sold)
                          ORDER BY f.records DESC, f.brand, f.family), '[]'::jsonb)
                   FROM public.model_group_families f, pass WHERE f.group_id = g.id AND f.pass_no = pass.pass_no))
    FROM g LEFT JOIN public.model_group_market k ON k.group_id = g.id
$function$;
GRANT EXECUTE ON FUNCTION public.model_group_page(text) TO anon, authenticated, service_role;
GRANT SELECT ON public.model_group_cursor TO service_role;

-- The only writer, now over every vehicle record. One call does a bounded piece of a pass:
--   * a pass starts when the last one is p_pass_hours old, or a model_group_member rule was added or superseded after
--     it started. Starting = listing the names: for each make with rules, the rows of mv_model_family_names whose
--     family a rule names, then (one platform rule at a time) the rows whose text the rule's pattern matches; plus one
--     unit per make for the cars with an in-scope vehicle_nomenclature decode.
--   * each call takes the next open units: names of one make until their expected vehicles reach p_batch (a name
--     larger than p_batch is read alone, p_batch ids at a time by id), or p_batch ids of a decode unit. It reads those
--     vehicles rows by the (lower(make), lower(model), id) index or the primary key, the sale from mv_family_outcomes by
--     vehicle_id, and resolves them one rule per statement. Every call does one batch, then stops at p_budget_ms.
--   * when no unit is open: edges, conflicts and family rows this pass did not see are dropped; the running sums become
--     model_group_market; model_group_coverage and the search rows are rewritten; in the call that closed the last unit.
CREATE OR REPLACE FUNCTION public.model_group_resolve(p_batch integer DEFAULT 300, p_budget_ms integer DEFAULT 3000,
                                                      p_pass_hours integer DEFAULT 24)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_start timestamptz := clock_timestamp();
  v_pass integer; v_pass_start timestamptz; v_open boolean; v_rules_at timestamptz;
  u public.model_group_cursor;
  r record; m text;
  v_ids uuid[]; v_names text[]; v_units_no integer[]; v_total integer; v_got integer;
  v_batches integer := 0; v_seen integer := 0; v_written integer := 0; v_deleted integer := 0; v_conflicts integer := 0;
  v_orphans integer; n integer; v_done boolean := false;
BEGIN
  IF p_batch IS NULL OR p_batch NOT BETWEEN 1 AND 2000 OR p_budget_ms IS NULL OR p_budget_ms NOT BETWEEN 1 AND 20000
     OR p_pass_hours IS NULL OR p_pass_hours < 0 THEN
    RAISE EXCEPTION 'model_group_resolve: batch 1..2000, budget 1..20000 ms, pass hours >= 0';
  END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext('model_group_resolve')) THEN
    RETURN jsonb_build_object('skipped', 'another run is resolving');
  END IF;
  -- A rule that names a group that does not exist is a broken link: stop.
  SELECT count(*) INTO v_orphans FROM public.vehicle_decode_rules d
   WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL
     AND NOT EXISTS (SELECT 1 FROM public.model_groups g WHERE g.group_key = d.code);
  IF v_orphans > 0 THEN
    RAISE EXCEPTION 'model_group_resolve: % model_group_member rules name a group_key that is not in model_groups', v_orphans;
  END IF;

  SELECT max(c.pass_no), min(c.started_at), coalesce(bool_or(c.finalized_at IS NULL), false)
    INTO v_pass, v_pass_start, v_open
    FROM public.model_group_cursor c;
  IF v_pass IS NULL THEN
    SELECT greatest(coalesce(max(e.pass_no), 0), coalesce((SELECT max(pass_no) FROM public.model_group_coverage), 0)) INTO v_pass
      FROM public.model_group_members e;
  END IF;

  IF NOT v_open THEN
    SELECT max(greatest(d.created_at, d.superseded_at)) INTO v_rules_at
      FROM public.vehicle_decode_rules d WHERE d.rule_key = 'model_group_member';
    IF v_pass_start IS NOT NULL AND v_pass_start > now() - make_interval(hours => p_pass_hours)
       AND (v_rules_at IS NULL OR v_rules_at <= v_pass_start) THEN
      RETURN jsonb_build_object('skipped', 'pass ' || v_pass || ' is done; the next starts ' || (v_pass_start + make_interval(hours => p_pass_hours))::text || ' or when a rule changes');
    END IF;
    -- New pass: list the names. mv_model_family_names is read by its (lower(make), model_l) index, one make at a time.
    v_pass := coalesce(v_pass, 0) + 1;
    DELETE FROM public.model_group_cursor;
    FOR m IN SELECT DISTINCT d.make FROM public.vehicle_decode_rules d
              WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make IS NOT NULL ORDER BY 1
    LOOP
      INSERT INTO public.model_group_cursor (pass_no, kind, brand, make_l, model_l, family, expect)
      SELECT v_pass, 'name', m, nm.make_l, nm.model_l, nm.family, coalesce(nm.vehicles, 0)
        FROM public.mv_model_family_names nm
       WHERE lower(nm.make) = lower(m)
         AND nm.family IN (SELECT f.family FROM public.vehicle_decode_rules d
                            CROSS JOIN LATERAL jsonb_array_elements_text(coalesce(d.qualifiers -> 'families', '[]'::jsonb)) AS f(family)
                            WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = m)
       ORDER BY nm.make_l, nm.model_l
      ON CONFLICT DO NOTHING;
      FOR r IN SELECT DISTINCT d.qualifiers ->> 'name_pattern' AS pat
                 FROM public.vehicle_decode_rules d JOIN public.model_groups g ON g.group_key = d.code AND g.axis = 'platform'
                WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = m AND d.qualifiers ? 'name_pattern'
      LOOP
        INSERT INTO public.model_group_cursor (pass_no, kind, brand, make_l, model_l, family, expect)
        SELECT v_pass, 'name', m, nm.make_l, nm.model_l, nm.family, coalesce(nm.vehicles, 0)
          FROM public.mv_model_family_names nm
         WHERE lower(nm.make) = lower(m) AND nm.model_l ~ r.pat
         ORDER BY nm.make_l, nm.model_l
        ON CONFLICT DO NOTHING;
      END LOOP;
      INSERT INTO public.model_group_cursor (pass_no, kind, brand, make_l) VALUES (v_pass, 'nomenclature', m, lower(m));
    END LOOP;
    INSERT INTO public.model_group_market (group_id, vehicles, sold, usd) SELECT g.id, 0, 0, 0 FROM public.model_groups g ON CONFLICT (group_id) DO NOTHING;
    UPDATE public.model_group_market
       SET next_vehicles = 0, next_sold = 0, next_usd = 0, next_records = 0, next_public_records = 0, next_for_sale = 0
     WHERE next_vehicles <> 0 OR next_sold <> 0 OR next_usd <> 0 OR next_records <> 0 OR next_public_records <> 0
        OR next_for_sale <> 0;
    DELETE FROM public.model_group_families f WHERE f.pass_no >= v_pass;
    -- listing the names is this call's work; the next call starts resolving
    RETURN jsonb_build_object('pass', v_pass, 'units_listed', (SELECT count(*) FROM public.model_group_cursor),
                              'records_expected', (SELECT sum(expect) FROM public.model_group_cursor),
                              'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS mg_cand (
    id uuid PRIMARY KEY, brand text, family text, model_l text, year integer, sold_amount numeric,
    for_sale boolean, is_public boolean) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS mg_hit (
    id uuid, platform_id uuid, axis text, group_id uuid, rule_id uuid, evidence text) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS mg_edge (
    id uuid, platform_id uuid, axis text, group_ids uuid[], rule_ids uuid[], evidence text, fresh boolean) ON COMMIT DROP;

  LOOP
    SELECT * INTO u FROM public.model_group_cursor c WHERE c.done_at IS NULL ORDER BY c.unit_no LIMIT 1;
    IF NOT FOUND THEN v_done := true; EXIT; END IF;
    -- at least one batch a call, then the budget decides
    EXIT WHEN v_batches > 0 AND clock_timestamp() - v_start > make_interval(secs => p_budget_ms / 1000.0);

    TRUNCATE mg_cand, mg_hit, mg_edge;
    v_units_no := NULL; v_names := NULL;

    IF u.kind = 'nomenclature' THEN
      IF u.ids IS NULL THEN
        -- cars the per-vehicle decode places in scope, whatever their title or family says
        SELECT coalesce(array_agg(vn.vehicle_id ORDER BY vn.vehicle_id), '{}') INTO u.ids
          FROM public.vehicle_nomenclature vn
         WHERE to_jsonb(vn) ->> 'decode_scope' = 'in' AND lower(to_jsonb(vn) ->> 'make') = u.make_l;
        UPDATE public.model_group_cursor SET ids = u.ids, expect = cardinality(u.ids) WHERE unit_no = u.unit_no;
      END IF;
      v_total := cardinality(u.ids);
      IF u.pos >= v_total THEN
        UPDATE public.model_group_cursor SET done_at = now(), ids = NULL WHERE unit_no = u.unit_no;
        CONTINUE;
      END IF;
      v_ids := u.ids[u.pos + 1 : u.pos + p_batch];
      INSERT INTO mg_cand
      SELECT v.id, u.brand, nm.family, lower(v.model), v.year, o.sold_amount, coalesce(v.is_for_sale, false), coalesce(v.is_public, false)
        FROM public.vehicles v
        LEFT JOIN public.mv_family_outcomes o ON o.vehicle_id = v.id
        LEFT JOIN public.mv_model_family_names nm ON nm.make_l = lower(v.make) AND nm.model_l = lower(v.model)
       WHERE v.id = ANY (v_ids) AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL;
      v_got := cardinality(v_ids);
    ELSIF u.expect > p_batch OR u.last_id IS NOT NULL THEN
      -- one large name, p_batch ids at a time in id order
      INSERT INTO mg_cand
      SELECT v.id, u.brand, u.family, lower(v.model), v.year, o.sold_amount, coalesce(v.is_for_sale, false), coalesce(v.is_public, false)
        FROM (SELECT x.id FROM public.vehicles x
               WHERE lower(x.make) = u.make_l AND lower(x.model) = u.model_l
                 AND x.id > coalesce(u.last_id, '00000000-0000-0000-0000-000000000000'::uuid)
               ORDER BY x.id LIMIT p_batch) pick
        JOIN public.vehicles v ON v.id = pick.id
        LEFT JOIN public.mv_family_outcomes o ON o.vehicle_id = v.id;
      GET DIAGNOSTICS v_got = ROW_COUNT;
      SELECT array_agg(c.id ORDER BY c.id) INTO v_ids FROM mg_cand c;
      v_names := ARRAY[u.model_l];
      IF v_got < p_batch THEN
        UPDATE public.model_group_cursor SET done_at = now() WHERE unit_no = u.unit_no;
      ELSE
        UPDATE public.model_group_cursor SET last_id = v_ids[cardinality(v_ids)] WHERE unit_no = u.unit_no;
      END IF;
      -- deleted and merged rows are read (they hold the position) but are not records
      DELETE FROM mg_cand c USING public.vehicles v WHERE v.id = c.id AND (v.deleted_at IS NOT NULL OR v.merged_into_vehicle_id IS NOT NULL);
      IF v_ids IS NULL THEN CONTINUE; END IF;
    ELSE
      -- several small names of one make, until their expected vehicles reach p_batch
      SELECT array_agg(z.unit_no), array_agg(z.model_l) INTO v_units_no, v_names
        FROM (SELECT c.unit_no, c.model_l, sum(greatest(c.expect, 1)) OVER (ORDER BY c.unit_no) AS run
                FROM public.model_group_cursor c
               WHERE c.done_at IS NULL AND c.kind = 'name' AND c.make_l = u.make_l AND c.brand = u.brand
                 AND c.expect <= p_batch AND c.last_id IS NULL AND c.unit_no >= u.unit_no AND c.unit_no < u.unit_no + 400) z
       WHERE z.run <= p_batch OR z.unit_no = u.unit_no;
      INSERT INTO mg_cand
      SELECT v.id, u.brand, c.family, lower(v.model), v.year, o.sold_amount, coalesce(v.is_for_sale, false), coalesce(v.is_public, false)
        FROM public.vehicles v
        JOIN public.model_group_cursor c ON c.unit_no = ANY (v_units_no) AND c.model_l = lower(v.model)
        LEFT JOIN public.mv_family_outcomes o ON o.vehicle_id = v.id
       WHERE lower(v.make) = u.make_l AND lower(v.model) = ANY (v_names)
         AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
       LIMIT p_batch * 4 + 1;
      GET DIAGNOSTICS v_got = ROW_COUNT;
      IF v_got > p_batch * 4 THEN
        -- the names hold far more vehicles than mv_model_family_names said: read them one at a time by id instead
        UPDATE public.model_group_cursor SET expect = p_batch + 1 WHERE unit_no = ANY (v_units_no);
        CONTINUE;
      END IF;
      SELECT array_agg(c.id) INTO v_ids FROM mg_cand c;
      UPDATE public.model_group_cursor SET done_at = now() WHERE unit_no = ANY (v_units_no);
      IF v_ids IS NULL THEN CONTINUE; END IF;
    END IF;

    v_batches := v_batches + 1;
    SELECT count(*) INTO n FROM mg_cand; v_seen := v_seen + n;

    -- an in-scope decode whose series or body is one a rule of the platform lists puts the car on the platform by
    -- itself: the title does not have to say truck
    INSERT INTO mg_hit
    SELECT DISTINCT ON (c.id, g.platform_id) c.id, g.platform_id, 'platform', g.platform_id, d.id, 'nomenclature'
      FROM mg_cand c
      JOIN public.vehicle_nomenclature vn ON vn.vehicle_id = c.id
      JOIN public.vehicle_decode_rules d ON d.rule_key = 'model_group_member' AND d.superseded_at IS NULL
       AND d.make = c.brand AND c.year BETWEEN d.year_min AND d.year_max
      JOIN public.model_groups g ON g.group_key = d.code AND g.axis IN ('series', 'body')
     WHERE to_jsonb(vn) ->> 'decode_scope' = 'in'
       AND NOT coalesce((to_jsonb(vn) -> 'conflicts') ?| ARRAY['year', 'make'], false)
       AND ((g.axis = 'series' AND vn.series IS NOT NULL
             AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(d.qualifiers -> 'series', '[]'::jsonb)) x WHERE lower(x) = lower(btrim(vn.series))))
         OR (g.axis = 'body' AND vn.body_designation IS NOT NULL
             AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(d.qualifiers -> 'body', '[]'::jsonb)) x WHERE lower(x) = lower(btrim(vn.body_designation)))))
     ORDER BY c.id, g.platform_id, d.id;

    -- platform rules first; every other axis is only asked of that platform's members.
    -- A rule has years: a car with no year gets no edge.
    FOR r IN
      SELECT d.id AS rule_id, g.id AS group_id, g.platform_id, g.axis, d.make, d.year_min, d.year_max,
             ARRAY(SELECT jsonb_array_elements_text(coalesce(d.qualifiers -> 'families', '[]'::jsonb))) AS families,
             d.qualifiers ->> 'name_pattern' AS name_pattern, d.qualifiers ->> 'name_require' AS name_require,
             d.qualifiers ->> 'name_exclude' AS name_exclude
        FROM public.vehicle_decode_rules d
        JOIN public.model_groups g ON g.group_key = d.code
       WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = u.brand
         AND d.year_min IS NOT NULL AND d.year_max IS NOT NULL
         AND (d.qualifiers ? 'families' OR d.qualifiers ? 'name_pattern')
       ORDER BY (g.axis = 'platform') DESC, d.id
    LOOP
      INSERT INTO mg_hit
      SELECT c.id, r.platform_id, r.axis, r.group_id, r.rule_id, 'name+year'
        FROM mg_cand c
       WHERE c.brand = r.make AND c.year BETWEEN r.year_min AND r.year_max AND c.model_l IS NOT NULL
         AND (c.family = ANY (r.families) OR (r.name_pattern IS NOT NULL AND c.model_l ~ r.name_pattern))
         AND (r.name_require IS NULL OR c.model_l ~ r.name_require)
         AND (r.name_exclude IS NULL OR c.model_l !~ r.name_exclude)
         AND (r.axis = 'platform' OR EXISTS (SELECT 1 FROM mg_hit h WHERE h.id = c.id
                                                AND h.platform_id = r.platform_id AND h.axis = 'platform'));
    END LOOP;

    -- vehicle_nomenclature (per-vehicle facts, written by its own lane) decides series and body when it has them
    INSERT INTO mg_hit
    SELECT c.id, g.platform_id, g.axis, g.id, d.id, 'nomenclature'
      FROM mg_cand c
      JOIN public.vehicle_nomenclature vn ON vn.vehicle_id = c.id
      JOIN public.vehicle_decode_rules d ON d.rule_key = 'model_group_member' AND d.superseded_at IS NULL
       AND d.make = c.brand AND c.year BETWEEN d.year_min AND d.year_max
      JOIN public.model_groups g ON g.group_key = d.code AND g.axis IN ('series', 'body')
     WHERE EXISTS (SELECT 1 FROM mg_hit h WHERE h.id = c.id AND h.platform_id = g.platform_id AND h.axis = 'platform')
       AND coalesce(to_jsonb(vn) ->> 'decode_scope', 'in') = 'in'
       AND NOT coalesce((to_jsonb(vn) -> 'conflicts') ?| ARRAY['year', 'make'], false)
       AND ((g.axis = 'series' AND vn.series IS NOT NULL
             AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(d.qualifiers -> 'series', '[]'::jsonb)) x WHERE lower(x) = lower(btrim(vn.series))))
         OR (g.axis = 'body' AND vn.body_designation IS NOT NULL
             AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(d.qualifiers -> 'body', '[]'::jsonb)) x WHERE lower(x) = lower(btrim(vn.body_designation)))));

    -- one row per car, platform and axis: nomenclature hits replace name hits on the same axis.
    -- fresh = this pass has not counted the car on this axis yet (a car is in one name unit and may be in a decode unit)
    INSERT INTO mg_edge
    SELECT h.id, h.platform_id, h.axis, array_agg(DISTINCT h.group_id), array_agg(DISTINCT h.rule_id), min(h.evidence),
           NOT EXISTS (SELECT 1 FROM public.model_group_members e WHERE e.vehicle_id = h.id AND e.platform_id = h.platform_id
                          AND e.axis = h.axis AND e.pass_no = v_pass)
      FROM mg_hit h
     WHERE h.evidence = 'nomenclature' OR h.axis = 'platform'   -- platform: evidence is name+year when the name says it too
        OR NOT EXISTS (SELECT 1 FROM mg_hit x WHERE x.id = h.id AND x.platform_id = h.platform_id
                          AND x.axis = h.axis AND x.evidence = 'nomenclature')
     GROUP BY h.id, h.platform_id, h.axis;

    DELETE FROM public.model_group_members e
     WHERE e.vehicle_id = ANY (v_ids)
       AND NOT EXISTS (SELECT 1 FROM mg_edge x WHERE x.id = e.vehicle_id AND x.platform_id = e.platform_id
                          AND x.axis = e.axis AND cardinality(x.group_ids) = 1);
    GET DIAGNOSTICS n = ROW_COUNT; v_deleted := v_deleted + n;
    INSERT INTO public.model_group_members AS e (group_id, vehicle_id, platform_id, axis, rule_id, evidence, pass_no)
    SELECT x.group_ids[1], x.id, x.platform_id, x.axis, x.rule_ids[1], x.evidence, v_pass
      FROM mg_edge x WHERE cardinality(x.group_ids) = 1
    ON CONFLICT (vehicle_id, platform_id, axis) DO UPDATE
      SET group_id = EXCLUDED.group_id, rule_id = EXCLUDED.rule_id, evidence = EXCLUDED.evidence, pass_no = EXCLUDED.pass_no,
          resolved_at = CASE WHEN e.group_id = EXCLUDED.group_id AND e.rule_id = EXCLUDED.rule_id THEN e.resolved_at ELSE now() END;
    GET DIAGNOSTICS n = ROW_COUNT; v_written := v_written + n;

    DELETE FROM public.model_group_conflicts k
     WHERE k.vehicle_id = ANY (v_ids)
       AND NOT EXISTS (SELECT 1 FROM mg_edge x WHERE x.id = k.vehicle_id AND x.platform_id = k.platform_id
                          AND x.axis = k.axis AND cardinality(x.group_ids) > 1);
    INSERT INTO public.model_group_conflicts AS k (vehicle_id, platform_id, axis, group_ids, rule_ids, pass_no)
    SELECT x.id, x.platform_id, x.axis, x.group_ids, x.rule_ids, v_pass FROM mg_edge x WHERE cardinality(x.group_ids) > 1
    ON CONFLICT (vehicle_id, platform_id, axis) DO UPDATE
      SET group_ids = EXCLUDED.group_ids, rule_ids = EXCLUDED.rule_ids, pass_no = EXCLUDED.pass_no, seen_at = now();
    GET DIAGNOSTICS n = ROW_COUNT; v_conflicts := v_conflicts + n;

    UPDATE public.model_group_market k
       SET next_records = k.next_records + a.records, next_public_records = k.next_public_records + a.public_records,
           next_vehicles = k.next_vehicles + a.records, next_sold = k.next_sold + a.sold, next_usd = k.next_usd + a.usd,
           next_for_sale = k.next_for_sale + a.for_sale
      FROM (SELECT x.group_ids[1] AS group_id, count(*) AS records, count(*) FILTER (WHERE c.is_public) AS public_records,
                   count(*) FILTER (WHERE c.sold_amount > 0) AS sold,
                   coalesce(sum(c.sold_amount) FILTER (WHERE c.sold_amount > 0), 0)::bigint AS usd,
                   count(*) FILTER (WHERE c.for_sale) AS for_sale
              FROM mg_edge x JOIN mg_cand c ON c.id = x.id
             WHERE cardinality(x.group_ids) = 1 AND x.fresh GROUP BY 1) a
     WHERE k.group_id = a.group_id;

    INSERT INTO public.model_group_families AS f (group_id, brand, family, pass_no, records, sold)
    SELECT x.group_ids[1], c.brand, coalesce(c.family, ''), v_pass, count(*), count(*) FILTER (WHERE c.sold_amount > 0)
      FROM mg_edge x JOIN mg_cand c ON c.id = x.id
     WHERE cardinality(x.group_ids) = 1 AND x.fresh
     GROUP BY 1, 2, 3
    ON CONFLICT (group_id, brand, family, pass_no) DO UPDATE SET records = f.records + EXCLUDED.records, sold = f.sold + EXCLUDED.sold;

    -- what each unit read and what became of it
    IF u.kind = 'nomenclature' THEN
      UPDATE public.model_group_cursor c
         SET pos = c.pos + v_got, vehicles = c.vehicles + s.read, platform_edges = c.platform_edges + s.plat,
             decode_only = c.decode_only + s.decode_only
        FROM (SELECT count(*) AS read,
                     count(*) FILTER (WHERE EXISTS (SELECT 1 FROM mg_edge x WHERE x.id = cc.id AND x.axis = 'platform' AND cardinality(x.group_ids) = 1)) AS plat,
                     count(*) FILTER (WHERE EXISTS (SELECT 1 FROM mg_edge x WHERE x.id = cc.id AND x.axis = 'platform' AND cardinality(x.group_ids) = 1
                                                       AND x.evidence = 'nomenclature')) AS decode_only
                FROM mg_cand cc) s
       WHERE c.unit_no = u.unit_no;
    ELSE
      UPDATE public.model_group_cursor c
         SET vehicles = c.vehicles + s.read, platform_edges = c.platform_edges + s.plat, no_year = c.no_year + s.no_year,
             excluded = c.excluded + s.excl, out_of_years = c.out_of_years + s.out_years
        FROM (SELECT cc.model_l, count(*) AS read,
                     count(*) FILTER (WHERE p.on_platform) AS plat,
                     count(*) FILTER (WHERE NOT p.on_platform AND cc.year IS NULL) AS no_year,
                     count(*) FILTER (WHERE NOT p.on_platform AND cc.year IS NOT NULL AND p.excluded) AS excl,
                     count(*) FILTER (WHERE NOT p.on_platform AND cc.year IS NOT NULL AND NOT p.excluded AND NOT p.in_years) AS out_years
                FROM mg_cand cc
               CROSS JOIN LATERAL (
                 SELECT EXISTS (SELECT 1 FROM mg_edge x WHERE x.id = cc.id AND x.axis = 'platform' AND cardinality(x.group_ids) = 1) AS on_platform,
                        EXISTS (SELECT 1 FROM public.vehicle_decode_rules d JOIN public.model_groups g ON g.group_key = d.code AND g.axis = 'platform'
                                 WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = cc.brand
                                   AND d.qualifiers ? 'name_exclude' AND cc.model_l ~ (d.qualifiers ->> 'name_exclude')) AS excluded,
                        EXISTS (SELECT 1 FROM public.vehicle_decode_rules d JOIN public.model_groups g ON g.group_key = d.code AND g.axis = 'platform'
                                 WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = cc.brand
                                   AND cc.year >= coalesce(g.year_from, cc.year) AND cc.year <= coalesce(g.year_to, cc.year)) AS in_years) p
               GROUP BY cc.model_l) s
       WHERE c.kind = 'name' AND c.make_l = u.make_l AND c.model_l = s.model_l;
    END IF;
  END LOOP;

  IF v_done THEN
    -- end of the pass: what it did not see goes, sums publish, coverage and the search rows are rewritten
    DELETE FROM public.model_group_members e WHERE e.pass_no < v_pass;
    GET DIAGNOSTICS n = ROW_COUNT; v_deleted := v_deleted + n;
    DELETE FROM public.model_group_conflicts k WHERE k.pass_no < v_pass;
    DELETE FROM public.model_group_families f WHERE f.pass_no < v_pass;
    UPDATE public.model_group_market
       SET records = next_records, public_records = next_public_records, vehicles = next_vehicles, sold = next_sold, usd = next_usd,
           for_sale = next_for_sale, as_of = now(),
           next_records = 0, next_public_records = 0, next_vehicles = 0, next_sold = 0, next_usd = 0, next_for_sale = 0;
    DELETE FROM public.model_group_coverage;
    INSERT INTO public.model_group_coverage (platform_id, brand, names, expected, records_read, on_platform, excluded, no_year,
                                             out_of_years, unresolved, by_decode_only, pass_no)
    SELECT p.id, c.brand, count(*) FILTER (WHERE c.kind = 'name'), coalesce(sum(c.expect) FILTER (WHERE c.kind = 'name'), 0),
           coalesce(sum(c.vehicles) FILTER (WHERE c.kind = 'name'), 0),
           coalesce(sum(c.platform_edges) FILTER (WHERE c.kind = 'name'), 0), coalesce(sum(c.excluded), 0), coalesce(sum(c.no_year), 0),
           coalesce(sum(c.out_of_years), 0),
           coalesce(sum(c.vehicles - c.platform_edges - c.excluded - c.no_year - c.out_of_years) FILTER (WHERE c.kind = 'name'), 0),
           coalesce(sum(c.decode_only), 0), v_pass
      FROM public.model_group_cursor c
      JOIN (SELECT DISTINCT d.make, g.platform_id AS id FROM public.vehicle_decode_rules d JOIN public.model_groups g ON g.group_key = d.code
             WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL) p ON p.make = c.brand
     GROUP BY p.id, c.brand;
    PERFORM public.model_group_suggest_refresh();
    UPDATE public.model_group_cursor SET finalized_at = now();
  END IF;

  RETURN jsonb_build_object('pass', v_pass, 'batches', v_batches, 'vehicles', v_seen,
                            'edges_written', v_written, 'edges_deleted', v_deleted, 'conflicts', v_conflicts,
                            'pass_done', v_done, 'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
END;
$function$;


COMMIT;
