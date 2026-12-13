-- Model groups: a model name belongs to several sets on different axes, and a reader picks the axis.
--
-- Owner, 2026-12-13: "a puddle and an ocean are both bodies of water, understanding model nomenclature will resolve a
-- lot of mix up data. its why trucks and c10s and v10s and blazers or pickups suburbans all belong together in some
-- ways but not all."
--
-- mv_family_market holds Chevrolet C10, K10, Silverado, Pickup, 3100, K5 Blazer, Suburban and Tahoe as flat siblings,
-- and canonical_models gives each family one series, one generation and one platform. This adds:
--   model_groups          a set of cars on one axis (platform | generation | series | body | line), across makes
--                         (Chevrolet and GMC share a group); every group names its platform. Drive, weight class,
--                         cab, bed and trim are per-vehicle facts in vehicle_nomenclature, not groups.
--   vehicle_decode_rules  rule_key 'model_group_member': make, code = group_key, year_min..year_max, cited,
--                         qualifiers {families, name_pattern, name_require, name_exclude, series, body}:
--                         (family in families OR name ~ name_pattern) AND name ~ name_require AND name !~ name_exclude;
--                         series / body are the vehicle_nomenclature values that mean this group
--   model_group_members   the edges: at most one group per (vehicle, platform, axis), so a sum over a platform's
--                         generations or bodies never counts a car twice
--   model_group_conflicts a car whose rules name two groups on one axis: no edge there, one row here
--   model_group_resolve() the only writer. A pass walks mv_family_outcomes by its (brand, family_id) index, only
--                         the families the rules name plus the make's no-family cars, 300 cars at a time, one rule
--                         per statement, 3 s a call, position kept in model_group_cursor; one pass a day or
--                         when a rule changes. Cron
--                         model-group-resolve at :07 :21 :37 :51, 30 s limit, yields to closing auctions.
--                         vehicle_nomenclature (series, body_designation) decides series and body ahead of the
--                         name; a car with no year gets no edge.
--   model_group_market    one row per group: cars, sold, dollars; summed during the pass, published at its end
--   model_group_rows()    the reader for map and search (two small tables)
-- First case: GM full-size trucks 1947-2006 (platform gm_ck). Family tiles, mv_family_market and canonical_models are
-- not changed. No index on an existing table. No resolve runs inside this migration.

BEGIN;

SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.model_groups (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  group_key   text NOT NULL UNIQUE CHECK (group_key ~ '^[a-z][a-z0-9_]*$'),
  platform_id uuid NOT NULL,
  maker       text NOT NULL,
  axis        text NOT NULL CHECK (axis IN ('platform', 'generation', 'series', 'body', 'line')),
  label       text NOT NULL,
  year_from   integer,
  year_to     integer,
  created_at  timestamptz NOT NULL DEFAULT now(),
  CHECK (year_from IS NULL OR year_to IS NULL OR year_from <= year_to),
  CHECK ((axis = 'platform') = (platform_id = id)),
  UNIQUE (id, platform_id, axis),
  FOREIGN KEY (platform_id) REFERENCES public.model_groups (id) DEFERRABLE INITIALLY DEFERRED
);
COMMENT ON TABLE public.model_groups IS
  'A set of cars on one axis (platform, generation, series, body, line). A car can be in many groups; membership rules are vehicle_decode_rules rows with rule_key model_group_member and code = group_key.';

