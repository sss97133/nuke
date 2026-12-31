-- Engine sizes as catalogues write them, on the production comparison key and its earlier contracts.
\set ON_ERROR_STOP on
\ir test_dual_clutch_comparison.sql
\ir ../migrations/20261222190000_displacement_comparison_units.sql
\ir ../migrations/20261222190000_displacement_comparison_units.sql
SET ROLE anon;
SET test.auth_role = 'anon';
DO $contract$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('5,439cc DOHC Supercharged V8 Engine', '5.4'), ('4,566-cc V8', '4.6'), ('1,488cc CVCC Inline-Four', '1.5'),
    ('5439cc', '5.4'), ('998 cc', '1.0'), ('5,018 ccm Reihenachtzylinder', '5.0'), ('1700 cm3', '1.7'),
    ('10,000cc V12', '10.0'), ('2.7-Liter Flat-Six', '2.7'), ('2.7 Liter', '2.7'), ('5.7L V8', '5.7'), ('5.7-L V8', '5.7'),
    ('2,4-Litre', '2.4'), ('4 1/2-Litre', NULL), ('4 1/2 Litre', NULL),
    ('429ci', '7.0'), ('366 cid', '6.0'), ('350-ci V8', '5.7'), ('427/425 HP V8', '7.0'), ('350', '5.7'), ('5.7', '5.7'),
    ('1,323 Miles, 350 CI V-8, 4-Speed', '5.7'), ('350 V8, 41 Miles', '5.7'),
    ('327/365 HP, Unrestored with 14,000 Miles', '5.4'), ('429/340 HP, 1 of 1,870 Produced', '7.0'), ('5.4/550 HP, 6-Speed, 3,439 Miles', NULL),
    ('10,994 Miles, No. 179 of 213 for the U.S. Market', NULL), ('3,896 Miles', NULL),
    ('1 of an Estimated 2,900 Produced', NULL), ('50 BHP At 1,500 RPM', NULL), ('V8', NULL), ('', NULL)
  ) t(v, want) LOOP
    PERFORM public.t_assert(public.vehicle_facet_norm('displacement', r.v) IS NOT DISTINCT FROM r.want,
      format('displacement of "%s" is %s, got %s', r.v, coalesce(r.want, 'null'), coalesce(public.vehicle_facet_norm('displacement', r.v), 'null')));
  END LOOP;
  PERFORM public.t_assert(public.vehicle_facet_norm('configuration','5,439cc V8') = 'V8'
    AND public.vehicle_facet_norm('text','5,439cc V8') = '5,439cc v8', 'other keys unchanged');
  PERFORM public.t_assert((SELECT provolatile='i' AND NOT prosecdef AND proparallel='s'
    FROM pg_proc WHERE oid='public.vehicle_facet_norm(text,text)'::regprocedure), 'comparison stays immutable, invoker and parallel safe');
END
$contract$;
RESET ROLE;
