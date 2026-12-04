-- canonical_models: an alias that names another model of the same make leaves the row that holds it.
--
-- WHY. normalize_vehicle_model matches model text to canonical_models.aliases (exact first, then the longest alias found
-- inside the text) and takes the first row it meets. Read 2026-12-04 00:30Z: 158 rows hold 465 aliases that are the
-- canonical_model of another row of the same make (BMW 3 Series holds k75rt and 328ic, Lincoln Continental holds mkz and
-- mkt, Honda CT90 holds crf230l and xl500s), so a car named by that other row can be filed under the bucket row. Two
-- seeded rows were buckets with no rows for their members at all: Saturn Sky held vue, ion, the S-Series and the
-- L-Series codes (a 2005 Saturn Vue normalized to Sky), and Honda CR-V had only 'cr-v', so 'CRV' fell through to the
-- CT90's partial alias 'cr' (normalized CT90). Same repair as Kia Stinger (20261203232500).
--
-- ROWS.
--   1. Each colliding alias gets a canonical_model_alias_retirements row (20261126020500) naming the other row, and leaves
--      the array; the other row gets its own lowercased name as an alias when it lacks one, so the text now lands there.
--   2. Saturn Sky's members leave it the same way and get rows: Vue, Ion, S-Series, L-Series.
--   3. Honda CR-V gets 'crv' and 'cr v'.
-- GUARD. canonical_models_name_collision_guard (BEFORE INSERT OR UPDATE OF aliases, canonical_model, make) refuses an
--   alias equal to another row's canonical_model of the same make, and a row named by another row's alias (retire it
--   there first). A model is matched by its own row.
-- Tables touched: canonical_models (alias arrays of the rows above; four Saturn rows inserted),
--   canonical_model_alias_retirements (one row per alias retired). No vehicle is rewritten here.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

-- 1. Aliases that name another model of the same make.
INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
SELECT DISTINCT ON (a.id, lower(btrim(x))) a.id, x, lower(btrim(x)),
       format('names another %s model: canonical_models %s (%s), not %s', a.make, b.id, b.canonical_model, a.canonical_model),
       'agent:lane-listings'
  FROM public.canonical_models a
 CROSS JOIN LATERAL unnest(a.aliases) x
  JOIN public.canonical_models b
    ON lower(btrim(b.make)) = lower(btrim(a.make)) AND b.id <> a.id AND lower(btrim(b.canonical_model)) = lower(btrim(x))
 WHERE lower(btrim(x)) <> lower(btrim(a.canonical_model))
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                    WHERE r.model_id = a.id AND lower(btrim(r.alias)) = lower(btrim(x)) AND r.restored_at IS NULL)
 ORDER BY a.id, lower(btrim(x)), b.id;

-- 2. Saturn Sky's members.
DO $$
DECLARE
  c_sky CONSTANT uuid := '00000000-0000-4000-f000-000000000205';
  m record;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.canonical_models WHERE id = c_sky AND make = 'Saturn' AND canonical_model = 'Sky') THEN
    RAISE NOTICE 'canonical_model_alias_collisions: Saturn Sky row % not present; Saturn split skipped', c_sky;
    RETURN;
  END IF;
  FOR m IN SELECT * FROM (VALUES
      ('Vue', ARRAY['vue']), ('Ion', ARRAY['ion', 'ion red line']),
      ('S-Series', ARRAY['sc', 'sc1', 'sc2', 'sl', 'sl1', 'sl2']), ('L-Series', ARRAY['l200', 'lw1', 'lw2', 'lw300'])) v(name, words)
  LOOP
    INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
    SELECT c_sky, x, lower(btrim(x)), format('a Saturn %s, not a Sky: moved to its own row', m.name), 'agent:lane-listings'
      FROM public.canonical_models cm, unnest(cm.aliases) x
     WHERE cm.id = c_sky AND lower(btrim(x)) = ANY (m.words)
       AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                        WHERE r.model_id = c_sky AND lower(btrim(r.alias)) = lower(btrim(x)) AND r.restored_at IS NULL);
    IF NOT EXISTS (SELECT 1 FROM public.canonical_models WHERE lower(make) = 'saturn' AND lower(canonical_model) = lower(m.name)) THEN
      INSERT INTO public.canonical_models (make, canonical_model, aliases, notes)
      VALUES ('Saturn', m.name, CASE WHEN lower(m.name) = ANY (m.words) THEN m.words ELSE lower(m.name) || m.words END,
              'Split from the Saturn Sky alias array, 2026-12-04 (20261204004500).');
    END IF;
  END LOOP;
