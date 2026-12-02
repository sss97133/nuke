// Search recorded vehicles inside the selected county partitions of a ZIP area.
// A photo-geography claim counts only while its public area fold retains a visible witness.
export const zipPageSize = 36;

// Preserve model codes across common printed dash variants, including nonbreaking hyphens.
const modelDashes = "-‐‑‒–—―−";
const dashPattern = new RegExp(`[${modelDashes}]`, "gu");

export function zipSearchArgs(params: Record<string, unknown>) {
  const zip = params.zip, counties = params.counties, term = params.query;
  if (typeof zip !== "string" || !/^\d{5}$/.test(zip) ||
      !Array.isArray(counties) || !counties.length || counties.length > 12 ||
      !counties.every((c) => typeof c === "string" && /^\d{5}$/.test(c))) {
    throw new Error("Choose a ZIP area on the map.");
  }
  if (typeof term !== "string" || term.length < 2 || term.length > 160) {
    throw new Error("Enter a vehicle year, make or model.");
  }
  const text = term.toLowerCase().replace(/^(\s*(?:18|19|20)\d{2})(?=[^\p{L}\p{N}\s])/u, "$1 ");
  const words = text.replace(dashPattern, "").match(/[\p{L}\p{N}]+/gu);
  if (!words?.length) throw new Error("Enter a vehicle year, make or model.");
  const make = params.make ?? null, after = params.after ?? null;
  if (make !== null && (typeof make !== "string" || make.length > 120)) throw new Error("Invalid make.");
  const uuid = /^[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}$/i;
  if (after !== null && (typeof after !== "string" || !uuid.test(after))) throw new Error("Invalid page.");
  const observations = params.observations ?? null;
  if (observations !== null && (!Array.isArray(observations) || observations.length > zipPageSize ||
      !observations.every((id) => typeof id === "string" && uuid.test(id)))) throw new Error("Invalid auction location records.");
  return [zip, [...new Set(counties)], words, make, after, observations] as const;
}

// The expression and partial predicate match idx_vlo_county_search_zip_vehicle.
// A valid postal/ZCTA disagreement has no member ZIP. Photos use only the area key.
const locationCriteria = `
    o.county_fips = ANY($2::text[]) AND o.county_fips ~ '^[0-9]{5}$'
    AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
    AND (o.postal_code IS NOT NULL OR o.zcta IS NOT NULL)
    AND (CASE
      WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$' THEN
        CASE WHEN nullif(btrim(o.zcta), '') IS NULL OR o.zcta = left(btrim(o.postal_code), 5)
             THEN left(btrim(o.postal_code), 5) END
      WHEN o.zcta ~ '^[0-9]{5}$' THEN o.zcta
    END) = $1::text
    AND ($6::uuid[] IS NULL OR (o.source_type = 'listing' AND o.id = ANY($6::uuid[])))`;

const evidence = `
    bool_or(o.source_type <> 'exif' AND btrim(o.postal_code) ~ ('^' || $1 || '(-[0-9]{4})?$')) AS postal,
    bool_or(o.source_type <> 'exif' AND o.zcta = $1) AS area`;

const vehicleCriteria = `
    v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND coalesce(v.status, '') NOT IN ('deleted','merged','rejected','duplicate')
    AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    AND ($4::text IS NULL OR lower(btrim(v.make)) = lower(btrim($4)))
    AND NOT EXISTS (
      SELECT 1 FROM unnest($3::text[]) word
      WHERE strpos(translate(lower(concat_ws(' ', v.year, v.make, v.model, v.trim)), '${modelDashes}', ''), word) = 0
    )`;

const header = "v.id, v.year, v.make, v.model, v.trim, v.primary_image_url, v.city, v.state";
const source = "CASE WHEN m.postal THEN 'postal' WHEN m.area THEN 'area' ELSE 'photo' END AS source";
// Load witnesses in the selected ZIP, then test public photo evidence only for
// vehicles whose identity and visibility already match the search.
export const zipSearchSql = `
  WITH members AS MATERIALIZED (
    SELECT o.vehicle_id, ${evidence}
    FROM public.vehicle_location_observations o
    WHERE ${locationCriteria} AND ($5::uuid IS NULL OR o.vehicle_id > $5)
    GROUP BY o.vehicle_id
  ), matched AS MATERIALIZED (
    SELECT ${header}, ${source}
    FROM members m JOIN public.vehicles v ON v.id = m.vehicle_id
    WHERE ($7::integer IS NULL OR v.year = $7) AND ${vehicleCriteria}
  )
  SELECT * FROM matched v
  WHERE v.source <> 'photo' OR EXISTS (
    SELECT FROM jsonb_array_elements(public.vehicle_location_areas(v.id)) area
    WHERE area->>'zcta' = $1 AND area->>'county_fips' = ANY($2::text[])
  )
  ORDER BY v.id LIMIT ${zipPageSize + 1}
`;

export function zipSearchQuery(params: Record<string, unknown>) {
  const args = zipSearchArgs(params);
  const firstWord = args[2][0];
  const year = /^(?:18|19|20)\d{2}$/.test(firstWord) ? Number(firstWord) : null;
  return { text: zipSearchSql, args: [...args, year] };
}
