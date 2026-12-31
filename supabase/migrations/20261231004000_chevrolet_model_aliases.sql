-- canonical_models: a Chevrolet model is not named by a word that belongs to another car.
--
-- WHY. normalize_vehicle_model looks for each alias anywhere inside the model text, and mv_model_family_names looks for it as whole
-- words. Corvette held "vette", so every Chevette became a Corvette. Corvair held "vega", "cosworth vega" and "monza" (1970s cars
-- of their own). Bel Air held "deluxe" (1931-1952 trims and trucks), "independence" (1931), "handyman" (150 and 210 wagons), and
-- "delray", "yeoman" and "brookwood" (1958-1960 series of their own). SS held "ss", which is inside business, classic and chassis.
-- Same repair as 20261230235700: each leaves through canonical_model_alias_retirements. The rule that reads aliases is unchanged.
-- SS, Bel Air and Corvair have no start year, so for them today's rule only matches text with no year; the family names use no year.
-- Not here: GMC and C/K truck names, and "monza" on a 1960s Corvair Monza, which still resolves when the text says Corvair.
-- No vehicle is rewritten here.
-- Revert: supabase/sql/revert_20261231004000_chevrolet_model_aliases.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE TEMP TABLE _retire (model text, alias text, basis text) ON COMMIT DROP;
INSERT INTO _retire VALUES
    ('Corvette', 'vette', 'inside Chevette, a car of its own'),
    ('SS', 'ss', 'two letters, found inside business, classic and chassis'),
    ('Corvair', 'vega', 'its own car, 1971-1977'), ('Corvair', 'cosworth vega', 'its own car, 1975-1976'),
    ('Corvair', 'monza', 'its own car, 1975-1980'),
    ('Bel Air', 'deluxe', 'a trim of other cars and trucks, not a Bel Air'),
    ('Bel Air', 'independence', 'a 1931 series, before the Bel Air'),
    ('Bel Air', 'handyman', 'a 150 or 210 wagon, not a Bel Air'),
    ('Bel Air', 'delray', 'its own series, not a Bel Air'), ('Bel Air', 'yeoman', 'its own series, not a Bel Air'),
    ('Bel Air', 'brookwood', 'its own series, not a Bel Air');

INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
-- Corvette lists "vette" twice, in two cases; one retirement covers both.
SELECT DISTINCT ON (cm.id, r.alias) cm.id, x, lower(btrim(x)), r.basis, 'agent:chevrolet-model-aliases'
  FROM _retire r
  JOIN public.canonical_models cm ON lower(cm.make) = 'chevrolet' AND cm.canonical_model = r.model
  CROSS JOIN LATERAL unnest(cm.aliases) x
 WHERE lower(btrim(x)) = r.alias
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND lower(btrim(p.alias)) = r.alias AND p.restored_at IS NULL);

UPDATE public.canonical_models cm
   SET aliases = coalesce((SELECT array_agg(x ORDER BY o) FROM unnest(cm.aliases) WITH ORDINALITY u(x, o)
                            WHERE NOT EXISTS (SELECT 1 FROM _retire r WHERE r.model = cm.canonical_model AND r.alias = lower(btrim(x)))), '{}'::text[])
 WHERE lower(cm.make) = 'chevrolet'
   AND EXISTS (SELECT 1 FROM _retire r, unnest(cm.aliases) x WHERE r.model = cm.canonical_model AND r.alias = lower(btrim(x)));
COMMIT;
