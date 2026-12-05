// oneMapService.ts: the web map's reads, the same reads the iOS map makes (MarketMapView.swift, the one map the
// owner is pleased with): location observations of public vehicles per county, folded per ZIP in the client;
// boundaries from the static tiles in storage. Anon key only: the reads are public and must start at once.
import { SUPABASE_URL, SUPABASE_ANON_KEY } from '../../lib/env';

export interface LocationRow {
  id: string; observed_at: string | null; source_type: string | null; source_platform: string | null; source_url: string | null;
  postal_code: string | null; zcta: string | null; county_fips: string | null; city: string | null; precision: string | null; confidence: number | null;
  vehicles: { id: string; year: number | null; make: string | null; model: string | null; trim: string | null; primary_image_url: string | null;
    city: string | null; state: string | null; status: string | null; deleted_at: string | null;
    asking_price: number | null; sale_price: number | null; sold_price: number | null; sale_status: string | null; auction_outcome: string | null };
}
const SELECT = 'id,observed_at,source_type,source_platform,source_url,postal_code,zcta,county_fips,city,precision,confidence,vehicles!inner(id,year,make,model,trim,primary_image_url,city,state,status,deleted_at,asking_price,sale_price,sold_price,sale_status,auction_outcome)';
const NOT_ELIGIBLE = new Set(['deleted', 'merged', 'rejected', 'duplicate']);
const headers = { apikey: SUPABASE_ANON_KEY, Authorization: `Bearer ${SUPABASE_ANON_KEY}` };

export const zip5 = (raw: string | null | undefined): string | null => {
  const m = (raw ?? '').trim().match(/^(\d{5})(?:-\d{4})?$/);
  return m ? m[1] : null;
};
export const eligible = (r: LocationRow) => r.vehicles.deleted_at == null && !NOT_ELIGIBLE.has((r.vehicles.status ?? '').toLowerCase());

/** Every location observation of one county, paged by id as the iOS reader does; a page is never a dataset limit. */
export async function readCounty(fips: string, signal?: AbortSignal, onPage?: (rows: LocationRow[]) => void): Promise<LocationRow[]> {
  const all: LocationRow[] = [];
  let after: string | null = null;
  for (;;) {
    const qs = `select=${SELECT}&county_fips=eq.${fips}&confidence=gte.0.5${after ? `&id=gt.${after}` : ''}&order=id.asc&limit=1000`;
    const res = await fetch(`${SUPABASE_URL}/rest/v1/vehicle_location_observations?${qs}`, { signal, headers });
    if (!res.ok) throw new Error(`location read ${res.status}`);
    const page = (await res.json()) as LocationRow[];
    all.push(...page); onPage?.(page);
    if (page.length < 1000) return all;
    after = page[page.length - 1].id;
  }
}

export type LocationCursor = { observed: string; id: string };

/** A page of location history, independent of the listing, sale and shop summary grains. */
export async function readZip(zip: string, countyFips: string, from: string, through: string, signal?: AbortSignal, cursor?: LocationCursor) {
  const before = new Date(new Date(through + 'T00:00:00Z').getTime() + 86_400_000).toISOString();
  const pageSize = 100;
  const qs = new URLSearchParams({ select: SELECT, county_fips: 'eq.' + countyFips, zcta: 'eq.' + zip,
    confidence: 'gte.0.5', order: 'observed_at.desc,id.desc', limit: String(pageSize + 1) });
  qs.append('observed_at', 'gte.' + from + 'T00:00:00Z');
  qs.append('observed_at', 'lt.' + before);
  if (cursor) qs.set('or', `(observed_at.lt.${cursor.observed},and(observed_at.eq.${cursor.observed},id.lt.${cursor.id}))`);
  const res = await fetch(`${SUPABASE_URL}/rest/v1/vehicle_location_observations?${qs}`, {signal, headers});
  if (!res.ok) throw new Error(`ZIP location history could not load (${res.status}).`);
  const rows: LocationRow[] = await res.json();
  const last = rows[pageSize - 1];
  return { rows: rows.slice(0,pageSize), next: rows.length > pageSize && last?.observed_at
    ? { observed:last.observed_at,id:last.id } : null };
}

