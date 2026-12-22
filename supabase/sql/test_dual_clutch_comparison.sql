-- The production comparison key includes the later axle-type amendment.
-- Reuse that sequence and its caller-gate, manual and automatic controls.
\set ON_ERROR_STOP on
\ir test_vehicle_facet_axle_type.sql
\ir ../migrations/20261222043315_dual_clutch_comparison.sql
\ir ../migrations/20261222043315_dual_clutch_comparison.sql
SET ROLE anon;
SET test.auth_role = 'anon';
DO $contract$
DECLARE
  item text;
  automatic text[] := ARRAY[
    '7-Speed M-DCT Dual-Clutch', '7-Speed M DCT Dual-Clutch', 'DCT', '7-speed F1 dual clutch',
    'Seven-Speed PDK Dual-Clutch Transaxle', 'Seven‑Speed PDK Dual‑Clutch Transaxle',
    '8-Speed PDK', '7-speed DSG', 'M-DCT', '6-speed dual clutch transmission',
    'Graziano Eight-Speed Dual-Clutch', 'Tremec 7-Speed Dual-Clutch Automatic',
    '7-Speed Dual Clutch', 'PDK', '7-speed dual-clutch gearbox', 'dual-clutch', '4-Speed Automatic'
  ];
BEGIN
  FOREACH item IN ARRAY automatic LOOP
    PERFORM public.t_assert(public.vehicle_facet_norm('transmission_type',item) IS NOT DISTINCT FROM 'automatic',
      'automatic comparison class for ' || item);
  END LOOP;
  PERFORM public.t_assert(public.vehicle_facet_norm('transmission_type','Muncie four-speed manual') = 'manual'
    AND public.vehicle_facet_norm('transmission_type','6-Speed Manual') = 'manual'
    AND public.vehicle_facet_norm('transmission_type','CVT') = 'cvt'
    AND public.vehicle_facet_norm('transmission_type','manual with dual clutch replacement') = 'manual'
    AND public.vehicle_facet_norm('transmission_type','PDK shifter') IS NULL
    AND public.vehicle_facet_norm('transmission_type','previously DCT') IS NULL
    AND public.vehicle_facet_norm('transmission_type','DSG or CVT') = 'cvt'
    AND public.vehicle_facet_norm('transmission_type','DCT conversion planned') IS NULL
    AND public.vehicle_facet_norm('transmission_type','') IS NULL
    AND public.vehicle_facet_norm('layout','rear-wheel drive') = 'RWD'
    AND public.vehicle_facet_norm('text','7-Speed PDK') = '7-speed pdk',
    'keep manual, CVT, adjacent part labels, unasserted phrases and unrelated keys distinct');
  PERFORM public.t_assert((SELECT provolatile='i' AND NOT prosecdef AND proparallel='s'
    FROM pg_proc WHERE oid='public.vehicle_facet_norm(text,text)'::regprocedure),
    'comparison stays immutable, invoker and parallel safe');
END
$contract$;
RESET ROLE;