END $$;

-- Every current retirement leaves its row's array (order kept).
UPDATE public.canonical_models cm
   SET aliases = coalesce((SELECT array_agg(x ORDER BY o) FROM unnest(cm.aliases) WITH ORDINALITY u(x, o)
                            WHERE NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                                               WHERE r.model_id = cm.id AND r.restored_at IS NULL
                                                 AND lower(btrim(r.alias)) = lower(btrim(x)))), '{}'::text[])
 WHERE EXISTS (SELECT 1 FROM unnest(cm.aliases) x
                 JOIN public.canonical_model_alias_retirements r
                   ON r.model_id = cm.id AND r.restored_at IS NULL AND lower(btrim(r.alias)) = lower(btrim(x)));

-- The row a retired alias named is matched by its own name.
UPDATE public.canonical_models b
   SET aliases = b.aliases || lower(btrim(b.canonical_model))
 WHERE NOT (lower(btrim(b.canonical_model)) = ANY (b.aliases))
   AND EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                 JOIN public.canonical_models a ON a.id = r.model_id
                WHERE r.restored_at IS NULL AND r.retired_by = 'agent:lane-listings'
                  AND lower(btrim(a.make)) = lower(btrim(b.make)) AND r.word = lower(btrim(b.canonical_model)));

-- 3. Honda CR-V by its unhyphenated names.
UPDATE public.canonical_models
   SET aliases = aliases || ARRAY(SELECT w FROM unnest(ARRAY['crv', 'cr v']) w WHERE NOT (w = ANY (aliases)))
 WHERE lower(make) = 'honda' AND canonical_model = 'CR-V' AND NOT (ARRAY['crv', 'cr v'] <@ aliases);

-- GUARD.
CREATE OR REPLACE FUNCTION public.canonical_models_name_collision_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE hit text;
BEGIN
  SELECT x INTO hit FROM unnest(coalesce(NEW.aliases, '{}'::text[])) x
   WHERE lower(btrim(x)) <> lower(btrim(NEW.canonical_model))
     AND EXISTS (SELECT 1 FROM public.canonical_models b
                  WHERE b.id <> NEW.id AND lower(btrim(b.make)) = lower(btrim(NEW.make))
                    AND lower(btrim(b.canonical_model)) = lower(btrim(x)))
   LIMIT 1;
  IF hit IS NOT NULL THEN
    RAISE EXCEPTION 'canonical_models: alias % of % % names another % model row; that model is matched by its own row',
      hit, NEW.make, NEW.canonical_model, NEW.make;
  END IF;
  SELECT a.canonical_model INTO hit FROM public.canonical_models a, unnest(a.aliases) x
   WHERE a.id <> NEW.id AND lower(btrim(a.make)) = lower(btrim(NEW.make))
     AND lower(btrim(x)) = lower(btrim(NEW.canonical_model))
     AND lower(btrim(a.canonical_model)) <> lower(btrim(NEW.canonical_model))
   LIMIT 1;
  IF hit IS NOT NULL THEN
    RAISE EXCEPTION 'canonical_models: % % is an alias of % %; retire it there first (canonical_model_alias_retirements)',
      NEW.make, NEW.canonical_model, NEW.make, hit;
  END IF;
  RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION public.canonical_models_name_collision_guard() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS canonical_models_name_collision_guard ON public.canonical_models;
CREATE TRIGGER canonical_models_name_collision_guard
  BEFORE INSERT OR UPDATE OF aliases, canonical_model, make ON public.canonical_models
  FOR EACH ROW EXECUTE FUNCTION public.canonical_models_name_collision_guard();