/** The facts for one area, every layer (map-vehicles mode=area), and for every area at a level in view (mode=areas). */
export interface AreaLayers { level: string; key: string; from: string; to: string; layers: { layer: string; entities: number; priced: number; value: number | null; avg: number | null; as_of: string | null; latest_day: string | null }[] }
export interface AreasOut { level: string; layer: string; areas: { key: string; entities: number; priced: number; value: number; avg: number | null }[]; unkeyed: { entities: number }; undated: { entities: number }; totals: { entities: number; value: number; areas: number }; by_source: { source: string; entities: number }[]; as_of: string | null }
const fn = async <T,>(params: Record<string, string | undefined>, signal?: AbortSignal): Promise<T> => {
  const qs = new URLSearchParams(); for (const [k, v] of Object.entries(params)) if (v) qs.set(k, v);
  const res = await fetch(`${SUPABASE_URL}/functions/v1/map-vehicles?${qs}`, { signal, headers: { apikey: SUPABASE_ANON_KEY } });
  if (!res.ok) throw new Error(`map-vehicles ${res.status}`);
  return res.json();
};
export const readArea = (level: 'zcta' | 'county' | 'state', key: string, from: string, to: string, signal?: AbortSignal) =>
  fn<AreaLayers>({ mode: 'area', level, key, from, to }, signal);
export const readAreas = (level: 'zcta' | 'county' | 'state', layer: string, from: string, to: string, keys?: string[], signal?: AbortSignal) =>
  fn<AreasOut>({ mode: 'areas', level, layer, from, to, keys: keys?.join(',') }, signal);

/** The sellers behind a ZIP's vehicles: Bring a Trailer seller handles on their lots (bat_listings), as the iOS map reads. */
export interface SellerLink { vehicle_id: string; handle: string; url: string | null }
export async function readSellers(vehicleIds: string[], signal?: AbortSignal): Promise<SellerLink[]> {
  const out: SellerLink[] = [];
  for (let i = 0; i < vehicleIds.length; i += 100) {
    const chunk = vehicleIds.slice(i, i + 100);
    const res = await fetch(`${SUPABASE_URL}/rest/v1/bat_listings?select=vehicle_id,bat_listing_url,seller_username&vehicle_id=in.(${chunk.join(',')})&limit=1000`, { signal, headers });
    if (!res.ok) throw new Error(`sellers read ${res.status}`);
    for (const r of (await res.json()) as { vehicle_id: string; bat_listing_url: string | null; seller_username: string | null }[]) {
      const h = (r.seller_username ?? '').trim();
      if (h) out.push({ vehicle_id: r.vehicle_id, handle: h, url: r.bat_listing_url });
    }
  }
  return out;
}
/** The businesses linked to a ZIP's vehicles (organization_vehicles), platforms left out. */
export interface BusinessLink { vehicle_id: string; relationship: string | null; id: string; name: string; slug: string | null; kind: string | null }
export async function readBusinesses(vehicleIds: string[], signal?: AbortSignal): Promise<BusinessLink[]> {
  const out: BusinessLink[] = [];
  for (let i = 0; i < vehicleIds.length; i += 100) {
    const chunk = vehicleIds.slice(i, i + 100);
    const res = await fetch(`${SUPABASE_URL}/rest/v1/organization_vehicles?select=vehicle_id,relationship_type,organizations(id,name,slug,business_type)&vehicle_id=in.(${chunk.join(',')})&limit=1000`, { signal, headers });
    if (!res.ok) throw new Error(`businesses read ${res.status}`);
    for (const r of (await res.json()) as { vehicle_id: string; relationship_type: string | null; organizations: { id: string; name: string | null; slug: string | null; business_type: string | null } | null }[]) {
      const o = r.organizations;
      if (!o || !o.name || r.relationship_type === 'auction_platform' || ['auction_platform', 'marketplace', 'platform', 'auction_house'].includes((o.business_type ?? '').toLowerCase())) continue;
      out.push({ vehicle_id: r.vehicle_id, relationship: r.relationship_type, id: o.id, name: o.name, slug: o.slug, kind: o.business_type });
    }
  }
  return out;
}

export interface ZipGroup { zip: string; vehicles: Map<string, LocationRow[]> }

/** The iOS fold: rows → ZIP → vehicles (each once) → its observations, newest first; filters by make and window. */
export function foldByZip(rows: LocationRow[], opts: { make?: string; from?: Date | null }): { groups: Map<string, ZipGroup>; vehicles: number; noZip: number } {
  const groups = new Map<string, ZipGroup>(); const all = new Set<string>(); let noZip = 0;
  for (const r of rows) {
    if (!eligible(r)) continue;
    if (opts.make && (r.vehicles.make ?? '').trim().toLowerCase() !== opts.make.toLowerCase()) continue;
    if (opts.from && (!r.observed_at || new Date(r.observed_at) < opts.from)) continue;
    all.add(r.vehicles.id);
    // A photo-GPS row has no postal code; its ZIP is the zcta its photos' cell falls in (admit_photo_gps_locations).
    const z = zip5(r.postal_code) ?? zip5(r.zcta);
    if (!z) { noZip++; continue; }
    const g = groups.get(z) ?? { zip: z, vehicles: new Map() };
    const list = g.vehicles.get(r.vehicles.id) ?? [];
    list.push(r); g.vehicles.set(r.vehicles.id, list); groups.set(z, g);
  }
  for (const g of groups.values()) for (const list of g.vehicles.values()) list.sort((a, b) => ((a.observed_at ?? '') < (b.observed_at ?? '') ? 1 : -1));
  return { groups, vehicles: all.size, noZip };
}

