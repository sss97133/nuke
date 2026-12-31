-- Engine layouts written in words, on the production comparison key and its earlier contracts.
\set ON_ERROR_STOP on
\ir test_displacement_comparison_units.sql
\ir ../migrations/20261222203000_engine_layout_words.sql
\ir ../migrations/20261222203000_engine_layout_words.sql
SET ROLE anon;
SET test.auth_role = 'anon';
DO $contract$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('3.6-Liter Flat-Six', 'H6'), ('2.5L inline-six 2.5-Liter Inline-Six', 'I6'), ('1,275cc Inline-Four', 'I4'),
    ('Twin-Turbocharged 3.0L Inline-Six', 'I6'), ('Straight Eight', 'I8'), ('Slant-Six', 'I6'), ('Boxer Four', 'H4'),
    ('Horizontally-Opposed Six', 'H6'), ('Inline Six-Cylinder', 'I6'), ('V-Twelve', 'V12'), ('Inline-Five', 'I5'),
    ('Twin-Turbocharged 6.0-Liter W12', 'W12'), ('W-16', 'W16'),
    ('V8', 'V8'), ('5.7L V-8', 'V8'), ('Flat-6', 'H6'), ('Inline-6', 'I6'), ('Rotary', 'rotary'),
    ('V8, Straight-Six originally', 'V8'),
    ('Flathead Six', NULL), ('Flat Four-Speed', NULL), ('Inline Four-Barrel', NULL), ('Four-Speed', NULL),
    ('w/12 Volt', NULL), ('Inline Twin-Turbo', NULL), ('8-Cylinder', NULL), ('350 CI, Automatic', NULL), ('Electric', NULL), ('', NULL)
  ) t(v, want) LOOP
    PERFORM public.t_assert(public.vehicle_facet_norm('configuration', r.v) IS NOT DISTINCT FROM r.want,
      format('layout of "%s" is %s, got %s', r.v, coalesce(r.want, 'null'), coalesce(public.vehicle_facet_norm('configuration', r.v), 'null')));
  END LOOP;
  PERFORM public.t_assert(public.vehicle_facet_norm('displacement', '3.6-Liter Flat-Six') = '3.6'
    AND public.vehicle_facet_norm('transmission_type', 'Four-Speed Manual') = 'manual', 'other keys unchanged');
  PERFORM public.t_assert((SELECT provolatile='i' AND NOT prosecdef AND proparallel='s'
    FROM pg_proc WHERE oid='public.vehicle_facet_norm(text,text)'::regprocedure), 'comparison stays immutable, invoker and parallel safe');
END
$contract$;
RESET ROLE;
