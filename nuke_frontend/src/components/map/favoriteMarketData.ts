import { supabase } from '../../lib/supabase';
import { moveText, relativeMove } from '../../pages/market/mapScale';

type Member = { vehicle_id: string; brand: string | null; family_id: string | null; family: string | null };
export type Family = { brand: string; id: string; name: string; saved: number };
export type Comparison = {
  family_key: string; family: string; sold_12m: number; sold_prior_12m: number;
  raw_sold_12m: number; raw_sold_prior_12m: number;
  as_of: string; coverage_changed: boolean; not_settled: boolean;
};

const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
export const batchSize = 24;

// Only the active favorites reader supplies IDs. Missing outcomes and ambiguous
// membership are unresolved, even if the card title looks like a family.
export function groupFamilies(ids: string[], rows: Member[]) {
  const members = new Map<string, Member | null>();
  for (const row of rows) members.set(row.vehicle_id, members.has(row.vehicle_id) ? null : row);
  const makes = new Map<string, Map<string, Family>>();
  let matched = 0;
  for (const id of new Set(ids)) {
    const row = members.get(id);
    if (!row?.brand?.trim() || !row.family_id || !uuid.test(row.family_id) || !row.family?.trim()) continue;
    const { brand, family_id: key, family } = row;
    const groups = makes.get(brand) ?? new Map<string, Family>();
    const group = groups.get(key) ?? { brand, id: key, name: family, saved: 0 };
    group.saved++;
    groups.set(key, group);
    makes.set(brand, groups);
    matched++;
  }
  const batches: Family[][] = [];
  for (const brand of [...makes.keys()].sort()) {
    const families = [...makes.get(brand)!.values()].sort((a, b) => a.name.localeCompare(b.name));
    for (let i = 0; i < families.length; i += batchSize) batches.push(families.slice(i, i + batchSize));
  }
  return { batches, matched };
}

export async function readMembers(ids: string[], signal: AbortSignal) {
  if (!ids.length || ids.length > batchSize || !ids.every(id => uuid.test(id))) throw new Error('Invalid page');
  const { data, error } = await supabase.from('mv_family_outcomes')
    .select('vehicle_id,brand,family_id,family').in('vehicle_id', ids).limit(ids.length).abortSignal(signal);
  if (error || !Array.isArray(data)) throw new Error('Family lookup failed');
  return (data as Member[]).filter(row => ids.includes(row.vehicle_id));
}

export async function readComparisons(brand: string, keys: string[], signal: AbortSignal) {
  if (!keys.length || keys.length > batchSize) throw new Error('Invalid family batch');
  const { data, error } = await supabase.rpc('treemap_brand_families', { p_brand: brand })
    .select('family_key,family,sold_12m,sold_prior_12m,raw_sold_12m,raw_sold_prior_12m,as_of,coverage_changed,not_settled')
    .in('family_key', keys).limit(keys.length).abortSignal(signal);
  if (error || !Array.isArray(data)) throw new Error('Sales lookup failed');
  return data as Comparison[];
}

export function comparisonFor(rows: Comparison[], key: string) {
  const matches = rows.filter(r => r.family_key === key);
  const row = matches[0];
  if (matches.length !== 1 || !row.family?.trim() || typeof row.as_of !== 'string' || !Number.isFinite(Date.parse(row.as_of))
    || typeof row.coverage_changed !== 'boolean' || typeof row.not_settled !== 'boolean') return null;
  const { sold_12m, sold_prior_12m, raw_sold_12m, raw_sold_prior_12m } = row;
  if (![sold_12m, sold_prior_12m, raw_sold_12m, raw_sold_prior_12m].every(n => Number.isSafeInteger(n) && n >= 0)
    || sold_12m > raw_sold_12m || sold_prior_12m > raw_sold_prior_12m) return null;
  // Same measured-house basis as the web map. No all-venue or relative benchmark.
  const move = relativeMove({ ...row, count: sold_12m }, null);
  const label = row.not_settled ? 'Results still arriving' : moveText(move) || 'No comparable sales';
  return { ...row, label };
}