/** The iOS palette: fixed bands so a colour means the same thing in every region. */
export const BANDS = ['1–4', '5–19', '20–99', '100+'];
export const band = (n: number) => (n < 5 ? 0 : n < 20 ? 1 : n < 100 ? 2 : 3);
export const BAND_RGBA = ['rgba(97,184,214,0.22)', 'rgba(51,148,196,0.32)', 'rgba(26,102,168,0.42)', 'rgba(20,64,133,0.54)'];

/** What happened to the vehicle, in plain words, from its own row. */
export function outcome(v: LocationRow['vehicles']): { word: string; price: number | null } {
  const sold = v.sold_price ?? v.sale_price;
  if ((v.sale_status ?? '').toLowerCase() === 'sold' || (v.auction_outcome ?? '').toLowerCase() === 'sold' || (sold && (v.sale_status ?? '') !== 'not_sold')) return { word: 'sold', price: sold ?? null };
  if (['reserve_not_met', 'no_sale'].includes((v.auction_outcome ?? '').toLowerCase()) || ['not_sold', 'unsold', 'bid_to'].includes((v.sale_status ?? '').toLowerCase())) return { word: 'not sold', price: v.sale_price ?? null };
  if (v.asking_price) return { word: 'asking', price: v.asking_price };
  return { word: '', price: null };
}
export const makeLabel = (r: LocationRow) => [r.vehicles.year, r.vehicles.make, r.vehicles.model].filter(Boolean).join(' ') || 'Vehicle';
export const platformName = (s: string | null) => ({ bat: 'Bring a Trailer', 'barrett-jackson': 'Barrett-Jackson', craigslist: 'Craigslist', facebook_marketplace: 'Facebook Marketplace', mecum: 'Mecum', carsandbids: 'Cars & Bids', 'cars-and-bids': 'Cars & Bids', ebay_motors: 'eBay Motors' } as Record<string, string>)[s ?? ''] ?? (s ?? 'Source unrecorded');

// The parent county is stored separately from the boundary geometry.
export async function zipCounty(zip: string, signal?: AbortSignal): Promise<string | null> {
  if (!/^\d{5}$/.test(zip)) return null;
  const res = await fetch(`${SUPABASE_URL}/rest/v1/us_zctas?select=county_fips&zcta=eq.${zip}&limit=1`, { signal, headers });
  if (!res.ok) return null;
  const rows = await res.json() as { county_fips: string }[];
  return /^\d{5}$/.test(rows[0]?.county_fips) ? rows[0].county_fips : null;
}

/** Where a ZIP is: its county, then the county's shapes in storage. */
export async function resolveZip(zip: string, signal?: AbortSignal): Promise<{county:string; bounds:[number, number, number, number]} | null> {
  const county = await zipCounty(zip, signal);
  if (!county) return null;
  const g = await fetch(`${SUPABASE_URL}/storage/v1/object/public/map-data/geo/v1/county/${county}.geojson`, { signal });
  if (!g.ok) return null;
  const fc = (await g.json()) as { features: { id: string; geometry: { type: string; coordinates: number[][][] | number[][][][] } }[] };
  const f = fc.features.find((x) => x.id === zip);
  if (!f) return null;
  const rings = f.geometry.type === 'Polygon' ? (f.geometry.coordinates as number[][][]) : (f.geometry.coordinates as number[][][][]).flat();
  let w = 180, s = 90, e = -180, n = -90;
  for (const ring of rings) for (const [x, y] of ring) { if (x < w) w = x; if (x > e) e = x; if (y < s) s = y; if (y > n) n = y; }
  return {county, bounds:[w, s, e, n]};
}

export async function zipBounds(zip: string, signal?: AbortSignal): Promise<[number, number, number, number] | null> {
  return (await resolveZip(zip,signal))?.bounds ?? null;
}

export const BOUNDARY_TILES = `${SUPABASE_URL}/storage/v1/object/public/map-data/tiles/v1/{z}/{x}/{y}.pbf`;
