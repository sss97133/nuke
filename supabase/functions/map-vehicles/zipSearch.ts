// Search recorded vehicles inside the selected county partitions of a ZIP area.
// A photo-geography claim counts only while its public area fold retains a visible witness.
export const zipPageSize = 36;

// Preserve model codes across common printed dash variants, including nonbreaking hyphens.
const modelDashes = "-‐‑‒–—―−";
const dashPattern = new RegExp(`[${modelDashes}]`, "gu");

function zipScope(params: Record<string, unknown>) {
  const { zip, counties } = params;
  if (typeof zip !== "string" || !/^\d{5}$/.test(zip) ||
      !Array.isArray(counties) || !counties.length || counties.length > 12 ||
      !counties.every((c) => typeof c === "string" && /^\d{5}$/.test(c))) {
    throw new Error("Choose a ZIP area on the map.");
  }
  const make = params.make ?? null;
  if (make !== null && (typeof make !== "string" || make.length > 120)) throw new Error("Invalid make.");
  return { zip, counties: [...new Set(counties)], make };
}

const uuid = /^[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}$/i;

export function zipSearchArgs(params: Record<string, unknown>) {
  const { zip, counties, make } = zipScope(params);
  const term = params.query;
  if (typeof term !== "string" || term.length < 2 || term.length > 160) {
    throw new Error("Enter a vehicle year, make or model.");
  }
  const text = term.toLowerCase().replace(/^(\s*(?:18|19|20)\d{2})(?=[^\p{L}\p{N}\s])/u, "$1 ");
  const words = text.replace(dashPattern, "").match(/[\p{L}\p{N}]+/gu);
  if (!words?.length) throw new Error("Enter a vehicle year, make or model.");
  const after = params.after ?? null;
  if (after !== null && (typeof after !== "string" || !uuid.test(after))) throw new Error("Invalid page.");
  const observations = params.observations ?? null;
  if (observations !== null && (!Array.isArray(observations) || observations.length > zipPageSize ||
      !observations.every((id) => typeof id === "string" && uuid.test(id)))) throw new Error("Invalid auction location records.");
  return [zip, counties, words, make, after, observations] as const;
}

// The expression and partial predicate match idx_vlo_county_search_zip_vehicle.
// The cheap ZCTA comparison lets Postgres exclude other ZIPs before per-row
// visibility checks. A matching reported postal ZIP may also have a blank area:
// null, empty and space-only keys all pass the superset below. The indexed CASE
// remains authoritative for malformed keys, postal conflicts and photo areas.
const locationCriteria = `
    o.county_fips = ANY($2::text[]) AND o.county_fips ~ '^[0-9]{5}$'
    AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
    AND (o.postal_code IS NOT NULL OR o.zcta IS NOT NULL)
    AND (o.zcta = $1 OR o.zcta IS NULL OR o.zcta COLLATE "C" < '0')
    AND (CASE
      WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$' THEN
        CASE WHEN nullif(btrim(o.zcta), '') IS NULL OR o.zcta = left(btrim(o.postal_code), 5)
             THEN left(btrim(o.postal_code), 5) END
      WHEN o.zcta ~ '^[0-9]{5}$' THEN o.zcta
    END) = $1::text`;

const evidence = `
    bool_or(o.source_type <> 'exif' AND btrim(o.postal_code) ~ ('^' || $1 || '(-[0-9]{4})?$')) AS postal,
    bool_or(o.source_type <> 'exif' AND o.zcta = $1) AS area`;

const publicVehicle = `
    v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND coalesce(v.status, '') NOT IN ('deleted','merged','rejected','duplicate')
    AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'`;

const vehicleCriteria = `
    ${publicVehicle}
    AND ($4::text IS NULL OR lower(btrim(v.make)) = lower(btrim($4)))
    AND NOT EXISTS (
      SELECT 1 FROM unnest($3::text[]) word
      WHERE strpos(translate(lower(concat_ws(' ', v.year, v.make, v.model, v.trim)), '${modelDashes}', ''), word) = 0
    )`;

const header = "v.id, v.year, v.make, v.model, v.trim, v.primary_image_url, v.city, v.state";
const source = "CASE WHEN m.postal THEN 'postal' WHEN m.area THEN 'area' ELSE 'photo' END AS source";
// Read the existing public fold on the visible page, in the same SQL snapshot.
// The lookahead supplies only the next cursor. Copy just the public link fields.
function withConceptSummaries(rows: string, order: string) {
  return `
    WITH page AS MATERIALIZED (${rows})
    SELECT page.*,
      CASE WHEN row_number() OVER (ORDER BY ${order}) <= ${zipPageSize} THEN (
        SELECT coalesce(jsonb_agg(jsonb_build_object('id', head->'id', 'title', head->'title') ORDER BY position), '[]'::jsonb)
        FROM jsonb_array_elements(public.vehicle_working_concepts(page.id, true)->'proposals')
             WITH ORDINALITY AS published(head, position)
      ) ELSE '[]'::jsonb END AS working_concepts
    FROM page ORDER BY ${order}
  `;
}

