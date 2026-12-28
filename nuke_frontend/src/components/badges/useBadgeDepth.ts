/** Public vehicle counts, photo previews and complete-group badge statistics. */
import { useState, useCallback, useRef } from 'react';
import { supabase } from '../../lib/supabase';

export type BadgeDimension =
  | 'year'
  | 'make'
  | 'model'
  | 'source'
  | 'deal_score'
  | 'status'
  | 'body_style'
  | 'drivetrain'
  | 'transmission';

export interface BadgePreviewItem {
  id: string;
  year: number | null;
  make: string | null;
  model: string | null;
  primary_image_url: string | null;
}

/** Dimension-specific aggregate stats returned alongside previews */
export interface BadgeDimensionStats {
  min_year: number | null;
  max_year: number | null;
  /** Top sub-values (models for make, makes for source, body styles for model) */
  top_facets: { label: string; count: number }[];
  /** For source dimension: data fill rates */
  fill_rates?: { field: string; pct: number }[];
}

export interface BadgeDepthData {
  count: number;
  photoCount: number | null;
  countedAt?: string;
  preview: BadgePreviewItem[];
  stats: BadgeDimensionStats | null;
}

const COLUMN_MAP: Partial<Record<BadgeDimension, string>> = {
  year: 'year',
  make: 'make',
  model: 'model',
  source: 'platform_source',
  // Deal scores exist only on feed projections.
  status: 'status',
  body_style: 'canonical_body_style',
  drivetrain: 'drivetrain',
  transmission: 'transmission',
};

/** Facet column to aggregate for each dimension */
const FACET_COLUMN: Partial<Record<BadgeDimension, string>> = {
  make: 'model',
  source: 'make',
  model: 'canonical_body_style',
  year: 'make',
};

// Keep the transfer bounded. A group that will not fit still gets both exact
// counts and six links. Never rank, average or compute coverage from a prefix.
const MAX_DETAILS = 500;
const PREVIEW_SIZE = 6;
const MAX_AGE = 60_000;
const depthCache = new Map<string, { at: number; data: BadgeDepthData }>();
const empty: BadgeDepthData = { count: 0, photoCount: 0, preview: [], stats: null };

function summarize(rows: Record<string, unknown>[], dimension: BadgeDimension): BadgeDimensionStats {
  const facet = FACET_COLUMN[dimension];
  const counts = new Map<string, number>();
  const years: number[] = [];
  for (const row of rows) {
    if (facet) {
      const field = String(row[facet] ?? '').trim();
      if (field) counts.set(field, (counts.get(field) ?? 0) + 1);
    }
    const year = Number(row.year);
    if (Number.isInteger(year) && year > 1900) years.push(year);
  }
  const stats: BadgeDimensionStats = {
    min_year: years.length ? Math.min(...years) : null,
    max_year: years.length ? Math.max(...years) : null,
    top_facets: Array.from(counts, ([label, count]) => ({ label, count }))
      .sort((a, b) => b.count - a.count || a.label.localeCompare(b.label))
      .slice(0, 5),
  };
  if (dimension === 'source') {
    const labels = { sale_price: 'PRICE', mileage: 'MILEAGE', vin: 'VIN', primary_image_url: 'PHOTO', canonical_body_style: 'BODY' };
    stats.fill_rates = Object.entries(labels).map(([field, label]) => {
      const n = rows.filter(row => row[field] != null && row[field] !== '' && row[field] !== 0).length;
      return { field: label, pct: Math.round(n / rows.length * 100) };
    }).sort((a, b) => b.pct - a.pct);
  }
  return stats;
}

