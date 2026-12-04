-- Keep three Chevrolet/GMC aliases that 20261204004500 retired: the rows they named cannot be matched.
--
-- normalize_vehicle_model reads Chevrolet and GMC rows only when year_start <= the car's year (the separately held GM
-- truck rules; every other make also accepts a row with no year_start). 20261204004500 moved '3500' from Chevrolet C3500
-- to the Chevrolet '3500' row, 'malibu' from Chevelle to Malibu and 'yukon xl' from GMC Suburban to Yukon XL; all three
-- rows have no year_start, so "1989 Chevrolet 3500", "1970 Chevrolet malibu" and "2005 GMC yukon xl" matched nothing
-- (read live 02:35Z; 675 stored Chevrolet C3500 vehicles would lose their model on their next write).
--
-- ROWS. Each such retirement is restored through canonical_model_alias_restore (stamped restored, alias back in place).
-- GUARD. canonical_models_name_collision_guard now lets an alias stand that has a restored retirement on its row: a
--   collision kept on purpose is a recorded row with its basis, and nothing else passes.
-- Tables touched: canonical_model_alias_retirements (three rows stamped restored), canonical_models (three alias arrays).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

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
     AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                      WHERE r.model_id = NEW.id AND r.restored_at IS NOT NULL AND r.word = lower(btrim(x)))
   LIMIT 1;
  IF hit IS NOT NULL THEN
    RAISE EXCEPTION 'canonical_models: alias % of % % names another % model row; that model is matched by its own row',
      hit, NEW.make, NEW.canonical_model, NEW.make;
  END IF;
  SELECT a.canonical_model INTO hit FROM public.canonical_models a, unnest(a.aliases) x
   WHERE a.id <> NEW.id AND lower(btrim(a.make)) = lower(btrim(NEW.make))
     AND lower(btrim(x)) = lower(btrim(NEW.canonical_model))
     AND lower(btrim(a.canonical_model)) <> lower(btrim(NEW.canonical_model))
     AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                      WHERE r.model_id = a.id AND r.restored_at IS NOT NULL AND r.word = lower(btrim(x)))
   LIMIT 1;
  IF hit IS NOT NULL THEN
    RAISE EXCEPTION 'canonical_models: % % is an alias of % %; retire it there first (canonical_model_alias_retirements)',
      NEW.make, NEW.canonical_model, NEW.make, hit;
  END IF;
  RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION public.canonical_models_name_collision_guard() FROM PUBLIC, anon, authenticated;

SELECT public.canonical_model_alias_restore(r.id, 'agent:lane-listings',
         'Chevrolet/GMC rows match only from their year_start; the named row has none, so the alias would match nothing')
  FROM public.canonical_model_alias_retirements r
  JOIN public.canonical_models a ON a.id = r.model_id
 WHERE r.restored_at IS NULL AND r.retired_by = 'agent:lane-listings' AND r.basis LIKE 'names another %'
   AND lower(btrim(a.make)) IN ('chevrolet', 'gmc')
   AND NOT EXISTS (SELECT 1 FROM public.canonical_models b
                    WHERE lower(btrim(b.make)) = lower(btrim(a.make)) AND lower(btrim(b.canonical_model)) = r.word
                      AND b.year_start IS NOT NULL);