// Load witnesses in the selected ZIP, then test public photo evidence only for
// vehicles whose identity and visibility already match the search.
export const zipSearchSql = withConceptSummaries(`
  WITH members AS MATERIALIZED (
    SELECT o.vehicle_id, ${evidence}
    FROM public.vehicle_location_observations o
    WHERE ${locationCriteria}
      AND ($6::uuid[] IS NULL OR (o.source_type = 'listing' AND o.id = ANY($6::uuid[])))
      AND ($5::uuid IS NULL OR o.vehicle_id > $5)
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
`, "id");

export function zipSearchQuery(params: Record<string, unknown>) {
  const args = zipSearchArgs(params);
  const firstWord = args[2][0];
  const year = /^(?:18|19|20)\d{2}$/.test(firstWord) ? Number(firstWord) : null;
  return { text: zipSearchSql, args: [...args, year] };
}

// A visitor can browse without guessing a model name. Year and close-day cursors
// belong only to browse. Vehicle-text search keeps its established UUID cursor.
const browseVehicle = `${publicVehicle}
    AND ($3::text IS NULL OR lower(btrim(v.make)) = lower(btrim($3)))`;
const yearOrder = "coalesce(v.year, -2147483648)";
export const zipBrowseAllSql = withConceptSummaries(`
  WITH members AS MATERIALIZED (
    SELECT o.vehicle_id, ${evidence}
    FROM public.vehicle_location_observations o
    WHERE ${locationCriteria}
    GROUP BY o.vehicle_id
  ), ordered AS MATERIALIZED (
    SELECT ${header}, ${source}, ${yearOrder} AS year_order
    FROM members m JOIN public.vehicles v ON v.id = m.vehicle_id
    WHERE ${browseVehicle} AND ($4::integer IS NULL OR ${yearOrder} < $4 OR (${yearOrder} = $4 AND v.id > $5::uuid))
    ORDER BY year_order DESC, v.id
  )
  SELECT id, year, make, model, trim, primary_image_url, city, state, source FROM ordered v
  WHERE source <> 'photo' OR EXISTS (
    SELECT FROM jsonb_array_elements(public.vehicle_location_areas(v.id)) area
    WHERE area->>'zcta' = $1 AND area->>'county_fips' = ANY($2::text[])
  )
  ORDER BY year_order DESC, id LIMIT ${zipPageSize + 1}
`, "coalesce(year, -2147483648) DESC, id");