CREATE TABLE IF NOT EXISTS public.model_group_members (
  group_id    uuid NOT NULL,
  -- guardrail-allow(center-key-fk): model_group_members.vehicle_id: keyed to vehicles(id) by the ALTER TABLE at the end of this file, with short lock waits
  vehicle_id  uuid NOT NULL,
  platform_id uuid NOT NULL,
  axis        text NOT NULL,
  rule_id     uuid NOT NULL REFERENCES public.vehicle_decode_rules (id),
  evidence    text NOT NULL CHECK (evidence IN ('nomenclature', 'name+year')),
  pass_no     integer NOT NULL,
  resolved_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (vehicle_id, platform_id, axis),
  FOREIGN KEY (group_id, platform_id, axis) REFERENCES public.model_groups (id, platform_id, axis) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS model_group_members_group_idx ON public.model_group_members (group_id);
COMMENT ON TABLE public.model_group_members IS
  'Vehicle -> model group edges. Written only by model_group_resolve(). At most one group per vehicle, platform and axis; pass_no is the resolver pass that last saw the edge.';

-- Rules that disagree: the car gets no edge on that axis and one row here, so the rule can be fixed.
CREATE TABLE IF NOT EXISTS public.model_group_conflicts (
  -- guardrail-allow(center-key-fk): model_group_conflicts.vehicle_id: keyed to vehicles(id) by the ALTER TABLE at the end of this file, with short lock waits
  vehicle_id  uuid NOT NULL,
  platform_id uuid NOT NULL REFERENCES public.model_groups (id) ON DELETE CASCADE,
  axis        text NOT NULL,
  group_ids   uuid[] NOT NULL,
  rule_ids    uuid[] NOT NULL,
  pass_no     integer NOT NULL,
  seen_at     timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (vehicle_id, platform_id, axis)
);
COMMENT ON TABLE public.model_group_conflicts IS
  'A car whose model_group_member rules name more than one group on an axis. It has no edge on that axis until the rules agree. Written only by model_group_resolve().';

CREATE TABLE IF NOT EXISTS public.model_group_market (
  group_id      uuid PRIMARY KEY REFERENCES public.model_groups (id) ON DELETE CASCADE,
  vehicles      bigint NOT NULL DEFAULT 0,
  sold          bigint NOT NULL DEFAULT 0,
  usd           bigint NOT NULL DEFAULT 0,
  as_of         timestamptz,
  next_vehicles bigint NOT NULL DEFAULT 0,
  next_sold     bigint NOT NULL DEFAULT 0,
  next_usd      bigint NOT NULL DEFAULT 0
);
COMMENT ON TABLE public.model_group_market IS
  'Per model group: cars with an edge that are in mv_family_outcomes (one row per car there), how many sold (sold_amount > 0) and the dollars. next_* are the running sums of the pass in progress; they become the published columns when the pass ends. Written only by model_group_resolve().';

-- The walk of one resolver pass: one row per make and family the rules can reach. The rows of a finished pass stay
-- until the next one starts, so what each family resolved to is a read of this table.
-- guardrail-allow(center-key-fk): model_group_cursor.ids: the unit's vehicle ids as read once from mv_family_outcomes, a work list for this pass, not links; a car deleted meanwhile is simply not found when its batch is read.
CREATE TABLE IF NOT EXISTS public.model_group_cursor (
  unit_no        integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  pass_no        integer NOT NULL,
  brand          text NOT NULL,
  kind           text NOT NULL DEFAULT 'family' CHECK (kind IN ('family', 'nomenclature')),
  family_id      uuid,
  family         text,
  ids            uuid[],
  pos            integer NOT NULL DEFAULT 0,
  vehicles       integer NOT NULL DEFAULT 0,
  platform_edges integer NOT NULL DEFAULT 0,
  started_at     timestamptz NOT NULL DEFAULT now(),
  done_at        timestamptz,
  finalized_at   timestamptz
);
COMMENT ON TABLE public.model_group_cursor IS
  'Resolver walk state: the units of the latest pass of model_group_resolve(): kind family = a make and family (family NULL = the make''s no-family cars), kind nomenclature = the make''s cars with an in-scope vehicle_nomenclature decode. ids = the unit''s vehicle ids read once, pos = how many are resolved, vehicles = cars read, platform_edges = cars that got a platform edge. finalized_at is set on every row when the pass has published.';

ALTER TABLE public.model_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.model_group_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.model_group_conflicts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.model_group_market ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.model_group_cursor ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS model_groups_read ON public.model_groups;
CREATE POLICY model_groups_read ON public.model_groups FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS model_group_members_read ON public.model_group_members;
CREATE POLICY model_group_members_read ON public.model_group_members FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS model_group_market_read ON public.model_group_market;
CREATE POLICY model_group_market_read ON public.model_group_market FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON public.model_groups, public.model_group_members, public.model_group_market TO anon, authenticated;
GRANT SELECT ON public.model_groups, public.model_group_members, public.model_group_market, public.model_group_conflicts, public.model_group_cursor TO service_role;

-- Groups: GM full-size trucks.
WITH p AS (
  INSERT INTO public.model_groups (id, group_key, platform_id, maker, axis, label, year_from, year_to)
  SELECT x.id, 'gm_ck', x.id, 'General Motors', 'platform', 'GM full-size trucks (C/K and predecessors)', 1947, 2006
    FROM (SELECT gen_random_uuid() AS id) x
   WHERE NOT EXISTS (SELECT 1 FROM public.model_groups WHERE group_key = 'gm_ck')
  RETURNING id
), plat AS (
  SELECT id FROM p UNION ALL SELECT id FROM public.model_groups WHERE group_key = 'gm_ck'
)
INSERT INTO public.model_groups (group_key, platform_id, maker, axis, label, year_from, year_to)
SELECT g.group_key, plat.id, 'General Motors', g.axis, g.label, g.year_from, g.year_to
  FROM (VALUES
  ('gm_ck', 'platform', 'GM full-size trucks (C/K and predecessors)', 1947, 2006),
  ('gm_ck_advance_design', 'generation', 'Advance Design 1947-55', 1947, 1955),
  ('gm_ck_task_force', 'generation', 'Task Force 1955-59', 1955, 1959),
  ('gm_ck_gen1', 'generation', 'C/K 1960-66', 1960, 1966),
  ('gm_ck_gen2', 'generation', 'C/K 1967-72', 1967, 1972),
  ('gm_ck_gen3', 'generation', 'C/K 1973-87 (R/V to 1991)', 1973, 1991),
  ('gm_ck_gmt400', 'generation', 'GMT400 1988-2000', 1988, 2000),
  ('gm_ck_gmt800', 'generation', 'GMT800 1999-2006', 1999, 2006),
  ('gm_ck_body_pickup', 'body', 'Pickup', NULL, NULL),
  ('gm_ck_body_blazer', 'body', 'Blazer / Jimmy / Tahoe / Yukon', 1969, 2006),
  ('gm_ck_body_suburban', 'body', 'Suburban / Yukon XL', NULL, NULL),
  ('gm_ck_body_panel', 'body', 'Panel', NULL, NULL),
  ('gm_ck_body_chassis_cab', 'body', 'Chassis cab', NULL, NULL),
  ('gm_ck_series_3100', 'series', '3100 (half-ton)', 1947, 1959),
  ('gm_ck_series_3600', 'series', '3600 (three-quarter-ton)', 1947, 1959),
  ('gm_ck_series_3800', 'series', '3800 (one-ton)', 1947, 1959),
  ('gm_ck_series_c10', 'series', 'C10 / R10 (half-ton 2WD)', 1960, 1991),
  ('gm_ck_series_k10', 'series', 'K10 / V10 (half-ton 4WD)', 1960, 1991),
  ('gm_ck_series_c20', 'series', 'C20 / R20 (three-quarter-ton 2WD)', 1960, 1991),
  ('gm_ck_series_k20', 'series', 'K20 / V20 (three-quarter-ton 4WD)', 1960, 1991),
  ('gm_ck_series_c30', 'series', 'C30 / R30 (one-ton 2WD)', 1960, 1991),
  ('gm_ck_series_k30', 'series', 'K30 / V30 (one-ton 4WD)', 1977, 1991),
  ('gm_ck_series_c1500', 'series', 'C1500', 1988, 2000),
  ('gm_ck_series_k1500', 'series', 'K1500', 1988, 2000),
  ('gm_ck_series_c2500', 'series', 'C2500', 1988, 2000),
  ('gm_ck_series_k2500', 'series', 'K2500', 1988, 2000),
  ('gm_ck_series_c3500', 'series', 'C3500', 1988, 2002),
  ('gm_ck_series_k3500', 'series', 'K3500', 1988, 2000),
  ('gm_ck_line_apache', 'line', 'Apache 1958-61', 1958, 1961),
  ('gm_ck_line_cameo', 'line', 'Cameo Carrier 1955-58', 1955, 1958)
  ) AS g(group_key, axis, label, year_from, year_to)
 CROSS JOIN plat
 WHERE g.axis <> 'platform'
ON CONFLICT (group_key) DO NOTHING;

-- Membership rules, cited. Inserted once (a rule is identified by make, group, years and qualifiers).
INSERT INTO public.vehicle_decode_rules
  (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url, citation_title, citation_locator, cited_on, citation_class)
SELECT 'model_group_member', r.make, r.code, r.year_min, r.year_max, r.qualifiers, r.value, r.url, r.title, r.locator, DATE '2026-12-13', 'web_reference'
  FROM (VALUES
  ('Chevrolet', 'gm_ck', 1960, 2002, '{"families": ["C10", "C20", "C30", "K10", "K20", "K30", "C1500", "C2500", "C3500", "K1500", "K2500", "K3500", "K5 Blazer", "GMT-400"]}'::jsonb, '{"quoted": "\"C\" denoted two-wheel drive, while \"K\" denoted four-wheel drive"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'infobox; lead'),
  ('GMC', 'gm_ck', 1960, 2002, '{"families": ["C10", "C20", "C30", "K10", "K20", "K30", "C1500", "C2500", "C3500", "K1500", "K2500", "K3500", "K5 Blazer", "GMT-400"]}'::jsonb, '{"quoted": "\"C\" denoted two-wheel drive, while \"K\" denoted four-wheel drive"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'infobox; lead'),
  ('Chevrolet', 'gm_ck', 1947, 1959, '{"families": ["3100", "3600", "3800", "Apache", "Cameo"]}'::jsonb, '{"quoted": "until March 25, 1955, when the Task Force Series trucks replaced the Advance-Design model"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('GMC', 'gm_ck', 1947, 1959, '{"families": ["3100", "3600", "3800", "Apache", "Cameo"]}'::jsonb, '{"quoted": "until March 25, 1955, when the Task Force Series trucks replaced the Advance-Design model"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck', 1958, 1961, '{"families": ["Apache"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'History'),
  ('GMC', 'gm_ck', 1958, 1961, '{"families": ["Apache"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck', 1947, 2006, '{"families": ["Suburban", "Pickup", "Silverado", "Sierra", "3500"], "name_exclude": "\\m(?:s[- ]?1[05]|luv|el camino|caballero|motor ?home|coe|cab[- ]over|c[4-9]0|c[4-8]|[4-9]500|kodiak|topkick|syclone|typhoon|sonoma|sprint|van|bus|corvette|trailblazer|envoy|tracker|avalanche|ssr|hummer|canyon|colorado)\\M"}'::jsonb, '{"quoted": "The GMT800 Silverado/Sierra 1500 and 2500 pickup trucks were released in August 1998 as 1999 models"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('GMC', 'gm_ck', 1947, 2006, '{"families": ["Suburban", "Pickup", "Silverado", "Sierra", "3500"], "name_exclude": "\\m(?:s[- ]?1[05]|luv|el camino|caballero|motor ?home|coe|cab[- ]over|c[4-9]0|c[4-8]|[4-9]500|kodiak|topkick|syclone|typhoon|sonoma|sprint|van|bus|corvette|trailblazer|envoy|tracker|avalanche|ssr|hummer|canyon|colorado)\\M"}'::jsonb, '{"quoted": "The GMT800 Silverado/Sierra 1500 and 2500 pickup trucks were released in August 1998 as 1999 models"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck', 1992, 2006, '{"families": ["Tahoe", "Yukon", "Yukon XL"]}'::jsonb, '{"quoted": "renaming the GMT400 Chevrolet Blazer as the Chevrolet Tahoe"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet K5 Blazer, Wikipedia', 'Third generation (GMT400; 1992-1994)'),
  ('GMC', 'gm_ck', 1992, 2006, '{"families": ["Tahoe", "Yukon", "Yukon XL"]}'::jsonb, '{"quoted": "renaming the GMT400 Chevrolet Blazer as the Chevrolet Tahoe"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet K5 Blazer, Wikipedia', 'Third generation (GMT400; 1992-1994)'),
  ('Chevrolet', 'gm_ck', 1969, 1982, '{"families": ["Blazer", "Jimmy"], "name_exclude": "\\m(?:s[- ]?1[05]|luv|el camino|caballero|motor ?home|coe|cab[- ]over|c[4-9]0|c[4-8]|[4-9]500|kodiak|topkick|syclone|typhoon|sonoma|sprint|van|bus|corvette|trailblazer|envoy|tracker|avalanche|ssr|hummer|canyon|colorado)\\M"}'::jsonb, '{"quoted": "marketed by Chevrolet from the 1969 to 1994 model years"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet K5 Blazer, Wikipedia', 'lead'),
  ('GMC', 'gm_ck', 1969, 1982, '{"families": ["Blazer", "Jimmy"], "name_exclude": "\\m(?:s[- ]?1[05]|luv|el camino|caballero|motor ?home|coe|cab[- ]over|c[4-9]0|c[4-8]|[4-9]500|kodiak|topkick|syclone|typhoon|sonoma|sprint|van|bus|corvette|trailblazer|envoy|tracker|avalanche|ssr|hummer|canyon|colorado)\\M"}'::jsonb, '{"quoted": "marketed by Chevrolet from the 1969 to 1994 model years"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet K5 Blazer, Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck', 1983, 1994, '{"families": ["Blazer", "Jimmy"], "name_require": "\\m(?:k[- ]?5|full[- ]?size|v[- ]?(?:10|1500)|v[- ]?jimmy)\\M", "name_exclude": "\\m(?:s[- ]?1[05]|luv|el camino|caballero|motor ?home|coe|cab[- ]over|c[4-9]0|c[4-8]|[4-9]500|kodiak|topkick|syclone|typhoon|sonoma|sprint|van|bus|corvette|trailblazer|envoy|tracker|avalanche|ssr|hummer|canyon|colorado)\\M"}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet K5 Blazer, Wikipedia', 'lead'),
  ('GMC', 'gm_ck', 1983, 1994, '{"families": ["Blazer", "Jimmy"], "name_require": "\\m(?:k[- ]?5|full[- ]?size|v[- ]?(?:10|1500)|v[- ]?jimmy)\\M", "name_exclude": "\\m(?:s[- ]?1[05]|luv|el camino|caballero|motor ?home|coe|cab[- ]over|c[4-9]0|c[4-8]|[4-9]500|kodiak|topkick|syclone|typhoon|sonoma|sprint|van|bus|corvette|trailblazer|envoy|tracker|avalanche|ssr|hummer|canyon|colorado)\\M"}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet K5 Blazer, Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck', 1960, 2000, '{"name_pattern": "\\m(?:[ckrv][- /]?(?:10|15|20|25|30|35|1500|2500|3500)|c/k)\\M|\\m(?:cheyenne|scottsdale|custom deluxe|sierra grande|high sierra|sierra classic|stepside|fleetside|squarebody|big ?10)\\M", "name_exclude": "\\m(?:s[- ]?1[05]|luv|el camino|caballero|motor ?home|coe|cab[- ]over|c[4-9]0|c[4-8]|[4-9]500|kodiak|topkick|syclone|typhoon|sonoma|sprint|van|bus|corvette|trailblazer|envoy|tracker|avalanche|ssr|hummer|canyon|colorado)\\M"}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('GMC', 'gm_ck', 1960, 2000, '{"name_pattern": "\\m(?:[ckrv][- /]?(?:10|15|20|25|30|35|1500|2500|3500)|c/k)\\M|\\m(?:cheyenne|scottsdale|custom deluxe|sierra grande|high sierra|sierra classic|stepside|fleetside|squarebody|big ?10)\\M", "name_exclude": "\\m(?:s[- ]?1[05]|luv|el camino|caballero|motor ?home|coe|cab[- ]over|c[4-9]0|c[4-8]|[4-9]500|kodiak|topkick|syclone|typhoon|sonoma|sprint|van|bus|corvette|trailblazer|envoy|tracker|avalanche|ssr|hummer|canyon|colorado)\\M"}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('Chevrolet', 'gm_ck', 1990, 1993, '{"families": ["454 SS"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck', 1990, 1993, '{"families": ["454 SS"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_advance_design', 1947, 1954, '{"name_pattern": "."}'::jsonb, '{"quoted": "Production 1947-1955"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_advance_design', 1947, 1954, '{"name_pattern": "."}'::jsonb, '{"quoted": "Production 1947-1955"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_task_force', 1956, 1959, '{"name_pattern": "."}'::jsonb, '{"quoted": "Production 1955-1959"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_task_force', 1956, 1959, '{"name_pattern": "."}'::jsonb, '{"quoted": "Production 1955-1959"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_gen1', 1960, 1966, '{"name_pattern": "."}'::jsonb, '{"quoted": "Launched in the fall of 1959 as a 1960 model"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'First generation (1960-1966)'),
  ('GMC', 'gm_ck_gen1', 1960, 1966, '{"name_pattern": "."}'::jsonb, '{"quoted": "Launched in the fall of 1959 as a 1960 model"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'First generation (1960-1966)'),
  ('Chevrolet', 'gm_ck_gen2', 1967, 1972, '{"name_pattern": "."}'::jsonb, '{"quoted": "The second-generation C/K was introduced for the 1967 model year"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'Second generation (1967-1972)'),
  ('GMC', 'gm_ck_gen2', 1967, 1972, '{"name_pattern": "."}'::jsonb, '{"quoted": "The second-generation C/K was introduced for the 1967 model year"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'Second generation (1967-1972)'),
  ('Chevrolet', 'gm_ck_gen3', 1973, 1987, '{"name_pattern": "."}'::jsonb, '{"quoted": "manufactured by General Motors from the 1973 to 1991 model years"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_gen3', 1973, 1987, '{"name_pattern": "."}'::jsonb, '{"quoted": "manufactured by General Motors from the 1973 to 1991 model years"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_gen3', 1988, 1991, '{"families": ["K5 Blazer", "Suburban", "Blazer", "Jimmy"], "name_pattern": "\\m[rv][- /]?(?:10|20|30|1500|2500|3500)\\M"}'::jsonb, '{"quoted": "the K5 Blazer, Suburban, and crew-cab trucks retained the earlier platform until 1991"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet K5 Blazer, Wikipedia', 'Second generation'),
  ('GMC', 'gm_ck_gen3', 1988, 1991, '{"families": ["K5 Blazer", "Suburban", "Blazer", "Jimmy"], "name_pattern": "\\m[rv][- /]?(?:10|20|30|1500|2500|3500)\\M"}'::jsonb, '{"quoted": "the K5 Blazer, Suburban, and crew-cab trucks retained the earlier platform until 1991"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet K5 Blazer, Wikipedia', 'Second generation'),
  ('Chevrolet', 'gm_ck_gmt400', 1988, 1991, '{"families": ["GMT-400", "454 SS"], "name_pattern": "\\m[ck][- /]?(?:1500|2500|3500)\\M"}'::jsonb, '{"quoted": "from the 1988 to the 2002 model years"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_gmt400', 1988, 1991, '{"families": ["GMT-400", "454 SS"], "name_pattern": "\\m[ck][- /]?(?:1500|2500|3500)\\M"}'::jsonb, '{"quoted": "from the 1988 to the 2002 model years"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_gmt400', 1992, 1998, '{"name_pattern": "."}'::jsonb, '{"quoted": "Model years 1988-2000 (standard/extended cab); 1992-2000 (crew cab)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_gmt400', 1992, 1998, '{"name_pattern": "."}'::jsonb, '{"quoted": "Model years 1988-2000 (standard/extended cab); 1992-2000 (crew cab)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_gmt400', 1999, 1999, '{"families": ["Tahoe", "Yukon", "Suburban"], "name_pattern": "\\m[ck][- /]?(?:1500|2500|3500)\\M", "name_exclude": "\\m(?:silverado|sierra)\\M"}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_gmt400', 1999, 1999, '{"families": ["Tahoe", "Yukon", "Suburban"], "name_pattern": "\\m[ck][- /]?(?:1500|2500|3500)\\M", "name_exclude": "\\m(?:silverado|sierra)\\M"}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_gmt400', 2000, 2000, '{"name_pattern": "\\m[ck][- /]?(?:2500|3500)\\M", "name_exclude": "\\m(?:silverado|sierra|tahoe|yukon|suburban)\\M"}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'infobox'),
  ('GMC', 'gm_ck_gmt400', 2000, 2000, '{"name_pattern": "\\m[ck][- /]?(?:2500|3500)\\M", "name_exclude": "\\m(?:silverado|sierra|tahoe|yukon|suburban)\\M"}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'infobox'),
  ('Chevrolet', 'gm_ck_gmt800', 1999, 2006, '{"families": ["Silverado", "Sierra"], "name_exclude": "\\mclassic\\M"}'::jsonb, '{"quoted": "The GMT800 Silverado/Sierra 1500 and 2500 pickup trucks were released in August 1998 as 1999 models"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('GMC', 'gm_ck_gmt800', 1999, 2006, '{"families": ["Silverado", "Sierra"], "name_exclude": "\\mclassic\\M"}'::jsonb, '{"quoted": "The GMT800 Silverado/Sierra 1500 and 2500 pickup trucks were released in August 1998 as 1999 models"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck_gmt800', 2000, 2006, '{"families": ["Tahoe", "Yukon", "Yukon XL", "Suburban"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('GMC', 'gm_ck_gmt800', 2000, 2006, '{"families": ["Tahoe", "Yukon", "Yukon XL", "Suburban"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck_body_blazer', 1969, 2006, '{"families": ["K5 Blazer", "Blazer", "Jimmy", "Tahoe", "Yukon"], "name_exclude": "\\m(?:xl|suburban)\\M", "body": ["blazer", "utility", "utility_4dr"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet K5 Blazer, Wikipedia', 'lead'),
  ('GMC', 'gm_ck_body_blazer', 1969, 2006, '{"families": ["K5 Blazer", "Blazer", "Jimmy", "Tahoe", "Yukon"], "name_exclude": "\\m(?:xl|suburban)\\M", "body": ["blazer", "utility", "utility_4dr"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Chevrolet K5 Blazer, Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_body_suburban', 1947, 2006, '{"families": ["Suburban", "Yukon XL"], "name_pattern": "\\m(?:suburban|carryall)\\M", "body": ["suburban"]}'::jsonb, '{"quoted": "the Rounded-Line Suburban was produced through the 1991 model year"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Chevrolet/GMC Suburban (1973-1991)'),
  ('GMC', 'gm_ck_body_suburban', 1947, 2006, '{"families": ["Suburban", "Yukon XL"], "name_pattern": "\\m(?:suburban|carryall)\\M", "body": ["suburban"]}'::jsonb, '{"quoted": "the Rounded-Line Suburban was produced through the 1991 model year"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Chevrolet/GMC Suburban (1973-1991)'),
  ('Chevrolet', 'gm_ck_body_panel', 1947, 1970, '{"name_pattern": "\\mpanel\\M", "name_exclude": "\\msuburban\\M", "body": ["panel"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('GMC', 'gm_ck_body_panel', 1947, 1970, '{"name_pattern": "\\mpanel\\M", "name_exclude": "\\msuburban\\M", "body": ["panel"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_body_chassis_cab', 1947, 2006, '{"name_pattern": "\\m(?:chassis[- ]cab|cab (?:and|&) chassis|flatbed|stake ?bed|dump|wrecker|tow truck)\\M", "body": ["chassis-cab", "chassis_cab", "chassis_cowl", "stake"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_body_chassis_cab', 1947, 2006, '{"name_pattern": "\\m(?:chassis[- ]cab|cab (?:and|&) chassis|flatbed|stake ?bed|dump|wrecker|tow truck)\\M", "body": ["chassis-cab", "chassis_cab", "chassis_cowl", "stake"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_body_pickup', 1947, 2006, '{"families": ["C10", "C20", "C30", "K10", "K20", "K30", "C1500", "C2500", "C3500", "K1500", "K2500", "K3500", "3100", "3600", "3800", "Apache", "Cameo", "Pickup", "454 SS"], "name_pattern": "\\m(?:pickup|pick-up|stepside|fleetside|short ?bed|long ?bed|longbed|shortbed|dually)\\M", "name_exclude": "\\m(?:blazer|jimmy|suburban|carryall|panel|tahoe|yukon|chassis[- ]cab|cab (?:and|&) chassis|flatbed|stake ?bed|dump|wrecker|tow truck)\\M", "body": ["pickup"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('GMC', 'gm_ck_body_pickup', 1947, 2006, '{"families": ["C10", "C20", "C30", "K10", "K20", "K30", "C1500", "C2500", "C3500", "K1500", "K2500", "K3500", "3100", "3600", "3800", "Apache", "Cameo", "Pickup", "454 SS"], "name_pattern": "\\m(?:pickup|pick-up|stepside|fleetside|short ?bed|long ?bed|longbed|shortbed|dually)\\M", "name_exclude": "\\m(?:blazer|jimmy|suburban|carryall|panel|tahoe|yukon|chassis[- ]cab|cab (?:and|&) chassis|flatbed|stake ?bed|dump|wrecker|tow truck)\\M", "body": ["pickup"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K', 'Chevrolet C/K, Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_c10', 1960, 1988, '{"name_pattern": "\\m[cr][- /]?10\\M", "series": ["C10", "R10"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('GMC', 'gm_ck_series_c10', 1967, 1987, '{"name_pattern": "\\mc[- /]?(?:1500|15)\\M", "series": ["C1500"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('Chevrolet', 'gm_ck_series_c10', 1989, 1991, '{"name_pattern": "\\mr[- /]?(?:1500)\\M", "series": ["R1500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_c10', 1989, 1991, '{"name_pattern": "\\mr[- /]?(?:1500)\\M", "series": ["R1500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_c1500', 1988, 2000, '{"name_pattern": "\\mc[- /]?1500\\M", "series": ["C1500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_c1500', 1988, 2000, '{"name_pattern": "\\mc[- /]?1500\\M", "series": ["C1500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_c20', 1960, 1988, '{"name_pattern": "\\m[cr][- /]?20\\M", "series": ["C20", "R20"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('GMC', 'gm_ck_series_c20', 1967, 1987, '{"name_pattern": "\\mc[- /]?(?:2500|25)\\M", "series": ["C2500"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('Chevrolet', 'gm_ck_series_c20', 1989, 1991, '{"name_pattern": "\\mr[- /]?(?:2500)\\M", "series": ["R2500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_c20', 1989, 1991, '{"name_pattern": "\\mr[- /]?(?:2500)\\M", "series": ["R2500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_c2500', 1988, 2000, '{"name_pattern": "\\mc[- /]?2500\\M", "series": ["C2500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_c2500', 1988, 2000, '{"name_pattern": "\\mc[- /]?2500\\M", "series": ["C2500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_c30', 1960, 1988, '{"name_pattern": "\\m[cr][- /]?30\\M", "series": ["C30", "R30"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('GMC', 'gm_ck_series_c30', 1967, 1987, '{"name_pattern": "\\mc[- /]?(?:3500|35)\\M", "series": ["C3500"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('Chevrolet', 'gm_ck_series_c30', 1989, 1991, '{"name_pattern": "\\mr[- /]?(?:3500)\\M", "series": ["R3500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_c30', 1989, 1991, '{"name_pattern": "\\mr[- /]?(?:3500)\\M", "series": ["R3500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_c3500', 1988, 2002, '{"name_pattern": "\\mc[- /]?3500\\M", "series": ["C3500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_c3500', 1988, 2002, '{"name_pattern": "\\mc[- /]?3500\\M", "series": ["C3500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_k10', 1960, 1988, '{"name_pattern": "\\m[kv][- /]?10\\M", "series": ["K10", "V10"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('GMC', 'gm_ck_series_k10', 1967, 1987, '{"name_pattern": "\\mk[- /]?(?:1500|15)\\M", "series": ["K1500"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('Chevrolet', 'gm_ck_series_k10', 1989, 1991, '{"name_pattern": "\\mv[- /]?(?:1500)\\M", "series": ["V1500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_k10', 1989, 1991, '{"name_pattern": "\\mv[- /]?(?:1500)\\M", "series": ["V1500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_k1500', 1988, 2000, '{"name_pattern": "\\mk[- /]?1500\\M", "series": ["K1500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_k1500', 1988, 2000, '{"name_pattern": "\\mk[- /]?1500\\M", "series": ["K1500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_k20', 1960, 1988, '{"name_pattern": "\\m[kv][- /]?20\\M", "series": ["K20", "V20"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('GMC', 'gm_ck_series_k20', 1967, 1987, '{"name_pattern": "\\mk[- /]?(?:2500|25)\\M", "series": ["K2500"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('Chevrolet', 'gm_ck_series_k20', 1989, 1991, '{"name_pattern": "\\mv[- /]?(?:2500)\\M", "series": ["V2500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_k20', 1989, 1991, '{"name_pattern": "\\mv[- /]?(?:2500)\\M", "series": ["V2500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_k2500', 1988, 2000, '{"name_pattern": "\\mk[- /]?2500\\M", "series": ["K2500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_k2500', 1988, 2000, '{"name_pattern": "\\mk[- /]?2500\\M", "series": ["K2500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_k30', 1960, 1988, '{"name_pattern": "\\m[kv][- /]?30\\M", "series": ["K30", "V30"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('GMC', 'gm_ck_series_k30', 1967, 1987, '{"name_pattern": "\\mk[- /]?(?:3500|35)\\M", "series": ["K3500"]}'::jsonb, '{"quoted": "Chevrolet trucks were denoted in a 10/20/30 series (for 1/2-ton, 3/4-ton, and 1-ton); GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973-80)."}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia', 'Trim'),
  ('Chevrolet', 'gm_ck_series_k30', 1989, 1991, '{"name_pattern": "\\mv[- /]?(?:3500)\\M", "series": ["V3500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_k30', 1989, 1991, '{"name_pattern": "\\mv[- /]?(?:3500)\\M", "series": ["V3500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet (the Rounded-Line R/V series would do so for 1989)"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_k3500', 1988, 2000, '{"name_pattern": "\\mk[- /]?3500\\M", "series": ["K3500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_k3500', 1988, 2000, '{"name_pattern": "\\mk[- /]?3500\\M", "series": ["K3500"]}'::jsonb, '{"quoted": "the 1500/2500/3500 payload series previously used by GMC was also adopted by Chevrolet"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_3100', 1947, 1959, '{"families": ["3100"], "name_pattern": "\\m3100\\M", "series": ["3100"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_3600', 1947, 1959, '{"families": ["3600"], "name_pattern": "\\m3600\\M", "series": ["3600"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_3800', 1947, 1959, '{"families": ["3800"], "name_pattern": "\\m3800\\M", "series": ["3800"]}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Advance_Design', 'Chevrolet Advance Design, Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_line_apache', 1958, 1961, '{"families": ["Apache"], "name_pattern": "\\mapache\\M"}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck_line_cameo', 1955, 1958, '{"families": ["Cameo"], "name_pattern": "\\mcameo\\M"}'::jsonb, '{}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Chevrolet Task Force, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck_body_pickup', 1999, 2006, '{"families": ["Silverado", "Sierra"], "name_exclude": "\\m(?:chassis[- ]cab|cab (?:and|&) chassis|flatbed|stake ?bed|dump|wrecker|tow truck)\\M", "body": ["pickup"]}'::jsonb, '{"quoted": "The GMT800 Silverado/Sierra 1500 and 2500 pickup trucks were released in August 1998 as 1999 models"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('GMC', 'gm_ck_body_pickup', 1999, 2006, '{"families": ["Silverado", "Sierra"], "name_exclude": "\\m(?:chassis[- ]cab|cab (?:and|&) chassis|flatbed|stake ?bed|dump|wrecker|tow truck)\\M", "body": ["pickup"]}'::jsonb, '{"quoted": "The GMT800 Silverado/Sierra 1500 and 2500 pickup trucks were released in August 1998 as 1999 models"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado', 'Chevrolet Silverado, Wikipedia', 'History'),
  ('Chevrolet', 'gm_ck_series_c10', 1988, 1988, '{"series": ["R1500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_c10', 1988, 1988, '{"series": ["R1500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_c20', 1988, 1988, '{"series": ["R2500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_c20', 1988, 1988, '{"series": ["R2500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_c30', 1988, 1988, '{"series": ["R3500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_c30', 1988, 1988, '{"series": ["R3500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_k10', 1988, 1988, '{"series": ["V1500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_k10', 1988, 1988, '{"series": ["V1500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_k20', 1988, 1988, '{"series": ["V2500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_k20', 1988, 1988, '{"series": ["V2500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('Chevrolet', 'gm_ck_series_k30', 1988, 1988, '{"series": ["V3500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead'),
  ('GMC', 'gm_ck_series_k30', 1988, 1988, '{"series": ["V3500"]}'::jsonb, '{"quoted": "the Rounded-Line R/V series would do so for 1989"}'::jsonb, 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Chevrolet C/K (fourth generation), Wikipedia', 'lead')
  ) AS r(make, code, year_min, year_max, qualifiers, value, url, title, locator)
 WHERE NOT EXISTS (
   SELECT 1 FROM public.vehicle_decode_rules d
    WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = r.make AND d.code = r.code
      AND d.year_min = r.year_min AND d.year_max = r.year_max AND d.qualifiers = r.qualifiers);

-- The only writer. One call does a bounded piece of a pass and returns:
--   * a pass starts when the last one is p_pass_hours old, or a model_group_member rule was added or superseded
--     after it started. Starting = listing the (make, family) units the rules can reach from the (brand, family_id)
--     index of mv_family_outcomes, one index probe per family of the make, plus the make's cars with no family.
--     A rule reaches the families it names; a rule with only a name pattern is asked of the families the make's
--     rules name and of the no-family cars, never of the whole make. One more unit per make: the cars whose
--     vehicle_nomenclature decode is in scope; such a decode puts a car on the platform whatever its title says.
--   * each call takes the next open unit. On first touch it reads the unit's vehicle ids once by that index and
--     keeps them on the cursor row; then it resolves p_batch ids at a time, one rule per statement (rule outside,
--     cars inside: each regex is compiled once per batch). Every call does at least one batch; after that it stops
--     when p_budget_ms has passed.
--   * when no unit is open: edges and conflicts this pass did not see are dropped and the running sums become the
--     published model_group_market, in the same call that finished the last unit.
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
  r record;
  v_ids uuid[]; v_total integer;
  v_batches integer := 0; v_seen integer := 0; v_written integer := 0; v_deleted integer := 0; v_conflicts integer := 0;
  v_units integer := 0; v_orphans integer; n integer; v_plat integer; v_done boolean := false;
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

  IF NOT v_open THEN
    SELECT max(greatest(d.created_at, d.superseded_at)) INTO v_rules_at
      FROM public.vehicle_decode_rules d WHERE d.rule_key = 'model_group_member';
    IF v_pass_start IS NOT NULL AND v_pass_start > now() - make_interval(hours => p_pass_hours)
       AND (v_rules_at IS NULL OR v_rules_at <= v_pass_start) THEN
      RETURN jsonb_build_object('skipped', 'pass ' || v_pass || ' is done; the next starts ' || (v_pass_start + make_interval(hours => p_pass_hours))::text || ' or when a rule changes');
    END IF;
    -- New pass: list the units. Loose scan of (brand, family_id): one probe per family of each make with rules.
    v_pass := coalesce(v_pass, 0) + 1;
    DELETE FROM public.model_group_cursor;
    INSERT INTO public.model_group_cursor (pass_no, brand, family_id, family, kind)
    WITH RECURSIVE mk AS (
      SELECT DISTINCT d.make FROM public.vehicle_decode_rules d
       WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make IS NOT NULL
    ), named AS (
      SELECT DISTINCT d.make, f.family
        FROM public.vehicle_decode_rules d
       CROSS JOIN LATERAL jsonb_array_elements_text(coalesce(d.qualifiers -> 'families', '[]'::jsonb)) AS f(family)
       WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make IS NOT NULL
    ), walk AS (
      SELECT m.make, (SELECT o.family_id FROM public.mv_family_outcomes o
                       WHERE o.brand = m.make AND o.family_id IS NOT NULL ORDER BY o.family_id LIMIT 1) AS family_id
        FROM mk m
      UNION ALL
      SELECT w.make, (SELECT o.family_id FROM public.mv_family_outcomes o
                       WHERE o.brand = w.make AND o.family_id > w.family_id ORDER BY o.family_id LIMIT 1)
        FROM walk w WHERE w.family_id IS NOT NULL
    ), fam AS (
      SELECT w.make, w.family_id,
             (SELECT o.family FROM public.mv_family_outcomes o WHERE o.brand = w.make AND o.family_id = w.family_id LIMIT 1) AS family
        FROM walk w WHERE w.family_id IS NOT NULL
    )
    SELECT v_pass, f.make, f.family_id, f.family, 'family' FROM fam f
     WHERE EXISTS (SELECT 1 FROM named n WHERE n.make = f.make AND n.family = f.family)
    UNION ALL
    SELECT v_pass, m.make, NULL::uuid, NULL::text, k.kind FROM mk m CROSS JOIN (VALUES ('family'), ('nomenclature')) k(kind)
     ORDER BY 2, 5, 4 NULLS LAST;
    INSERT INTO public.model_group_market (group_id) SELECT g.id FROM public.model_groups g ON CONFLICT (group_id) DO NOTHING;
    UPDATE public.model_group_market SET next_vehicles = 0, next_sold = 0, next_usd = 0
     WHERE next_vehicles <> 0 OR next_sold <> 0 OR next_usd <> 0;
    -- listing the units is this call's work; the next call starts resolving
    RETURN jsonb_build_object('pass', v_pass, 'units_listed', (SELECT count(*) FROM public.model_group_cursor),
                              'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS mg_cand (
    id uuid PRIMARY KEY, brand text, family text, model_l text, year integer, sold_amount numeric) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS mg_hit (
    id uuid, platform_id uuid, axis text, group_id uuid, rule_id uuid, evidence text) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS mg_edge (
    id uuid, platform_id uuid, axis text, group_ids uuid[], rule_ids uuid[], evidence text, fresh boolean) ON COMMIT DROP;

  LOOP
    SELECT * INTO u FROM public.model_group_cursor c WHERE c.done_at IS NULL ORDER BY c.unit_no LIMIT 1;
    IF NOT FOUND THEN v_done := true; EXIT; END IF;
    -- at least one batch a call, then the budget decides
    EXIT WHEN v_batches > 0 AND clock_timestamp() - v_start > make_interval(secs => p_budget_ms / 1000.0);

    IF u.ids IS NULL THEN
      -- first touch: the unit's ids, once, by the (brand, family_id) index
      v_units := v_units + 1;
      IF u.kind = 'nomenclature' THEN
        -- cars the per-vehicle decode places in scope, whatever their title or family says
        SELECT coalesce(array_agg(vn.vehicle_id ORDER BY vn.vehicle_id), '{}') INTO u.ids
          FROM public.vehicle_nomenclature vn
         WHERE to_jsonb(vn) ->> 'decode_scope' = 'in' AND lower(to_jsonb(vn) ->> 'make') = lower(u.brand);
      ELSIF u.family_id IS NULL THEN
        SELECT coalesce(array_agg(o.vehicle_id ORDER BY o.vehicle_id), '{}') INTO u.ids
          FROM public.mv_family_outcomes o WHERE o.brand = u.brand AND o.family_id IS NULL;
      ELSE
        SELECT coalesce(array_agg(o.vehicle_id ORDER BY o.vehicle_id), '{}') INTO u.ids
          FROM public.mv_family_outcomes o WHERE o.brand = u.brand AND o.family_id = u.family_id;
      END IF;
      UPDATE public.model_group_cursor SET ids = u.ids WHERE unit_no = u.unit_no;
    END IF;
    v_total := cardinality(u.ids);
    IF u.pos >= v_total THEN
      UPDATE public.model_group_cursor SET done_at = now(), ids = NULL WHERE unit_no = u.unit_no;
      CONTINUE;
    END IF;

    v_ids := u.ids[u.pos + 1 : u.pos + p_batch];
    v_batches := v_batches + 1; v_seen := v_seen + cardinality(v_ids);

    TRUNCATE mg_cand, mg_hit, mg_edge;
    INSERT INTO mg_cand
    SELECT o.vehicle_id, o.brand, o.family, lower(o.model), o.year, o.sold_amount
      FROM public.mv_family_outcomes o WHERE o.vehicle_id = ANY (v_ids);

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
       -- its decode marks rows out of scope, and rows whose VIN disagrees with the stored year or make: no edge from those
       -- (read through to_jsonb so this function does not depend on columns that lane adds)
       AND coalesce(to_jsonb(vn) ->> 'decode_scope', 'in') = 'in'
       AND NOT coalesce((to_jsonb(vn) -> 'conflicts') ?| ARRAY['year', 'make'], false)
       AND ((g.axis = 'series' AND vn.series IS NOT NULL
             AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(d.qualifiers -> 'series', '[]'::jsonb)) x WHERE lower(x) = lower(btrim(vn.series))))
         OR (g.axis = 'body' AND vn.body_designation IS NOT NULL
             AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(d.qualifiers -> 'body', '[]'::jsonb)) x WHERE lower(x) = lower(btrim(vn.body_designation)))));

    -- one row per car, platform and axis: nomenclature hits replace name hits on the same axis.
    -- fresh = this pass has not counted the car on this axis yet (a car can sit in two units if its family changed mid-pass)
    INSERT INTO mg_edge
    SELECT h.id, h.platform_id, h.axis, array_agg(DISTINCT h.group_id), array_agg(DISTINCT h.rule_id), min(h.evidence),
           NOT EXISTS (SELECT 1 FROM public.model_group_members m WHERE m.vehicle_id = h.id AND m.platform_id = h.platform_id
                          AND m.axis = h.axis AND m.pass_no = v_pass)
      FROM mg_hit h
     WHERE h.evidence = 'nomenclature' OR h.axis = 'platform'   -- platform: evidence is name+year when the name says it too
        OR NOT EXISTS (SELECT 1 FROM mg_hit n WHERE n.id = h.id AND n.platform_id = h.platform_id
                          AND n.axis = h.axis AND n.evidence = 'nomenclature')
     GROUP BY h.id, h.platform_id, h.axis;

    DELETE FROM public.model_group_members m
     WHERE m.vehicle_id = ANY (v_ids)
       AND NOT EXISTS (SELECT 1 FROM mg_edge e WHERE e.id = m.vehicle_id AND e.platform_id = m.platform_id
                          AND e.axis = m.axis AND cardinality(e.group_ids) = 1);
    GET DIAGNOSTICS n = ROW_COUNT; v_deleted := v_deleted + n;
    INSERT INTO public.model_group_members AS m (group_id, vehicle_id, platform_id, axis, rule_id, evidence, pass_no)
    SELECT e.group_ids[1], e.id, e.platform_id, e.axis, e.rule_ids[1], e.evidence, v_pass
      FROM mg_edge e WHERE cardinality(e.group_ids) = 1
    ON CONFLICT (vehicle_id, platform_id, axis) DO UPDATE
      SET group_id = EXCLUDED.group_id, rule_id = EXCLUDED.rule_id, evidence = EXCLUDED.evidence, pass_no = EXCLUDED.pass_no,
          resolved_at = CASE WHEN m.group_id = EXCLUDED.group_id AND m.rule_id = EXCLUDED.rule_id THEN m.resolved_at ELSE now() END;
    GET DIAGNOSTICS n = ROW_COUNT; v_written := v_written + n;

    DELETE FROM public.model_group_conflicts k
     WHERE k.vehicle_id = ANY (v_ids)
       AND NOT EXISTS (SELECT 1 FROM mg_edge e WHERE e.id = k.vehicle_id AND e.platform_id = k.platform_id
                          AND e.axis = k.axis AND cardinality(e.group_ids) > 1);
    INSERT INTO public.model_group_conflicts AS k (vehicle_id, platform_id, axis, group_ids, rule_ids, pass_no)
    SELECT e.id, e.platform_id, e.axis, e.group_ids, e.rule_ids, v_pass FROM mg_edge e WHERE cardinality(e.group_ids) > 1
    ON CONFLICT (vehicle_id, platform_id, axis) DO UPDATE
      SET group_ids = EXCLUDED.group_ids, rule_ids = EXCLUDED.rule_ids, pass_no = EXCLUDED.pass_no, seen_at = now();
    GET DIAGNOSTICS n = ROW_COUNT; v_conflicts := v_conflicts + n;

    UPDATE public.model_group_market k
       SET next_vehicles = k.next_vehicles + a.vehicles, next_sold = k.next_sold + a.sold, next_usd = k.next_usd + a.usd
      FROM (SELECT e.group_ids[1] AS group_id, count(*) AS vehicles, count(*) FILTER (WHERE c.sold_amount > 0) AS sold,
                   coalesce(sum(c.sold_amount) FILTER (WHERE c.sold_amount > 0), 0)::bigint AS usd
              FROM mg_edge e JOIN mg_cand c ON c.id = e.id
             WHERE cardinality(e.group_ids) = 1 AND e.fresh GROUP BY 1) a
     WHERE k.group_id = a.group_id;

    SELECT count(*) INTO v_plat FROM mg_edge e WHERE e.axis = 'platform' AND cardinality(e.group_ids) = 1;
    UPDATE public.model_group_cursor
       SET pos = pos + cardinality(v_ids), vehicles = vehicles + (SELECT count(*) FROM mg_cand),
           platform_edges = platform_edges + v_plat
     WHERE unit_no = u.unit_no;
  END LOOP;

  IF v_done THEN
    -- end of the pass: what it did not see goes (cars that left the outcomes or the rules' families), sums publish
    DELETE FROM public.model_group_members m WHERE m.pass_no < v_pass;
    GET DIAGNOSTICS n = ROW_COUNT; v_deleted := v_deleted + n;
    DELETE FROM public.model_group_conflicts k WHERE k.pass_no < v_pass;
    UPDATE public.model_group_market
       SET vehicles = next_vehicles, sold = next_sold, usd = next_usd, as_of = now(),
           next_vehicles = 0, next_sold = 0, next_usd = 0;
    UPDATE public.model_group_cursor SET finalized_at = now();
  END IF;

  RETURN jsonb_build_object('pass', v_pass, 'units', v_units, 'batches', v_batches, 'vehicles', v_seen,
                            'edges_written', v_written, 'edges_deleted', v_deleted, 'conflicts', v_conflicts,
                            'pass_done', v_done, 'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
END;
$function$;

REVOKE ALL ON FUNCTION public.model_group_resolve(integer, integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.model_group_resolve(integer, integer, integer) TO service_role;

-- Reader for map and search: one row per group of an axis, with its platform. Reads two small tables.
CREATE OR REPLACE FUNCTION public.model_group_rows(p_axis text DEFAULT NULL, p_platform text DEFAULT NULL)
 RETURNS TABLE (group_key text, axis text, label text, platform_key text, platform_label text, maker text,
                year_from integer, year_to integer, vehicles bigint, sold bigint, usd bigint, as_of timestamptz)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT g.group_key, g.axis, g.label, p.group_key, p.label, g.maker, g.year_from, g.year_to,
         coalesce(k.vehicles, 0), coalesce(k.sold, 0), coalesce(k.usd, 0), k.as_of
    FROM public.model_groups g
    JOIN public.model_groups p ON p.id = g.platform_id
    LEFT JOIN public.model_group_market k ON k.group_id = g.id
   WHERE (p_axis IS NULL OR g.axis = p_axis) AND (p_platform IS NULL OR p.group_key = p_platform)
   ORDER BY p.group_key, g.axis, g.year_from NULLS LAST, coalesce(k.sold, 0) DESC, g.group_key
$function$;
GRANT EXECUTE ON FUNCTION public.model_group_rows(text, text) TO anon, authenticated, service_role;

-- No resolve in the migration: the job does it in pieces. Odd minutes, clear of the two-minute and quarter-hour jobs.
SELECT cron.schedule('model-group-resolve', '7,21,37,51 * * * *',
  $cmd$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.model_group_resolve(300, 3000, 24) WHERE NOT public.auction_close_yield('model-group-resolve');$cmd$);

UPDATE public.platform_config
   SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["model-group-resolve"]'::jsonb)
 WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array'
   AND NOT (config_value -> 'jobs') ? 'model-group-resolve';

COMMIT;

-- the edges' and conflicts' key to vehicles, added with short lock waits: the constraint needs a brief lock on vehicles
-- that any open write on it holds off, and a long wait here would queue every other writer behind this statement.
-- Both tables are empty here, so VALIDATE reads nothing.
DO $fk$
DECLARE i integer; t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['model_group_members', 'model_group_conflicts'] LOOP
    CONTINUE WHEN EXISTS (SELECT 1 FROM pg_constraint WHERE conname = t || '_vehicle_id_fkey');
    FOR i IN 1..40 LOOP
      BEGIN
        PERFORM set_config('lock_timeout', '2s', true);
        EXECUTE format('ALTER TABLE public.%I ADD CONSTRAINT %I FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id) ON DELETE CASCADE NOT VALID',
                       t, t || '_vehicle_id_fkey');
        EXIT;
      EXCEPTION WHEN lock_not_available THEN
        IF i = 40 THEN RAISE EXCEPTION '%: vehicles stayed locked for 40 attempts; the foreign key is not added', t; END IF;
        PERFORM pg_sleep(2);
      END;
    END LOOP;
  END LOOP;
END $fk$;
ALTER TABLE public.model_group_members VALIDATE CONSTRAINT model_group_members_vehicle_id_fkey;
ALTER TABLE public.model_group_conflicts VALIDATE CONSTRAINT model_group_conflicts_vehicle_id_fkey;
