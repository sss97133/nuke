// Search recorded vehicles inside the selected county partitions of a ZIP area.
// A photo-geography claim counts only while its public area fold retains a visible witness.
export const zipPageSize = 36;

export function zipSearchArgs(params: Record<string, unknown>): unknown[] {
  const zip = params.zip, counties = params.counties, term = params.query;
  if (typeof zip !== "string" || !/^\d{5}$/.test(zip) ||
      !Array.isArray(counties) || !counties.length || counties.length > 12 ||
      !counties.every((c) => typeof c === "string" && /^\d{5}$/.test(c))) {
    throw new Error("Choose a ZIP area on the map.");
  }
  if (typeof term !== "string" || term.length < 2 || term.length > 160) {
    throw new Error("Enter a vehicle year, make or model.");
  }
  const words = term.toLowerCase().match(/[\p{L}\p{N}]+/gu);
  if (!words?.length) throw new Error("Enter a vehicle year, make or model.");
  const make = params.make ?? null, after = params.after ?? null;
  if (make !== null && (typeof make !== "string" || make.length > 120)) throw new Error("Invalid make.");
  const uuid = /^[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}$/i;
  if (after !== null && (typeof after !== "string" || !uuid.test(after))) throw new Error("Invalid page.");
  const observations = params.observations ?? null;
  if (observations !== null && (!Array.isArray(observations) || observations.length > zipPageSize ||
      !observations.every((id) => typeof id === "string" && uuid.test(id)))) throw new Error("Invalid auction location records.");
  return [zip, [...new Set(counties)], words, make, after, observations];
}

export const zipSearchSql = `
  WITH members AS MATERIALIZED (
    SELECT o.vehicle_id,
           bool_or(o.source_type <> 'exif' AND btrim(o.postal_code) ~ ('^' || $1 || '(-[0-9]{4})?$')) AS postal,
           bool_or(o.source_type <> 'exif' AND o.zcta = $1) AS area
    FROM public.vehicle_location_observations o
    WHERE o.county_fips = ANY($2::text[]) AND o.confidence >= 0.5
      AND o.source_type <> 'sighting'
      AND (o.source_type = 'exif' OR nullif(btrim(o.zcta),'') IS NULL
           OR btrim(coalesce(o.postal_code,'')) !~ '^[0-9]{5}(-[0-9]{4})?$'
           OR substring(btrim(o.postal_code),1,5) = o.zcta)
      AND (o.zcta = $1 OR (o.source_type <> 'exif' AND btrim(o.postal_code) ~ ('^' || $1 || '(-[0-9]{4})?$')))
      AND ($5::uuid IS NULL OR o.vehicle_id > $5)
      AND ($6::uuid[] IS NULL OR (o.source_type = 'listing' AND o.id = ANY($6::uuid[])))
    GROUP BY o.vehicle_id
  )
  SELECT v.id, v.year, v.make, v.model, v.trim, v.primary_image_url, v.city, v.state,
         CASE WHEN m.postal THEN 'postal' WHEN m.area THEN 'area' ELSE 'photo' END AS source
  FROM members m JOIN public.vehicles v ON v.id = m.vehicle_id
  WHERE v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND coalesce(v.status, '') NOT IN ('deleted','merged','rejected','duplicate')
    AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    AND ($4::text IS NULL OR lower(btrim(v.make)) = lower(btrim($4)))
    AND NOT EXISTS (
      SELECT 1 FROM unnest($3::text[]) word
      WHERE strpos(lower(concat_ws(' ', v.year, v.make, v.model, v.trim)), word) = 0
    )
    AND (m.postal OR m.area OR public.vehicle_location_areas(v.id) @> jsonb_build_array(jsonb_build_object('zcta', $1::text)))
  ORDER BY v.id
  LIMIT ${zipPageSize + 1}
`;
