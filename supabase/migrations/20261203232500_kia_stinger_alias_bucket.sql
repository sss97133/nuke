-- Kia Stinger's alias array held five other Kia models: canonical_models 00000000-0000-4000-f000-000000000574
-- ('Stinger', aliases stinger, ev6, k900, telluride, soul, sorento; seeded 2026-10-17) and no row existed for any of the
-- five. normalize_vehicle_model therefore filed them all under Stinger at confidence 100: read 2026-12-03, 547 live Kia
-- vehicles carry normalized_model 'Stinger' while their model text is not Stinger (soul 252, sorento 128, telluride 114),
-- including the Craigslist card "2014 Kia SORENTO IN PERFECT".
--
-- Each of the five leaves the Stinger row through canonical_model_alias_retirements (20261126020500: one retirement row
-- per alias, so the guard refuses it coming back), and gets its own Kia row named by itself. The 547 vehicles are
-- re-normalized afterwards through correct_vehicle_identity's normalized_model_only scope, which keeps the before-image
-- in superseded_rows.
-- Tables touched: canonical_models (one row updated, up to five inserted), canonical_model_alias_retirements (up to five).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $$
DECLARE
  c_stinger CONSTANT uuid := '00000000-0000-4000-f000-000000000574';
  m text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.canonical_models WHERE id = c_stinger AND make = 'Kia' AND canonical_model = 'Stinger') THEN
    RAISE NOTICE 'kia_stinger_alias_bucket: Stinger row % not present; nothing to do', c_stinger;
    RETURN;
  END IF;
  FOREACH m IN ARRAY ARRAY['Sorento', 'Telluride', 'Soul', 'EV6', 'K900'] LOOP
    INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
    SELECT c_stinger, x, lower(btrim(x)),
           'Kia ' || m || ' is its own model, not a name of the Stinger (live: 547 Kia vehicles normalized to Stinger, 2026-12-03)',
           'agent:lane-listings'
      FROM public.canonical_models cm, unnest(cm.aliases) x
     WHERE cm.id = c_stinger AND lower(btrim(x)) = lower(m)
       AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                        WHERE r.model_id = c_stinger AND lower(btrim(r.alias)) = lower(btrim(x)) AND r.restored_at IS NULL);
    UPDATE public.canonical_models
       SET aliases = coalesce((SELECT array_agg(x ORDER BY o) FROM unnest(aliases) WITH ORDINALITY u(x, o)
                                WHERE lower(btrim(x)) <> lower(m)), '{}'::text[])
     WHERE id = c_stinger AND EXISTS (SELECT 1 FROM unnest(aliases) x WHERE lower(btrim(x)) = lower(m));
    IF NOT EXISTS (SELECT 1 FROM public.canonical_models WHERE make = 'Kia' AND lower(canonical_model) = lower(m)) THEN
      INSERT INTO public.canonical_models (make, canonical_model, aliases, notes)
      VALUES ('Kia', m, ARRAY[lower(m)], 'Split from the Kia Stinger alias array, 2026-12-03 (20261203232500).');
    END IF;
  END LOOP;
END $$;
