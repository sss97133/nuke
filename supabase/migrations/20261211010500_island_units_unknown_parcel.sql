-- island_land_units: a unit whose plot is not in island.parcel lands without the parcel edge.
--
-- unit_parcel_fkey (20261211003000) is validated: island.unit.parcel must name an island.parcel row. Stay units
-- (capacity/units.csv) carry the plot their villa names; measured 2026-12-10, 18 of 705 distinct plots are not in
-- the 8,153-row cadastre (e.g. AI826, AW759-AW761), so one such unit failed the whole batch with 23503.
-- The writer now sets parcel only when the parcel exists and keeps the claimed plot in attrs.plot_unmatched, so
-- the edge is made on the next run after the parcel lands. It returns parcels_unmatched.

SET lock_timeout = '5s';
SET statement_timeout = '120s';

BEGIN;

CREATE OR REPLACE FUNCTION public.island_land_units(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n int; n_unmatched int;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' THEN
    RAISE EXCEPTION 'island_land_units: expects an array' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'island_land_units', true);
  CREATE TEMP TABLE _units ON COMMIT DROP AS
  SELECT x.unit_key, x.kind, x.org_id, x.person_id, x.name, x.area, x.lat, x.lon,
         pc.parcel,
         x.capacity, x.capacity_unit,
         CASE WHEN nullif(x.parcel, '') IS NOT NULL AND pc.parcel IS NULL
              THEN coalesce(x.attrs, '{}'::jsonb) || jsonb_build_object('plot_unmatched', x.parcel)
              ELSE coalesce(x.attrs, '{}'::jsonb) END AS attrs,
         x.document_id
  FROM jsonb_to_recordset(p) AS x(unit_key text, kind text, org_id uuid, person_id uuid, name text, area text, lat numeric,
                                  lon numeric, parcel text, capacity int, capacity_unit text, attrs jsonb, document_id uuid)
  LEFT JOIN island.parcel pc ON pc.parcel = nullif(x.parcel, '');
  SELECT count(*) INTO n_unmatched FROM _units WHERE attrs ? 'plot_unmatched';

  INSERT INTO island.unit AS u (unit_key, kind, org_id, person_id, name, area, lat, lon, parcel, capacity, capacity_unit, attrs, document_id)
  SELECT x.unit_key, x.kind, x.org_id, x.person_id, x.name, x.area, x.lat, x.lon, x.parcel, x.capacity, x.capacity_unit,
         x.attrs, x.document_id
  FROM _units x
  ON CONFLICT (unit_key) DO UPDATE SET
    kind = EXCLUDED.kind, org_id = EXCLUDED.org_id, person_id = EXCLUDED.person_id, name = EXCLUDED.name,
    area = EXCLUDED.area, lat = EXCLUDED.lat, lon = EXCLUDED.lon, parcel = EXCLUDED.parcel, capacity = EXCLUDED.capacity,
    capacity_unit = EXCLUDED.capacity_unit, attrs = EXCLUDED.attrs, document_id = EXCLUDED.document_id
  WHERE (u.kind, u.org_id, u.person_id, u.name, u.area, u.lat, u.lon, u.parcel, u.capacity, u.capacity_unit, u.attrs)
    IS DISTINCT FROM (EXCLUDED.kind, EXCLUDED.org_id, EXCLUDED.person_id, EXCLUDED.name, EXCLUDED.area,
                      EXCLUDED.lat::numeric(9,6), EXCLUDED.lon::numeric(9,6), EXCLUDED.parcel, EXCLUDED.capacity,
                      EXCLUDED.capacity_unit, EXCLUDED.attrs);
  GET DIAGNOSTICS n = ROW_COUNT;
  DROP TABLE _units;
  RETURN jsonb_build_object('units_written', n, 'parcels_unmatched', n_unmatched);
END
$$;
COMMENT ON FUNCTION public.island_land_units(jsonb) IS 'Sanctioned writer for island.unit. p = [{unit_key, kind, org_id|person_id, name, area, lat, lon, parcel, capacity, capacity_unit, attrs, document_id}]. Upserts on unit_key; an unchanged unit is left alone. A parcel not in island.parcel is kept as attrs.plot_unmatched and counted in parcels_unmatched. service_role only.';
REVOKE ALL ON FUNCTION public.island_land_units(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_units(jsonb) TO service_role;

COMMIT;
