-- Helper-only checks for replica / Trans Am-style comps policy.
-- These functions are IMMUTABLE / look at passed text, except subject_is_replica_style
-- which reads vehicles (exercised in a live DB, not here).

DO $$
BEGIN
  IF NOT public.comp_is_factory_sd455('1973 Pontiac Firebird Trans Am SD-455', 'Firebird Trans Am', NULL, false) THEN
    RAISE EXCEPTION 'factory SD-455 should be flagged';
  END IF;
  IF NOT public.comp_is_factory_sd455('1973 Pontiac Firebird Trans Am Super Duty 455', 'Firebird Trans Am', 'SD-455', false) THEN
    RAISE EXCEPTION 'Super Duty should be flagged';
  END IF;
  IF public.comp_is_factory_sd455('1973 Pontiac Firebird Trans Am SD-455', 'Firebird Trans Am', NULL, true) THEN
    RAISE EXCEPTION 'replica SD-455 should not be flagged as factory';
  END IF;
  IF public.comp_is_factory_sd455('Trans Am-Style, 455-Powered 1973 Pontiac Firebird Coupe 4-Speed', 'Firebird', 'TRANS AM', false) THEN
    RAISE EXCEPTION 'style title should not be factory SD-455';
  END IF;
  IF public.comp_is_factory_sd455('1973 Pontiac Firebird Trans Am 455', 'Firebird Trans Am', NULL, false) THEN
    RAISE EXCEPTION 'plain Trans Am 455 is not factory SD-455';
  END IF;

  IF public.replica_style_comp_boost(1, 'bat', '1973 Pontiac Firebird Trans Am 4-Speed 455', 'Firebird Trans Am', NULL, '4-speed manual', '2026-10-28'::timestamptz, 49500, 20000, 70000)
     <= public.replica_style_comp_boost(1, 'bat', '400-Powered 1973 Pontiac Firebird Esprit 4-Speed', 'Firebird Esprit', NULL, '4-speed', '2025-04-01'::timestamptz, 35000, 20000, 70000) THEN
    RAISE EXCEPTION 'recent in-band TA 455 4-speed should outrank Esprit';
  END IF;
END $$;