// Venue lot URLs ignore scheme, www and query. BaT slugs are case-folded;
// Cars & Bids auction IDs retain their case (as in its source extractor).
// Other venues retain path case and query identity.
// Only clean, public BaT/Cars & Bids lot permalinks are returned as external links.
export const zipBrowseDatedSql = withConceptSummaries(`
  WITH locations AS MATERIALIZED (
    SELECT o.vehicle_id, o.source_url, bool_or(btrim(o.postal_code) ~ ('^' || $1 || '(-[0-9]{4})?$')) AS postal
    FROM public.vehicle_location_observations o
    WHERE ${locationCriteria} AND o.source_type = 'listing' AND o.source_url IS NOT NULL
    GROUP BY o.vehicle_id, o.source_url
  ), witnesses AS MATERIALIZED (
    SELECT l.* FROM locations l JOIN public.vehicles v ON v.id = l.vehicle_id WHERE ${browseVehicle}
  ), inputs AS (
    SELECT vehicle_id, source_url, true AS witness, postal, NULL::date AS close, false AS cancelled FROM witnesses
    UNION ALL
    SELECT m.vehicle_id, e.source_url, false, false, e.close, e.cancelled
    FROM (SELECT DISTINCT vehicle_id FROM witnesses) m
    CROSS JOIN LATERAL (
      SELECT a.source_url, (a.auction_end_date AT TIME ZONE 'UTC')::date AS close, a.outcome = 'cancelled' AS cancelled
        FROM public.auction_events a WHERE a.vehicle_id = m.vehicle_id AND a.duplicate_of IS NULL
      UNION ALL
      SELECT e.source_url, (e.ended_at AT TIME ZONE 'UTC')::date,
             e.sale_outcome = 'withdrawn' OR e.event_status IN ('withdrawn','cancelled','canceled')
        FROM public.vehicle_events e WHERE e.vehicle_id = m.vehicle_id AND e.event_type = 'auction'
          AND e.duplicate_of_event_id IS NULL AND e.sale_truth_role IS DISTINCT FROM 'duplicate'
          AND e.identity_check IS DISTINCT FROM 'mismatch'
          AND NOT (coalesce(e.source_suspect, '{}'::text[]) && ARRAY['vehicle_id','source_url','source_platform'])
      UNION ALL
      SELECT b.bat_listing_url, b.auction_end_date, b.listing_status = 'cancelled'
        FROM public.bat_listings b WHERE b.vehicle_id = m.vehicle_id
    ) e
  ), parsed AS MATERIALIZED (
    SELECT vehicle_id, witness, postal, close, cancelled,
      regexp_match(btrim(source_url), '^https?://(?:www[.])?([a-z0-9.-]+)/([^?#[:space:]]+)([?][^#[:space:]]*)?(?:#[^[:space:]]*)?$','i') AS url
    FROM inputs
  ), urls AS (
    SELECT *, lower(url[1]) AS domain, btrim(url[2], '/') AS path
    FROM parsed WHERE url IS NOT NULL
  ), keyed AS (
    SELECT *, CASE
      WHEN domain = 'bringatrailer.com' AND path LIKE 'listing/%' THEN 'https://' || domain || '/' || lower(path)
      WHEN domain = 'carsandbids.com' AND path LIKE 'auctions/%' THEN 'https://' || domain || '/' || path
    END AS lot_url
    FROM urls WHERE path <> ''
  ), episodes AS (
    SELECT vehicle_id, bool_or(postal) FILTER (WHERE witness) AS postal, min(close) AS close,
      max(lot_url) AS lot_url
    FROM keyed
    GROUP BY vehicle_id, coalesce(lot_url, 'https://' || domain || '/' || path || coalesce(url[3], ''))
    HAVING bool_or(witness) AND bool_or(cancelled) IS NOT TRUE
      AND min(close) = max(close) AND min(close) >= $6::date AND min(close) < $7::date
  ), latest AS (
    SELECT DISTINCT ON (vehicle_id) vehicle_id, postal, close, lot_url
    FROM episodes ORDER BY vehicle_id, close DESC, postal DESC NULLS LAST, lot_url ASC NULLS LAST
  )
  SELECT ${header}, CASE WHEN m.postal THEN 'postal' ELSE 'area' END AS source,
         to_char(m.close,'YYYY-MM-DD') AS auction_close,
         CASE WHEN m.lot_url ~ '^https://(bringatrailer[.]com/listing/|carsandbids[.]com/auctions/)[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)?$'
              THEN m.lot_url END AS source_url
  FROM latest m JOIN public.vehicles v ON v.id = m.vehicle_id
  WHERE $4::date IS NULL OR m.close < $4 OR (m.close = $4 AND v.id > $5::uuid)
  ORDER BY m.close DESC, v.id LIMIT ${zipPageSize + 1}
`, "auction_close DESC, id");

function utcDate(value: unknown): value is string {
  if (typeof value !== "string" || !/^(?!0000)\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(value + "T00:00:00Z");
  return Number.isFinite(date.valueOf()) && date.toISOString().slice(0, 10) === value;
}

export function zipBrowseQuery(params: Record<string, unknown>) {
  const { zip, counties, make } = zipScope(params);
  const start = params.start ?? null, end = params.end ?? null;
  const dated = start !== null || end !== null;
  if (dated && (!utcDate(start) || !utcDate(end) || start >= end)) throw new Error("Choose a valid auction-close window.");
  if (params.observations != null) throw new Error("Search witnesses need a vehicle query.");
  const after = params.after ?? null;
  let rank: string | number | null = null, id: string | null = null;
  if (after !== null) {
    if (typeof after !== "string" || after.length > 55) throw new Error("Invalid page.");
    const [key, vehicle, ...extra] = after.split(":");
    const validYear = /^-?\d{1,10}$/.test(key) && Number(key) >= -2147483648 && Number(key) <= 2147483647;
    const validRank = dated ? utcDate(key) : validYear;
    if (!uuid.test(vehicle ?? "") || extra.length || !validRank) throw new Error("Invalid page.");
    rank = dated ? key : Number(key);
    id = vehicle;
  }
  const args = [zip, counties, make, rank, id];
  return dated ? { text: zipBrowseDatedSql, args: [...args, start, end] } : { text: zipBrowseAllSql, args };
}
