-- A stated cylinder count ("8-Cylinder", "3.6L 6-cyl") says how many cylinders, not how they are laid out.
-- Until now it had no comparison key, so engine.current.family read as missing. It is kept as a count, only in
-- vehicle_facet_items: vehicle_facet_norm is unchanged, so the model fold and stored sets never see a count key.
--   * a layout with the same count is on the item: the count stays out, as before (it does not witness the V or the I);
--   * otherwise the count is its own value: a claim when it stands alone, a conflict side beside a different count.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '2s';

CREATE OR REPLACE FUNCTION public.vehicle_facet_cylinder_count(p_value text)
RETURNS int LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO 'public', 'pg_temp' AS $f$
  -- One count or none: two different counts ("4 or 6 cylinder") name nothing, and 0 / 7 / 350 are not cylinder counts.
  SELECT CASE WHEN count(DISTINCT w.n) = 1 AND min(w.n) IN (1, 2, 3, 4, 5, 6, 8, 10, 12, 16)
    AND lower(p_value) !~ '(^|[^0-9.,])[0-9]{1,2} *(or|and|to|/|&|-) *[0-9]{1,2}[ -]*cyl' THEN min(w.n) END
  FROM regexp_matches(lower(p_value),
    '(?<![0-9.,#a-z])([0-9]{1,2}|two|three|four|five|six|eight|ten|twelve|sixteen)[ -]*cyl(?![a-z.]*[ -]*head)', 'g') m
  CROSS JOIN LATERAL (SELECT CASE m[1] WHEN 'two' THEN 2 WHEN 'three' THEN 3 WHEN 'four' THEN 4 WHEN 'five' THEN 5
    WHEN 'six' THEN 6 WHEN 'eight' THEN 8 WHEN 'ten' THEN 10 WHEN 'twelve' THEN 12 WHEN 'sixteen' THEN 16
    ELSE m[1]::int END AS n) w
$f$;
COMMENT ON FUNCTION public.vehicle_facet_cylinder_count(text) IS
  'The one cylinder count a text states, or null. Read by vehicle_facet_items for engine.current.family when the text names no layout.';
GRANT EXECUTE ON FUNCTION public.vehicle_facet_cylinder_count(text) TO anon, authenticated, service_role;

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_facet_items(uuid,text)'::regprocedure;
  d text := pg_get_functiondef(target);
  r record;
BEGIN
  IF (SELECT prosecdef FROM pg_proc WHERE oid = target) THEN RAISE EXCEPTION 'Expected the invoker facet reader'; END IF;
  IF position('engine_cylinder_count_v1' IN d) > 0 THEN RETURN; END IF;
  FOR r IN SELECT * FROM (VALUES
    ('key', $a$FROM (SELECT tn.*, coalesce(tc.norm, tn.norm0) AS norm FROM tn LEFT JOIN tc ON tc.key = tn.key AND tc.norm0 = tn.norm0) x$a$,
            $b$FROM (SELECT tn.*, coalesce(tc.norm, tn.norm0,
          -- engine_cylinder_count_v1: a bare count, unless a layout with that count is on the item
          CASE WHEN tn.key = 'engine.current.family' AND tn.nk = 'configuration' AND tn.norm0 IS NULL THEN
            (SELECT cc.n || '-cylinder' FROM (SELECT public.vehicle_facet_cylinder_count(tn.val) AS n) cc
              WHERE cc.n IS NOT NULL AND NOT EXISTS (SELECT 1 FROM tn l WHERE l.key = tn.key
                AND l.norm0 ~ '^[VHIW][0-9]+$' AND substring(l.norm0 FROM '[0-9]+')::int = cc.n)) END) AS norm
        FROM tn LEFT JOIN tc ON tc.key = tn.key AND tc.norm0 = tn.norm0) x$b$),
    ('side', $a$jsonb_agg(jsonb_build_object('value', s.val, 'normalized', s.norm,$a$,
             $b$jsonb_agg(jsonb_build_object('value', CASE WHEN s.key = 'engine.current.family' AND s.norm ~ '^[0-9]+-cylinder$' THEN s.norm ELSE s.val END, 'normalized', s.norm,$b$),
    ('label', $a$AND lead_nk IN ('transmission_type', 'layout', 'configuration', 'year')) AS shared_class FROM base) b$a$,
              $b$AND lead_nk IN ('transmission_type', 'layout', 'configuration', 'year'))
          OR (key = 'engine.current.family' AND coalesce(lead_norm ~ '^[0-9]+-cylinder$', false)) AS shared_class FROM base) b$b$),
    ('derived', $a$AND lead_norm ~ '^[VHI][0-9]+$') AS cyl,$a$,
                $b$AND lead_norm ~ '^([VHIW][0-9]+|[0-9]+-cylinder)$') AS cyl,$b$)
  ) x(what, was, becomes) LOOP
    IF length(d) - length(replace(d, r.was, '')) <> length(r.was) THEN
      RAISE EXCEPTION 'vehicle_facet_items changed since review (%)', r.what;
    END IF;
    d := replace(d, r.was, r.becomes);
  END LOOP;
  EXECUTE d;
END
$patch$;
COMMIT;