async function readDepth(dimension: BadgeDimension, value: string | number, make: string | null, model: string | null): Promise<BadgeDepthData> {
  const column = COLUMN_MAP[dimension];
  if (!column) throw new Error('Unsupported badge dimension');
  // Large makes have a full, dated count maintained for the make popup.
  // Avoid two cold whole-make scans on pointer hover. A missing cache entry
  // is different from a failed read or an intentionally empty population.
  if (dimension === 'make') {
    const snapshot = await supabase.from('popup_make_stats')
      .select('total,computed_at').eq('make', String(value))
      .not('computed_at', 'is', null).maybeSingle();
    if (snapshot.error) throw snapshot.error;
    if (snapshot.data) {
      const { total, computed_at } = snapshot.data;
      if (!Number.isSafeInteger(total) || total < 0 || !computed_at || !Number.isFinite(Date.parse(computed_at))) {
        throw new Error('Invalid make count');
      }
      return { count: total, countedAt: computed_at, photoCount: null, preview: [], stats: null };
    }
  }
  const scope = <T extends string>(fields: T, head = false) => {
    const query = supabase.from('vehicles')
      .select(fields, { count: 'exact', head })
      .eq('is_public', true)
      .is('deleted_at', null)
      .or('listing_kind.is.null,listing_kind.neq.non_vehicle_item')
      .eq(column, dimension === 'body_style' ? String(value).toUpperCase() : value);
    if (make) query.eq('make', make);
    if (model) query.eq('model', model);
    return query;
  };

  const [total, photos] = await Promise.all([
    scope('id', true),
    scope('id, year, make, model, primary_image_url')
      .not('primary_image_url', 'is', null)
      .neq('primary_image_url', '')
      .order('created_at', { ascending: false, nullsFirst: false })
      .order('id')
      .limit(PREVIEW_SIZE),
  ]);
  if (total.error || photos.error) throw total.error ?? photos.error;
  const count = total.count, photoCount = photos.count;
  if (count == null || photoCount == null || !Number.isSafeInteger(count) || !Number.isSafeInteger(photoCount)
      || photoCount < 0 || count < photoCount || !photos.data || photos.data.length !== Math.min(photoCount, PREVIEW_SIZE)) {
    throw new Error('Incomplete badge counts');
  }
  let stats: BadgeDimensionStats | null = null;
  if (count > 0 && count <= MAX_DETAILS) {
    const group = dimension === 'source' ? scope('year,make,sale_price,mileage,vin,primary_image_url,canonical_body_style')
      : dimension === 'model' ? scope('year,canonical_body_style')
      : dimension === 'make' ? scope('year,model')
      : dimension === 'year' ? scope('year,make') : scope('year');
    const details = await group.limit(count);
    if (details.error) throw details.error;
    // The group may move between requests, or the server may apply a smaller cap.
    if (details.count === count && details.data?.length === count) {
      stats = summarize(details.data, dimension);
    }
  }
  return { count, photoCount, preview: photos.data, stats };
}

export function useBadgeDepth(dimension: BadgeDimension, value: string | number | null, modelMake?: string | null, modelName?: string | null) {
  // Compare body classes and verbatim transmissions within this model.
  const spec = dimension === 'body_style' || dimension === 'transmission';
  const make = spec || dimension === 'model' ? modelMake || null : null;
  const model = spec && make ? modelName || null : null;
  const key = JSON.stringify([dimension, value, make, model]);
  const [result, setResult] = useState<{ key: string; data: BadgeDepthData | null; unavailable: boolean } | null>(null);
  const started = useRef<{ key: string; at: number } | null>(null);
  const load = useCallback(async () => {
    const now = Date.now();
    if (!value || (started.current?.key === key && now - started.current.at < MAX_AGE)) return;
    const cached = depthCache.get(key);
    const request = { key, at: now };
    started.current = request;
    if (cached && now - cached.at < MAX_AGE) {
      request.at = cached.at;
      setResult({ key, data: cached.data, unavailable: false });
      return;
    }
    setResult({ key, data: null, unavailable: false });
    try {
      if (spec && (!make || !model)) throw new Error('Missing model for comparison');
      const data = await readDepth(dimension, value, make, model);
      if (started.current !== request) return;
      if (depthCache.size >= 100) depthCache.clear();
      depthCache.set(key, { at: now, data });
      setResult({ key, data, unavailable: false });
    } catch {
      if (started.current === request) setResult({ key, data: empty, unavailable: true });
    }
  }, [dimension, value, key, make, model, spec]);

  const current = result?.key === key ? result : null;
  return { data: current?.data ?? null, loading: current?.data === null, unavailable: current?.unavailable ?? false, load };
}
