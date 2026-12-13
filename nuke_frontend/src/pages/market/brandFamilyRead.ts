import { supabase } from '../../lib/supabase';
import { GM_TRUCK_BRANDS, isGmTruckBrand } from './gmTruckBrands';

export type MapRow = {
  brand: string; brand_usd: number; brand_rank: number; family_key: string; family: string | null;
  usd: number | null; sold: number | null; sold_any: number | null; offered: number | null; dated: number | null;
  sold_12m: number | null; sold_prior_12m: number | null; usd_12m: number | null; usd_prior_12m: number | null; families: number;
  /** The gate's verdict per tile (treemap_brand_family_map, 20261210153100 / 20261210203300): ungated counts, whether the
   *  like-for-like move is left out, and whether that is only a sale still landing. */
  raw_sold_12m?: number | null; raw_sold_prior_12m?: number | null; coverage_changed?: boolean | null; not_settled?: boolean | null;
};

let mapRead: Promise<MapRow[] | null> | null = null;
export function readBrandFamilyMap(): Promise<MapRow[] | null> {
  if (typeof (supabase as { rpc?: unknown })?.rpc !== 'function') return Promise.resolve(null);
  if (!mapRead) {
    // Both truck makes need their full family lists. Overlap those reads with the
    // top 60 instead of starting another network round trip after its response.
    // A missing make in the map must not be added by a supplemental result.
    const map = Promise.resolve(supabase.rpc('treemap_brand_family_map', { p_brands: 60, p_families: 12 }));
    const lists = new Map(GM_TRUCK_BRANDS.map(brand => [brand.toLowerCase(),
      Promise.resolve(supabase.rpc('treemap_brand_families', { p_brand: brand }))
        .then(({ data, error }) => error ? null : data, () => null)] as const));
    mapRead = map.then(
      async ({ data, error }) => {
        if (error || !Array.isArray(data)) { mapRead = null; return null; }
        const rows = data as MapRow[];
        // Read every GM family before grouping: the top-12 map puts smaller truck lines in "more".
        const gm = [...new Set(rows.map((r) => r.brand).filter(isGmTruckBrand))];
        const full = await Promise.all(gm.map(async (brand) => {
          const families = await lists.get(brand.trim().toLowerCase());
          if (!Array.isArray(families) || !families.length) throw new Error('GM families unavailable');
          const frame = rows.find((r) => r.brand === brand)!;
          return families.map((f) => ({ ...frame, ...f, brand, families: families.length })) as MapRow[];
        }));
        return [...rows.filter((r) => !isGmTruckBrand(r.brand)), ...full.flat()];
      },
      () => { mapRead = null; return null; },
    ).catch(() => { mapRead = null; return null; });
  }
  return mapRead;
}
