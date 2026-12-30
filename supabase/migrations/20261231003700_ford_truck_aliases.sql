-- canonical_models: a Ford truck is matched by its F number, not by a trim or body word beside it.
--
-- WHY. normalize_vehicle_model takes an exact alias first, then the longest alias found anywhere inside the model text. "f-250"
-- is five letters, so "f-250 ranger" resolved to Ranger, "f-250 custom" to Custom, "f-250 highboy" to Roadster and "f550 super
-- duty" to F-250. Deluxe held the single letter "f", which took every "f 550" and "f 600"; F-550 held "f650" and "f 750".
-- Same repair as 20261230235700: a wrong alias leaves through canonical_model_alias_retirements, and each F number gets its
-- own spellings plus the words written beside it, which are longer than the word alone. The normalizer is unchanged, and
-- Ranger, Custom, Pickup, Roadster, Explorer and Mustang keep their names for text that states no F number.
-- No vehicle is rewritten here.
-- Revert: supabase/sql/revert_20261231003700_ford_truck_aliases.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE TEMP TABLE _retire (model text, alias text, basis text) ON COMMIT DROP;
INSERT INTO _retire VALUES
    ('Deluxe', 'f', 'one letter, found inside most model text'),
    ('Deluxe', 'f600', 'its own truck, not a Deluxe'), ('Deluxe', 'e450', 'its own van, not a Deluxe'),
    ('F-550', 'f650', 'its own truck, not an F-550'), ('F-550', 'f 750', 'its own truck, not an F-550');

INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
SELECT cm.id, x, lower(btrim(x)), r.basis, 'agent:ford-truck-aliases'
  FROM _retire r
  JOIN public.canonical_models cm ON lower(cm.make) = 'ford' AND cm.canonical_model = r.model
  CROSS JOIN LATERAL unnest(cm.aliases) x
 WHERE lower(btrim(x)) = r.alias
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND lower(btrim(p.alias)) = r.alias AND p.restored_at IS NULL);

UPDATE public.canonical_models cm
   SET aliases = coalesce((SELECT array_agg(x ORDER BY o) FROM unnest(cm.aliases) WITH ORDINALITY u(x, o)
                            WHERE NOT EXISTS (SELECT 1 FROM _retire r WHERE r.model = cm.canonical_model AND r.alias = lower(btrim(x)))), '{}'::text[])
 WHERE lower(cm.make) = 'ford'
   AND EXISTS (SELECT 1 FROM _retire r, unnest(cm.aliases) x WHERE r.model = cm.canonical_model AND r.alias = lower(btrim(x)));

CREATE TEMP TABLE _add (model text, alias text) ON COMMIT DROP;
INSERT INTO _add
SELECT 'F-' || n, t.a
  FROM unnest(ARRAY['100','150','250','350','450','550','600','650','700','750','800']) n,
       unnest(ARRAY['f-' || n, 'f' || n, 'f ' || n]) s
  CROSS JOIN LATERAL (
    SELECT s AS a
    UNION ALL SELECT s || ' ' || w FROM unnest(ARRAY['ranger','custom','sport custom','super','super duty','superduty','f super duty','highboy',
        'shelby','xl','xlt','king','explorer','standard','lariat','4x4','4×4','supercrew','supercab','super cab','crew','regular','sd','fx2','fx4','stx','svt',
        'harley','platinum','limited','pickup','flatbed','camper','big','· xl','· xlt','· lariat','· fx2','· fx4',
        '· king','· platinum','· custom','xl super duty','xlt super duty','lariat super duty','f-series super duty','shelby super snake','super snake','xl explorer',
        'stepside','styleside','flareside','short bed','4wd','dually','hd']) w
     WHERE n < '600' OR w = ANY (ARRAY['custom','super','super duty','superduty','f super duty','xl','xlt','king','crew','sd','pickup','flatbed'])
    UNION ALL SELECT w || ' ' || s FROM unnest(ARRAY['ranger','custom','super duty','shelby','pickup','highboy']) w WHERE n < '600' OR w = 'super duty') t
UNION ALL SELECT 'E-450', a FROM unnest(ARRAY['e450','e 450']) a;

-- A name another row already holds, or that is another row's own name, is left where it is. Where a truck has two rows, one is enough.
UPDATE public.canonical_models cm
   SET aliases = cm.aliases || n.add
  FROM (SELECT c.id, array_agg(DISTINCT a.alias ORDER BY a.alias) AS add
          FROM _add a
          JOIN (SELECT DISTINCT ON (canonical_model) * FROM public.canonical_models WHERE lower(make) = 'ford'
                 ORDER BY canonical_model, cardinality(aliases) DESC, id) c ON c.canonical_model = a.model
         WHERE NOT (a.alias = ANY (c.aliases))
           AND NOT EXISTS (SELECT 1 FROM public.canonical_models o
                            WHERE lower(o.make) = 'ford' AND lower(o.canonical_model) <> lower(c.canonical_model)
                              AND (a.alias = ANY (o.aliases) OR lower(o.canonical_model) = a.alias))
         GROUP BY c.id) n
 WHERE cm.id = n.id;
COMMIT;
